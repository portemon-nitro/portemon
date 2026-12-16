// Map and field-cell operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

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

[[nodiscard]] bool
valid_field_cell_index_configuration(const FieldCellIndexOperation& configuration);
[[nodiscard]] bool valid_world_catalog_configuration(const WorldCatalogOperation& configuration);
[[nodiscard]] bool valid_field_cell_configuration(const FieldCellOperation&);
[[nodiscard]] bool valid_map_configuration(const MapOperation& configuration);
[[nodiscard]] bool valid_map_data_configuration(const MapDataOperation& configuration);
void hash_world_catalog_configuration(codec::Sha256& producer_context,
                                      const WorldCatalogOperation& configuration);
void hash_field_cell_configuration(codec::Sha256& producer_context,
                                   const FieldCellOperation& configuration);
void hash_map_data_configuration(codec::Sha256& producer_context,
                                 const MapDataOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
