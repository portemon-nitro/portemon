// Follower-interactions producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_follower_interactions_catalog_metadata(
    lua_State* state, const producer::FollowerInteractionsCatalogResult& result) {
    lua_createtable(state, 0, 2);
    const int table = lua_gettop(state);
    push_literal_value(state, result.catalog);
    lua_setfield(state, table, "catalog");
    lua_createtable(state, 0, static_cast<int>(result.name_banks.size()));
    const int banks = lua_gettop(state);
    for (const auto& [bank_id, digest] : result.name_banks) {
        lua_pushlstring(state, digest.data(), digest.size());
        lua_rawseti(state, banks, static_cast<int>(bank_id));
    }
    lua_setfield(state, table, "nameBanks");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
