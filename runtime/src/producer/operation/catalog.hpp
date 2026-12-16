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

// nitro.g2d.catalog_resource: decode one member by closed kind into its
// staged payload record, format and geometry, with the SHA-1 of the
// stored member bytes as its content identity. The optional
// normalize_depth (cell kind only) applies the transition cell
// normalization scale for the sibling character depth.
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
    RasterSourceInput resource;
    G2dCatalogKind kind = G2dCatalogKind::palette;
    std::optional<std::uint32_t> normalize_depth;
    // Multi-selection form: `resource` names the whole archive and each
    // selection decodes one member; empty selects the single form.
    std::vector<G2dCatalogSelection> selections;
    // Optional lua payload publishing: each decoded payload also writes
    // at resources_output.directory + key + suffix (single form keyed
    // by resource_key, multi form by selection key).
    std::optional<SelectorIdOutput> resources_output;
    std::optional<std::string> resource_key;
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

struct G2dCatalogResourceResult final {
    std::string kind;
    std::string content_identity;
    std::string format;
    LiteralValue geometry;
    LiteralValue payload;
    friend bool operator==(const G2dCatalogResourceResult&,
                           const G2dCatalogResourceResult&) = default;
};

} // namespace portemon::runtime::producer
