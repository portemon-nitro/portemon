// Catalog-resource producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_g2d_catalog_resources_metadata(lua_State* state,
                                         const producer::G2dCatalogResourcesResult& result) {
    push_fields_table(state, result);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
