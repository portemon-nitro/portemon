// Audio snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <limits>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::AudioCatalogResult> decode_audio_catalog(const Json& value) {
    if (!exact_fields(value, {"type", "marker"}) || !value.at("marker").is_string() ||
        value.at("marker").get<std::string>().empty())
        return Result<producer::AudioCatalogResult>::failure(
            malformed("snapshot audio-catalog result is invalid"));
    return Result<producer::AudioCatalogResult>::success(
        producer::AudioCatalogResult{value.at("marker").get<std::string>()});
}

Result<producer::AudioSummaryResult> decode_audio_summary(const Json& value) {
    if (!exact_fields(value, {"type", "marker", "coveredBankIds"}) ||
        !value.at("marker").is_string() || value.at("marker").get<std::string>().empty() ||
        !value.at("coveredBankIds").is_array())
        return Result<producer::AudioSummaryResult>::failure(
            malformed("snapshot audio-summary result is invalid"));
    producer::AudioSummaryResult summary;
    summary.marker = value.at("marker").get<std::string>();
    for (const Json& id_value : value.at("coveredBankIds")) {
        std::uint64_t id = 0;
        if (!exact_unsigned(id_value, std::numeric_limits<std::uint32_t>::max(), id))
            return Result<producer::AudioSummaryResult>::failure(
                malformed("snapshot audio-summary bank ID is invalid"));
        summary.covered_bank_ids.push_back(static_cast<std::uint32_t>(id));
    }
    if (!std::is_sorted(summary.covered_bank_ids.begin(), summary.covered_bank_ids.end()) ||
        std::adjacent_find(summary.covered_bank_ids.begin(), summary.covered_bank_ids.end()) !=
            summary.covered_bank_ids.end())
        return Result<producer::AudioSummaryResult>::failure(
            malformed("snapshot audio-summary bank roster is invalid"));
    return Result<producer::AudioSummaryResult>::success(std::move(summary));
}

Json json_audio_catalog(const producer::AudioCatalogResult& catalog) {
    return Json{{"type", "audio_catalog"}, {"marker", catalog.marker}};
}

Json json_audio_summary(const producer::AudioSummaryResult& summary) {
    Json bank_ids = Json::array();
    for (const std::uint32_t id : summary.covered_bank_ids)
        bank_ids.push_back(id);
    return Json{{"type", "audio_summary"},
                {"marker", summary.marker},
                {"coveredBankIds", std::move(bank_ids)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
