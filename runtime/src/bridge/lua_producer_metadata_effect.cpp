// Battle-effect Lua metadata projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

#include <lua.hpp>

namespace portemon::runtime::bridge::lua_producer_detail {

void push_battle_effect_metadata(lua_State* state, const producer::BattleEffectResult& result) {
    lua_newtable(state);
    push_string_field(state, -1, "effectKey", result.effect_key);
    push_literal_value(state, result.record);
    lua_setfield(state, -2, "record");
    push_literal_value(state, result.payloads);
    lua_setfield(state, -2, "payloads");
    lua_newtable(state);
    for (std::size_t index = 0; index < result.paths.size(); ++index) {
        lua_pushlstring(state, result.paths[index].data(), result.paths[index].size());
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, -2, "paths");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
