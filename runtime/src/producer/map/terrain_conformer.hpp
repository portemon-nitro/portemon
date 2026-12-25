// Terrain boundary conformance: splits boundary edges at collinear
// breakpoints owned by touching batches so neither side rasterises a
// differently segmented span.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/nitro/gx/gx.hpp"

#include <span>

namespace portemon::runtime::producer::map {

// Repairs T-junctions across the given draw geometries in place. Each
// geometry's positions must already be in the shared draw space; inserted
// vertices interpolate the split edge's attributes and keep its color source.
[[nodiscard]] Result<std::monostate>
conform_terrain_boundaries(std::span<nitro::gx::Geometry* const> batches);

} // namespace portemon::runtime::producer::map
