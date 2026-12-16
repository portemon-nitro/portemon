// Audio producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_audio_catalog_metadata(lua_State* state, const producer::AudioCatalogResult& catalog) {
    lua_createtable(state, 0, 1);
    push_string_field(state, -1, "marker", catalog.marker);
    return;
}

void push_audio_summary_metadata(lua_State* state, const producer::AudioSummaryResult& summary) {
    lua_createtable(state, 0, 2);
    const int result = lua_gettop(state);
    push_string_field(state, result, "marker", summary.marker);
    push_id_sequence(state, summary.covered_bank_ids);
    lua_setfield(state, result, "coveredBankIds");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
