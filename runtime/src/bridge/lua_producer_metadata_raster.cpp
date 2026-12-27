// Raster producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

namespace portemon::runtime::bridge::lua_producer_detail {

void push_raster_compose_metadata(lua_State* state, const producer::RasterComposeResult& compose) {
    push_fields_table(state, compose);
}

void push_raster_pack_metadata(lua_State* state, const producer::RasterPackResult& pack) {
    push_fields_table(state, pack);
}

void push_raster_metrics_metadata(lua_State* state, const producer::RasterMetricsResult& metrics) {
    push_fields_table(state, metrics);
}

void push_raster_indexed_highlights_metadata(
    lua_State* state, const producer::RasterIndexedHighlightsResult& highlights) {
    lua_createtable(state, 0, 2);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(highlights.highlights.size()), 0);
    for (std::size_t index = 0; index < highlights.highlights.size(); ++index) {
        const auto& highlight = highlights.highlights[index];
        lua_createtable(state, 0, 5);
        set_field(state, -1, "x", static_cast<std::int64_t>(highlight.x));
        set_field(state, -1, "y", static_cast<std::int64_t>(highlight.y));
        set_field(state, -1, "width", static_cast<std::int64_t>(highlight.width));
        set_field(state, -1, "height", static_cast<std::int64_t>(highlight.height));
        lua_createtable(state, lua_array_length(highlight.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < highlight.frames.size(); ++frame_index) {
            const auto& frame = highlight.frames[frame_index];
            lua_createtable(state, 0, 3);
            set_field(state, -1, "path", frame.path);
            set_field(state, -1, "width", static_cast<std::int64_t>(frame.width));
            set_field(state, -1, "height", static_cast<std::int64_t>(frame.height));
            lua_rawseti(state, -2, lua_array_index(frame_index));
        }
        lua_setfield(state, -2, "frames");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "highlights");
    lua_createtable(state, lua_array_length(highlights.hit_masks.size()), 0);
    for (std::size_t index = 0; index < highlights.hit_masks.size(); ++index) {
        const auto& mask = highlights.hit_masks[index];
        lua_createtable(state, 0, 5);
        set_field(state, -1, "x", static_cast<std::int64_t>(mask.x));
        set_field(state, -1, "y", static_cast<std::int64_t>(mask.y));
        set_field(state, -1, "width", static_cast<std::int64_t>(mask.width));
        set_field(state, -1, "height", static_cast<std::int64_t>(mask.height));
        lua_createtable(state, lua_array_length(mask.rows.size()), 0);
        for (std::size_t row_index = 0; row_index < mask.rows.size(); ++row_index) {
            lua_pushlstring(state, mask.rows[row_index].data(), mask.rows[row_index].size());
            lua_rawseti(state, -2, lua_array_index(row_index));
        }
        lua_setfield(state, -2, "rows");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "hitMasks");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
