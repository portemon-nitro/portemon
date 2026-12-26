// Bounded Lua value conversion that retains no VM-owned strings or tables.
#include "runtime/src/bridge/lua_value.hpp"

#include "runtime/src/bridge/lua_call.hpp"
#include "runtime/src/bridge/runtime_data.hpp"
#include "runtime/src/storage/buffer.hpp"

#include "common/runtime.h"
extern "C" {
#include "lua.h"
}
#include "modules/data/wrap_Data.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <optional>
#include <string>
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

struct TableFrame final {
    int stack_index;
    const void* identity;
    std::vector<producer::InputKey> keys;
    std::vector<producer::InputValue> values;
};

struct ReaderContext final {
    ReaderContext() {
        frames.reserve(maximum_table_depth);
        active.reserve(maximum_table_depth);
    }

    std::vector<TableFrame> frames;
    std::unordered_set<const void*> active;
    std::optional<producer::InputValue> root;
    Error error{ErrorCode::invalid_input, "unsupported Lua value"};
    std::size_t entries = 0;
    bool failed = false;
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

bool push_value(lua_State* state, int index, ReaderContext& context) {
    switch (lua_type(state, index)) {
    case LUA_TBOOLEAN:
        context.frames.back().values.push_back(
            producer::InputValue::boolean(lua_toboolean(state, index) != 0));
        return true;
    case LUA_TNUMBER: {
        auto number = producer::InputValue::number(static_cast<double>(lua_tonumber(state, index)));
        if (!number) {
            fail(context, "Lua number must be finite");
            return false;
        }
        context.frames.back().values.push_back(std::move(number).value());
        return true;
    }
    case LUA_TSTRING: {
        std::size_t length = 0;
        const char* text = lua_tolstring(state, index, &length);
        context.frames.back().values.push_back(
            producer::InputValue::string(std::string(text, length)));
        return true;
    }
    case LUA_TTABLE: {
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
        if (!context.active.insert(identity).second) {
            fail(context, "cyclic Lua tables are unsupported");
            return false;
        }
        lua_pushvalue(state, index);
        const int table_index = lua_gettop(state);
        context.frames.push_back(TableFrame{table_index, identity, {}, {}});
        lua_pushnil(state);
        return true;
    }
    case LUA_TUSERDATA:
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
            context.frames.back().values.push_back(std::move(bytes).value());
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
            context.frames.back().values.push_back(std::move(bytes).value());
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
        context.frames.push_back(TableFrame{0, nullptr, {}, {}});
        if (!push_value(state, 2, context)) {
            return 0;
        }
    }

    while (!context.frames.empty() && !context.failed) {
        TableFrame& frame = context.frames.back();
        if (frame.stack_index == 0) {
            context.root.emplace(std::move(frame.values.front()));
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
            frame.keys.push_back(std::move(key));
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
        const void* identity = frame.identity;
        // Canonical entry order (integer keys ascending, then string keys
        // lexicographically) makes admission deterministic regardless of
        // the host Lua table iteration order, matching the literal
        // encoding order.
        {
            std::vector<std::size_t> order(frame.keys.size());
            for (std::size_t index = 0; index < order.size(); ++index)
                order[index] = index;
            std::sort(order.begin(), order.end(), [&frame](std::size_t left, std::size_t right) {
                const producer::InputKey& a = frame.keys[left];
                const producer::InputKey& b = frame.keys[right];
                const bool a_text = std::holds_alternative<std::string>(a);
                const bool b_text = std::holds_alternative<std::string>(b);
                if (a_text != b_text)
                    return b_text;
                if (a_text)
                    return std::get<std::string>(a) < std::get<std::string>(b);
                return std::get<std::int64_t>(a) < std::get<std::int64_t>(b);
            });
            std::vector<producer::InputKey> keys;
            std::vector<producer::InputValue> values;
            keys.reserve(order.size());
            values.reserve(order.size());
            for (const std::size_t index : order) {
                keys.push_back(std::move(frame.keys[index]));
                values.push_back(std::move(frame.values[index]));
            }
            frame.keys = std::move(keys);
            frame.values = std::move(values);
        }
        auto table = producer::InputValue::table(std::move(frame.keys), std::move(frame.values));
        context.active.erase(identity);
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
        context.frames.back().values.push_back(std::move(table).value());
        lua_pop(state, 1);
    }
    return 0;
}

int read_entry_adapter(lua_State* state, void* context) { return read_entry(state, context); }

} // namespace

bool is_love_object(lua_State* state, int index) { return has_love_type_metatable(state, index); }

Result<producer::InputValue> LuaReader::read(lua_State* state, int index) {
    constexpr int stack_reserve = static_cast<int>(maximum_table_depth * 3 + 8);
    const int original_top = lua_gettop(state);
    const int value_index = absolute_index(state, index);
    if (lua_checkstack(state, stack_reserve) == 0) {
        return Result<producer::InputValue>::failure(
            Error{ErrorCode::allocation_failed, "Lua stack cannot hold the bounded value reader"});
    }
    push_protected_trampoline(state);
    try {
        ReaderContext context;
        auto call =
            std::make_unique<ProtectedCall>(ProtectedCall{read_entry_adapter, &context, {}});
        lua_pushlightuserdata(state, call.get());
        lua_pushvalue(state, value_index);
        auto protected_result = invoke_protected(state, original_top, 2, *call);
        if (!protected_result) {
            return Result<producer::InputValue>::failure(protected_result.error());
        }
        if (context.failed) {
            return Result<producer::InputValue>::failure(std::move(context.error));
        }
        if (!context.root) {
            return Result<producer::InputValue>::failure(
                Error{ErrorCode::invalid_input, "Lua reader produced no value"});
        }
        return Result<producer::InputValue>::success(std::move(*context.root));
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception& error) {
        lua_settop(state, original_top);
        return Result<producer::InputValue>::failure(Error{ErrorCode::invalid_input, error.what()});
    }
}

} // namespace portemon::runtime::bridge
