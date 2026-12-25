// Mon producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_mon_indexed_portrait_metadata(lua_State* state,
                                        const producer::MonIndexedPortraitResult& indexed) {
    lua_createtable(state, 0, 5);
    const int result = lua_gettop(state);
    set_field(state, result, "archiveId", static_cast<std::int64_t>(indexed.archive_id));
    set_field(state, result, "characterMemberId",
              static_cast<std::int64_t>(indexed.character_member_id));
    set_field(state, result, "paletteMemberId",
              static_cast<std::int64_t>(indexed.palette_member_id));
    lua_createtable(state, lua_array_length(indexed.frames.size()), 0);
    for (std::size_t index = 0; index < indexed.frames.size(); ++index) {
        lua_pushlstring(state, indexed.frames[index].data(), indexed.frames[index].size());
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "frames");
    lua_createtable(state, lua_array_length(indexed.palette.size()), 0);
    for (std::size_t index = 0; index < indexed.palette.size(); ++index) {
        const producer::MonIndexedPortraitColorResult& color = indexed.palette[index];
        lua_createtable(state, 0, 4);
        set_field(state, -1, "r", static_cast<std::int64_t>(color.r));
        set_field(state, -1, "g", static_cast<std::int64_t>(color.g));
        set_field(state, -1, "b", static_cast<std::int64_t>(color.b));
        set_field(state, -1, "a", static_cast<std::int64_t>(color.a));
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "palette");
    return;
}

void push_mon_layout_metadata(lua_State* state, const producer::MonLayoutResult& layout) {
    lua_createtable(state, 0, 6);
    const int result = lua_gettop(state);
    push_id_sequence(state, layout.icon_page_ids);
    lua_setfield(state, result, "iconPageIds");
    push_id_sequence(state, layout.portrait_page_ids);
    lua_setfield(state, result, "portraitPageIds");
    const auto push_markers = [state, result](const char* name,
                                              const std::vector<std::string>& markers) {
        lua_createtable(state, lua_array_length(markers.size()), 0);
        for (std::size_t index = 0; index < markers.size(); ++index) {
            lua_pushstring(state, markers[index].c_str());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, name);
    };
    push_markers("iconPageMarkers", layout.icon_page_markers);
    push_markers("portraitPageMarkers", layout.portrait_page_markers);
    const auto push_combos = [state, result](const char* name, bool portraits,
                                             const producer::MonLayoutResult& layout_result) {
        lua_createtable(state, 0, 0);
        const int pages = lua_gettop(state);
        std::size_t page_position = 0;
        for (const auto& plan : layout_result.page_plans) {
            if (plan.portraits != portraits)
                continue;
            lua_createtable(state, lua_array_length(plan.combos.size()), 0);
            for (std::size_t index = 0; index < plan.combos.size(); ++index) {
                const auto& combo = plan.combos[index];
                lua_createtable(state, 0, 3);
                if (portraits) {
                    set_field(state, -1, "archiveId",
                              static_cast<std::int64_t>(combo.other ? 1 : 0));
                    set_field(state, -1, "characterMemberId",
                              static_cast<std::int64_t>(combo.character_member_id));
                    set_field(state, -1, "paletteMemberId",
                              static_cast<std::int64_t>(combo.palette_member_id));
                } else {
                    set_field(state, -1, "naix", static_cast<std::int64_t>(combo.naix));
                    set_field(state, -1, "palette", static_cast<std::int64_t>(combo.palette));
                }
                lua_createtable(state, lua_array_length(combo.selectors.size()), 0);
                for (std::size_t selector_index = 0; selector_index < combo.selectors.size();
                     ++selector_index) {
                    lua_pushstring(state, combo.selectors[selector_index].c_str());
                    lua_rawseti(state, -2, lua_array_index(selector_index));
                }
                lua_setfield(state, -2, "selectors");
                lua_rawseti(state, -2, lua_array_index(index));
            }
            lua_rawseti(state, pages, lua_array_index(page_position));
            ++page_position;
        }
        lua_setfield(state, result, name);
    };
    push_combos("iconPageCombos", false, layout);
    push_combos("portraitPageCombos", true, layout);
    return;
}

void push_mon_page_pack_metadata(lua_State* state, const producer::MonPagePackResult& pack) {
    lua_createtable(state, 0, 5);
    const int result = lua_gettop(state);
    set_field(state, result, "pageId", static_cast<std::int64_t>(pack.page_id));
    set_field(state, result, "width", static_cast<std::int64_t>(pack.width));
    set_field(state, result, "height", static_cast<std::int64_t>(pack.height));
    set_field(state, result, "portraits", static_cast<bool>(pack.portraits));
    set_field(state, result, "paletteCount", static_cast<std::int64_t>(pack.palette_count));
    return;
}

void push_mon_icon_visual_metadata(lua_State* state, const producer::MonIconVisualResult& visual) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    set_field(state, result, "naix", static_cast<std::int64_t>(visual.naix));
    set_field(state, result, "palette", static_cast<std::int64_t>(visual.palette));
    lua_createtable(state, lua_array_length(visual.frame_pixels.size()), 0);
    for (std::size_t index = 0; index < visual.frame_pixels.size(); ++index) {
        lua_pushlstring(state, visual.frame_pixels[index].data(),
                        visual.frame_pixels[index].size());
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "framePixels");
}

void push_mon_catalog_metadata(lua_State* state, const producer::MonCatalogResult& catalog) {
    lua_createtable(state, 0, 2);
    const int result = lua_gettop(state);
    set_field(state, result, "catalogHash", catalog.catalog_digest);
    lua_createtable(state, lua_array_length(catalog.species.size()), 0);
    for (std::size_t index = 0; index < catalog.species.size(); ++index) {
        const producer::MonCatalogSpecies& species = catalog.species[index];
        lua_createtable(state, 0, 4);
        set_field(state, -1, "key", species.key);
        set_field(state, -1, "nativeId", static_cast<std::int64_t>(species.native_id));
        set_field(state, -1, "genderRatio", static_cast<std::int64_t>(species.gender_ratio));
        push_id_sequence(state, species.form_ids);
        lua_setfield(state, -2, "formIds");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "species");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
