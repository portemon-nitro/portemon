// G3D, pattern and building model snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <set>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::G3dModelResult> decode_g3d_model(const Json& value) {
    if (!exact_fields(value, {"type", "descriptor", "geometryPaths", "texturePaths", "droppedClips",
                              "modelSha1", "modelName", "clipSha1s"}) ||
        !value.at("modelName").is_string() || !value.at("modelSha1").is_string() ||
        value.at("modelSha1").get<std::string>().size() != 40U ||
        !value.at("clipSha1s").is_array() || value.at("clipSha1s").size() > 64U ||
        !value.at("droppedClips").is_array() || value.at("droppedClips").size() > 64U ||
        !value.at("geometryPaths").is_array() || !value.at("texturePaths").is_array() ||
        value.at("geometryPaths").empty() || value.at("geometryPaths").size() > 4096U ||
        value.at("texturePaths").size() > 4096U)
        return Result<producer::G3dModelResult>::failure(
            malformed("snapshot g3d-model result is invalid"));
    producer::G3dModelResult result;
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("descriptor"), result.descriptor, 0U, budget))
        return Result<producer::G3dModelResult>::failure(
            malformed("snapshot g3d-model descriptor is invalid"));
    const auto read_paths = [&value](const char* role, std::vector<std::string>& paths) {
        std::set<std::string> seen;
        for (const Json& item : value.at(role)) {
            if (!item.is_string() || item.get<std::string>().empty() ||
                !seen.insert(item.get<std::string>()).second)
                return false;
            paths.push_back(item.get<std::string>());
        }
        return true;
    };
    if (!read_paths("geometryPaths", result.geometry_paths) ||
        !read_paths("texturePaths", result.texture_paths))
        return Result<producer::G3dModelResult>::failure(
            malformed("snapshot g3d-model bank paths are invalid"));
    {
        std::set<std::string> dropped_ids;
        for (const Json& item : value.at("droppedClips")) {
            if (!exact_fields(item, {"id", "name", "frameCount"}) || !item.at("id").is_string() ||
                !item.at("name").is_string() || item.at("id").get<std::string>().empty() ||
                item.at("name").get<std::string>().empty() ||
                !dropped_ids.insert(item.at("id").get<std::string>()).second)
                return Result<producer::G3dModelResult>::failure(
                    malformed("snapshot g3d-model dropped clips are invalid"));
            producer::G3dModelDroppedClip dropped{item.at("id").get<std::string>(),
                                                  item.at("name").get<std::string>(), 0U};
            if (!read_u32(item.at("frameCount"), dropped.frame_count) || dropped.frame_count == 0U)
                return Result<producer::G3dModelResult>::failure(
                    malformed("snapshot g3d-model dropped clips are invalid"));
            result.dropped_clips.push_back(std::move(dropped));
        }
    }
    result.model_sha1 = value.at("modelSha1").get<std::string>();
    result.model_name = value.at("modelName").get<std::string>();
    for (const Json& item : value.at("clipSha1s")) {
        if (!exact_fields(item, {"memberId", "sha1"}) || !item.at("sha1").is_string() ||
            item.at("sha1").get<std::string>().size() != 40U)
            return Result<producer::G3dModelResult>::failure(
                malformed("snapshot g3d-model clip hashes are invalid"));
        producer::G3dModelClipHash hash;
        if (!read_u32(item.at("memberId"), hash.member_id))
            return Result<producer::G3dModelResult>::failure(
                malformed("snapshot g3d-model clip hashes are invalid"));
        hash.sha1 = item.at("sha1").get<std::string>();
        result.clip_sha1s.push_back(std::move(hash));
    }
    return Result<producer::G3dModelResult>::success(std::move(result));
}
Result<producer::PatternModelResult> decode_pattern_model(const Json& value) {
    if (!exact_fields(value, {"type", "descriptor", "geometryPaths", "texturePaths", "modelSha1",
                              "texturePackSha1", "selectorPackSha1", "clipFrameCount"}) ||
        !value.at("geometryPaths").is_array() || !value.at("texturePaths").is_array() ||
        value.at("geometryPaths").empty() || value.at("geometryPaths").size() > 4096U ||
        value.at("texturePaths").size() > 4096U || !value.at("modelSha1").is_string() ||
        value.at("modelSha1").get<std::string>().size() != 40U ||
        !value.at("texturePackSha1").is_string() || !value.at("selectorPackSha1").is_string())
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model result is invalid"));
    producer::PatternModelResult result;
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("descriptor"), result.descriptor, 0U, budget))
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model descriptor is invalid"));
    const auto read_paths = [&value](const char* role, std::vector<std::string>& paths) {
        std::set<std::string> seen;
        for (const Json& item : value.at(role)) {
            if (!item.is_string() || item.get<std::string>().empty() ||
                !seen.insert(item.get<std::string>()).second)
                return false;
            paths.push_back(item.get<std::string>());
        }
        return true;
    };
    if (!read_paths("geometryPaths", result.geometry_paths) ||
        !read_paths("texturePaths", result.texture_paths))
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model bank paths are invalid"));
    result.model_sha1 = value.at("modelSha1").get<std::string>();
    result.texture_pack_sha1 = value.at("texturePackSha1").get<std::string>();
    result.selector_pack_sha1 = value.at("selectorPackSha1").get<std::string>();
    if (!result.texture_pack_sha1.empty() && result.texture_pack_sha1.size() != 40U)
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model result is invalid"));
    if (!result.selector_pack_sha1.empty() && result.selector_pack_sha1.size() != 40U)
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model result is invalid"));
    if (!read_u32(value.at("clipFrameCount"), result.clip_frame_count) ||
        result.clip_frame_count == 0U || result.clip_frame_count > 65535U)
        return Result<producer::PatternModelResult>::failure(
            malformed("snapshot pattern-model result is invalid"));
    return Result<producer::PatternModelResult>::success(std::move(result));
}
Result<producer::BuildingModelResult> decode_building_model(const Json& value) {
    if (!exact_fields(value, {"type", "selections", "texturePackMemberId", "texturePackSha1",
                              "geometryPaths", "texturePaths"}) ||
        !value.at("selections").is_array() || value.at("selections").empty() ||
        value.at("selections").size() > 64U || !value.at("geometryPaths").is_array() ||
        !value.at("texturePaths").is_array() || value.at("geometryPaths").size() > 4096U ||
        value.at("texturePaths").size() > 4096U || !value.at("texturePackSha1").is_string() ||
        value.at("texturePackSha1").get<std::string>().size() != 40U)
        return Result<producer::BuildingModelResult>::failure(
            malformed("snapshot building-model result is invalid"));
    producer::BuildingModelResult result;
    if (!read_u32(value.at("texturePackMemberId"), result.texture_pack_member_id))
        return Result<producer::BuildingModelResult>::failure(
            malformed("snapshot building-model result is invalid"));
    result.texture_pack_sha1 = value.at("texturePackSha1").get<std::string>();
    std::size_t budget = 1048576U;
    std::set<std::uint32_t> seen_members;
    for (const Json& item : value.at("selections")) {
        if (!exact_fields(item,
                          {"modelMemberId", "identityKey", "descriptor", "clipFrameCounts",
                           "modelSha1", "animListSha1", "placementIndices", "sourceHashes"}) ||
            !item.at("sourceHashes").is_array() || item.at("sourceHashes").size() < 3U ||
            item.at("sourceHashes").size() > 68U || !item.at("identityKey").is_string() ||
            item.at("identityKey").get<std::string>().empty() ||
            !item.at("clipFrameCounts").is_array() || !item.at("modelSha1").is_string() ||
            item.at("modelSha1").get<std::string>().size() != 40U ||
            !item.at("animListSha1").is_string() ||
            item.at("animListSha1").get<std::string>().size() != 40U ||
            !item.at("placementIndices").is_array())
            return Result<producer::BuildingModelResult>::failure(
                malformed("snapshot building-model selection is invalid"));
        producer::BuildingSelectionResult selection;
        if (!read_u32(item.at("modelMemberId"), selection.model_member_id) ||
            !seen_members.insert(selection.model_member_id).second)
            return Result<producer::BuildingModelResult>::failure(
                malformed("snapshot building-model selection is invalid"));
        selection.identity_key = item.at("identityKey").get<std::string>();
        if (!decode_literal_value(item.at("descriptor"), selection.descriptor, 0U, budget))
            return Result<producer::BuildingModelResult>::failure(
                malformed("snapshot building-model descriptor is invalid"));
        for (const Json& clip : item.at("clipFrameCounts")) {
            if (!exact_fields(clip, {"name", "frameCount"}) || !clip.at("name").is_string() ||
                clip.at("name").get<std::string>().empty())
                return Result<producer::BuildingModelResult>::failure(
                    malformed("snapshot building-model clip fact is invalid"));
            producer::BuildingClipFrameCountResult fact;
            fact.name = clip.at("name").get<std::string>();
            if (!read_u32(clip.at("frameCount"), fact.frame_count) || fact.frame_count == 0U)
                return Result<producer::BuildingModelResult>::failure(
                    malformed("snapshot building-model clip fact is invalid"));
            selection.clip_frame_counts.push_back(std::move(fact));
        }
        selection.model_sha1 = item.at("modelSha1").get<std::string>();
        selection.anim_list_sha1 = item.at("animListSha1").get<std::string>();
        for (const Json& hash_item : item.at("sourceHashes")) {
            if (!exact_fields(hash_item, {"memberId", "sha1"}) ||
                !hash_item.at("sha1").is_string() ||
                hash_item.at("sha1").get<std::string>().size() != 40U)
                return Result<producer::BuildingModelResult>::failure(
                    malformed("snapshot building-model source hashes are invalid"));
            producer::BuildingSourceHashResult hash;
            if (!read_u32(hash_item.at("memberId"), hash.member_id))
                return Result<producer::BuildingModelResult>::failure(
                    malformed("snapshot building-model source hashes are invalid"));
            hash.sha1 = hash_item.at("sha1").get<std::string>();
            selection.source_hashes.push_back(std::move(hash));
        }
        for (const Json& index : item.at("placementIndices")) {
            std::int64_t placement_index = 0;
            if (!read_i64(index, placement_index) || placement_index < 0)
                return Result<producer::BuildingModelResult>::failure(
                    malformed("snapshot building-model placement is invalid"));
            selection.placement_indices.push_back(placement_index);
        }
        result.selections.push_back(std::move(selection));
    }
    const auto read_paths = [&value](const char* role, std::vector<std::string>& paths) {
        std::set<std::string> seen;
        for (const Json& item : value.at(role)) {
            if (!item.is_string() || item.get<std::string>().empty() ||
                !seen.insert(item.get<std::string>()).second)
                return false;
            paths.push_back(item.get<std::string>());
        }
        return true;
    };
    if (!read_paths("geometryPaths", result.geometry_paths) ||
        !read_paths("texturePaths", result.texture_paths))
        return Result<producer::BuildingModelResult>::failure(
            malformed("snapshot building-model bank paths are invalid"));
    return Result<producer::BuildingModelResult>::success(std::move(result));
}
Json json_g3d_model(const producer::G3dModelResult& model) {
    Json geometry_paths = Json::array();
    for (const std::string& path : model.geometry_paths)
        geometry_paths.push_back(path);
    Json texture_paths = Json::array();
    for (const std::string& path : model.texture_paths)
        texture_paths.push_back(path);
    Json dropped_clips = Json::array();
    for (const producer::G3dModelDroppedClip& dropped : model.dropped_clips)
        dropped_clips.push_back(
            Json{{"id", dropped.id}, {"name", dropped.name}, {"frameCount", dropped.frame_count}});
    Json clip_sha1s = Json::array();
    for (const producer::G3dModelClipHash& hash : model.clip_sha1s)
        clip_sha1s.push_back(Json{{"memberId", hash.member_id}, {"sha1", hash.sha1}});
    return Json{{"type", "g3d_model"},
                {"descriptor", json_literal_value(model.descriptor, 0U)},
                {"geometryPaths", std::move(geometry_paths)},
                {"texturePaths", std::move(texture_paths)},
                {"droppedClips", std::move(dropped_clips)},
                {"modelSha1", model.model_sha1},
                {"modelName", model.model_name},
                {"clipSha1s", std::move(clip_sha1s)}};
}
Json json_pattern_model(const producer::PatternModelResult& pattern) {
    Json geometry_paths = Json::array();
    for (const std::string& path : pattern.geometry_paths)
        geometry_paths.push_back(path);
    Json texture_paths = Json::array();
    for (const std::string& path : pattern.texture_paths)
        texture_paths.push_back(path);
    return Json{{"type", "pattern_model"},
                {"descriptor", json_literal_value(pattern.descriptor, 0U)},
                {"geometryPaths", std::move(geometry_paths)},
                {"texturePaths", std::move(texture_paths)},
                {"modelSha1", pattern.model_sha1},
                {"texturePackSha1", pattern.texture_pack_sha1},
                {"selectorPackSha1", pattern.selector_pack_sha1},
                {"clipFrameCount", pattern.clip_frame_count}};
}
Json json_building_model(const producer::BuildingModelResult& building) {
    Json selections = Json::array();
    for (const producer::BuildingSelectionResult& selection : building.selections) {
        Json clips = Json::array();
        for (const producer::BuildingClipFrameCountResult& clip : selection.clip_frame_counts)
            clips.push_back(Json{{"name", clip.name}, {"frameCount", clip.frame_count}});
        Json placements = Json::array();
        for (const std::int64_t placement : selection.placement_indices)
            placements.push_back(placement);
        Json source_hashes = Json::array();
        for (const producer::BuildingSourceHashResult& hash : selection.source_hashes)
            source_hashes.push_back(Json{{"memberId", hash.member_id}, {"sha1", hash.sha1}});
        selections.push_back(Json{{"modelMemberId", selection.model_member_id},
                                  {"identityKey", selection.identity_key},
                                  {"descriptor", json_literal_value(selection.descriptor, 0U)},
                                  {"clipFrameCounts", std::move(clips)},
                                  {"modelSha1", selection.model_sha1},
                                  {"animListSha1", selection.anim_list_sha1},
                                  {"placementIndices", std::move(placements)},
                                  {"sourceHashes", std::move(source_hashes)}});
    }
    Json geometry_paths = Json::array();
    for (const std::string& path : building.geometry_paths)
        geometry_paths.push_back(path);
    Json texture_paths = Json::array();
    for (const std::string& path : building.texture_paths)
        texture_paths.push_back(path);
    return Json{{"type", "building_model"},
                {"selections", std::move(selections)},
                {"texturePackMemberId", building.texture_pack_member_id},
                {"texturePackSha1", building.texture_pack_sha1},
                {"geometryPaths", std::move(geometry_paths)},
                {"texturePaths", std::move(texture_paths)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
