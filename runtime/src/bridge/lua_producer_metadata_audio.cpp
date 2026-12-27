// Audio producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_audio_catalog_metadata(lua_State* state, const producer::AudioCatalogResult& catalog) {
    push_fields_table(state, catalog);
}

void push_audio_summary_metadata(lua_State* state, const producer::AudioSummaryResult& summary) {
    push_fields_table(state, summary);
}

} // namespace portemon::runtime::bridge::lua_producer_detail
