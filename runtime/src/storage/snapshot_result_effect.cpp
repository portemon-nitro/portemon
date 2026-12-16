// Battle-effect snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::BattleEffectResult> decode_battle_effect(const Json& value) {
    const auto fail = []() {
        return Result<producer::BattleEffectResult>::failure(
            malformed("snapshot battle-effect result is invalid"));
    };
    if (!exact_fields(value, {"type", "effectKey", "record", "payloads", "paths"}) ||
        !value.at("effectKey").is_string() || !value.at("paths").is_array())
        return fail();
    producer::BattleEffectResult result;
    result.effect_key = value.at("effectKey").get<std::string>();
    for (const Json& path : value.at("paths")) {
        if (!path.is_string())
            return fail();
        result.paths.push_back(path.get<std::string>());
    }
    std::size_t budget = 16777216U;
    if (!decode_literal_value(value.at("record"), result.record, 0U, budget) ||
        !decode_literal_value(value.at("payloads"), result.payloads, 0U, budget))
        return fail();
    return Result<producer::BattleEffectResult>::success(std::move(result));
}

Json json_battle_effect(const producer::BattleEffectResult& result) {
    Json paths = Json::array();
    for (const std::string& path : result.paths)
        paths.push_back(path);
    return Json{{"type", "battle_effect"},
                {"effectKey", result.effect_key},
                {"record", json_literal_value(result.record, 0U)},
                {"payloads", json_literal_value(result.payloads, 0U)},
                {"paths", std::move(paths)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
