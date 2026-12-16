// Catalog-resource producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_g2d_catalog_resource_metadata(lua_State* state,
                                        const producer::G2dCatalogResourceResult& result) {
    lua_createtable(state, 0, 5);
    const int table = lua_gettop(state);
    lua_pushlstring(state, result.kind.data(), result.kind.size());
    lua_setfield(state, table, "kind");
    lua_pushlstring(state, result.content_identity.data(), result.content_identity.size());
    lua_setfield(state, table, "contentIdentity");
    lua_pushlstring(state, result.format.data(), result.format.size());
    lua_setfield(state, table, "format");
    push_literal_value(state, result.geometry);
    lua_setfield(state, table, "geometry");
    push_literal_value(state, result.payload);
    lua_setfield(state, table, "payload");
}

void push_g2d_catalog_resources_metadata(lua_State* state,
                                         const producer::G2dCatalogResourcesResult& result) {
    lua_createtable(state, 0, 1);
    const int table = lua_gettop(state);
    lua_createtable(state, static_cast<int>(result.resources.size()), 0);
    const int resources_table = lua_gettop(state);
    for (std::size_t index = 0; index < result.resources.size(); ++index) {
        const producer::G2dCatalogResourceEntryResult& entry = result.resources[index];
        lua_createtable(state, 0, 6);
        const int entry_table = lua_gettop(state);
        lua_pushlstring(state, entry.key.data(), entry.key.size());
        lua_setfield(state, entry_table, "key");
        lua_pushlstring(state, entry.kind.data(), entry.kind.size());
        lua_setfield(state, entry_table, "kind");
        lua_pushlstring(state, entry.content_identity.data(), entry.content_identity.size());
        lua_setfield(state, entry_table, "contentIdentity");
        lua_pushlstring(state, entry.format.data(), entry.format.size());
        lua_setfield(state, entry_table, "format");
        push_literal_value(state, entry.geometry);
        lua_setfield(state, entry_table, "geometry");
        push_literal_value(state, entry.payload);
        lua_setfield(state, entry_table, "payload");
        lua_rawseti(state, resources_table, lua_array_index(index));
    }
    lua_setfield(state, table, "resources");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
