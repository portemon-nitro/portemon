// Checked map-matrix records consumed by native field-cell compilation.
#pragma once

#include "runtime/src/error.hpp"

#include <algorithm>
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

// The one representative-cell rule: placeholder cells (land member 0xFFFF)
// lose to any real cell, then the matching cell nearest the pool centroid
// wins (first minimal on ties). Returns nullptr for an empty pool.
template <typename Cell>
const Cell* select_representative_cell_ptr(std::span<const Cell* const> matching) {
    if (matching.empty())
        return nullptr;
    std::vector<const Cell*> usable;
    for (const Cell* cell : matching)
        if (cell->land_data_member_id != 0xffffU)
            usable.push_back(cell);
    const std::span<const Cell* const> pool =
        usable.empty() ? matching : std::span<const Cell* const>(usable.data(), usable.size());
    if (pool.size() == 1U)
        return pool.front();
    double center_x = 0;
    double center_z = 0;
    for (const Cell* cell : pool) {
        center_x += static_cast<double>(cell->x);
        center_z += static_cast<double>(cell->z);
    }
    center_x /= static_cast<double>(pool.size());
    center_z /= static_cast<double>(pool.size());
    const Cell* chosen = pool.front();
    double chosen_distance = 0;
    bool have_distance = false;
    for (const Cell* cell : pool) {
        const double dx = static_cast<double>(cell->x) - center_x;
        const double dz = static_cast<double>(cell->z) - center_z;
        const double distance = dx * dx + dz * dz;
        if (!have_distance || distance < chosen_distance) {
            chosen = cell;
            chosen_distance = distance;
            have_distance = true;
        }
    }
    return chosen;
}

// Representative cell for one map header (headerless matrices match every
// cell, owned by the requesting map at runtime).
[[nodiscard]] Result<MatrixCell> select_representative_cell(const MapMatrix& matrix,
                                                            std::uint32_t map_header_id);

} // namespace portemon::runtime::producer::map
