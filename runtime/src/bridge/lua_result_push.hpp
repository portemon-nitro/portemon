// Field-list-driven Lua projection for producer result types.
//
// push_fields_table() creates one table and runs the shared field
// list from storage/result_fields.hpp with LuaPusher: the list entry
// supplies the Lua key, the binary codec ignores it. Shapes that do
// not match the generic rules below (omitted non-empty fields,
// renumbered sequence keys, differently-shaped nested tables) stay
// hand-written projections in the lua_producer_metadata_*.cpp files.
//
// Include this header after the Lua headers: the pusher template
// calls the C Lua API directly.
#pragma once

#include "runtime/src/bridge/lua_producer_detail.hpp"
#include "runtime/src/storage/result_fields.hpp"

#include <array>
#include <cstddef>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::bridge::lua_producer_detail {

namespace lua_push_detail {

template <class T> constexpr bool is_optional = false;
template <class T> constexpr bool is_optional<std::optional<T>> = true;
template <class T> constexpr bool is_vector = false;
template <class T> constexpr bool is_vector<std::vector<T>> = true;
template <class T> constexpr bool is_array = false;
template <class T, std::size_t N> constexpr bool is_array<std::array<T, N>> = true;
template <class T> constexpr bool is_map = false;
template <class K, class V> constexpr bool is_map<std::map<K, V>> = true;
template <class T> constexpr bool is_pair = false;
template <class A, class B> constexpr bool is_pair<std::pair<A, B>> = true;
template <class T> constexpr bool is_variant = false;
template <class... T> constexpr bool is_variant<std::variant<T...>> = true;

} // namespace lua_push_detail

// Visitor for storage::snapshot_detail::fields(): each call carries
// the Lua field name and one member value. An absent optional omits
// the field; present values follow the member type.
struct LuaPusher final {
    lua_State* state;
    int table;

    template <class T> void operator()(const char* name, const T& value) {
        push_named(name, value);
    }

    template <class T> void push_named(const char* name, const T& value) {
        if constexpr (lua_push_detail::is_optional<T>) {
            if (value)
                push_named(name, *value);
            return;
        }
        push_element(value);
        lua_setfield(state, table, name);
    }

    template <class T> void push_element(const T& value) {
        using namespace lua_push_detail;
        if constexpr (std::same_as<T, bool>) {
            lua_pushboolean(state, value ? 1 : 0);
        } else if constexpr (std::same_as<T, std::string>) {
            lua_pushlstring(state, value.data(), value.size());
        } else if constexpr (std::same_as<T, producer::LiteralValue>) {
            push_literal_value(state, value);
        } else if constexpr (std::same_as<T, std::monostate>) {
            lua_pushnil(state);
        } else if constexpr (is_optional<T>) {
            if (value)
                push_element(*value);
            else
                lua_pushnil(state);
        } else if constexpr (is_vector<T> || is_array<T>) {
            lua_createtable(state, lua_array_length(value.size()), 0);
            const int array_table = lua_gettop(state);
            for (std::size_t index = 0; index < value.size(); ++index) {
                push_element(value[index]);
                lua_rawseti(state, array_table, lua_array_index(index));
            }
        } else if constexpr (is_map<T>) {
            lua_createtable(state, 0, 0);
            const int map_table = lua_gettop(state);
            for (const auto& [key, mapped] : value) {
                push_element(key);
                push_element(mapped);
                lua_rawset(state, map_table);
            }
        } else if constexpr (is_pair<T>) {
            lua_createtable(state, 2, 0);
            const int pair_table = lua_gettop(state);
            push_element(value.first);
            lua_rawseti(state, pair_table, 1);
            push_element(value.second);
            lua_rawseti(state, pair_table, 2);
        } else if constexpr (is_variant<T>) {
            std::visit([this](const auto& alternative) { push_element(alternative); }, value);
        } else if constexpr (std::is_enum_v<T> || std::is_integral_v<T> ||
                             std::is_floating_point_v<T>) {
            lua_pushnumber(state, static_cast<double>(value));
        } else {
            lua_createtable(state, 0, 0);
            LuaPusher nested{state, lua_gettop(state)};
            storage::snapshot_detail::fields(nested, value);
        }
    }
};

template <class T> void push_fields_table(lua_State* state, const T& value) {
    lua_createtable(state, 0, 0);
    LuaPusher pusher{state, lua_gettop(state)};
    storage::snapshot_detail::fields(pusher, value);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
