// Map and field-cell operation arm declarations.
#pragma once

#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/operation_support.hpp"

#include <array>
#include <map>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

// One texture-swap pack: replacement texels ahead of the base pack bytes,
// with the base palette range/data shifted into the combined source.
struct TextureSwapPack final {
    nitro::g3d::TexturePack pack;
    std::vector<std::byte> source_bytes;
};

[[nodiscard]] TextureSwapPack
synthetic_texture_swap_pack(const nitro::g3d::TexturePack& replacement_pack,
                            const nitro::g3d::TexturePack& base_pack,
                            const nitro::g3d::PaletteRecord& base_palette);

// The retail edge-colour table selected by the area's light pattern byte,
// keyed 0..7 by the polygon id group.
[[nodiscard]] LiteralValue map_edge_colors(std::uint32_t light_type_raw);

// The member whose model draws a placement: the placed member when the
// area loads it, otherwise the dummy box (member 0).
[[nodiscard]] std::uint32_t placed_building_member(std::uint32_t member_id,
                                                   std::span<const std::uint32_t> loaded_members);

// One instance per land-data placement, in placement order; every placed
// member's drawing model must have a compiled model key.
[[nodiscard]] std::vector<FieldCellBuildingInstance>
field_cell_building_instances(std::span<const map::BuildingPlacement> placements,
                              std::span<const std::uint32_t> loaded_members,
                              const std::map<std::uint32_t, std::string>& model_key_of,
                              std::span<const std::uint32_t> terminal_members);

// One cell of a map's neighbourhood as its scene sees it: the map that owns
// the cell, its placed buildings, and its tile offset from the central cell.
struct SceneCellBuildings final {
    std::uint32_t map_id;
    std::span<const FieldCellBuildingInstance> buildings;
    std::array<double, 3> offset_tiles;
};

// The buildings a map's scene places, central cell first. An indoor scene
// also carries the buildings of the map's other cells, moved to their cell
// and numbered on from the central ones. An outdoor scene carries only the
// central cell's, because the field streams every other cell with its own.
[[nodiscard]] std::vector<FieldCellBuildingInstance>
map_scene_buildings(std::uint32_t map_id, bool outdoor, std::span<const SceneCellBuildings> cells);

[[nodiscard]] Result<Operation> decode_field_cell_index(const InputValue& sources,
                                                        const InputValue& parameters,
                                                        const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_world_catalog(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_map(const InputValue& sources, const InputValue& parameters,
                                           const InputValue& outputs);
[[nodiscard]] Result<Operation>
decode_map_data(const InputValue& sources, const InputValue& parameters, const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_field_cell(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);

[[nodiscard]] Result<OperationSelector> validate_field_cell_selector(const InputValue& selector);
[[nodiscard]] Result<OperationSelector> validate_map_selector(const Operation& operation,
                                                              const InputValue& selector);
[[nodiscard]] Result<OperationSelector> validate_map_data_selector(const Operation& operation,
                                                                   const InputValue& selector);
[[nodiscard]] Result<std::monostate>
validate_field_cell_selected_result(const OperationSelector& selector,
                                    const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_map_data_selected_result(const Operation& operation, const OperationSelector& selector,
                                  const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_map_selected_result(const Operation& operation,
                                                                  const OperationSelector& selector,
                                                                  const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_field_cell_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_field_cell_index(const FieldCellIndexOperation& index_operation,
                         OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_world_catalog(const WorldCatalogOperation& world_operation,
                      OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact> execute_map_data(const MapDataOperation& map_data_operation,
                                                        OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_field_cell(const FieldCellOperation& field_cell_operation,
                   OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact> execute_map(const MapOperation& map_operation,
                                                   OperationExecutionContext context);

} // namespace portemon::runtime::producer::operation_detail
