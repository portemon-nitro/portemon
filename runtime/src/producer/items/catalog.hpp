// Checked item catalog normalization for the closed hgss.items operation.
// Mirrors romdump/src/digest/items/ItemCatalogCompiler.lua: 34-byte item_data
// rows become semantic item records (pockets, party use, held behavior and
// throw facts) joined with the six display-text banks, all selected through
// Lua-owned config. Emitted LiteralValue shapes must stay deep-equal to the
// Lua oracle; the current ItemAssetSchema reader is the contract owner.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/producer/ui/raster.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::producer::items {

struct ItemMemberLists final {
    std::span<const std::span<const std::byte>> item_data;
    std::span<const std::span<const std::byte>> messages;
};

[[nodiscard]] Result<LiteralValue> assemble_catalog(const ItemsOperation& operation,
                                                    const ItemMemberLists& members);

[[nodiscard]] Result<LiteralValue> assemble_provenance(const ItemsOperation& operation,
                                                       std::string_view rom_sha1);

struct ItemIconsResult final {
    LiteralValue manifest;
    raster::Image image;
};

// Mirrors the oracle ItemPresentationCompiler: selector-sorted selections,
// shared graphics deduplicated by pixel blob, one deterministic grid atlas.
[[nodiscard]] Result<ItemIconsResult>
assemble_icons(const ItemsOperation& operation,
               std::span<const std::span<const std::byte>> icon_members);

} // namespace portemon::runtime::producer::items
