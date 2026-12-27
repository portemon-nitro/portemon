// Battle-scene Lua metadata projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

#include <lua.hpp>

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_battle_scene_metadata(lua_State* state, const producer::BattleSceneResult& result) {
    push_fields_table(state, result);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
