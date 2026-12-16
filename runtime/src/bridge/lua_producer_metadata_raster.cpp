// Raster producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_raster_compose_metadata(lua_State* state, const producer::RasterComposeResult& compose) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", compose.path);
    lua_pushinteger(state, static_cast<lua_Integer>(compose.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(compose.height));
    lua_setfield(state, result, "height");
    return;
}

void push_raster_pack_metadata(lua_State* state, const producer::RasterPackResult& pack) {
    lua_createtable(state, 0, 4);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", pack.path);
    lua_pushinteger(state, static_cast<lua_Integer>(pack.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(pack.height));
    lua_setfield(state, result, "height");
    lua_createtable(state, lua_array_length(pack.frames.size()), 0);
    for (std::size_t index = 0; index < pack.frames.size(); ++index) {
        const auto& frame = pack.frames[index];
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(frame.x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(frame.y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(frame.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(frame.height));
        lua_setfield(state, -2, "height");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "frames");
    return;
}

void push_raster_metrics_metadata(lua_State* state, const producer::RasterMetricsResult& metrics) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(metrics.image_sizes.size()), 0);
    for (std::size_t index = 0; index < metrics.image_sizes.size(); ++index) {
        lua_createtable(state, 0, 2);
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.image_sizes[index].width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.image_sizes[index].height));
        lua_setfield(state, -2, "height");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "imageSizes");
    if (metrics.opaque_bounds) {
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.opaque_bounds->x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.opaque_bounds->y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.opaque_bounds->width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.opaque_bounds->height));
        lua_setfield(state, -2, "height");
        lua_setfield(state, result, "opaqueBounds");
    }
    lua_createtable(state, lua_array_length(metrics.bottom_edge_colors.size()), 0);
    for (std::size_t index = 0; index < metrics.bottom_edge_colors.size(); ++index) {
        lua_createtable(state, 0, 3);
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.bottom_edge_colors[index].r));
        lua_setfield(state, -2, "r");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.bottom_edge_colors[index].g));
        lua_setfield(state, -2, "g");
        lua_pushinteger(state, static_cast<lua_Integer>(metrics.bottom_edge_colors[index].b));
        lua_setfield(state, -2, "b");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "bottomEdgeColors");
    return;
}

void push_raster_indexed_highlights_metadata(
    lua_State* state, const producer::RasterIndexedHighlightsResult& highlights) {
    lua_createtable(state, 0, 2);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(highlights.highlights.size()), 0);
    for (std::size_t index = 0; index < highlights.highlights.size(); ++index) {
        const auto& highlight = highlights.highlights[index];
        lua_createtable(state, 0, 5);
        lua_pushinteger(state, static_cast<lua_Integer>(highlight.x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(highlight.y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(highlight.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(highlight.height));
        lua_setfield(state, -2, "height");
        lua_createtable(state, lua_array_length(highlight.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < highlight.frames.size(); ++frame_index) {
            const auto& frame = highlight.frames[frame_index];
            lua_createtable(state, 0, 3);
            push_string_field(state, -1, "path", frame.path);
            lua_pushinteger(state, static_cast<lua_Integer>(frame.width));
            lua_setfield(state, -2, "width");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.height));
            lua_setfield(state, -2, "height");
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
        lua_pushinteger(state, static_cast<lua_Integer>(mask.x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(mask.y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(mask.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(mask.height));
        lua_setfield(state, -2, "height");
        lua_createtable(state, lua_array_length(mask.rows.size()), 0);
        for (std::size_t row_index = 0; row_index < mask.rows.size(); ++row_index) {
            lua_pushlstring(state, mask.rows[row_index].data(), mask.rows[row_index].size());
            lua_rawseti(state, -2, lua_array_index(row_index));
        }
        lua_setfield(state, -2, "rows");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "hitMasks");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
