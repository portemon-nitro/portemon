// Actual-host checks for LÖVE-owned I/O, cancellation and destination settlement.
#include "runtime/src/bridge/host_io.hpp"
#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/lua_value.hpp"
#include "runtime/src/bridge/runtime_data.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/request_decode.hpp"
#include "runtime/src/producer/result_projection.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/tests/test_support.hpp"

#include "common/Module.h"
#include "common/config.h"
#include "modules/filesystem/Filesystem.h"
#include "modules/image/Image.h"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
#include "lualib.h"
int luaopen_portemon_runtime(lua_State* state);
}

#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <iterator>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

using producer::HostIo;
using producer::IoCompletion;
using producer::IoToken;
using storage::ImmutableBuffer;

// Fails the check when the completion is absent or has the wrong
// alternative, returning the typed completion for guarded use (null
// when the check failed, so callers keep their existing guard shape).
template <typename T> const T* require_completion(const std::optional<IoCompletion>& completion) {
    const T* typed = completion ? std::get_if<T>(&*completion) : nullptr;
    PORTEMON_CHECK(typed != nullptr);
    return typed;
}

template <typename T> T* require_completion(std::optional<IoCompletion>& completion) {
    T* typed = completion ? std::get_if<T>(&*completion) : nullptr;
    PORTEMON_CHECK(typed != nullptr);
    return typed;
}

bool load_result(lua_State* state, const char* source) {
    return luaL_loadstring(state, source) == 0 && lua_pcall(state, 0, 1, 0) == 0;
}

void lua_value_tests() {
    lua_State* state = luaL_newstate();
    PORTEMON_CHECK(state != nullptr);
    if (state == nullptr) {
        return;
    }
    luaL_openlibs(state);

    PORTEMON_CHECK(
        load_result(state, "return {name='fixture', [2]=true, empty={}, bytes='a\\000b'}"));
    auto parsed = bridge::LuaReader::read(state, -1);
    PORTEMON_CHECK(parsed);
    if (parsed) {
        const auto& table = parsed.value().as_table();
        PORTEMON_CHECK(table.keys.size() == 4);
        PORTEMON_CHECK(table.values.size() == 4);
        bool found_empty = false;
        bool found_bytes = false;
        for (std::size_t index = 0; index < table.keys.size(); ++index) {
            if (const auto* key = std::get_if<std::string>(&table.keys[index]);
                key != nullptr && *key == "empty") {
                found_empty =
                    table.values[index].is_table() && table.values[index].as_table().values.empty();
            }
            if (const auto* key = std::get_if<std::string>(&table.keys[index]);
                key != nullptr && *key == "bytes") {
                found_bytes =
                    table.values[index].is_string() && table.values[index].as_string().size() == 3;
            }
        }
        PORTEMON_CHECK(found_empty);
        PORTEMON_CHECK(found_bytes);
    }
    lua_settop(state, 0);

    // Entries read in canonical order (integer keys ascending, then string
    // keys lexicographically) at every depth, with values staying paired to
    // their keys across nested tables opened between siblings.
    PORTEMON_CHECK(
        load_result(state, "return {z=1, a={y=2, b={3,2,1}, [5]=true}, [3]='x', [1]=false, m={}}"));
    auto ordered = bridge::LuaReader::read(state, -1);
    PORTEMON_CHECK(ordered);
    if (ordered) {
        const auto& root = ordered.value().as_table();
        PORTEMON_CHECK(root.keys.size() == 5);
        if (root.keys.size() == 5) {
            PORTEMON_CHECK(std::get<std::int64_t>(root.keys[0]) == 1);
            PORTEMON_CHECK(!root.values[0].as_boolean());
            PORTEMON_CHECK(std::get<std::int64_t>(root.keys[1]) == 3);
            PORTEMON_CHECK(root.values[1].as_string() == "x");
            PORTEMON_CHECK(std::get<std::string>(root.keys[2]) == "a");
            PORTEMON_CHECK(std::get<std::string>(root.keys[3]) == "m");
            PORTEMON_CHECK(root.values[3].as_table().keys.empty());
            PORTEMON_CHECK(std::get<std::string>(root.keys[4]) == "z");
            PORTEMON_CHECK(root.values[4].as_number() == 1.0);
            const auto& nested = root.values[2].as_table();
            PORTEMON_CHECK(nested.keys.size() == 3);
            if (nested.keys.size() == 3) {
                PORTEMON_CHECK(std::get<std::int64_t>(nested.keys[0]) == 5);
                PORTEMON_CHECK(nested.values[0].as_boolean());
                PORTEMON_CHECK(std::get<std::string>(nested.keys[1]) == "b");
                PORTEMON_CHECK(std::get<std::string>(nested.keys[2]) == "y");
                PORTEMON_CHECK(nested.values[2].as_number() == 2.0);
                const auto& sequence = nested.values[1].as_table();
                PORTEMON_CHECK(sequence.values.size() == 3);
                if (sequence.values.size() == 3) {
                    PORTEMON_CHECK(sequence.values[0].as_number() == 3.0);
                    PORTEMON_CHECK(sequence.values[2].as_number() == 1.0);
                }
            }
        }
    }
    lua_settop(state, 0);

    PORTEMON_CHECK(load_result(state, "local t={}; t.self=t; return t"));
    PORTEMON_CHECK(!bridge::LuaReader::read(state, -1));
    lua_settop(state, 0);

    PORTEMON_CHECK(load_result(state, "return setmetatable({}, {})"));
    PORTEMON_CHECK(!bridge::LuaReader::read(state, -1));
    lua_settop(state, 0);

    PORTEMON_CHECK(load_result(state, "return function() end"));
    PORTEMON_CHECK(!bridge::LuaReader::read(state, -1));
    lua_settop(state, 0);

    // Foreign userdata must be rejected, never reinterpreted as a
    // LÖVE Proxy: newproxy and io files have no LÖVE type metatable.
    PORTEMON_CHECK(load_result(state, "return newproxy(true)"));
    PORTEMON_CHECK(!bridge::LuaReader::read(state, -1));
    lua_settop(state, 0);

    PORTEMON_CHECK(load_result(state, "return io.stdout"));
    PORTEMON_CHECK(!bridge::LuaReader::read(state, -1));
    constexpr std::uint64_t largest_exact_counter = (std::uint64_t{1} << 53) - 1;
    auto exact = bridge::checked_lua_counter(largest_exact_counter);
    PORTEMON_CHECK(exact);
    if (exact) {
        lua_pushnumber(state, exact.value());
        PORTEMON_CHECK(static_cast<std::uint64_t>(lua_tonumber(state, -1)) ==
                       largest_exact_counter);
        lua_pop(state, 1);
    }
    const auto inexact = bridge::checked_lua_counter(largest_exact_counter + 1);
    PORTEMON_CHECK(!inexact);
    if (!inexact)
        PORTEMON_CHECK(inexact.error().code == ErrorCode::overflow);
    lua_close(state);
}

ImmutableBuffer buffer_from(std::string_view text) {
    auto created = storage::BufferBuilder::create(text.size());
    PORTEMON_CHECK(created);
    if (!created) {
        return nullptr;
    }
    auto builder = std::move(created).value();
    auto resized = builder.resize(text.size());
    PORTEMON_CHECK(resized);
    if (!resized) {
        return nullptr;
    }
    auto destination = builder.writable_range(0, text.size());
    PORTEMON_CHECK(destination);
    if (!destination) {
        return nullptr;
    }
    std::transform(text.begin(), text.end(), destination.value().begin(), [](char value) {
        return static_cast<std::byte>(static_cast<unsigned char>(value));
    });
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

struct StreamSignal final {
    std::mutex mutex;
    std::condition_variable condition;
    std::size_t chunks = 0;
    bool hold_second = false;
    bool second_released = false;

    void publish_chunk() {
        std::lock_guard<std::mutex> lock(mutex);
        ++chunks;
        condition.notify_all();
    }

    void hold_second_chunk() {
        std::lock_guard<std::mutex> lock(mutex);
        hold_second = true;
    }

    void wait_for_second_release() {
        std::unique_lock<std::mutex> lock(mutex);
        condition.wait(lock, [this] { return !hold_second || second_released; });
    }

    void release_second_chunk() {
        std::lock_guard<std::mutex> lock(mutex);
        second_released = true;
        condition.notify_all();
    }

    bool wait_for_chunk(std::size_t wanted) {
        std::unique_lock<std::mutex> lock(mutex);
        return condition.wait_for(lock, std::chrono::seconds(5),
                                  [this, wanted] { return chunks >= wanted; });
    }
};

class SliceStream final : public producer::ByteStream {
  public:
    SliceStream(ImmutableBuffer buffer, std::shared_ptr<StreamSignal> signal = nullptr)
        : buffer_(std::move(buffer)), signal_(std::move(signal)) {}

    Result<producer::StreamChunk> next(std::size_t maximum_bytes) override {
        if (position_ > 0 && signal_ != nullptr) {
            signal_->wait_for_second_release();
        }
        if (position_ == buffer_->size()) {
            return Result<producer::StreamChunk>::success(producer::StreamChunk{buffer_, {}, true});
        }
        const std::size_t length = std::min(maximum_bytes, buffer_->size() - position_);
        const auto all_bytes = buffer_->bytes();
        const auto bytes = all_bytes.subspan(position_, length);
        position_ += length;
        if (signal_ != nullptr) {
            signal_->publish_chunk();
        }
        return Result<producer::StreamChunk>::success(
            producer::StreamChunk{buffer_, bytes, position_ == buffer_->size()});
    }

  private:
    ImmutableBuffer buffer_;
    std::shared_ptr<StreamSignal> signal_;
    std::size_t position_ = 0;
};

class CompletionQueue final {
  public:
    std::optional<IoCompletion> wait(HostIo& host, IoToken token) {
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(10);
        while (std::chrono::steady_clock::now() < deadline) {
            const auto found =
                std::find_if(pending_.begin(), pending_.end(), [token](const IoCompletion& item) {
                    return std::visit(
                        [token](const auto& completion) { return completion.token == token; },
                        item);
                });
            if (found != pending_.end()) {
                IoCompletion result = std::move(*found);
                pending_.erase(found);
                return result;
            }
            auto received = host.drain(16);
            std::optional<IoCompletion> result;
            for (auto& item : received) {
                if (std::visit([](const auto& completion) { return completion.token; }, item) ==
                        token &&
                    !result) {
                    result = std::move(item);
                } else {
                    pending_.push_back(std::move(item));
                }
            }
            if (result) {
                return result;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        return std::nullopt;
    }

    [[nodiscard]] bool contains(IoToken token) const {
        return std::any_of(pending_.begin(), pending_.end(), [token](const IoCompletion& item) {
            return std::visit([token](const auto& completion) { return completion.token == token; },
                              item);
        });
    }

  private:
    std::vector<IoCompletion> pending_;
};

bool write_text(const std::filesystem::path& path, std::string_view text) {
    std::filesystem::create_directories(path.parent_path());
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    file.write(text.data(), static_cast<std::streamsize>(text.size()));
    return static_cast<bool>(file);
}

// Lua itself owns this allocation contract: the state-supplied
// allocator must serve raw realloc/free pairs to the VM.
void* budgeting_alloc(void* user_data, void* pointer,
                      std::size_t old_size, // NOLINTNEXTLINE(cppcoreguidelines-owning-memory)
                      std::size_t new_size) {
    auto* countdown = static_cast<std::size_t*>(user_data);
    if (new_size == 0) {
        // NOLINTNEXTLINE(cppcoreguidelines-owning-memory)
        std::free(pointer);
        return nullptr;
    }
    if (new_size > old_size) {
        if (*countdown == 0)
            return nullptr;
        --*countdown;
    }
    // NOLINTNEXTLINE(cppcoreguidelines-owning-memory)
    return std::realloc(pointer, new_size);
}

bool run_chunk(lua_State* state, const char* source) {
    if (luaL_loadstring(state, source) != 0) {
        lua_pop(state, 1);
        return false;
    }
    const int status = lua_pcall(state, 0, 1, 0);
    const bool ok = status == 0 && lua_toboolean(state, -1) != 0;
    lua_pop(state, 1);
    return ok;
}

// Malformed profile/mode/restore/catalog inputs and a Lua-memory-
// exhausted emission must surface as ordinary Lua errors while the
// producer/ticket owners stay intact and usable afterwards: the
// bridge raises only from non-owning frames, so accounting and
// handles survive every failure path.
void producer_bridge_tests() {
    std::size_t countdown = 1000000;
    lua_State* state = lua_newstate(budgeting_alloc, &countdown);
    PORTEMON_CHECK(state != nullptr);
    if (state == nullptr) {
        return;
    }
    luaL_openlibs(state);
    luaopen_portemon_runtime(state);
    lua_setglobal(state, "RT");
    PORTEMON_CHECK(run_chunk(state, R"lua(
        local producer = RT.newProducer()
        local function fails(fn)
            local ok = pcall(fn)
            return not ok
        end
        local bad_profile = fails(function() return producer:select("notatable", nil, "interactive", nil) end)
        local bad_mode = fails(function() return producer:select({}, nil, "nope-mode", nil) end)
        local bad_restore = fails(function() return producer:select({}, nil, "interactive", {bogus = 1}) end)
        local bad_catalog = fails(function()
            return producer:beginSource(
                {kind = "bytes", data = "ROMDATA!", displayName = "x.nds", format = "nds"},
                {[2] = {id = "x", label = "x", displayName = "x", sha1 = "x", gameCode = "TEST", expectedSize = 8}},
                "x")
        end)
        local ticket = producer:beginSource(
            {kind = "bytes", data = "ROMDATA!", displayName = "x.nds", format = "nds"},
            {{id = "t", label = "t", displayName = "t", sha1 = string.rep("f", 40), gameCode = "TEST", expectedSize = 8}},
            "t")
        local bad_stage = fails(function() return ticket:stageManaged({bogus = 1}) end)
        local status_after = ticket:status()
        local bad_inspect = fails(function() return producer:inspectSource(nil, {kind = "bogus"}) end)
        RULES = {producer = producer, ticket = ticket}
        return bad_profile and bad_mode and bad_restore and bad_catalog and bad_stage and bad_inspect
            and status_after ~= nil and type(status_after.state) == "string"
    )lua"));
    // Exhaust Lua allocation growth: the next emission must fail as
    // a catchable Lua error, not tear the ticket owner down.
    PORTEMON_CHECK(run_chunk(state, "return RULES ~= nil"));
    PORTEMON_CHECK(luaL_loadstring(state, "return RULES.ticket:status()") == 0);
    countdown = 0;
    PORTEMON_CHECK(lua_pcall(state, 0, 1, 0) != 0);
    lua_pop(state, 1);
    countdown = 1000000;
    PORTEMON_CHECK(run_chunk(state, R"lua(
        local status = RULES.ticket:status()
        local cancel_ok = pcall(function() return RULES.ticket:cancel() end)
        RULES.producer:shutdown()
        local second = RT.newProducer()
        second:shutdown()
        return status ~= nil and type(status.state) == "string" and cancel_ok
    )lua"));
    // Finalizers exchange the value out: calling __gc from Lua twice
    // must be harmless rather than destroying the contents twice.
    PORTEMON_CHECK(run_chunk(state, R"lua(
        local first = pcall(function() RULES.ticket:__gc(RULES.ticket) end)
        local second = pcall(function() RULES.ticket:__gc(RULES.ticket) end)
        return first and second
    )lua"));
    lua_close(state);
}

// Profile decoding runs families on a few threads: the digest of a family
// depends only on its content, and the reported failure is the first bad
// family in profile order.
void profile_decode_tests() {
    lua_State* state = luaL_newstate();
    PORTEMON_CHECK(state != nullptr);
    if (state == nullptr)
        return;
    luaL_openlibs(state);
    PORTEMON_CHECK(load_result(state, R"lua(
        local function family(name, text, path, operation)
            return {
                name = name, operation = operation or "emit.bytes", size = "normal",
                sources = {bytes = text}, parameters = {},
                outputs = {file = {path = path, kind = "file"}},
            }
        end
        local function profile(families)
            return {
                versionId = "decode", romSha1 = string.rep("a", 40), luaDigest = "d",
                assetContract = {revision = 1, scriptApi = 1, sourceDigest = "s", definitions = {}},
                families = families,
            }
        end
        local many = {}
        for index = 1, 300 do
            many[index] = family("f" .. index, "text" .. index, "data/generated/f" .. index .. ".bin")
        end
        local bad = {}
        for index = 1, 300 do
            bad[index] = family("f" .. index, "text", "data/generated/f" .. index .. ".bin",
                (index == 120 and "first.bad") or (index == 260 and "second.bad") or nil)
        end
        return {
            many = profile(many),
            bad = profile(bad),
            same_a = profile({family("one", "alpha", "data/generated/x.bin")}),
            same_b = profile({family("one", "alpha", "data/generated/x.bin")}),
            other_text = profile({family("one", "beta", "data/generated/x.bin")}),
            other_path = profile({family("one", "alpha", "data/generated/y.bin")}),
        }
    )lua"));
    const auto decode = [&state](const char* name) {
        lua_getfield(state, -1, name);
        auto value = bridge::LuaReader::read(state, -1);
        lua_pop(state, 1);
        PORTEMON_CHECK(value);
        return value ? producer::decode_profile(value.value(),
                                                std::make_shared<storage::ByteAccounting>())
                     : Result<producer::Profile>::failure(
                           Error{ErrorCode::invalid_input, "profile read failed"});
    };
    auto many = decode("many");
    PORTEMON_CHECK(many);
    if (many) {
        const auto& families = many.value().families;
        PORTEMON_CHECK(families.size() == 300);
        std::set<std::string> digests;
        for (std::size_t index = 0; index < families.size(); ++index) {
            PORTEMON_CHECK(families[index].name == "f" + std::to_string(index + 1));
            PORTEMON_CHECK(!families[index].operation_digest.empty());
            digests.insert(families[index].operation_digest);
        }
        PORTEMON_CHECK(digests.size() == families.size());
    }
    const auto bad = decode("bad");
    PORTEMON_CHECK(!bad);
    if (!bad)
        PORTEMON_CHECK(bad.error().context.starts_with("first.bad: "));
    const auto digest_of = [&decode](const char* name) {
        auto profile = decode(name);
        PORTEMON_CHECK(profile && profile.value().families.size() == 1);
        return profile && profile.value().families.size() == 1
                   ? profile.value().families[0].operation_digest
                   : std::string();
    };
    const std::string digest = digest_of("same_a");
    PORTEMON_CHECK(!digest.empty());
    PORTEMON_CHECK(digest == digest_of("same_b"));
    PORTEMON_CHECK(digest != digest_of("other_text"));
    PORTEMON_CHECK(digest != digest_of("other_path"));
    lua_close(state);
}

void host_bridge_read_tests(const std::shared_ptr<HostIo>& host, CompletionQueue& completions,
                            const std::filesystem::path& root, std::error_code& file_error) {
    const auto source = root / "source.bin";
    PORTEMON_CHECK(write_text(source, "abcdef"));
    const auto open_token = host->next_token();
    auto open_token_submitted =
        host->submit(open_token, producer::OpenRead{producer::SessionEpoch{3},
                                                    producer::ExternalPath{source.string()}});
    PORTEMON_CHECK(open_token_submitted);
    auto opened = open_token_submitted ? completions.wait(*host, open_token) : std::nullopt;
    PORTEMON_CHECK(opened.has_value());
    if (const auto* typed = require_completion<producer::OpenReadCompletion>(opened)) {
        const auto& result = typed->result;
        PORTEMON_CHECK(result);
        if (result) {
            const auto lease = result.value();
            PORTEMON_CHECK(lease.size == 6);
            const auto range_token = host->next_token();
            auto range_token_submitted = host->submit(
                range_token, producer::ReadRange{producer::SessionEpoch{3}, lease.id, 1, 3});
            PORTEMON_CHECK(range_token_submitted);
            auto range =
                range_token_submitted ? completions.wait(*host, range_token) : std::nullopt;
            PORTEMON_CHECK(range.has_value());
            if (const auto* typed_range =
                    require_completion<producer::ReadRangeCompletion>(range)) {
                const auto& bytes = typed_range->result;
                PORTEMON_CHECK(bytes);
                if (bytes) {
                    const std::string_view wanted("bcd");
                    PORTEMON_CHECK(bytes.value()->bytes().size() == wanted.size());
                    const auto expected = std::as_bytes(std::span(wanted));
                    PORTEMON_CHECK(std::equal(bytes.value()->bytes().begin(),
                                              bytes.value()->bytes().end(), expected.begin()));
                }
            }
            auto builder_result = storage::BufferBuilder::create(8);
            PORTEMON_CHECK(builder_result);
            if (builder_result) {
                auto builder = std::move(builder_result).value();
                PORTEMON_CHECK(builder.resize(8));
                const auto fill_token = host->next_token();
                auto fill_token_submitted = host->submit(
                    fill_token, producer::ReadIntoBuilder{producer::SessionEpoch{3}, lease.id, 2,
                                                          std::move(builder), 1, 3});
                PORTEMON_CHECK(fill_token_submitted);
                auto filled =
                    fill_token_submitted ? completions.wait(*host, fill_token) : std::nullopt;
                PORTEMON_CHECK(filled.has_value());
                if (auto* typed_filled =
                        require_completion<producer::ReadIntoBuilderCompletion>(filled)) {
                    auto& result_builder = typed_filled->result;
                    PORTEMON_CHECK(result_builder);
                    if (result_builder) {
                        auto view = result_builder.value().writable_range(1, 3);
                        PORTEMON_CHECK(view);
                        if (view) {
                            PORTEMON_CHECK(view.value()[0] == std::byte{'c'});
                            PORTEMON_CHECK(view.value()[2] == std::byte{'e'});
                        }
                    }
                }
            }
            const auto close_token = host->next_token();
            auto close_token_submitted =
                host->submit(close_token, producer::CloseRead{producer::SessionEpoch{3}, lease.id});
            PORTEMON_CHECK(close_token_submitted);
            auto closed =
                close_token_submitted ? completions.wait(*host, close_token) : std::nullopt;
            PORTEMON_CHECK(closed.has_value());
        }
    }

    // The traversal target exists (in the save root, one level above
    // the test root), so only the confinement guard can refuse it;
    // assert the specific invalid-input code, not just failure.
    const auto outside_path = root.parent_path() / "outside.bin";
    PORTEMON_CHECK(write_text(outside_path, "outside"));
    const auto traversal_token = host->next_token();
    auto traversal_token_submitted = host->submit(
        traversal_token, producer::ReadOwned{producer::SessionEpoch{4}, "../outside.bin"});
    PORTEMON_CHECK(traversal_token_submitted);
    auto traversal =
        traversal_token_submitted ? completions.wait(*host, traversal_token) : std::nullopt;
    PORTEMON_CHECK(traversal.has_value());
    if (const auto* typed = require_completion<producer::ReadOwnedCompletion>(traversal)) {
        PORTEMON_CHECK(!typed->result);
        if (!typed->result)
            PORTEMON_CHECK(typed->result.error().code == ErrorCode::invalid_input);
    }
    std::filesystem::remove(outside_path, file_error);

    // A missing owned file is distinct from an unreadable one: not
    // found, so the session can treat it as "no snapshot yet".
    const auto missing_token = host->next_token();
    auto missing_token_submitted =
        host->submit(missing_token, producer::ReadOwned{producer::SessionEpoch{4},
                                                        "runtime-host-tests/missing.bin"});
    PORTEMON_CHECK(missing_token_submitted);
    auto missing = missing_token_submitted ? completions.wait(*host, missing_token) : std::nullopt;
    PORTEMON_CHECK(missing.has_value());
    if (const auto* typed = require_completion<producer::ReadOwnedCompletion>(missing)) {
        PORTEMON_CHECK(!typed->result);
        if (!typed->result)
            PORTEMON_CHECK(typed->result.error().code == ErrorCode::not_found);
    }
}

void host_bridge_cancellation_tests(const std::shared_ptr<HostIo>& host,
                                    CompletionQueue& completions, const std::filesystem::path& root,
                                    std::error_code& file_error) {
    // Cancelling a token that was never submitted (nor queued or
    // active) is ignored: the token can still be submitted below
    // (after probe.bin exists) and run to success.
    const auto late_cancel_token = host->next_token();
    host->cancel(late_cancel_token);

#if !defined(_WIN32)
    const auto outside = root / "outside.bin";
    const auto link = root / "link";
    PORTEMON_CHECK(write_text(outside, "outside"));
    std::filesystem::create_symlink(outside, link, file_error);
    PORTEMON_CHECK(!file_error);
    if (!file_error) {
        const auto symlink_token = host->next_token();
        auto symlink_token_submitted =
            host->submit(symlink_token,
                         producer::ReadOwned{producer::SessionEpoch{4}, "runtime-host-tests/link"});
        PORTEMON_CHECK(symlink_token_submitted);
        auto symlink =
            symlink_token_submitted ? completions.wait(*host, symlink_token) : std::nullopt;
        PORTEMON_CHECK(symlink.has_value());
        if (const auto* typed = require_completion<producer::ReadOwnedCompletion>(symlink)) {
            PORTEMON_CHECK(!typed->result);
        }
    }
#endif

    const auto probe = root / "probe.bin";
    PORTEMON_CHECK(write_text(probe, "probe"));
    auto late_cancel_submitted =
        host->submit(late_cancel_token, producer::ReadOwned{producer::SessionEpoch{4},
                                                            "runtime-host-tests/probe.bin"});
    PORTEMON_CHECK(late_cancel_submitted);
    auto late_cancel =
        late_cancel_submitted ? completions.wait(*host, late_cancel_token) : std::nullopt;
    PORTEMON_CHECK(late_cancel.has_value());
    if (const auto* typed = require_completion<producer::ReadOwnedCompletion>(late_cancel)) {
        PORTEMON_CHECK(typed->result);
    }
}

void host_bridge_stream_tests(const std::shared_ptr<HostIo>& host, CompletionQueue& completions,
                              const std::filesystem::path& root) {
    auto stream_data = buffer_from(std::string(static_cast<std::size_t>(512U * 1024U), 'w'));
    auto signal = std::make_shared<StreamSignal>();
    signal->hold_second_chunk();
    const std::string probe_relative = "runtime-host-tests/probe.bin";
    const auto write_token = host->next_token();
    auto write_token_submitted = host->submit(
        write_token,
        producer::WriteOwned{producer::SessionEpoch{5}, "runtime-host-tests/progress.stage",
                             std::make_shared<SliceStream>(stream_data, signal),
                             std::chrono::milliseconds(1000)});
    PORTEMON_CHECK(write_token_submitted);
    PORTEMON_CHECK(signal->wait_for_chunk(1));
    const auto probe_token = host->next_token();
    auto probe_token_submitted =
        host->submit(probe_token, producer::ReadOwned{producer::IntakeTicket{9}, probe_relative});
    PORTEMON_CHECK(probe_token_submitted);
    auto probe_result = probe_token_submitted ? completions.wait(*host, probe_token) : std::nullopt;
    PORTEMON_CHECK(probe_result.has_value());
    PORTEMON_CHECK(!write_token_submitted || !completions.contains(write_token));
    signal->release_second_chunk();
    PORTEMON_CHECK(signal->wait_for_chunk(2));
    auto write_result = write_token_submitted ? completions.wait(*host, write_token) : std::nullopt;
    PORTEMON_CHECK(write_result.has_value());
    if (const auto* typed = require_completion<producer::WriteOwnedCompletion>(write_result)) {
        PORTEMON_CHECK(typed->result);
    }

    auto cancel_signal = std::make_shared<StreamSignal>();
    const auto cancel_token = host->next_token();
    auto cancel_token_submitted = host->submit(
        cancel_token,
        producer::WriteOwned{producer::SessionEpoch{6}, "runtime-host-tests/cancel.stage",
                             std::make_shared<SliceStream>(stream_data, cancel_signal),
                             std::chrono::milliseconds(5000)});
    PORTEMON_CHECK(cancel_token_submitted);
    PORTEMON_CHECK(cancel_signal->wait_for_chunk(1));
    if (cancel_token) {
        host->cancel(cancel_token);
    }
    auto cancelled = cancel_token_submitted ? completions.wait(*host, cancel_token) : std::nullopt;
    PORTEMON_CHECK(cancelled.has_value());
    if (const auto* typed = require_completion<producer::WriteOwnedCompletion>(cancelled)) {
        PORTEMON_CHECK(!typed->result);
    }
    PORTEMON_CHECK(!std::filesystem::exists(root / "cancel.stage"));
}

void host_bridge_rotation_tests(const std::shared_ptr<HostIo>& host, CompletionQueue& completions,
                                const std::filesystem::path& root) {
    // An orphaned stage file from an interrupted write must not
    // block later writes: MODE_WRITE truncates it.
    PORTEMON_CHECK(write_text(root / "orphan.stage", "leftover"));
    const auto orphan_token = host->next_token();
    auto orphan_token_submitted = host->submit(
        orphan_token,
        producer::WriteOwned{producer::SessionEpoch{6}, "runtime-host-tests/orphan.stage",
                             std::make_shared<SliceStream>(buffer_from("fresh")),
                             std::chrono::milliseconds(0)});
    PORTEMON_CHECK(orphan_token_submitted);
    auto orphan = orphan_token_submitted ? completions.wait(*host, orphan_token) : std::nullopt;
    PORTEMON_CHECK(orphan.has_value());
    if (const auto* typed = require_completion<producer::WriteOwnedCompletion>(orphan)) {
        PORTEMON_CHECK(typed->result);
    }
    {
        std::ifstream fresh(root / "orphan.stage", std::ios::binary);
        const std::string content((std::istreambuf_iterator<char>(fresh)),
                                  std::istreambuf_iterator<char>());
        PORTEMON_CHECK(content == "fresh");
    }

    // Snapshot rotation is a single stage->canonical rename: it
    // succeeds with a stale backup present and with no canonical
    // file at all, leaving a valid canonical file either way.
    PORTEMON_CHECK(write_text(root / "cache.zip", "old-snapshot"));
    PORTEMON_CHECK(write_text(root / "cache.zip.bak", "stale-backup"));
    const auto snapshot_stage_token = host->next_token();
    auto snapshot_stage = host->submit(
        snapshot_stage_token,
        producer::WriteOwned{producer::SessionEpoch{7}, "runtime-host-tests/cache.zip.new",
                             std::make_shared<SliceStream>(buffer_from("new-snapshot")),
                             std::chrono::milliseconds(0)});
    PORTEMON_CHECK(snapshot_stage);
    auto snapshot_staged =
        snapshot_stage ? completions.wait(*host, snapshot_stage_token) : std::nullopt;
    PORTEMON_CHECK(snapshot_staged.has_value());
    producer::EpochPermit snapshot_permit;
    const auto snapshot_rotate_token = host->next_token();
    auto snapshot_rotate = host->submit(
        snapshot_rotate_token,
        producer::RotateOwned{producer::SessionEpoch{7}, "runtime-host-tests/cache.zip",
                              "runtime-host-tests/cache.zip.new",
                              "runtime-host-tests/cache.zip.bak", snapshot_permit});
    PORTEMON_CHECK(snapshot_rotate);
    auto snapshot_rotated =
        snapshot_rotate ? completions.wait(*host, snapshot_rotate_token) : std::nullopt;
    PORTEMON_CHECK(snapshot_rotated.has_value());
    if (const auto* typed = require_completion<producer::RotateOwnedCompletion>(snapshot_rotated)) {
        PORTEMON_CHECK(typed->result);
    }
    {
        std::ifstream canonical(root / "cache.zip", std::ios::binary);
        const std::string content((std::istreambuf_iterator<char>(canonical)),
                                  std::istreambuf_iterator<char>());
        PORTEMON_CHECK(content == "new-snapshot");
    }

    PORTEMON_CHECK(write_text(root / "canonical.bin", "old"));
    const auto stage_token = host->next_token();
    auto stage_token_submitted = host->submit(
        stage_token,
        producer::WriteOwned{producer::SessionEpoch{7}, "runtime-host-tests/rotate.stage",
                             std::make_shared<SliceStream>(buffer_from("new")),
                             std::chrono::milliseconds(0)});
    PORTEMON_CHECK(stage_token_submitted);
    auto staged = stage_token_submitted ? completions.wait(*host, stage_token) : std::nullopt;
    PORTEMON_CHECK(staged.has_value());
    producer::EpochPermit permit;
    const auto rotate_token = host->next_token();
    auto rotate_token_submitted =
        host->submit(rotate_token, producer::RotateOwned{producer::SessionEpoch{7},
                                                         "runtime-host-tests/canonical.bin",
                                                         "runtime-host-tests/rotate.stage",
                                                         "runtime-host-tests/backup.bin", permit});
    PORTEMON_CHECK(rotate_token_submitted);
    auto rotated = rotate_token_submitted ? completions.wait(*host, rotate_token) : std::nullopt;
    PORTEMON_CHECK(rotated.has_value());
    if (const auto* typed = require_completion<producer::RotateOwnedCompletion>(rotated)) {
        PORTEMON_CHECK(typed->result);
    }
    permit.revoke();
    // The stage file exists, so only the revoked permit can refuse
    // the rotation; the cancelled code proves which guard fired.
    PORTEMON_CHECK(write_text(root / "missing.stage", "staged"));
    const auto rejected_token = host->next_token();
    auto rejected_token_submitted = host->submit(
        rejected_token,
        producer::RotateOwned{producer::SessionEpoch{7}, "runtime-host-tests/canonical.bin",
                              "runtime-host-tests/missing.stage", "runtime-host-tests/backup.bin",
                              permit});
    PORTEMON_CHECK(rejected_token_submitted);
    auto rejected =
        rejected_token_submitted ? completions.wait(*host, rejected_token) : std::nullopt;
    PORTEMON_CHECK(rejected.has_value());
    if (const auto* typed = require_completion<producer::RotateOwnedCompletion>(rejected)) {
        PORTEMON_CHECK(!typed->result);
        if (!typed->result)
            PORTEMON_CHECK(typed->result.error().code == ErrorCode::cancelled);
    }
}

void host_bridge_close_tests(const std::shared_ptr<HostIo>& host, CompletionQueue& completions) {
    auto stream_data = buffer_from(std::string(std::size_t{512U} * 1024U, 'w'));
    auto close_signal = std::make_shared<StreamSignal>();
    const auto close_write_token = host->next_token();
    auto close_write = host->submit(
        close_write_token,
        producer::WriteOwned{producer::SessionEpoch{8}, "runtime-host-tests/close.stage",
                             std::make_shared<SliceStream>(stream_data, close_signal),
                             std::chrono::milliseconds(5000)});
    PORTEMON_CHECK(close_write);
    PORTEMON_CHECK(close_signal->wait_for_chunk(1));
    std::optional<Result<std::monostate>> close_result;
    std::thread closer([&host, &close_result] { close_result = host->close(); });
    closer.join();
    PORTEMON_CHECK(close_result.has_value());
    if (close_result) {
        PORTEMON_CHECK(*close_result);
    }
    auto drained = close_write ? completions.wait(*host, close_write_token) : std::nullopt;
    PORTEMON_CHECK(drained.has_value());
    if (const auto* typed = require_completion<producer::WriteOwnedCompletion>(drained)) {
        PORTEMON_CHECK(typed->result);
    }
}

// Literal handles (leaf references and prebuilt literals) read straight into
// literal trees: node budget, splicing, foreign-session refusal, and the one
// request position that accepts them.
void literal_reader_tests() {
    lua_State* state = luaL_newstate();
    PORTEMON_CHECK(state != nullptr);
    if (state == nullptr)
        return;
    luaL_openlibs(state);
    luaopen_portemon_runtime(state);
    lua_setglobal(state, "RT");
    const auto own = std::make_shared<const std::uint8_t>(0);
    const auto foreign = std::make_shared<const std::uint8_t>(0);
    const auto leaf_value = producer::LiteralValue{
        producer::LiteralValue::LeafOwner(std::make_shared<const producer::LeafRef>(
            producer::LeafRef{"family", "selector", {producer::LiteralKey{std::string("k")}}}))};
    const auto set_handle = [&state](const char* name, const std::shared_ptr<const void>& owner,
                                     producer::LiteralValue value) {
        void* memory = lua_newuserdata(state, sizeof(bridge::LiteralHandle));
        new (memory) bridge::LiteralHandle{owner, std::move(value)};
        luaL_getmetatable(state, bridge::literal_handle_metatable);
        lua_setmetatable(state, -2);
        lua_setglobal(state, name);
    };
    set_handle("LEAF", own, leaf_value);
    set_handle("FOREIGN", foreign, leaf_value);
    set_handle("PREBUILT", own, producer::LiteralValue{std::string("prebuilt")});
    const auto read = [&](const char* chunk, std::size_t max_nodes) {
        PORTEMON_CHECK(luaL_loadstring(state, chunk) == 0 && lua_pcall(state, 0, 1, 0) == 0);
        const int top = lua_gettop(state);
        auto result = bridge::LuaReader::read_literal(state, -1, own.get(), max_nodes);
        PORTEMON_CHECK(lua_gettop(state) == top);
        lua_pop(state, 1);
        return result;
    };
    const auto table_of = [](const producer::LiteralValue& value) {
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
        return table == nullptr ? nullptr : table->get();
    };

    // Five nodes: the root, two fields, and the two elements of b.
    const char* tree = "return {a = 1, b = {true, 'x'}}";
    auto fits = read(tree, 5);
    const auto& fitted = fits ? fits.value() : std::optional<producer::LiteralValue>{};
    PORTEMON_CHECK(fitted.has_value());
    if (fitted) {
        const auto* table = table_of(*fitted);
        PORTEMON_CHECK(table != nullptr && table->entries.size() == 2 && !table->has_leaves);
        if (table != nullptr && table->entries.size() == 2)
            PORTEMON_CHECK(table->entries[0].key == producer::LiteralKey{std::string("a")});
    }
    auto exceeded = read(tree, 4);
    PORTEMON_CHECK(exceeded && !exceeded.value().has_value());

    // Handles splice in at any depth and count as one node each.
    auto spliced = read("return {LEAF, deep = {PREBUILT, {LEAF}}}", 7);
    const auto& splice_value = spliced ? spliced.value() : std::optional<producer::LiteralValue>{};
    PORTEMON_CHECK(splice_value.has_value());
    if (splice_value) {
        const auto* table = table_of(*splice_value);
        PORTEMON_CHECK(table != nullptr && table->has_leaves);
        const auto* deep = table == nullptr ? nullptr : table_of(table->entries[0].value);
        PORTEMON_CHECK(deep != nullptr && deep->entries.size() == 2);
        if (deep != nullptr && deep->entries.size() == 2) {
            PORTEMON_CHECK(deep->entries[0].value.value ==
                           producer::LiteralValue{std::string("prebuilt")}.value);
            const auto* inner = table_of(deep->entries[1].value);
            PORTEMON_CHECK(inner != nullptr && inner->has_leaves);
        }
    }
    auto handle_budget = read("return {LEAF, PREBUILT}", 2);
    PORTEMON_CHECK(handle_budget && !handle_budget.value().has_value());

    // Foreign handles, other userdata, cycles, metatables, functions and
    // non-finite numbers are refused rather than truncated.
    for (const char* bad :
         {"return {FOREIGN}", "return {newproxy(true)}", "local t = {} t[1] = t return t",
          "return setmetatable({}, {})", "return {print}", "return {0/0}", "return {[1.5] = 1}"}) {
        auto refused = read(bad, 100);
        PORTEMON_CHECK(!refused);
    }

    // A finalize record value is the one request position that reads as a
    // literal; elsewhere a handle is not data.
    const auto read_plan = [&](const char* chunk) {
        PORTEMON_CHECK(luaL_loadstring(state, chunk) == 0 && lua_pcall(state, 0, 1, 0) == 0);
        auto result = bridge::LuaReader::read_request(state, -1, own.get());
        lua_pop(state, 1);
        return result;
    };
    auto plan = read_plan("return {roots = {}, jobs = {{finalize = {references = {}, records = {"
                          "{role = 'manifest', kind = 'lua', value = {LEAF, {PREBUILT}}}}}}}}");
    PORTEMON_CHECK(plan);
    if (plan) {
        const auto* jobs = producer::operation_detail::field(plan.value().as_table(), "jobs");
        const auto* finalize =
            jobs != nullptr && jobs->is_table() && !jobs->as_table().values.empty()
                ? producer::operation_detail::field(jobs->as_table().values[0].as_table(),
                                                    "finalize")
                : nullptr;
        const auto* records =
            finalize == nullptr
                ? nullptr
                : producer::operation_detail::field(finalize->as_table(), "records");
        const auto* record =
            records != nullptr && records->is_table() && !records->as_table().values.empty()
                ? &records->as_table().values[0]
                : nullptr;
        const auto* value = record == nullptr
                                ? nullptr
                                : producer::operation_detail::field(record->as_table(), "value");
        PORTEMON_CHECK(value != nullptr && value->is_literal());
        if (value != nullptr && value->is_literal()) {
            const auto* table = table_of(value->as_literal());
            PORTEMON_CHECK(table != nullptr && table->has_leaves);
        }
    }
    PORTEMON_CHECK(!read_plan("return {roots = {LEAF}, jobs = {}}"));
    PORTEMON_CHECK(
        !read_plan("return {roots = {}, jobs = {{finalize = {references = {}, records = {"
                   "{role = 'manifest', kind = 'lua', value = {FOREIGN}}}}}}}"));
    PORTEMON_CHECK(
        !read_plan("return {roots = {}, jobs = {{finalize = {references = {}, records = {"
                   "{role = 'manifest', kind = 'lua', value = {{0/0}}}}}}}}"));

    // A build payload reads its record values as literals at records[*].value.
    const auto read_payload = [&](const char* chunk) {
        PORTEMON_CHECK(luaL_loadstring(state, chunk) == 0 && lua_pcall(state, 0, 1, 0) == 0);
        auto result =
            bridge::LuaReader::read_request(state, -1, own.get(), bridge::RequestShape::payload);
        lua_pop(state, 1);
        return result;
    };
    auto payload = read_payload("return {references = {}, records = {"
                                "{role = 'manifest', kind = 'lua', value = {LEAF, {PREBUILT}}}}}");
    PORTEMON_CHECK(payload);
    if (payload) {
        const auto* records =
            producer::operation_detail::field(payload.value().as_table(), "records");
        const auto* record =
            records != nullptr && records->is_table() && !records->as_table().values.empty()
                ? &records->as_table().values[0]
                : nullptr;
        const auto* value = record == nullptr
                                ? nullptr
                                : producer::operation_detail::field(record->as_table(), "value");
        PORTEMON_CHECK(value != nullptr && value->is_literal());
        if (value != nullptr && value->is_literal()) {
            const auto* table = table_of(value->as_literal());
            PORTEMON_CHECK(table != nullptr && table->has_leaves);
        }
    }
    PORTEMON_CHECK(!read_payload("return {references = {}, records = {"
                                 "{role = 'manifest', kind = 'lua', value = {FOREIGN}}}}"));
    PORTEMON_CHECK(!read_payload("return {references = {LEAF}, records = {}}"));
    lua_close(state);
}

// `session:result` handles: one projection, many cheap reads.
void result_handle_tests() {
    lua_State* state = luaL_newstate();
    PORTEMON_CHECK(state != nullptr);
    if (state == nullptr)
        return;
    luaL_openlibs(state);
    luaopen_portemon_runtime(state);
    lua_setglobal(state, "RT");
    constexpr std::size_t entries = 3000;
    producer::MessageEntriesResult messages;
    for (std::size_t index = 0; index < entries; ++index)
        messages.entries.push_back(
            producer::MessageEntryResult{static_cast<std::uint32_t>(index + 7),
                                         "text-" + std::to_string(index),
                                         {1, 2},
                                         false,
                                         {}});
    const auto owner = std::make_shared<const std::uint8_t>(0);
    const auto set_result = [&](const char* name,
                                std::shared_ptr<const producer::OperationResult> result) {
        void* memory = lua_newuserdata(state, sizeof(bridge::ResultHandle));
        new (memory) bridge::ResultHandle{owner, producer::JobRef{"fixture.messages", "bank"},
                                          std::move(result), nullptr, false};
        luaL_getmetatable(state, bridge::result_handle_metatable);
        lua_setmetatable(state, -2);
        lua_setglobal(state, name);
    };
    set_result("FULL", std::make_shared<const producer::OperationResult>(messages));
    set_result("NONE", nullptr);
    const bool reads_hold = run_chunk(state, R"lua(
        local bad = {}
        local function expect(name, condition) if not condition then bad[#bad + 1] = name end end
        local function fails(fn) return not pcall(fn) end
        local ran, raised = pcall(function()
        expect("scalar", FULL:get({"entries", 2, "id"}) == 8)
        expect("last", FULL:get({"entries", 3000, "id"}) == 3006)
        local tokens = FULL:get({"entries", 1, "tokens"})
        expect("deep", type(tokens) == "table" and tokens[1] == 1 and tokens[2] == 2 and #tokens == 2)
        expect("text", FULL:get({"entries", 1, "text"}) == "text-0")
        -- Absent paths and non-table steps read as nil.
        expect("absent", FULL:get({"nope"}) == nil and FULL:get({"entries", 3001}) == nil)
        expect("through scalar", FULL:get({"entries", 1, "id", "deeper"}) == nil)
        -- The whole result, deep.
        local whole = FULL:get()
        expect("whole", type(whole) == "table" and #whole.entries == 3000 and whole.entries[2].id == 8)
        expect("empty path", type(FULL:get({})) == "table")
        expect("count", FULL:count({"entries"}) == 3000 and FULL:count({"entries", 1, "tokens"}) == 2)
        expect("count absent", FULL:count({"nope"}) == 0 and FULL:count({"entries", 1, "id"}) == 0)
        expect("count whole", FULL:count() == 0)
        -- A leaf reference does not need the projection and is not plain data.
        expect("leaf", type(FULL:leaf({"entries", 1, "id"})) == "userdata" and type(FULL:leaf()) == "userdata")
        -- Malformed paths raise.
        expect("bad keys", fails(function() return FULL:get({true}) end)
          and fails(function() return FULL:get({1.5}) end)
          and fails(function() return FULL:get(5) end)
          and fails(function() return FULL:count({{}}) end)
          and fails(function() return FULL:leaf({{}}) end))
        -- A committed job without a projection reads as empty.
        expect("none", NONE:get() == nil and NONE:get({"x"}) == nil and NONE:count() == 0)
        -- A repeated finalizer is harmless and leaves an empty handle.
        local collect = getmetatable(FULL).__gc
        expect("gc", pcall(collect, FULL) and pcall(collect, FULL) and FULL:get({"entries", 1, "id"}) == nil)
        end)
        BAD = ran and table.concat(bad, ",") or tostring(raised)
        return ran and #bad == 0
    )lua");
    if (!reads_hold) {
        lua_getglobal(state, "BAD");
        std::cerr << "result handle expectations failed: "
                  << (lua_isstring(state, -1) != 0 ? lua_tostring(state, -1)
                                                   : "(chunk did not load)")
                  << '\n';
        lua_pop(state, 1);
    }
    PORTEMON_CHECK(reads_hold);
    lua_close(state);
}

void host_bridge_tests() {
    lua_value_tests();
    producer_bridge_tests();
    literal_reader_tests();
    result_handle_tests();
    profile_decode_tests();
    auto* filesystem =
        love::Module::getInstance<love::filesystem::Filesystem>(love::Module::M_FILESYSTEM);
    auto* image = love::Module::getInstance<love::image::Image>(love::Module::M_IMAGE);
    auto created = bridge::create_host_io(filesystem, image);
    if (!created) {
        std::cerr << created.error().context << '\n';
    }
    PORTEMON_CHECK(created);
    if (!created) {
        return;
    }
    std::shared_ptr<HostIo> host = std::move(created).value();
    CompletionQueue completions;
    const auto root = std::filesystem::path(filesystem->getSaveDirectory()) / "runtime-host-tests";
    std::error_code file_error;
    std::filesystem::remove_all(root, file_error);
    std::filesystem::create_directories(root);

    auto shared_bytes = buffer_from("shared-data");
    bridge::RuntimeData runtime_data(shared_bytes);
    bridge::RuntimeData* runtime_clone = runtime_data.clone();
    PORTEMON_CHECK(runtime_clone->buffer() == runtime_data.buffer());
    PORTEMON_CHECK(runtime_clone->getData() == runtime_data.getData());
    runtime_clone->release();

    std::array<std::byte, 4096> pixel_bytes{};
    auto pixel_builder = storage::BufferBuilder::create(pixel_bytes.size());
    PORTEMON_CHECK(pixel_builder);
    PORTEMON_CHECK(pixel_builder &&
                   pixel_builder.value().append(std::span<const std::byte>(pixel_bytes)));
    auto pixels = pixel_builder ? std::move(pixel_builder).value().seal()
                                : Result<storage::ImmutableBuffer>::failure(
                                      Error{ErrorCode::allocation_failed, "icon fixture"});
    const auto icon_token = host->next_token();
    auto icon_token_submitted =
        host->submit(icon_token, producer::EncodeIconPng{producer::SessionEpoch{2},
                                                         pixels ? std::move(pixels).value()
                                                                : storage::ImmutableBuffer{}});
    PORTEMON_CHECK(icon_token_submitted);
    auto icon = icon_token_submitted ? completions.wait(*host, icon_token) : std::nullopt;
    PORTEMON_CHECK(icon.has_value());
    if (const auto* typed = require_completion<producer::EncodeIconPngCompletion>(icon)) {
        const auto& encoded = typed->result;
        PORTEMON_CHECK(encoded);
        if (encoded) {
            constexpr std::array<std::byte, 8> png_signature{
                std::byte{0x89}, std::byte{'P'},  std::byte{'N'},  std::byte{'G'},
                std::byte{0x0D}, std::byte{0x0A}, std::byte{0x1A}, std::byte{0x0A}};
            PORTEMON_CHECK(encoded.value()->bytes().size() >= png_signature.size());
            PORTEMON_CHECK(std::equal(png_signature.begin(), png_signature.end(),
                                      encoded.value()->bytes().begin()));
        }
    }

    host_bridge_read_tests(host, completions, root, file_error);
    host_bridge_cancellation_tests(host, completions, root, file_error);
    host_bridge_stream_tests(host, completions, root);
    host_bridge_rotation_tests(host, completions, root);
    host_bridge_close_tests(host, completions);
    std::filesystem::remove_all(root, file_error);
}

} // namespace

} // namespace portemon::runtime::tests

extern "C" LOVE_EXPORT int portemon_runtime_host_tests() {
    using namespace portemon::runtime::tests;
    failures = 0;
    try {
        host_bridge_tests();
    } catch (const std::exception& error) {
        ++failures;
        std::cerr << "host tests: exception: " << error.what() << '\n';
    } catch (...) {
        ++failures;
        std::cerr << "host tests: unknown exception\n";
    }
    std::cerr << "host tests: " << failures << " failed check(s)\n";
    return failures == 0 ? 0 : 1;
}
