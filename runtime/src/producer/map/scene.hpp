// Canonical map topology selected from immutable source-plan facts.
#pragma once

#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/operation.hpp"

namespace portemon::runtime::producer::map {

struct SceneCell final {
    SourceCellDescriptor descriptor;
    std::int32_t offset_x;
    std::int32_t offset_z;
};

struct SceneTopology final {
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t matrix_x;
    std::uint32_t matrix_z;
    SourceCellDescriptor central;
    std::vector<SceneCell> cells;
};

[[nodiscard]] Result<SceneTopology> select_scene_topology(const SourceInventory& inventory,
                                                          const MapOperation& operation,
                                                          std::uint32_t map_id);
[[nodiscard]] Result<MatrixCell> select_map_center_cell(const MapMatrix& matrix,
                                                        std::uint32_t map_header_id);

} // namespace portemon::runtime::producer::map
