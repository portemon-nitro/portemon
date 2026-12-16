// Checked map-matrix records consumed by native field-cell compilation.
#pragma once

#include "runtime/src/error.hpp"

#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::map {

struct MatrixCell final {
    std::uint32_t index;
    std::uint32_t x;
    std::uint32_t z;
    std::uint32_t map_header_id;
    std::uint32_t altitude;
    std::uint32_t land_data_member_id;
};

struct MapMatrix final {
    std::uint32_t width;
    std::uint32_t height;
    std::string name;
    bool has_headers;
    bool has_altitudes;
    std::vector<MatrixCell> cells;
};

[[nodiscard]] Result<MapMatrix> decode_map_matrix(std::span<const std::byte> source,
                                                  std::uint32_t default_map_header_id);

} // namespace portemon::runtime::producer::map
