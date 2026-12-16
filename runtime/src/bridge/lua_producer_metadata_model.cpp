// G3D, pattern and building model producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_g3d_model_metadata(lua_State* state, const producer::G3dModelResult& model) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    push_literal_value(state, model.descriptor);
    lua_setfield(state, result, "descriptor");
    const auto push_paths = [&state, result](const char* field_name,
                                             const std::vector<std::string>& paths) {
        lua_createtable(state, lua_array_length(paths.size()), 0);
        for (std::size_t index = 0; index < paths.size(); ++index) {
            lua_pushlstring(state, paths[index].data(), paths[index].size());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, field_name);
    };
    push_paths("geometryPaths", model.geometry_paths);
    push_paths("texturePaths", model.texture_paths);
    push_string_field(state, result, "modelSha1", model.model_sha1);
    push_string_field(state, result, "modelName", model.model_name);
    lua_createtable(state, lua_array_length(model.clip_sha1s.size()), 0);
    for (std::size_t index = 0; index < model.clip_sha1s.size(); ++index) {
        const auto& hash = model.clip_sha1s[index];
        lua_createtable(state, 0, 2);
        lua_pushinteger(state, static_cast<lua_Integer>(hash.member_id));
        lua_setfield(state, -2, "memberId");
        push_string_field(state, -1, "sha1", hash.sha1);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "clipSha1s");
    if (!model.dropped_clips.empty()) {
        lua_createtable(state, lua_array_length(model.dropped_clips.size()), 0);
        for (std::size_t index = 0; index < model.dropped_clips.size(); ++index) {
            const auto& dropped = model.dropped_clips[index];
            lua_createtable(state, 0, 2);
            push_string_field(state, -1, "id", dropped.id);
            push_string_field(state, -1, "name", dropped.name);
            lua_pushinteger(state, static_cast<lua_Integer>(dropped.frame_count));
            lua_setfield(state, -2, "frameCount");
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, "droppedClips");
    }
    return;
}

void push_pattern_model_metadata(lua_State* state, const producer::PatternModelResult& pattern) {
    lua_createtable(state, 0, 7);
    const int result = lua_gettop(state);
    push_literal_value(state, pattern.descriptor);
    lua_setfield(state, result, "descriptor");
    const auto push_paths = [&state, result](const char* field_name,
                                             const std::vector<std::string>& paths) {
        lua_createtable(state, lua_array_length(paths.size()), 0);
        for (std::size_t index = 0; index < paths.size(); ++index) {
            lua_pushlstring(state, paths[index].data(), paths[index].size());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, field_name);
    };
    push_paths("geometryPaths", pattern.geometry_paths);
    push_paths("texturePaths", pattern.texture_paths);
    push_string_field(state, result, "modelSha1", pattern.model_sha1);
    if (!pattern.texture_pack_sha1.empty())
        push_string_field(state, result, "texturePackSha1", pattern.texture_pack_sha1);
    if (!pattern.selector_pack_sha1.empty())
        push_string_field(state, result, "selectorPackSha1", pattern.selector_pack_sha1);
    lua_pushinteger(state, static_cast<lua_Integer>(pattern.clip_frame_count));
    lua_setfield(state, result, "clipFrameCount");
    return;
}

void push_building_model_metadata(lua_State* state, const producer::BuildingModelResult& building) {
    lua_createtable(state, 0, 5);
    const int result = lua_gettop(state);
    lua_pushinteger(state, static_cast<lua_Integer>(building.texture_pack_member_id));
    lua_setfield(state, result, "texturePackMemberId");
    push_string_field(state, result, "texturePackSha1", building.texture_pack_sha1);
    lua_createtable(state, lua_array_length(building.selections.size()), 0);
    for (std::size_t index = 0; index < building.selections.size(); ++index) {
        const auto& selection = building.selections[index];
        lua_createtable(state, 0, 7);
        lua_pushinteger(state, static_cast<lua_Integer>(selection.model_member_id));
        lua_setfield(state, -2, "modelMemberId");
        push_string_field(state, -1, "identityKey", selection.identity_key);
        push_literal_value(state, selection.descriptor);
        lua_setfield(state, -2, "descriptor");
        lua_createtable(state, lua_array_length(selection.clip_frame_counts.size()), 0);
        for (std::size_t clip_index = 0; clip_index < selection.clip_frame_counts.size();
             ++clip_index) {
            const auto& clip = selection.clip_frame_counts[clip_index];
            lua_createtable(state, 0, 2);
            push_string_field(state, -1, "name", clip.name);
            lua_pushinteger(state, static_cast<lua_Integer>(clip.frame_count));
            lua_setfield(state, -2, "frameCount");
            lua_rawseti(state, -2, lua_array_index(clip_index));
        }
        lua_setfield(state, -2, "clipFrameCounts");
        push_string_field(state, -1, "modelSha1", selection.model_sha1);
        push_string_field(state, -1, "animListSha1", selection.anim_list_sha1);
        lua_createtable(state, lua_array_length(selection.source_hashes.size()), 0);
        for (std::size_t hash_index = 0; hash_index < selection.source_hashes.size();
             ++hash_index) {
            const auto& hash = selection.source_hashes[hash_index];
            lua_createtable(state, 0, 2);
            lua_pushinteger(state, static_cast<lua_Integer>(hash.member_id));
            lua_setfield(state, -2, "memberId");
            push_string_field(state, -1, "sha1", hash.sha1);
            lua_rawseti(state, -2, lua_array_index(hash_index));
        }
        lua_setfield(state, -2, "sourceHashes");
        lua_createtable(state, lua_array_length(selection.placement_indices.size()), 0);
        for (std::size_t placement_index = 0; placement_index < selection.placement_indices.size();
             ++placement_index) {
            lua_pushinteger(state,
                            static_cast<lua_Integer>(selection.placement_indices[placement_index]));
            lua_rawseti(state, -2, lua_array_index(placement_index));
        }
        lua_setfield(state, -2, "placementIndices");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "selections");
    const auto push_paths = [&state, result](const char* field_name,
                                             const std::vector<std::string>& paths) {
        lua_createtable(state, lua_array_length(paths.size()), 0);
        for (std::size_t index = 0; index < paths.size(); ++index) {
            lua_pushlstring(state, paths[index].data(), paths[index].size());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, field_name);
    };
    push_paths("geometryPaths", building.geometry_paths);
    push_paths("texturePaths", building.texture_paths);
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
