// Pokemon-care producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_pokemon_care_catalog_metadata(lua_State* state,
                                        const producer::PokemonCareCatalogResult& care) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    push_literal_value(state, care.catalog);
    lua_setfield(state, result, "catalog");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
