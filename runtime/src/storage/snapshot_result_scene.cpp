// Battle-scene snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::BattleSceneResult> decode_battle_scene(const Json& value) {
    const auto fail = []() {
        return Result<producer::BattleSceneResult>::failure(
            malformed("snapshot battle-scene result is invalid"));
    };
    if (!exact_fields(value, {"type", "sceneKey", "record", "marker", "paths"}) ||
        !value.at("sceneKey").is_string() || !value.at("paths").is_array())
        return fail();
    producer::BattleSceneResult result;
    result.scene_key = value.at("sceneKey").get<std::string>();
    for (const Json& path : value.at("paths")) {
        if (!path.is_string())
            return fail();
        result.paths.push_back(path.get<std::string>());
    }
    std::size_t budget = 4194304U;
    if (!decode_literal_value(value.at("record"), result.record, 0U, budget) ||
        !decode_literal_value(value.at("marker"), result.marker, 0U, budget))
        return fail();
    return Result<producer::BattleSceneResult>::success(std::move(result));
}

Json json_battle_scene(const producer::BattleSceneResult& result) {
    Json paths = Json::array();
    for (const std::string& path : result.paths)
        paths.push_back(path);
    return Json{{"type", "battle_scene"},
                {"sceneKey", result.scene_key},
                {"record", json_literal_value(result.record, 0U)},
                {"marker", json_literal_value(result.marker, 0U)},
                {"paths", std::move(paths)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
