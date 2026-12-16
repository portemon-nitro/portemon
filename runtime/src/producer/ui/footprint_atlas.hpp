// Species footprint atlas assembly for the closed
// hgss.mon_footprint_atlas operation. The stored footprint graphic
// keeps its two 8x16 halves swapped (tiles 4,5,0,1 as a 2x2 block);
// the atlas packs one 16x16 footprint per species in the supplied
// dex order on a fixed-column canvas, bank-0 palette from member 0.
// Ordering and species identity come only from the typed
// PokedexResult/MonCatalogResult dependencies resolved by the exec
// arm; this owner performs format decoding and packing only.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::producer::footprint_atlas {

[[nodiscard]] Result<raster::Image>
render_atlas(std::span<const std::vector<std::byte>> members,
             const std::vector<std::uint32_t>& ordered_native_ids, std::uint32_t cols,
             std::uint32_t member_base);

} // namespace portemon::runtime::producer::footprint_atlas
