// G2D catalog-resource decode operation inputs and result.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace portemon::runtime::producer {

// Closed catalog-resource kinds: each decodes one resource member and
// names its staged format and geometry. Dispatch is native; the kind
// set is never marshalled from Lua decoder tables.
enum class G2dCatalogKind : std::uint8_t {
    palette,
    texture,
    map,
    cell,
    animation,
    particle,
    trainer_offsets,
    trainer_pairs
};

// nitro.g2d.catalog_resource: decode archive members by closed kind
// into staged payload records, formats and geometry, with the SHA-1 of
// each stored member as its content identity. Selections are required;
// there is no single-resource form.
struct G2dCatalogSelection final {
    std::string key;
    G2dCatalogKind kind = G2dCatalogKind::palette;
    std::uint32_t member_id = 0;
    std::optional<std::uint32_t> normalize_depth;
    // Cell normalization against a sibling texture selection decoded
    // earlier in the same job (its geometry depth supplies the scale).
    std::optional<std::string> normalize_sibling_key;
    // Publish the payload at directory + kind + "/" + contentIdentity
    // instead of directory + key (content-addressed catalog keys).
    bool publish_content_key = false;
    friend bool operator==(const G2dCatalogSelection&, const G2dCatalogSelection&) = default;
};

struct G2dCatalogResourceOperation final {
    // `resource` names the whole archive and each selection decodes
    // one member.
    RasterSourceInput resource;
    std::vector<G2dCatalogSelection> selections;
    // Optional lua payload publishing: each decoded payload also writes
    // at resources_output.directory + selection key + suffix.
    std::optional<SelectorIdOutput> resources_output;
};

struct G2dCatalogResourceEntryResult final {
    std::string key;
    std::string kind;
    std::string content_identity;
    std::string format;
    LiteralValue geometry;
    LiteralValue payload;
    friend bool operator==(const G2dCatalogResourceEntryResult&,
                           const G2dCatalogResourceEntryResult&) = default;
};

struct G2dCatalogResourcesResult final {
    std::vector<G2dCatalogResourceEntryResult> resources;
    friend bool operator==(const G2dCatalogResourcesResult&,
                           const G2dCatalogResourcesResult&) = default;
};

} // namespace portemon::runtime::producer
