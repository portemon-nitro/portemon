// Catalog-resource snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::G2dCatalogResourceResult> decode_g2d_catalog_resource(const Json& value) {
    const auto fail = []() {
        return Result<producer::G2dCatalogResourceResult>::failure(
            malformed("snapshot catalog-resource result is invalid"));
    };
    if (!exact_fields(value,
                      {"type", "kind", "contentIdentity", "format", "geometry", "payload"}) ||
        !value.at("kind").is_string() || !value.at("contentIdentity").is_string() ||
        !value.at("format").is_string())
        return fail();
    producer::G2dCatalogResourceResult result;
    result.kind = value.at("kind").get<std::string>();
    result.content_identity = value.at("contentIdentity").get<std::string>();
    result.format = value.at("format").get<std::string>();
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("geometry"), result.geometry, 0U, budget) ||
        !decode_literal_value(value.at("payload"), result.payload, 0U, budget))
        return fail();
    return Result<producer::G2dCatalogResourceResult>::success(std::move(result));
}

Result<producer::G2dCatalogResourcesResult> decode_g2d_catalog_resources(const Json& value) {
    const auto fail = []() {
        return Result<producer::G2dCatalogResourcesResult>::failure(
            malformed("snapshot catalog-resources result is invalid"));
    };
    if (!exact_fields(value, {"type", "resources"}) || !value.at("resources").is_array() ||
        value.at("resources").empty() || value.at("resources").size() > 512U)
        return fail();
    producer::G2dCatalogResourcesResult result;
    for (const Json& entry : value.at("resources")) {
        if (!exact_fields(entry,
                          {"key", "kind", "contentIdentity", "format", "geometry", "payload"}) ||
            !entry.at("key").is_string() || !entry.at("kind").is_string() ||
            !entry.at("contentIdentity").is_string() || !entry.at("format").is_string())
            return fail();
        producer::G2dCatalogResourceEntryResult decoded;
        decoded.key = entry.at("key").get<std::string>();
        decoded.kind = entry.at("kind").get<std::string>();
        decoded.content_identity = entry.at("contentIdentity").get<std::string>();
        decoded.format = entry.at("format").get<std::string>();
        std::size_t budget = 1048576U;
        if (!decode_literal_value(entry.at("geometry"), decoded.geometry, 0U, budget) ||
            !decode_literal_value(entry.at("payload"), decoded.payload, 0U, budget))
            return fail();
        result.resources.push_back(std::move(decoded));
    }
    return Result<producer::G2dCatalogResourcesResult>::success(std::move(result));
}

Json json_g2d_catalog_resources(const producer::G2dCatalogResourcesResult& result) {
    Json resources = Json::array();
    for (const producer::G2dCatalogResourceEntryResult& entry : result.resources) {
        resources.push_back(Json{{"key", entry.key},
                                 {"kind", entry.kind},
                                 {"contentIdentity", entry.content_identity},
                                 {"format", entry.format},
                                 {"geometry", json_literal_value(entry.geometry, 0U)},
                                 {"payload", json_literal_value(entry.payload, 0U)}});
    }
    return Json{{"type", "g2d_catalog_resources"}, {"resources", std::move(resources)}};
}

Json json_g2d_catalog_resource(const producer::G2dCatalogResourceResult& result) {
    return Json{{"type", "g2d_catalog_resource"},
                {"kind", result.kind},
                {"contentIdentity", result.content_identity},
                {"format", result.format},
                {"geometry", json_literal_value(result.geometry, 0U)},
                {"payload", json_literal_value(result.payload, 0U)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
