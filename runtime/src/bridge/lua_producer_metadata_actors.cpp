// Field-actor visuals producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_field_actor_visuals_metadata(lua_State* state,
                                       const producer::FieldActorVisualsResult& result) {
    push_fields_table(state, result);
}

void push_field_actor_loader_visuals_metadata(
    lua_State* state, const producer::FieldActorLoaderVisualsResult& result) {
    push_fields_table(state, result);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
