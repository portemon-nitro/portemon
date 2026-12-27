// Bounded Lua value conversion that retains no VM-owned strings or tables.
#include "runtime/src/bridge/lua_value.hpp"

#include "runtime/src/bridge/lua_call.hpp"
#include "runtime/src/bridge/runtime_data.hpp"
#include "runtime/src/storage/buffer.hpp"

#include "common/runtime.h"
extern "C" {
#include "lauxlib.h"
#include "lua.h"
}
#include "modules/data/wrap_Data.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

namespace portemon::runtime::bridge {
namespace {

constexpr std::size_t maximum_table_depth = 64;
// Trusted local payloads (notably the battle-presentation finalizer over
// every adopted leaf result) legitimately exceed one million entries;
// the ceiling remains a sanity bound against runaway conversion.
constexpr std::size_t maximum_table_entries = 8'000'000;

// An open table: its entries are the tails of the context's shared key and
// value stacks starting at the recorded bases, so a table costs exactly one
// exact-size allocation per vector when it closes.
struct TableFrame final {
    int stack_index;
    const void* identity;
    std::size_t key_base;
    std::size_t value_base;
};

struct LiteralFrame final {
    int stack_index;
    const void* identity;
    std::vector<producer::LiteralEntry> entries;
    producer::LiteralKey pending_key{std::int64_t{0}};
    bool has_leaves = false;
};

struct ReaderContext final {
    ReaderContext() {
        frames.reserve(maximum_table_depth);
        literal_frames.reserve(maximum_table_depth);
        literal_active.reserve(maximum_table_depth);
    }

    std::vector<TableFrame> frames;
    std::vector<producer::InputKey> key_stack;
    std::vector<producer::InputValue> value_stack;
    std::optional<producer::InputValue> root;
    Error error{ErrorCode::invalid_input, "unsupported Lua value"};
    std::size_t entries = 0;
    bool failed = false;

    // Literal reading. `owner` is the session handle literal handles must
    // belong to; `shape` makes finalize record values read as literals.
    const void* owner = nullptr;
    RequestShape shape = RequestShape::none;
    std::size_t max_nodes = std::numeric_limits<std::size_t>::max();
    std::size_t nodes = 0;
    bool exceeded = false;
    std::vector<LiteralFrame> literal_frames;
    std::unordered_set<const void*> literal_active;
    std::optional<producer::LiteralValue> literal_root;
};

int absolute_index(lua_State* state, int index);

bool has_love_type_metatable(lua_State* state, int index) {
    if (lua_type(state, index) != LUA_TUSERDATA) {
        return false;
    }
    const int absolute = absolute_index(state, index);
    if (lua_getmetatable(state, absolute) == 0) {
        return false;
    }
    // LÖVE type metatables carry a "type" C closure whose first upvalue
    // is the registered type name ("File", "Data", ...), and the registry
    // holds that exact metatable under the same name. Foreign userdata
    // (our own tickets, newproxy, io files) has neither, so this never
    // reinterprets their bytes as a LÖVE Object.
    lua_pushstring(state, "type");
    lua_rawget(state, -2);
    bool love_owned = false;
    if (lua_iscfunction(state, -1) != 0 && lua_getupvalue(state, -1, 1) != nullptr) {
        if (lua_type(state, -1) == LUA_TSTRING) {
            const char* name = lua_tostring(state, -1);
            if (name != nullptr) {
                lua_getfield(state, LUA_REGISTRYINDEX, name);
                love_owned = lua_rawequal(state, -1, -4) != 0;
                lua_pop(state, 1);
            }
        }
        lua_pop(state, 1);
    }
    lua_pop(state, 2);
    return love_owned;
}

int absolute_index(lua_State* state, int index) {
    return index > 0 || index <= LUA_REGISTRYINDEX ? index : lua_gettop(state) + index + 1;
}

void fail(ReaderContext& context, const char* message) {
    if (!context.failed) {
        context.error = Error{ErrorCode::invalid_input, message};
        context.failed = true;
    }
}

bool read_table_key(lua_State* state, int index, producer::InputKey& key) {
    const int type = lua_type(state, index);
    if (type == LUA_TSTRING) {
        std::size_t length = 0;
        const char* text = lua_tolstring(state, index, &length);
        key = std::string(text, length);
        return true;
    }
    if (type != LUA_TNUMBER) {
        return false;
    }
    const double number = static_cast<double>(lua_tonumber(state, index));
    constexpr double lower = static_cast<double>(std::numeric_limits<std::int64_t>::min());
    constexpr double upper = 9223372036854775808.0;
    if (!std::isfinite(number) || std::trunc(number) != number || number < lower ||
        number >= upper) {
        return false;
    }
    key = static_cast<std::int64_t>(number);
    return true;
}

LiteralHandle* literal_handle_at(lua_State* state, int index) {
    if (lua_type(state, index) != LUA_TUSERDATA)
        return nullptr;
    const int absolute = absolute_index(state, index);
    if (lua_getmetatable(state, absolute) == 0)
        return nullptr;
    luaL_getmetatable(state, literal_handle_metatable);
    const bool match = lua_rawequal(state, -1, -2) != 0;
    lua_pop(state, 2);
    return match ? static_cast<LiteralHandle*>(lua_touserdata(state, absolute)) : nullptr;
}

bool carries_leaves(const producer::LiteralValue& value) {
    if (std::holds_alternative<producer::LiteralValue::LeafOwner>(value.value))
        return true;
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    return table != nullptr && *table != nullptr && (*table)->has_leaves;
}

enum class LiteralStep : std::uint8_t { value, opened, stopped };

// Classifies the value at `index`: a finished literal (written to `out`), a
// table whose frame was just opened, or a stop (failure or node budget).
LiteralStep literal_step(lua_State* state, int index, ReaderContext& context,
                         producer::LiteralValue& out) {
    if (++context.nodes > context.max_nodes) {
        context.exceeded = true;
        return LiteralStep::stopped;
    }
    switch (lua_type(state, index)) {
    case LUA_TBOOLEAN:
        out = producer::LiteralValue{lua_toboolean(state, index) != 0};
        return LiteralStep::value;
    case LUA_TNUMBER: {
        const auto number = static_cast<double>(lua_tonumber(state, index));
        if (!std::isfinite(number)) {
            fail(context, "Lua number must be finite");
            return LiteralStep::stopped;
        }
        out = producer::LiteralValue{number};
        return LiteralStep::value;
    }
    case LUA_TSTRING: {
        std::size_t length = 0;
        const char* text = lua_tolstring(state, index, &length);
        out = producer::LiteralValue{std::string(text, length)};
        return LiteralStep::value;
    }
    case LUA_TTABLE: {
        if (context.literal_frames.size() == maximum_table_depth) {
            fail(context, "Lua table nesting exceeds the supported depth");
            return LiteralStep::stopped;
        }
        if (lua_getmetatable(state, index) != 0) {
            lua_pop(state, 1);
            fail(context, "Lua table metatables are unsupported");
            return LiteralStep::stopped;
        }
        const void* identity = lua_topointer(state, index);
        if (!context.literal_active.insert(identity).second) {
            fail(context, "cyclic Lua tables are unsupported");
            return LiteralStep::stopped;
        }
        lua_pushvalue(state, index);
        context.literal_frames.push_back(LiteralFrame{lua_gettop(state), identity, {}, {}, false});
        lua_pushnil(state);
        return LiteralStep::opened;
    }
    case LUA_TUSERDATA: {
        const LiteralHandle* handle = literal_handle_at(state, index);
        if (handle == nullptr) {
            fail(context, "unsupported Lua userdata");
            return LiteralStep::stopped;
        }
        if (handle->owner.get() != context.owner) {
            fail(context, "literal handle belongs to another session");
            return LiteralStep::stopped;
        }
        out = handle->value;
        return LiteralStep::value;
    }
    default:
        fail(context, "unsupported Lua value kind");
        return LiteralStep::stopped;
    }
}

// Reads the value at `index` into context.literal_root. The Lua stack is
// left as found; all reader state lives in the context so a Lua error
// unwinding out of here leaks nothing.
void read_literal_tree(lua_State* state, int index, ReaderContext& context) {
    const int base_top = lua_gettop(state);
    context.literal_frames.clear();
    context.literal_active.clear();
    context.literal_root.reset();
    producer::LiteralValue first;
    switch (literal_step(state, index, context, first)) {
    case LiteralStep::stopped:
        return;
    case LiteralStep::value:
        context.literal_root.emplace(std::move(first));
        return;
    case LiteralStep::opened:
        break;
    }
    while (!context.literal_frames.empty()) {
        LiteralFrame& frame = context.literal_frames.back();
        if (lua_next(state, frame.stack_index) != 0) {
            if (++context.entries > maximum_table_entries) {
                fail(context, "Lua value exceeds the supported table entry count");
                return;
            }
            producer::InputKey key{std::int64_t{0}};
            if (!read_table_key(state, -2, key)) {
                fail(context, "Lua table keys must be strings or exact integers");
                return;
            }
            producer::LiteralValue child;
            switch (literal_step(state, -1, context, child)) {
            case LiteralStep::stopped:
                return;
            case LiteralStep::value:
                frame.has_leaves = frame.has_leaves || carries_leaves(child);
                frame.entries.push_back(
                    producer::LiteralEntry{producer::LiteralKey{std::move(key)}, std::move(child)});
                lua_pop(state, 1);
                break;
            case LiteralStep::opened:
                frame.pending_key = producer::LiteralKey{std::move(key)};
                break;
            }
            continue;
        }
        // Canonical entry order is the literal key order, independent of the
        // host Lua table iteration order.
        std::sort(frame.entries.begin(), frame.entries.end(),
                  [](const producer::LiteralEntry& left, const producer::LiteralEntry& right) {
                      return left.key.value < right.key.value;
                  });
        auto table = std::make_shared<producer::LiteralValue::Table>();
        table->entries = std::move(frame.entries);
        table->has_leaves = frame.has_leaves;
        const int table_index = frame.stack_index;
        context.literal_active.erase(frame.identity);
        const bool leaves = frame.has_leaves;
        context.literal_frames.pop_back();
        lua_settop(state, table_index - 1);
        producer::LiteralValue finished{producer::LiteralValue::TableOwner(std::move(table))};
        if (context.literal_frames.empty()) {
            context.literal_root.emplace(std::move(finished));
            break;
        }
        LiteralFrame& parent = context.literal_frames.back();
        parent.has_leaves = parent.has_leaves || leaves;
        parent.entries.push_back(
            producer::LiteralEntry{std::move(parent.pending_key), std::move(finished)});
        lua_pop(state, 1);
    }
    lua_settop(state, base_top);
}

// The key being read in the open frame at `depth`: the last key below the
// next frame's base, or the top of the stack for the innermost frame.
const producer::InputKey& current_key(const ReaderContext& context, std::size_t depth) {
    return depth + 1 < context.frames.size()
               ? context.key_stack[context.frames[depth + 1].key_base - 1]
               : context.key_stack.back();
}

// True while the reader sits on a finalize record value: in a request plan
// jobs[*].finalize.records[*].value (frames plan, jobs, job, finalize,
// records, record) or in a build payload records[*].value (frames payload,
// records, record). The current key of each frame names the way down.
bool at_finalize_value(const ReaderContext& context) {
    if (context.shape == RequestShape::none)
        return false;
    const bool plan = context.shape == RequestShape::plan;
    if (context.frames.size() != (plan ? 6U : 3U))
        return false;
    const auto named = [&context](std::size_t depth, std::string_view name) {
        const auto* key = std::get_if<std::string>(&current_key(context, depth));
        return key != nullptr && *key == name;
    };
    const auto indexed = [&context](std::size_t depth) {
        return std::holds_alternative<std::int64_t>(current_key(context, depth));
    };
    if (!plan)
        return named(0, "records") && indexed(1) && named(2, "value");
    return named(0, "jobs") && indexed(1) && named(2, "finalize") && named(3, "records") &&
           indexed(4) && named(5, "value");
}

// Reads the value at `index` as a literal into the current frame's value
// list, as one InputValue.
bool push_finalize_value(lua_State* state, int index, ReaderContext& context) {
    read_literal_tree(state, index, context);
    if (context.failed || !context.literal_root)
        return false;
    context.value_stack.push_back(producer::InputValue::literal(std::move(*context.literal_root)));
    context.literal_root.reset();
    return true;
}

bool push_value(lua_State* state, int index, ReaderContext& context) {
    switch (lua_type(state, index)) {
    case LUA_TBOOLEAN:
        context.value_stack.push_back(
            producer::InputValue::boolean(lua_toboolean(state, index) != 0));
        return true;
    case LUA_TNUMBER: {
        auto number = producer::InputValue::number(static_cast<double>(lua_tonumber(state, index)));
        if (!number) {
            fail(context, "Lua number must be finite");
            return false;
        }
        context.value_stack.push_back(std::move(number).value());
        return true;
    }
    case LUA_TSTRING: {
        std::size_t length = 0;
        const char* text = lua_tolstring(state, index, &length);
        context.value_stack.push_back(producer::InputValue::string(std::string(text, length)));
        return true;
    }
    case LUA_TTABLE: {
        if (at_finalize_value(context))
            return push_finalize_value(state, index, context);
        if (context.frames.size() == maximum_table_depth) {
            fail(context, "Lua table nesting exceeds the supported depth");
            return false;
        }
        if (lua_getmetatable(state, index) != 0) {
            lua_pop(state, 1);
            fail(context, "Lua table metatables are unsupported");
            return false;
        }
        const void* identity = lua_topointer(state, index);
        for (const TableFrame& open : context.frames) {
            if (open.identity == identity) {
                fail(context, "cyclic Lua tables are unsupported");
                return false;
            }
        }
        lua_pushvalue(state, index);
        const int table_index = lua_gettop(state);
        context.frames.push_back(TableFrame{table_index, identity, context.key_stack.size(),
                                            context.value_stack.size()});
        lua_pushnil(state);
        return true;
    }
    case LUA_TUSERDATA:
        if (at_finalize_value(context) && literal_handle_at(state, index) != nullptr)
            return push_finalize_value(state, index, context);
        if (!has_love_type_metatable(state, index) ||
            !love::luax_istype(state, index, love::Data::type)) {
            fail(context, "unsupported Lua userdata");
            return false;
        }
        if (love::luax_istype(state, index, RuntimeData::type)) {
            const auto* data = love::luax_totype<RuntimeData>(state, index, RuntimeData::type);
            auto bytes = producer::InputValue::bytes(data->buffer());
            if (!bytes) {
                fail(context, "runtime Data has no immutable byte owner");
                return false;
            }
            context.value_stack.push_back(std::move(bytes).value());
            return true;
        }
        {
            const auto* data = love::luax_totype<love::Data>(state, index, love::Data::type);
            auto builder = storage::BufferBuilder::create(data->getSize());
            if (!builder) {
                fail(context, builder.error().context.c_str());
                return false;
            }
            if (data->getSize() != 0) {
                auto appended = builder.value().append(
                    std::span(static_cast<const std::byte*>(data->getData()), data->getSize()));
                if (!appended) {
                    fail(context, appended.error().context.c_str());
                    return false;
                }
            }
            auto sealed = std::move(builder).value().seal();
            if (!sealed) {
                fail(context, sealed.error().context.c_str());
                return false;
            }
            auto bytes = producer::InputValue::bytes(std::move(sealed).value());
            if (!bytes) {
                fail(context, bytes.error().context.c_str());
                return false;
            }
            context.value_stack.push_back(std::move(bytes).value());
            return true;
        }
    default:
        fail(context, "unsupported Lua value kind");
        return false;
    }
}

int read_entry(lua_State* state, void* opaque) {
    auto& context = *static_cast<ReaderContext*>(opaque);
    if (lua_type(state, 2) == LUA_TTABLE) {
        if (!push_value(state, 2, context)) {
            return 0;
        }
    } else {
        context.frames.push_back(TableFrame{0, nullptr, 0, 0});
        if (!push_value(state, 2, context)) {
            return 0;
        }
    }

    while (!context.frames.empty() && !context.failed) {
        TableFrame& frame = context.frames.back();
        if (frame.stack_index == 0) {
            context.root.emplace(std::move(context.value_stack.front()));
            context.value_stack.clear();
            context.frames.pop_back();
            break;
        }
        if (lua_next(state, frame.stack_index) != 0) {
            if (++context.entries > maximum_table_entries) {
                fail(context, "Lua value exceeds the supported table entry count");
                return 0;
            }
            const int table_index = frame.stack_index;
            producer::InputKey key{std::int64_t{0}};
            if (!read_table_key(state, -2, key)) {
                fail(context, "Lua table keys must be strings or exact integers");
                return 0;
            }
            context.key_stack.push_back(std::move(key));
            if (!push_value(state, -1, context)) {
                return 0;
            }
            if (context.frames.back().stack_index != table_index) {
                continue;
            }
            lua_pop(state, 1);
            continue;
        }

        const int table_index = frame.stack_index;
        // Canonical entry order (integer keys ascending, then string keys
        // lexicographically) makes admission deterministic regardless of
        // the host Lua table iteration order, matching the literal
        // encoding order.
        const auto key_less = [](const producer::InputKey& a, const producer::InputKey& b) {
            const bool a_text = std::holds_alternative<std::string>(a);
            const bool b_text = std::holds_alternative<std::string>(b);
            if (a_text != b_text)
                return b_text;
            if (a_text)
                return std::get<std::string>(a) < std::get<std::string>(b);
            return std::get<std::int64_t>(a) < std::get<std::int64_t>(b);
        };
        const auto key_first =
            context.key_stack.begin() + static_cast<std::ptrdiff_t>(frame.key_base);
        const auto value_first =
            context.value_stack.begin() + static_cast<std::ptrdiff_t>(frame.value_base);
        std::vector<producer::InputKey> keys;
        std::vector<producer::InputValue> values;
        const auto count = static_cast<std::size_t>(context.key_stack.end() - key_first);
        keys.reserve(count);
        values.reserve(count);
        if (std::is_sorted(key_first, context.key_stack.end(), key_less)) {
            std::move(key_first, context.key_stack.end(), std::back_inserter(keys));
            std::move(value_first, context.value_stack.end(), std::back_inserter(values));
        } else {
            std::vector<std::size_t> order(count);
            for (std::size_t index = 0; index < count; ++index)
                order[index] = index;
            std::sort(order.begin(), order.end(),
                      [key_first, &key_less](std::size_t left, std::size_t right) {
                          return key_less(key_first[static_cast<std::ptrdiff_t>(left)],
                                          key_first[static_cast<std::ptrdiff_t>(right)]);
                      });
            for (const std::size_t index : order) {
                keys.push_back(std::move(key_first[static_cast<std::ptrdiff_t>(index)]));
                values.push_back(std::move(value_first[static_cast<std::ptrdiff_t>(index)]));
            }
        }
        context.key_stack.erase(key_first, context.key_stack.end());
        context.value_stack.erase(value_first, context.value_stack.end());
        auto table = producer::InputValue::table(std::move(keys), std::move(values));
        context.frames.pop_back();
        lua_settop(state, table_index - 1);
        if (!table) {
            fail(context, table.error().context.c_str());
            return 0;
        }
        if (context.frames.empty()) {
            context.root.emplace(std::move(table).value());
            break;
        }
        context.value_stack.push_back(std::move(table).value());
        lua_pop(state, 1);
    }
    return 0;
}

int read_entry_adapter(lua_State* state, void* context) { return read_entry(state, context); }

int read_literal_adapter(lua_State* state, void* opaque) {
    read_literal_tree(state, 2, *static_cast<ReaderContext*>(opaque));
    return 0;
}

// Runs one reader entry over the value at `index` inside the protected
// trampoline; the outcome is left in `context`.
Result<std::monostate> run_reader(lua_State* state, int index, ReaderContext& context,
                                  int (*entry)(lua_State*, void*)) {
    constexpr int stack_reserve = static_cast<int>(maximum_table_depth * 6 + 16);
    const int original_top = lua_gettop(state);
    const int value_index = absolute_index(state, index);
    if (lua_checkstack(state, stack_reserve) == 0) {
        return Result<std::monostate>::failure(
            Error{ErrorCode::allocation_failed, "Lua stack cannot hold the bounded value reader"});
    }
    push_protected_trampoline(state);
    try {
        auto call = std::make_unique<ProtectedCall>(ProtectedCall{entry, &context, {}});
        lua_pushlightuserdata(state, call.get());
        lua_pushvalue(state, value_index);
        auto protected_result = invoke_protected(state, original_top, 2, *call);
        if (!protected_result)
            return Result<std::monostate>::failure(protected_result.error());
        return Result<std::monostate>::success();
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception& error) {
        lua_settop(state, original_top);
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, error.what()});
    }
}

} // namespace

bool is_love_object(lua_State* state, int index) { return has_love_type_metatable(state, index); }

Result<producer::InputValue> LuaReader::read(lua_State* state, int index) {
    ReaderContext context;
    auto ran = run_reader(state, index, context, read_entry_adapter);
    if (!ran)
        return Result<producer::InputValue>::failure(ran.error());
    if (context.failed)
        return Result<producer::InputValue>::failure(std::move(context.error));
    if (!context.root)
        return Result<producer::InputValue>::failure(
            Error{ErrorCode::invalid_input, "Lua reader produced no value"});
    return Result<producer::InputValue>::success(std::move(*context.root));
}

Result<producer::InputValue> LuaReader::read_request(lua_State* state, int index, const void* owner,
                                                     RequestShape shape) {
    ReaderContext context;
    context.shape = shape;
    context.owner = owner;
    auto ran = run_reader(state, index, context, read_entry_adapter);
    if (!ran)
        return Result<producer::InputValue>::failure(ran.error());
    if (context.failed)
        return Result<producer::InputValue>::failure(std::move(context.error));
    if (!context.root)
        return Result<producer::InputValue>::failure(
            Error{ErrorCode::invalid_input, "Lua reader produced no value"});
    return Result<producer::InputValue>::success(std::move(*context.root));
}

Result<std::optional<producer::LiteralValue>>
LuaReader::read_literal(lua_State* state, int index, const void* owner, std::size_t max_nodes) {
    ReaderContext context;
    context.owner = owner;
    context.max_nodes = max_nodes;
    auto ran = run_reader(state, index, context, read_literal_adapter);
    if (!ran)
        return Result<std::optional<producer::LiteralValue>>::failure(ran.error());
    if (context.failed)
        return Result<std::optional<producer::LiteralValue>>::failure(std::move(context.error));
    if (context.exceeded)
        return Result<std::optional<producer::LiteralValue>>::success(std::nullopt);
    if (!context.literal_root)
        return Result<std::optional<producer::LiteralValue>>::failure(
            Error{ErrorCode::invalid_input, "Lua reader produced no value"});
    return Result<std::optional<producer::LiteralValue>>::success(std::move(*context.literal_root));
}

} // namespace portemon::runtime::bridge
