// Pokemon-care snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::PokemonCareCatalogResult> decode_pokemon_care_catalog(const Json& value) {
    if (!exact_fields(value, {"type", "catalog"}))
        return Result<producer::PokemonCareCatalogResult>::failure(
            malformed("snapshot pokemon-care catalog result is invalid"));
    producer::PokemonCareCatalogResult result;
    std::size_t budget = 1048576U;
    if (!decode_literal_value(value.at("catalog"), result.catalog, 0U, budget))
        return Result<producer::PokemonCareCatalogResult>::failure(
            malformed("snapshot pokemon-care catalog result is invalid"));
    return Result<producer::PokemonCareCatalogResult>::success(std::move(result));
}

Json json_pokemon_care_catalog(const producer::PokemonCareCatalogResult& care) {
    return Json{{"type", "pokemon_care_catalog"},
                {"catalog", json_literal_value(care.catalog, 0U)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
