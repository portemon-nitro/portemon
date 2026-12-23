// Source-grounded canonical map-cell selection and neighborhood composition.
#include "runtime/src/producer/map/scene.hpp"

#include <algorithm>
#include <cassert>
#include <cmath>

namespace portemon::runtime::producer::map {
namespace {

Result<SceneTopology> invalid_topology(const char* message) {
    return Result<SceneTopology>::failure(Error{ErrorCode::invalid_input, message});
}

} // namespace

Result<MatrixCell> select_map_center_cell(const MapMatrix& matrix, std::uint32_t map_header_id) {
    std::vector<const MatrixCell*> matching;
    for (const MatrixCell& cell : matrix.cells)
        if (cell.map_header_id == map_header_id)
            matching.push_back(&cell);
    if (matching.empty())
        return Result<MatrixCell>::failure(
            Error{ErrorCode::invalid_input, "map has no cell in its configured matrix"});
    if (matching.size() == 1U)
        return Result<MatrixCell>::success(*matching.front());

    double center_x = 0;
    double center_z = 0;
    for (const MatrixCell* cell : matching) {
        center_x += cell->x;
        center_z += cell->z;
    }
    center_x /= static_cast<double>(matching.size());
    center_z /= static_cast<double>(matching.size());
    const auto central = std::min_element(
        matching.begin(), matching.end(),
        [center_x, center_z](const MatrixCell* left, const MatrixCell* right) {
            const double left_x = static_cast<double>(left->x) - center_x;
            const double left_z = static_cast<double>(left->z) - center_z;
            const double right_x = static_cast<double>(right->x) - center_x;
            const double right_z = static_cast<double>(right->z) - center_z;
            return left_x * left_x + left_z * left_z < right_x * right_x + right_z * right_z;
        });
    return Result<MatrixCell>::success(**central);
}

Result<SceneTopology> select_scene_topology(const SourceInventory& inventory,
                                            const MapOperation& operation, std::uint32_t map_id) {
    auto valid = validate_source_inventory(inventory);
    if (!valid)
        return Result<SceneTopology>::failure(valid.error());
    if (std::none_of(operation.map_catalog.begin(), operation.map_catalog.end(),
                     [map_id](const auto& map) { return map.id == map_id; }))
        return invalid_topology("map selector is absent from the closed catalog");

    const SourceMapCells* source_map = nullptr;
    for (const SourceMapCells& candidate : inventory.map_cells) {
        if (candidate.map_id == map_id) {
            source_map = &candidate;
            break;
        }
    }
    if (source_map == nullptr || source_map->cells.empty())
        return invalid_topology("map has no source-plan matrix cells");

    const auto selected_map =
        std::find_if(operation.map_catalog.begin(), operation.map_catalog.end(),
                     [map_id](const auto& map) { return map.id == map_id; });
    assert(selected_map != operation.map_catalog.end());
    const SourceCellMatrix* matrix = nullptr;
    for (const SourceCellMatrix& candidate : inventory.cell_index) {
        if (candidate.matrix_member_id == selected_map->matrix_member_id) {
            matrix = &candidate;
            break;
        }
    }
    if (matrix == nullptr)
        return invalid_topology("map matrix is absent from the source-plan index");

    std::vector<SourceCellDescriptor> matching;
    matching.reserve(source_map->cells.size());
    for (const SourceCellSelector& selector : source_map->cells) {
        if (selector.matrix_member_id != matrix->matrix_member_id)
            continue;
        const auto cell =
            std::find_if(matrix->cells.begin(), matrix->cells.end(),
                         [&selector](const auto& entry) { return entry.selector == selector; });
        if (cell == matrix->cells.end())
            return invalid_topology("source-plan map cell disagrees with its matrix index");
        matching.push_back(*cell);
    }
    if (matching.empty())
        return invalid_topology("map has no cell in its configured matrix");

    double center_x = 0;
    double center_z = 0;
    for (const SourceCellDescriptor& cell : matching) {
        center_x += cell.x;
        center_z += cell.z;
    }
    center_x /= static_cast<double>(matching.size());
    center_z /= static_cast<double>(matching.size());
    const auto central = std::min_element(
        matching.begin(), matching.end(),
        [center_x, center_z](const auto& left, const auto& right) {
            const double left_x = static_cast<double>(left.x) - center_x;
            const double left_z = static_cast<double>(left.z) - center_z;
            const double right_x = static_cast<double>(right.x) - center_x;
            const double right_z = static_cast<double>(right.z) - center_z;
            return left_x * left_x + left_z * left_z < right_x * right_x + right_z * right_z;
        });

    SceneTopology topology{matrix->width, matrix->height, central->x, central->z, *central, {}};
    topology.cells.push_back(SceneCell{*central, 0, 0});
    for (std::int32_t dz = -1; dz <= 1; ++dz) {
        for (std::int32_t dx = -1; dx <= 1; ++dx) {
            if (dx == 0 && dz == 0)
                continue;
            const std::int64_t x = static_cast<std::int64_t>(central->x) + dx;
            const std::int64_t z = static_cast<std::int64_t>(central->z) + dz;
            if (x < 0 || z < 0 || x >= matrix->width || z >= matrix->height)
                continue;
            const auto neighbor =
                std::find_if(matrix->cells.begin(), matrix->cells.end(), [x, z](const auto& cell) {
                    return cell.x == static_cast<std::uint32_t>(x) &&
                           cell.z == static_cast<std::uint32_t>(z);
                });
            // Neighbors without a canonical descriptor (placeholder
            // land substituted at runtime, or no area identity) are
            // skipped, mirroring oracle NeighborPlan.plan.
            if (neighbor == matrix->cells.end())
                continue;
            if (std::none_of(
                    operation.map_catalog.begin(), operation.map_catalog.end(),
                    [neighbor](const auto& map) { return map.id == neighbor->map_header_id; }))
                continue;
            topology.cells.push_back(SceneCell{*neighbor, dx, dz});
        }
    }
    return Result<SceneTopology>::success(std::move(topology));
}

} // namespace portemon::runtime::producer::map
