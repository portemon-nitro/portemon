// Follower-interactions snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::FollowerInteractionsCatalogResult>
decode_follower_interactions_catalog(const Json& value) {
    const auto fail = []() {
        return Result<producer::FollowerInteractionsCatalogResult>::failure(
            malformed("snapshot follower-interactions catalog result is invalid"));
    };
    if (!exact_fields(value, {"type", "catalog", "nameBanks"}))
        return fail();
    producer::FollowerInteractionsCatalogResult result;
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("catalog"), result.catalog, 0U, budget))
        return fail();
    const Json& banks = value.at("nameBanks");
    if (!banks.is_array())
        return fail();
    for (const Json& entry : banks) {
        if (!entry.is_array() || entry.size() != 2U || !entry[0].is_number_unsigned() ||
            !entry[1].is_string())
            return fail();
        const std::uint32_t bank_id = entry[0].get<std::uint32_t>();
        if (!result.name_banks.empty() && result.name_banks.back().first >= bank_id)
            return fail();
        result.name_banks.push_back({bank_id, entry[1].get<std::string>()});
    }
    return Result<producer::FollowerInteractionsCatalogResult>::success(std::move(result));
}

Json json_follower_interactions_catalog(const producer::FollowerInteractionsCatalogResult& result) {
    Json banks = Json::array();
    for (const auto& [bank_id, digest] : result.name_banks)
        banks.push_back(Json::array({bank_id, digest}));
    return Json{{"type", "follower_interactions_catalog"},
                {"catalog", json_literal_value(result.catalog, 0U)},
                {"nameBanks", std::move(banks)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
