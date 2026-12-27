// Pokemon-care producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_pokemon_care_catalog_metadata(lua_State* state,
                                        const producer::PokemonCareCatalogResult& care) {
    push_fields_table(state, care);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
