// Session lifecycle and source ownership through private native owners.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <type_traits>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct ProducerTestAccess final {
    static Result<std::shared_ptr<Session>> select(Producer& producer, rom::SourceOwner source) {
        return producer.select_for_test(std::move(source));
    }
};

struct SessionTestAccess final {
    static Result<std::monostate> request(Session& session) { return session.request_for_test(); }

    static Result<std::uint64_t> quiesce(Session& session) { return session.quiesce_for_test(); }

    static BarrierTestObservation barrier_status(const Session& session, std::uint64_t token) {
        return session.barrier_status_for_test(token);
    }

    static void source_task_started(Session& session) noexcept { ++session.active_source_tasks_; }
    static void source_task_finished(Session& session) noexcept {
        if (session.active_source_tasks_ != 0) {
            --session.active_source_tasks_;
        }
    }

    static void independent_job_started(Session& session) noexcept { ++session.active_job_tasks_; }
};

} // namespace portemon::runtime::producer

namespace portemon::runtime::tests {
namespace {

storage::ImmutableBuffer source_buffer(std::span<const std::byte> bytes);

static_assert(std::is_move_constructible_v<producer::PreparedArtifact>);
static_assert(std::is_move_constructible_v<storage::SnapshotCut>);
static_assert(std::is_move_constructible_v<storage::HydratedCandidate>);
static_assert(std::is_copy_constructible_v<rom::SourceOwner>);

class ControlledHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<producer::IoToken> submit(producer::IoRequest) override {
        return Result<producer::IoToken>::failure(
            Error{ErrorCode::io, "unexpected controlled host request"});
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override { return {}; }
    void cancel(producer::IoToken) override {}

    Result<std::monostate> close() override {
        ++close_count;
        return Result<std::monostate>::success();
    }

    std::size_t close_count = 0;
};

class RecordingHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        completion_notifier_ = std::move(notifier);
    }

    Result<producer::IoToken> submit(producer::IoRequest request) override {
        const producer::IoToken token = next_token_++;
        if (const auto* read = std::get_if<producer::ReadOwned>(&request)) {
            completions.emplace_back(producer::ReadOwnedCompletion{
                token, read->owner,
                Result<storage::ImmutableBuffer>::failure(
                    Error{ErrorCode::io, "synthetic snapshot is missing"})});
            if (completion_notifier_)
                completion_notifier_();
        }
        requests.emplace_back(token, std::move(request));
        return Result<producer::IoToken>::success(token);
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override {
        std::vector<producer::IoCompletion> result;
        result.swap(completions);
        return result;
    }

    void cancel(producer::IoToken token) override { cancelled.push_back(token); }

    Result<std::monostate> close() override {
        ++close_count;
        return Result<std::monostate>::success();
    }

    producer::IoToken next_token_ = 1;
    std::vector<std::pair<producer::IoToken, producer::IoRequest>> requests;
    std::vector<producer::IoCompletion> completions;
    std::vector<producer::IoToken> cancelled;
    std::size_t close_count = 0;
    std::function<void()> completion_notifier_;
};

storage::ImmutableBuffer source_buffer(std::span<const std::byte> bytes);

// Holds selected requests and completions; Session state remains production-owned.
class HeldRequestHostIo final : public producer::HostIo {
  public:
    void hold_owned_reads(bool hold) {
        std::lock_guard lock(mutex_);
        hold_owned_reads_ = hold;
    }

    void hold_rotate_submission(bool hold) {
        std::lock_guard lock(mutex_);
        hold_rotate_submission_ = hold;
        if (!hold)
            changed_.notify_all();
    }

    Result<producer::IoToken> submit(producer::IoRequest request) override {
        std::unique_lock lock(mutex_);
        const producer::IoToken token = next_token_++;
        if (const auto* read = std::get_if<producer::ReadOwned>(&request);
            !hold_owned_reads_ && read != nullptr) {
            const auto file = files_.find(read->relative_path);
            if (file == files_.end()) {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::failure(
                        Error{ErrorCode::io, "synthetic snapshot is missing"})});
            } else {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::success(source_buffer(file->second))});
            }
            notify_locked();
        }
        const bool rotate_request = std::holds_alternative<producer::RotateOwned>(request);
        requests_.emplace_back(token, std::move(request));
        changed_.notify_all();
        if (rotate_request && hold_rotate_submission_) {
            rotate_submission_blocked_ = true;
            changed_.notify_all();
            changed_.wait(lock, [this] { return !hold_rotate_submission_; });
            rotate_submission_blocked_ = false;
        }
        return Result<producer::IoToken>::success(token);
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        const auto end = completions_.begin() +
                         static_cast<std::vector<producer::IoCompletion>::difference_type>(count);
        std::move(completions_.begin(), end, std::back_inserter(result));
        completions_.erase(completions_.begin(), end);
        changed_.notify_all();
        return result;
    }

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        if (notifier)
            ++notifier_install_count_;
        completion_notifier_ = std::move(notifier);
    }

    void cancel(producer::IoToken token) override {
        std::lock_guard lock(mutex_);
        cancelled_.push_back(token);
        changed_.notify_all();
    }

    Result<std::monostate> close() override {
        std::lock_guard lock(mutex_);
        ++close_count_;
        changed_.notify_all();
        return Result<std::monostate>::success();
    }

    template <typename Request>
    std::optional<std::pair<producer::IoToken, Request>> wait_for_request(std::size_t occurrence) {
        std::unique_lock lock(mutex_);
        const bool found = changed_.wait_for(lock, std::chrono::seconds(5), [&] {
            return std::count_if(requests_.begin(), requests_.end(), [](const auto& entry) {
                       return std::holds_alternative<Request>(entry.second);
                   }) >= static_cast<std::ptrdiff_t>(occurrence);
        });
        if (!found)
            return std::nullopt;
        std::size_t seen = 0;
        for (const auto& [token, request] : requests_) {
            if (!std::holds_alternative<Request>(request))
                continue;
            if (++seen == occurrence) {
                return std::pair{token, std::get<Request>(request)};
            }
        }
        return std::nullopt;
    }

    bool wait_until_rotate_submission_blocked() {
        std::unique_lock lock(mutex_);
        return changed_.wait_for(lock, std::chrono::seconds(5),
                                 [this] { return rotate_submission_blocked_; });
    }

    template <typename Request> std::size_t request_count() const {
        std::lock_guard lock(mutex_);
        return static_cast<std::size_t>(
            std::count_if(requests_.begin(), requests_.end(), [](const auto& entry) {
                return std::holds_alternative<Request>(entry.second);
            }));
    }

    void complete_open(producer::IoToken token, producer::OperationOwner owner,
                       Result<producer::ReadLease> result) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::OpenReadCompletion{token, owner, std::move(result)});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_range(producer::IoToken token, producer::OperationOwner owner,
                        storage::ImmutableBuffer bytes) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::ReadRangeCompletion{
            token, owner, Result<storage::ImmutableBuffer>::success(std::move(bytes))});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_close_read(producer::IoToken token, producer::OperationOwner owner) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(
            producer::CloseReadCompletion{token, owner, Result<std::monostate>::success()});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_read_owned(producer::IoToken token, producer::OperationOwner owner,
                             Result<storage::ImmutableBuffer> result) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::ReadOwnedCompletion{token, owner, std::move(result)});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_write(producer::IoToken token, const producer::WriteOwned& request) {
        std::vector<std::byte> bytes;
        for (;;) {
            auto chunk = request.stream->next(4096);
            PORTEMON_CHECK(chunk);
            if (!chunk)
                return;
            bytes.insert(bytes.end(), chunk.value().bytes.begin(), chunk.value().bytes.end());
            if (chunk.value().end)
                break;
        }
        std::unique_lock lock(mutex_);
        files_[request.relative_path] = std::move(bytes);
        completions_.emplace_back(producer::WriteOwnedCompletion{
            token, request.owner,
            Result<producer::ClosedStage>::success(producer::ClosedStage{
                request.relative_path, files_[request.relative_path].size()})});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void fail_write(producer::IoToken token, const producer::WriteOwned& request) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::WriteOwnedCompletion{
            token, request.owner,
            Result<producer::ClosedStage>::failure(
                Error{ErrorCode::io, "synthetic stage write/close failure"})});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_rotate(producer::IoToken token, const producer::RotateOwned& request,
                         bool succeed) {
        std::unique_lock lock(mutex_);
        bool published = false;
        if (succeed) {
            const auto stage = files_.find(request.stage_path);
            if (stage != files_.end()) {
                const auto current = files_.find(request.canonical_path);
                if (current != files_.end())
                    files_[request.backup_path] = current->second;
                files_[request.canonical_path] = std::move(stage->second);
                files_.erase(stage);
                published = true;
            }
        }
        completions_.emplace_back(producer::RotateOwnedCompletion{
            token, request.owner,
            Result<producer::RotationResult>::success(producer::RotationResult{published})});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    std::vector<producer::IoToken> cancelled() const {
        std::lock_guard lock(mutex_);
        return cancelled_;
    }

    std::optional<std::vector<std::byte>> file(const std::string& path) const {
        std::lock_guard lock(mutex_);
        const auto found = files_.find(path);
        if (found == files_.end())
            return std::nullopt;
        return found->second;
    }

    void seed_file(std::string path, std::vector<std::byte> bytes) {
        std::lock_guard lock(mutex_);
        files_[std::move(path)] = std::move(bytes);
    }

    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

    std::size_t notifier_install_count() const {
        std::lock_guard lock(mutex_);
        return notifier_install_count_;
    }

  private:
    void notify_locked() {
        if (completion_notifier_)
            completion_notifier_();
    }

    mutable std::mutex mutex_;
    std::condition_variable changed_;
    producer::IoToken next_token_ = 1;
    std::vector<std::pair<producer::IoToken, producer::IoRequest>> requests_;
    std::vector<producer::IoCompletion> completions_;
    std::vector<producer::IoToken> cancelled_;
    std::map<std::string, std::vector<std::byte>> files_;
    std::function<void()> completion_notifier_;
    bool hold_owned_reads_ = false;
    bool hold_rotate_submission_ = false;
    bool rotate_submission_blocked_ = false;
    std::size_t close_count_ = 0;
    std::size_t notifier_install_count_ = 0;
};

producer::LiteralValue empty_definitions() {
    producer::LiteralValue value;
    value.value = std::make_shared<const producer::LiteralValue::Table>();
    return value;
}

storage::ImmutableBuffer source_bytes() {
    auto created = storage::BufferBuilder::create(1);
    PORTEMON_CHECK(created);
    if (!created) {
        return nullptr;
    }
    auto builder = std::move(created).value();
    auto resized = builder.resize(1);
    PORTEMON_CHECK(resized);
    if (!resized) {
        return nullptr;
    }
    auto writable = builder.writable_range(0, 1);
    PORTEMON_CHECK(writable);
    if (!writable) {
        return nullptr;
    }
    writable.value()[0] = std::byte{0x42};
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

std::vector<std::byte> source_archive(std::string_view payload, std::string_view entry) {
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    const std::vector<std::byte> packed(logical.begin(), logical.end());
    const codec::ZipMember member{std::string(entry), static_cast<std::uint32_t>(payload.size()),
                                  static_cast<std::uint32_t>(packed.size()), 0,
                                  codec::crc32(logical)};
    std::vector<std::byte> archive;
    codec::append_zip_local_header(archive, member);
    archive.insert(archive.end(), packed.begin(), packed.end());
    const std::uint32_t central_offset = static_cast<std::uint32_t>(archive.size());
    std::vector<std::byte> central;
    codec::append_zip_central_header(central, member, 0);
    archive.insert(archive.end(), central.begin(), central.end());
    codec::append_zip_end_record(archive, 1, static_cast<std::uint32_t>(central.size()),
                                 central_offset);
    return archive;
}

storage::ImmutableBuffer source_buffer(std::span<const std::byte> bytes) {
    auto created = storage::BufferBuilder::create(bytes.size());
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    PORTEMON_CHECK(builder.append(bytes));
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

storage::ImmutableBuffer snapshot_buffer(storage::SnapshotCut cut) {
    auto created = storage::BufferBuilder::create(0);
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    storage::SnapshotCursor cursor(std::move(cut));
    for (;;) {
        auto chunk = cursor.next(127);
        PORTEMON_CHECK(chunk);
        if (!chunk)
            return nullptr;
        auto appended = builder.append(chunk.value().bytes);
        PORTEMON_CHECK(appended);
        if (!appended)
            return nullptr;
        if (chunk.value().end)
            break;
    }
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

std::vector<std::byte> bytes_of(const storage::ImmutableBuffer& buffer) {
    if (buffer == nullptr)
        return {};
    const auto bytes = buffer->bytes();
    return {bytes.begin(), bytes.end()};
}

storage::StoredBlob packed(std::string_view value) {
    auto logical = source_buffer(std::as_bytes(std::span(value.data(), value.size())));
    PORTEMON_CHECK(logical);
    if (!logical)
        return {};
    auto stored = storage::StoredBlob::pack(std::move(logical));
    PORTEMON_CHECK(stored);
    return stored ? std::move(stored).value() : storage::StoredBlob{};
}

producer::Profile restore_profile() {
    producer::Profile profile;
    profile.version_id = "restore-version";
    profile.rom_sha1 = codec::sha1_hex(source_bytes()->bytes());
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, empty_definitions()};
    profile.families = {
        producer::Family{
            "restore.prerequisite",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("pre", 3))),
                                producer::FileOutput{"data/generated/restore/pre.bin"}},
            producer::JobSize::normal},
        producer::Family{
            "restore.dependent",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("dep", 3))),
                                producer::FileOutput{"data/generated/restore/dep.bin"}},
            producer::JobSize::normal},
        producer::Family{
            "restore.unrelated",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("other", 5))),
                                producer::FileOutput{"data/generated/restore/other.bin"}},
            producer::JobSize::normal},
    };
    return profile;
}

storage::SnapshotCut restore_cut(const producer::GenerationIdentity& identity) {
    const producer::JobRef prerequisite{"restore.prerequisite", ""};
    const producer::JobRef dependent{"restore.dependent", ""};
    const producer::JobRef unrelated{"restore.unrelated", ""};
    storage::GenerationStore store;
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        prerequisite,
        {},
        {producer::PreparedOutput{"data/generated/restore/pre.bin", packed("pre")}},
        {}}));
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        dependent,
        {prerequisite},
        {producer::PreparedOutput{"data/generated/restore/dep.bin", packed("dep")}},
        {}}));
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        unrelated,
        {},
        {producer::PreparedOutput{"data/generated/restore/other.bin", packed("other")}},
        {}}));
    auto cut = store.capture();
    cut.identity = identity;
    cut.facts = {
        storage::ArtifactFact{prerequisite, {}, {"data/generated/restore/pre.bin"}, {}},
        storage::ArtifactFact{dependent, {prerequisite}, {"data/generated/restore/dep.bin"}, {}},
        storage::ArtifactFact{unrelated, {}, {"data/generated/restore/other.bin"}, {}},
    };
    cut.scopes =
        storage::SnapshotCut::Scopes{{{"complete-play", {dependent}}}, {dependent, unrelated}};
    cut.first_play_scope = "complete-play";
    return cut;
}

void await_hydrated(producer::Session& session) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    while (session.status().state == "selecting" && std::chrono::steady_clock::now() < deadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    PORTEMON_CHECK(session.status().state == "active");
}

template <typename Lookup> bool lookup_is_not_ready(const Lookup& lookup) {
    if constexpr (requires {
                      lookup.has_value();
                      lookup.error();
                  }) {
        return !lookup && lookup.error().context == "SESSION_NOT_READY";
    } else {
        static_cast<void>(lookup);
        return false;
    }
}

template <typename Lookup> void check_lookup_absent(const Lookup& lookup) {
    if constexpr (requires {
                      lookup.has_value();
                      lookup.value();
                  }) {
        PORTEMON_CHECK(lookup);
        if (lookup)
            PORTEMON_CHECK(lookup.value().state == "absent");
    } else {
        PORTEMON_CHECK(lookup.state == "absent");
    }
}

void lookup_during_hydration_returns_not_ready() {
    auto host = std::make_shared<HeldRequestHostIo>();
    host->hold_owned_reads(true);
    producer::Producer owner(host);
    producer::Profile profile;
    profile.version_id = "lookup-hydration-not-ready";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, empty_definitions()};
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{source_bytes(), producer::FileOutput{"data/generated/lookup.bin"}},
        producer::JobSize::normal});

    auto selected = owner.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                 producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }
    const auto session = std::move(selected).value();
    const auto read = host->wait_for_request<producer::ReadOwned>(1);
    PORTEMON_CHECK(read.has_value());
    if (!read) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }

    PORTEMON_CHECK(lookup_is_not_ready(session->lookup(producer::JobRef{"fixture.bytes", ""})));
    host->complete_read_owned(read->first, read->second.owner,
                              Result<storage::ImmutableBuffer>::failure(
                                  Error{ErrorCode::io, "synthetic snapshot is missing"}));
    await_hydrated(*session);
    check_lookup_absent(session->lookup(producer::JobRef{"fixture.bytes", ""}));
    PORTEMON_CHECK(session->retire());
    PORTEMON_CHECK(owner.shutdown());
}

producer::SnapshotStatus await_snapshot_state(producer::Session& session,
                                              producer::SnapshotState expected) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    auto status = session.snapshot_status();
    while (status.state != expected && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
        status = session.snapshot_status();
    }
    PORTEMON_CHECK(status.state == expected);
    return status;
}

} // namespace

void producer_session_tests() {
    lookup_during_hydration_returns_not_ready();

    {
        producer::Session independent_work(producer::GenerationIdentity{});
        producer::SessionTestAccess::independent_job_started(independent_work);
        auto retired_independent = independent_work.retire();
        PORTEMON_CHECK(retired_independent);
        auto independent_barrier = independent_work.quiesce();
        PORTEMON_CHECK(independent_barrier);
        if (independent_barrier) {
            PORTEMON_CHECK(independent_work.barrier_status(independent_barrier.value()).state ==
                           "ready");
        }
    }

    auto host = std::make_shared<ControlledHostIo>();
    producer::Producer owner(host);
    std::size_t source_drops = 0;
    rom::SourceOwner source(
        new rom::VerifiedSource(source_bytes()), [&source_drops](const rom::VerifiedSource* value) {
            ++source_drops;
            delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
        });
    const storage::ImmutableBuffer issued_source_bytes = source->bytes();

    auto selected_old = producer::ProducerTestAccess::select(owner, source);
    PORTEMON_CHECK(selected_old);
    if (!selected_old) {
        return;
    }
    auto old = std::move(selected_old).value();
    rom::SourceOwner blocked_task = source;
    rom::SourceOwner second_task = source;
    rom::SourceOwner physical_task_source = source;
    producer::SessionTestAccess::source_task_started(*old);

    auto retired = old->retire();
    PORTEMON_CHECK(retired);
    PORTEMON_CHECK(old->status().retired);
    auto forbidden_request = producer::SessionTestAccess::request(*old);
    PORTEMON_CHECK(!forbidden_request);
    PORTEMON_CHECK(!old->status().failed);
    auto quiesced = producer::SessionTestAccess::quiesce(*old);
    PORTEMON_CHECK(quiesced);
    if (retired && quiesced)
        PORTEMON_CHECK(retired.value().value() == quiesced.value());
    if (quiesced) {
        auto repeated_quiesce = producer::SessionTestAccess::quiesce(*old);
        PORTEMON_CHECK(repeated_quiesce);
        PORTEMON_CHECK(repeated_quiesce && repeated_quiesce.value() == quiesced.value());
        const auto pending_barrier =
            producer::SessionTestAccess::barrier_status(*old, quiesced.value());
        PORTEMON_CHECK(pending_barrier.token == quiesced.value());
        PORTEMON_CHECK(!pending_barrier.complete);
        PORTEMON_CHECK(pending_barrier.source_tasks == 1);
    }

    auto selected_new = producer::ProducerTestAccess::select(owner, source);
    PORTEMON_CHECK(selected_new);
    if (selected_new) {
        PORTEMON_CHECK(selected_new.value() != old);
        PORTEMON_CHECK(!selected_new.value()->status().retired);
        if (retired) {
            PORTEMON_CHECK(selected_new.value()->barrier_status(retired.value()).state == "failed");
        }
    }
    source.reset();
    producer::SessionTestAccess::source_task_finished(*old);
    physical_task_source.reset();
    if (quiesced) {
        const auto completed_barrier =
            producer::SessionTestAccess::barrier_status(*old, quiesced.value());
        PORTEMON_CHECK(completed_barrier.complete);
        PORTEMON_CHECK(completed_barrier.source_tasks == 0);
    }
    old.reset();
    PORTEMON_CHECK(source_drops == 0);
    blocked_task.reset();
    second_task.reset();
    PORTEMON_CHECK(source_drops == 0);

    auto first_shutdown = owner.shutdown();
    auto second_shutdown = owner.shutdown();
    PORTEMON_CHECK(first_shutdown);
    PORTEMON_CHECK(second_shutdown);
    if (!first_shutdown || !second_shutdown) {
        return;
    }
    PORTEMON_CHECK(host->close_count == 1);
    if (selected_new) {
        selected_new.value().reset();
    }
    PORTEMON_CHECK(issued_source_bytes->bytes().size() == 1);
    PORTEMON_CHECK(issued_source_bytes->bytes()[0] == std::byte{0x42});
    PORTEMON_CHECK(source_drops == 1);

    std::size_t task_source_drops = 0;
    rom::SourceOwner task_source(
        new rom::VerifiedSource(source_bytes()),
        [&task_source_drops](const rom::VerifiedSource* value) {
            ++task_source_drops;
            delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
        });
    producer::Session active_session(task_source);
    const auto initial_statistics = active_session.statistics();
    PORTEMON_CHECK(initial_statistics.source_bytes == task_source->bytes()->capacity());
    PORTEMON_CHECK(initial_statistics.index_bytes == 0);
    PORTEMON_CHECK(initial_statistics.resident_packed_bytes == 0);
    PORTEMON_CHECK(initial_statistics.prepared_bytes == 0);
    PORTEMON_CHECK(initial_statistics.active_logical_bytes == 0);
    PORTEMON_CHECK(initial_statistics.snapshot_extra_bytes == 0);
    producer::Scheduler physical_scheduler;
    const producer::JobRef task_ref{"fixture.source-task", ""};
    std::vector<producer::ScheduledJob> source_job;
    source_job.push_back(producer::ScheduledJob{
        producer::JobDefinition{task_ref, {}}, producer::SessionEpoch{7},
        producer::Urgency::required, producer::JobSize::normal, task_source});
    auto source_admission = physical_scheduler.enqueue(std::move(source_job));
    PORTEMON_CHECK(source_admission);
    auto physical_start = physical_scheduler.admit(1);
    PORTEMON_CHECK(physical_start.has_value());
    PORTEMON_CHECK(physical_scheduler.statistics().occupied == 1);
    producer::SessionTestAccess::source_task_started(active_session);
    PORTEMON_CHECK(active_session.retire());
    auto physical_barrier = producer::SessionTestAccess::quiesce(active_session);
    PORTEMON_CHECK(physical_barrier);
    if (physical_barrier) {
        PORTEMON_CHECK(
            !producer::SessionTestAccess::barrier_status(active_session, physical_barrier.value())
                 .complete);
    }
    auto early_shutdown = physical_scheduler.shutdown();
    PORTEMON_CHECK(!early_shutdown);
    auto task_result = Result<producer::PreparedArtifact>::success(
        producer::PreparedArtifact{task_ref, {}, {}, {}});
    PORTEMON_CHECK(physical_scheduler.finish(task_ref, std::move(task_result)));
    producer::SessionTestAccess::source_task_finished(active_session);
    task_source.reset();
    PORTEMON_CHECK(physical_scheduler.statistics().occupied == 0);
    if (physical_barrier) {
        PORTEMON_CHECK(
            producer::SessionTestAccess::barrier_status(active_session, physical_barrier.value())
                .complete);
    }
    PORTEMON_CHECK(physical_scheduler.shutdown());
    PORTEMON_CHECK(task_source_drops == 1);

    auto composed_host = std::make_shared<RecordingHostIo>();
    producer::Producer composed(composed_host);
    producer::Profile profile;
    profile.version_id = "synthetic-version";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, empty_definitions()};
    const storage::ImmutableBuffer fixture_input = source_bytes();
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{fixture_input, producer::FileOutput{"data/generated/fixture.bin"}},
        producer::JobSize::normal});

    auto selected = composed.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        auto stopped = composed.shutdown();
        PORTEMON_CHECK(stopped);
        PORTEMON_CHECK(composed_host->close_count == 1);
        return;
    }

    auto session = std::move(selected).value();
    await_hydrated(*session);
    PORTEMON_CHECK(fixture_input->charged_capacity() == fixture_input->capacity());
    PORTEMON_CHECK(composed.accounting()->get(storage::ByteCategory::prepared) > 0);
    PORTEMON_CHECK(session->statistics().prepared_bytes > 0);
    auto live_store = session->store();
    const producer::JobRef emitted{"fixture.bytes", ""};
    producer::RequestPlan plan{{emitted}, {producer::JobDefinition{emitted, {}}}};
    auto ticket = session->request(std::move(plan), producer::Urgency::required);
    producer::ScopePlan scopes{{producer::ScopeRoots{"boot", {emitted}}}, {emitted}};
    PORTEMON_CHECK(session->seal_scopes(std::move(scopes)));
    PORTEMON_CHECK(!session->seal_scopes(producer::ScopePlan{}));
    PORTEMON_CHECK(ticket);
    if (ticket) {
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        auto observation = session->observe(ticket.value());
        while (observation.state == "pending" && std::chrono::steady_clock::now() < deadline) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            observation = session->observe(ticket.value());
        }
        PORTEMON_CHECK(observation.state == "ready");
        auto committed_root =
            session->request(producer::RequestPlan{{emitted}, {}}, producer::Urgency::required);
        PORTEMON_CHECK(committed_root);
        if (committed_root)
            PORTEMON_CHECK(session->observe(committed_root.value()).state == "ready");
        PORTEMON_CHECK(live_store->resolve_asset("data/generated/fixture.bin").has_value());
        const auto lookup = session->lookup(emitted);
        PORTEMON_CHECK(lookup);
        if (lookup) {
            PORTEMON_CHECK(lookup.value().state == "ready");
            PORTEMON_CHECK(lookup.value().fact.has_value());
            if (lookup.value().fact) {
                PORTEMON_CHECK(lookup.value().fact->depends.empty());
                PORTEMON_CHECK(lookup.value().fact->paths ==
                               std::vector<std::string>{"data/generated/fixture.bin"});
            }
        }
        const auto scoped_status = session->status();
        PORTEMON_CHECK(scoped_status.scopes.sealed);
        PORTEMON_CHECK(scoped_status.scopes.milestones.size() == 1);
        if (scoped_status.scopes.milestones.size() == 1) {
            PORTEMON_CHECK(scoped_status.scopes.milestones[0].name == "boot");
            PORTEMON_CHECK(scoped_status.scopes.milestones[0].state == "ready");
        }
        PORTEMON_CHECK(scoped_status.scopes.complete == "ready");
        PORTEMON_CHECK(session->check_boot_source().state == "not_needed");
        PORTEMON_CHECK(session->record_first_play("boot"));
        PORTEMON_CHECK(session->status().first_play_recorded == "boot");
        const auto first_play_revision = session->snapshot_status().revision;
        PORTEMON_CHECK(session->record_first_play("boot"));
        PORTEMON_CHECK(session->snapshot_status().revision == first_play_revision);
        const producer::SessionStatistics statistics = session->statistics();
        const unsigned int processors = std::thread::hardware_concurrency();
        const std::uint64_t expected_workers = processors > 1 ? processors - 1U : 1U;
        PORTEMON_CHECK(statistics.worker_count == expected_workers);
        PORTEMON_CHECK(statistics.committed_jobs == 1);
        PORTEMON_CHECK(statistics.prepared_bytes == 0);
        PORTEMON_CHECK(statistics.resident_packed_bytes > 0);
    }

    auto flush = session->flush();
    PORTEMON_CHECK(flush);
    if (flush) {
        const auto status = session->snapshot_status();
        PORTEMON_CHECK(status.revision >= flush.value());
    }

    auto issued_store = session->store();
    const auto issued_reference = issued_store->resolve_asset("data/generated/fixture.bin");
    PORTEMON_CHECK(issued_reference.has_value());
    if (issued_reference) {
        PORTEMON_CHECK(issued_reference->source_id ==
                       "base:" + session->status().identity.generation_id);
        PORTEMON_CHECK(issued_reference->content_id == session->status().identity.generation_id +
                                                           std::string("\0", 1) +
                                                           "data/generated/fixture.bin");
    }

    auto composed_retired = session->retire();
    PORTEMON_CHECK(composed_retired);
    PORTEMON_CHECK(!issued_store->resolve_asset("data/generated/fixture.bin"));
    if (issued_reference)
        PORTEMON_CHECK(issued_reference->body.buffer->bytes().size() > 0);
    auto barrier = session->quiesce();
    PORTEMON_CHECK(barrier);
    if (barrier) {
        const auto barrier_status = session->barrier_status(barrier.value());
        PORTEMON_CHECK(barrier_status.state == "ready" || barrier_status.state == "pending");
    }
    auto shutdown = composed.shutdown();
    auto repeated_shutdown = composed.shutdown();
    PORTEMON_CHECK(shutdown);
    PORTEMON_CHECK(repeated_shutdown);
    PORTEMON_CHECK(composed_host->close_count == 1);

    auto source_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer source_producer(source_host);
    constexpr std::string_view source_payload = "verified ROM bytes";
    constexpr std::string_view source_entry = "nested/game.nds";
    const auto payload_span =
        std::as_bytes(std::span(source_payload.data(), source_payload.size()));
    const auto archive = source_archive(source_payload, source_entry);
    producer::Profile source_profile;
    source_profile.version_id = "source-version";
    source_profile.rom_sha1 = codec::sha1_hex(payload_span);
    source_profile.lua_digest = "d" + std::string(64, '3');
    source_profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, empty_definitions()};
    auto source_selected =
        source_producer.select(std::move(source_profile),
                               producer::SourceBinding{producer::ExternalPathBinding{
                                   "synthetic.zip", std::string(source_entry)}},
                               producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(source_selected);
    if (source_selected) {
        const auto& source_session = source_selected.value();
        await_hydrated(*source_session);
        PORTEMON_CHECK(source_session->check_boot_source().state == "checking");
        auto open = source_host->wait_for_request<producer::OpenRead>(1);
        PORTEMON_CHECK(open.has_value());
        if (open) {
            source_host->complete_open(open->first, open->second.owner,
                                       Result<producer::ReadLease>::success(producer::ReadLease{
                                           101, static_cast<std::uint64_t>(archive.size())}));
            auto range = source_host->wait_for_request<producer::ReadRange>(1);
            PORTEMON_CHECK(range.has_value());
            if (range) {
                PORTEMON_CHECK(range->second.offset == 0);
                PORTEMON_CHECK(range->second.length == archive.size());
                source_host->complete_range(range->first, range->second.owner,
                                            source_buffer(archive));
                auto close = source_host->wait_for_request<producer::CloseRead>(1);
                PORTEMON_CHECK(close.has_value());
                if (close)
                    source_host->complete_close_read(close->first, close->second.owner);
            }
        }
        const auto source_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        while (source_session->status().source.state == "checking" &&
               std::chrono::steady_clock::now() < source_deadline)
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        PORTEMON_CHECK(source_session->status().source.state == "ready");
        auto source_flush = source_session->flush();
        PORTEMON_CHECK(source_flush);
        PORTEMON_CHECK(source_producer.shutdown());
    } else {
        PORTEMON_CHECK(source_producer.shutdown());
    }
    PORTEMON_CHECK(source_host->close_count() == 1);

    auto controlled_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer controlled_producer(controlled_host);
    producer::Profile controlled_profile;
    controlled_profile.version_id = "controlled-version";
    controlled_profile.rom_sha1 = std::string(40, 'c');
    controlled_profile.lua_digest = "d" + std::string(64, '2');
    controlled_profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, empty_definitions()};
    auto controlled_selection = controlled_producer.select(
        std::move(controlled_profile),
        producer::SourceBinding{producer::ExternalPathBinding{"synthetic.nds", false}},
        producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(controlled_selection);
    if (!controlled_selection) {
        PORTEMON_CHECK(controlled_producer.shutdown());
        PORTEMON_CHECK(controlled_host->close_count() == 1);
        return;
    }

    const auto& controlled_session = controlled_selection.value();
    await_hydrated(*controlled_session);
    constexpr std::string_view canonical = "controlled-version/cache.zip";
    constexpr std::string_view stage = "controlled-version/cache.zip.new";
    constexpr std::string_view backup = "controlled-version/cache.zip.bak";
    const std::vector<std::byte> previous_archive{std::byte{0x31}, std::byte{0x32}};
    controlled_host->seed_file(std::string(canonical), previous_archive);

    const producer::SourceStatus source_check = controlled_session->check_boot_source();
    PORTEMON_CHECK(source_check.state == "checking");
    auto open_request = controlled_host->wait_for_request<producer::OpenRead>(1);
    PORTEMON_CHECK(open_request.has_value());

    const auto reads_before_flush = controlled_host->request_count<producer::ReadOwned>();
    auto first_flush = controlled_session->flush();
    PORTEMON_CHECK(first_flush);
    if (first_flush) {
        const auto first_status = controlled_session->snapshot_status();
        PORTEMON_CHECK(first_status.revision >= first_flush.value());
        PORTEMON_CHECK(first_status.state == producer::SnapshotState::writing ||
                       first_status.state == producer::SnapshotState::dirty ||
                       first_status.state == producer::SnapshotState::failed);
        auto failed_write = controlled_host->wait_for_request<producer::WriteOwned>(1);
        PORTEMON_CHECK(failed_write.has_value());
        PORTEMON_CHECK(controlled_session->statistics().snapshot_extra_bytes > 0);
        if (failed_write) {
            PORTEMON_CHECK(failed_write->second.relative_path == stage);
            PORTEMON_CHECK(failed_write->second.pacing.count() == 0);
            controlled_host->fail_write(failed_write->first, failed_write->second);
            const auto failed_status =
                await_snapshot_state(*controlled_session, producer::SnapshotState::failed);
            PORTEMON_CHECK(failed_status.state == producer::SnapshotState::failed);
            const auto retained_archive = controlled_host->file(std::string(canonical));
            PORTEMON_CHECK(retained_archive == previous_archive);

            auto retry = controlled_session->flush();
            PORTEMON_CHECK(retry);
            auto successful_write = controlled_host->wait_for_request<producer::WriteOwned>(2);
            PORTEMON_CHECK(successful_write.has_value());
            if (successful_write) {
                controlled_host->complete_write(successful_write->first, successful_write->second);
                auto rotation = controlled_host->wait_for_request<producer::RotateOwned>(1);
                PORTEMON_CHECK(rotation.has_value());
                if (rotation) {
                    PORTEMON_CHECK(rotation->second.canonical_path == canonical);
                    PORTEMON_CHECK(rotation->second.stage_path == stage);
                    PORTEMON_CHECK(rotation->second.backup_path == backup);
                    controlled_host->complete_rotate(rotation->first, rotation->second, true);
                }
            }
            if (retry) {
                auto durable = controlled_session->snapshot_status();
                const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
                while (durable.durable_revision != retry.value() &&
                       std::chrono::steady_clock::now() < deadline) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(1));
                    durable = controlled_session->snapshot_status();
                }
                PORTEMON_CHECK(durable.durable_revision == retry.value());
                PORTEMON_CHECK(controlled_host->file(std::string(backup)) == previous_archive);
                const auto canonical_before_stale = controlled_host->file(std::string(canonical));
                PORTEMON_CHECK(canonical_before_stale.has_value());

                auto stale_flush = controlled_session->flush();
                PORTEMON_CHECK(stale_flush);
                auto stale_write = controlled_host->wait_for_request<producer::WriteOwned>(3);
                PORTEMON_CHECK(stale_write.has_value());
                const auto durable_before_retire =
                    controlled_session->snapshot_status().durable_revision;
                auto retired_controlled = controlled_session->retire();
                PORTEMON_CHECK(retired_controlled);
                if (stale_write) {
                    const auto cancelled = controlled_host->cancelled();
                    PORTEMON_CHECK(std::find(cancelled.begin(), cancelled.end(),
                                             stale_write->first) != cancelled.end());
                    controlled_host->complete_write(stale_write->first, stale_write->second);
                    PORTEMON_CHECK(controlled_host->request_count<producer::RotateOwned>() == 1);
                }
                PORTEMON_CHECK(controlled_host->file(std::string(canonical)) ==
                               canonical_before_stale);
                PORTEMON_CHECK(controlled_session->snapshot_status().durable_revision ==
                               durable_before_retire);
                PORTEMON_CHECK(controlled_host->request_count<producer::ReadOwned>() ==
                               reads_before_flush);

                auto controlled_barrier = controlled_session->quiesce();
                PORTEMON_CHECK(controlled_barrier);
                if (controlled_barrier && open_request) {
                    PORTEMON_CHECK(
                        controlled_session->barrier_status(controlled_barrier.value()).state ==
                        "pending");
                    const auto cancelled_requests = controlled_host->cancelled();
                    PORTEMON_CHECK(std::find(cancelled_requests.begin(), cancelled_requests.end(),
                                             open_request->first) != cancelled_requests.end());
                    controlled_host->complete_open(
                        open_request->first, open_request->second.owner,
                        Result<producer::ReadLease>::success(producer::ReadLease{9, 1}));
                    auto close_read = controlled_host->wait_for_request<producer::CloseRead>(1);
                    PORTEMON_CHECK(close_read.has_value());
                    if (close_read) {
                        controlled_host->complete_close_read(close_read->first,
                                                             close_read->second.owner);
                    }
                    auto close_status =
                        controlled_session->barrier_status(controlled_barrier.value());
                    const auto close_deadline =
                        std::chrono::steady_clock::now() + std::chrono::seconds(5);
                    while (close_status.state != "ready" &&
                           std::chrono::steady_clock::now() < close_deadline) {
                        std::this_thread::yield();
                        close_status =
                            controlled_session->barrier_status(controlled_barrier.value());
                    }
                    PORTEMON_CHECK(close_status.state == "ready");
                    PORTEMON_CHECK(controlled_session->check_boot_source().state != "ready");
                }
                auto controlled_shutdown = controlled_producer.shutdown();
                PORTEMON_CHECK(controlled_shutdown);
                PORTEMON_CHECK(controlled_producer.shutdown());
                PORTEMON_CHECK(controlled_host->close_count() == 1);
            }
        }
    }
    PORTEMON_CHECK(controlled_host->request_count<producer::ReadOwned>() == reads_before_flush);

    auto restore_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer restore_producer(restore_host);
    producer::Profile restore = restore_profile();
    auto identity = producer::validate_profile(restore);
    PORTEMON_CHECK(identity);
    if (identity) {
        const auto restore_archive = snapshot_buffer(restore_cut(identity.value()));
        PORTEMON_CHECK(restore_archive != nullptr);
        const auto original_archive = bytes_of(restore_archive);
        restore_host->seed_file("restore-version/cache.zip", original_archive);

        auto original_selection = restore_producer.select(
            restore, std::nullopt, producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(original_selection);
        if (original_selection) {
            const auto& original_session = original_selection.value();
            await_hydrated(*original_session);
            PORTEMON_CHECK(original_session->check_boot_source().state == "not_needed");
            std::size_t unused_drops = 0;
            rom::SourceOwner unused(
                new rom::VerifiedSource(source_bytes()),
                [&unused_drops](const rom::VerifiedSource* value) {
                    ++unused_drops;
                    delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
                });
            const std::weak_ptr<const rom::VerifiedSource> unused_owner = unused;
            auto unused_result = original_session->offer_source(std::move(unused));
            PORTEMON_CHECK(unused_result);
            PORTEMON_CHECK(unused_result.state == "unused");
            PORTEMON_CHECK(unused_owner.expired());
            PORTEMON_CHECK(unused_drops == 1);
            PORTEMON_CHECK(original_session->check_boot_source().state == "not_needed");
            auto original_store = original_session->store();
            auto issued_borrower = original_store->resolve_asset("data/generated/restore/pre.bin");
            PORTEMON_CHECK(issued_borrower.has_value());

            const producer::JobRef prerequisite{"restore.prerequisite", ""};
            const producer::JobRef dependent{"restore.dependent", ""};
            const producer::JobRef unrelated{"restore.unrelated", ""};
            producer::Restore omission;
            omission.omit.push_back(prerequisite);
            auto omitted_selection = restore_producer.select(
                restore, std::nullopt, producer::Mode::interactive, std::move(omission));
            PORTEMON_CHECK(omitted_selection);
            PORTEMON_CHECK(restore_host->notifier_install_count() == 1);
            if (omitted_selection) {
                const auto& omitted_session = omitted_selection.value();
                await_hydrated(*omitted_session);
                const auto prerequisite_lookup = omitted_session->lookup(prerequisite);
                const auto dependent_lookup = omitted_session->lookup(dependent);
                const auto unrelated_lookup = omitted_session->lookup(unrelated);
                PORTEMON_CHECK(prerequisite_lookup);
                PORTEMON_CHECK(dependent_lookup);
                PORTEMON_CHECK(unrelated_lookup);
                if (prerequisite_lookup)
                    PORTEMON_CHECK(prerequisite_lookup.value().state == "absent");
                if (dependent_lookup)
                    PORTEMON_CHECK(dependent_lookup.value().state == "absent");
                if (unrelated_lookup)
                    PORTEMON_CHECK(unrelated_lookup.value().state == "ready");
                auto omitted_store = omitted_session->store();
                PORTEMON_CHECK(!omitted_store->resolve_asset("data/generated/restore/pre.bin"));
                PORTEMON_CHECK(!omitted_store->resolve_asset("data/generated/restore/dep.bin"));
                PORTEMON_CHECK(
                    omitted_store->resolve_asset("data/generated/restore/other.bin").has_value());
                const auto omitted_status = omitted_session->status();
                PORTEMON_CHECK(omitted_status.scopes.sealed);
                PORTEMON_CHECK(omitted_status.scopes.milestones.size() == 1);
                if (omitted_status.scopes.milestones.size() == 1)
                    PORTEMON_CHECK(omitted_status.scopes.milestones[0].state == "pending");
                PORTEMON_CHECK(omitted_status.scopes.complete == "pending");
                PORTEMON_CHECK(!omitted_status.first_play_recorded.has_value());
                PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") ==
                               std::optional<std::vector<std::byte>>(original_archive));
                if (issued_borrower) {
                    const auto retained = issued_borrower->body.buffer->bytes();
                    PORTEMON_CHECK(retained.size() > 0);
                }

                producer::RequestPlan rebuild{{dependent},
                                              {producer::JobDefinition{prerequisite, {}},
                                               producer::JobDefinition{dependent, {prerequisite}}}};
                auto rebuild_ticket =
                    omitted_session->request(std::move(rebuild), producer::Urgency::required);
                PORTEMON_CHECK(rebuild_ticket);
                if (rebuild_ticket) {
                    auto observation = omitted_session->observe(rebuild_ticket.value());
                    const auto deadline =
                        std::chrono::steady_clock::now() + std::chrono::seconds(5);
                    while (observation.state == "pending" &&
                           std::chrono::steady_clock::now() < deadline) {
                        std::this_thread::sleep_for(std::chrono::milliseconds(1));
                        observation = omitted_session->observe(rebuild_ticket.value());
                    }
                    PORTEMON_CHECK(observation.state == "ready");
                    const auto rebuilt_lookup = omitted_session->lookup(dependent);
                    PORTEMON_CHECK(rebuilt_lookup);
                    if (rebuilt_lookup)
                        PORTEMON_CHECK(rebuilt_lookup.value().state == "ready");
                    PORTEMON_CHECK(!omitted_session->status().first_play_recorded.has_value());
                    PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") ==
                                   std::optional<std::vector<std::byte>>(original_archive));
                    auto rebuilt_flush = omitted_session->flush();
                    PORTEMON_CHECK(rebuilt_flush);
                    auto write = restore_host->wait_for_request<producer::WriteOwned>(1);
                    PORTEMON_CHECK(write.has_value());
                    if (write) {
                        restore_host->complete_write(write->first, write->second);
                        auto rotation = restore_host->wait_for_request<producer::RotateOwned>(1);
                        PORTEMON_CHECK(rotation.has_value());
                        if (rotation)
                            restore_host->complete_rotate(rotation->first, rotation->second, true);
                        PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") !=
                                       std::optional<std::vector<std::byte>>(original_archive));
                    }
                }
            }
        }
    }
    PORTEMON_CHECK(restore_producer.shutdown());

    auto offered_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer offered_producer(offered_host);
    producer::Profile offered_profile = restore_profile();
    const storage::ImmutableBuffer offered_bytes = source_bytes();
    offered_profile.version_id = "source-offer-live";
    offered_profile.rom_sha1 = codec::sha1_hex(offered_bytes->bytes());
    auto offered_selection = offered_producer.select(
        offered_profile, std::nullopt, producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(offered_selection);
    if (offered_selection) {
        const auto& offered_session = offered_selection.value();
        await_hydrated(*offered_session);
        std::size_t offered_drops = 0;
        rom::SourceOwner offered(
            new rom::VerifiedSource(offered_bytes),
            [&offered_drops](const rom::VerifiedSource* value) {
                ++offered_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> offered_owner = offered;
        auto offer_result = offered_session->offer_source(std::move(offered));
        PORTEMON_CHECK(offer_result);
        PORTEMON_CHECK(offer_result.state == "accepted");
        PORTEMON_CHECK(offered_session->status().source.state == "ready");
        PORTEMON_CHECK(!offered_owner.expired());
        PORTEMON_CHECK(offered_session->statistics().source_bytes == offered_bytes->capacity());
        if (const auto retained = offered_owner.lock())
            PORTEMON_CHECK(retained->bytes() == offered_bytes);
        PORTEMON_CHECK(offered_session->check_boot_source().state == "ready");
        PORTEMON_CHECK(offered_host->request_count<producer::OpenRead>() == 0);
        PORTEMON_CHECK(offered_producer.shutdown());
        PORTEMON_CHECK(offered_drops == 1);
    }

    auto wrong_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer wrong_producer(wrong_host);
    producer::Profile wrong_profile = restore_profile();
    wrong_profile.version_id = "source-offer-wrong";
    auto wrong_selection = wrong_producer.select(wrong_profile, std::nullopt,
                                                 producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(wrong_selection);
    if (wrong_selection) {
        const auto& wrong_session = wrong_selection.value();
        await_hydrated(*wrong_session);
        std::size_t wrong_drops = 0;
        const storage::ImmutableBuffer wrong_bytes =
            source_buffer(std::as_bytes(std::span("wrong", std::size_t{5})));
        rom::SourceOwner wrong(
            new rom::VerifiedSource(wrong_bytes), [&wrong_drops](const rom::VerifiedSource* value) {
                ++wrong_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> wrong_owner = wrong;
        auto rejected = wrong_session->offer_source(std::move(wrong));
        PORTEMON_CHECK(!rejected);
        PORTEMON_CHECK(rejected.state == "rejected");
        if (!rejected)
            PORTEMON_CHECK(rejected.error().code == ErrorCode::source_mismatch);
        PORTEMON_CHECK(wrong_session->status().source.state != "ready");
        PORTEMON_CHECK(wrong_owner.expired());
        PORTEMON_CHECK(wrong_drops == 1);
        PORTEMON_CHECK(wrong_producer.shutdown());
    }

    auto retired_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer retired_producer(retired_host);
    producer::Profile retired_profile = restore_profile();
    retired_profile.version_id = "source-offer-retired";
    auto retired_selection = retired_producer.select(
        retired_profile, std::nullopt, producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(retired_selection);
    if (retired_selection) {
        const auto& retired_session = retired_selection.value();
        await_hydrated(*retired_session);
        PORTEMON_CHECK(retired_session->retire());
        const auto before_offer = retired_session->status();
        std::size_t retired_drops = 0;
        rom::SourceOwner late(
            new rom::VerifiedSource(source_bytes()),
            [&retired_drops](const rom::VerifiedSource* value) {
                ++retired_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> late_owner = late;
        auto retired_offer = retired_session->offer_source(std::move(late));
        PORTEMON_CHECK(!retired_offer);
        PORTEMON_CHECK(retired_offer.state == "rejected");
        if (!retired_offer)
            PORTEMON_CHECK(retired_offer.error().code == ErrorCode::closed);
        PORTEMON_CHECK(late_owner.expired());
        PORTEMON_CHECK(retired_drops == 1);
        PORTEMON_CHECK(retired_session->status().state == before_offer.state);
        PORTEMON_CHECK(retired_session->status().source.state == before_offer.source.state);
        PORTEMON_CHECK(retired_producer.shutdown());
    }

    auto hydration_host = std::make_shared<HeldRequestHostIo>();
    hydration_host->hold_owned_reads(true);
    producer::Producer hydration_producer(hydration_host);
    producer::Profile hydration_profile = restore_profile();
    hydration_profile.version_id = "pending-hydration-store";
    auto hydration_selection =
        hydration_producer.select(std::move(hydration_profile), std::nullopt,
                                  producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(hydration_selection);
    if (hydration_selection) {
        const auto& hydration_session = hydration_selection.value();
        auto hydration_read = hydration_host->wait_for_request<producer::ReadOwned>(1);
        PORTEMON_CHECK(hydration_read.has_value());
        PORTEMON_CHECK(hydration_session->store() == nullptr);
        if (hydration_read) {
            hydration_host->complete_read_owned(
                hydration_read->first, hydration_read->second.owner,
                Result<storage::ImmutableBuffer>::failure(
                    Error{ErrorCode::io, "synthetic snapshot is missing"}));
            await_hydrated(*hydration_session);
        }
        PORTEMON_CHECK(hydration_producer.shutdown());
    }

    auto rotation_host = std::make_shared<HeldRequestHostIo>();
    rotation_host->hold_rotate_submission(true);
    producer::Producer rotation_producer(rotation_host);
    producer::Profile rotation_profile = restore_profile();
    rotation_profile.version_id = "snapshot-rotation";
    auto rotation_selection =
        rotation_producer.select(std::move(rotation_profile), std::nullopt,
                                 producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(rotation_selection);
    if (rotation_selection) {
        const auto& rotation_session = rotation_selection.value();
        await_hydrated(*rotation_session);
        auto first_write_target = rotation_session->flush();
        PORTEMON_CHECK(first_write_target);
        auto first_write = rotation_host->wait_for_request<producer::WriteOwned>(1);
        PORTEMON_CHECK(first_write.has_value());
        if (first_write) {
            rotation_host->complete_write(first_write->first, first_write->second);
            auto first_rotation = rotation_host->wait_for_request<producer::RotateOwned>(1);
            PORTEMON_CHECK(first_rotation.has_value());
            PORTEMON_CHECK(rotation_host->wait_until_rotate_submission_blocked());
            auto repeated_flush = rotation_session->flush();
            PORTEMON_CHECK(repeated_flush);
            rotation_host->hold_rotate_submission(false);
            if (first_rotation)
                rotation_host->complete_rotate(first_rotation->first, first_rotation->second, true);
            const auto duplicate_write = rotation_host->wait_for_request<producer::WriteOwned>(2);
            PORTEMON_CHECK(!duplicate_write.has_value());
            if (duplicate_write)
                PORTEMON_CHECK(duplicate_write->second.relative_path ==
                               "snapshot-rotation/cache.zip.new");
            PORTEMON_CHECK(rotation_host->request_count<producer::WriteOwned>() == 1);
        }
        PORTEMON_CHECK(rotation_producer.shutdown());
    }
}

} // namespace portemon::runtime::tests
