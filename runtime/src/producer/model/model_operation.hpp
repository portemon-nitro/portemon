// G3D, pattern and building model operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_g3d_model(const InputValue& sources,
                                                 const InputValue& parameters,
                                                 const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_pattern_model(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_building_model(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs);

[[nodiscard]] Result<std::monostate>
validate_g3d_model_result(const G3dModelOperation& model_operation, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_pattern_model_result(const PatternModelOperation& pattern_operation,
                              const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_building_model_result(const BuildingModelOperation& building_operation,
                               const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g3d_model_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_pattern_model_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_building_model_result_paths(const OperationResult& result,
                                     const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact> execute_g3d_model(const G3dModelOperation& model_operation,
                                                         OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_pattern_model(const PatternModelOperation& pattern_operation,
                      OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_building_model(const BuildingModelOperation& building_operation,
                       OperationExecutionContext context);

[[nodiscard]] bool valid_g3d_model_configuration(const G3dModelOperation& configuration);
[[nodiscard]] bool valid_pattern_model_configuration(const PatternModelOperation& configuration);
[[nodiscard]] bool valid_building_model_configuration(const BuildingModelOperation& configuration);
void hash_g3d_model_configuration(codec::Sha256& producer_context,
                                  const G3dModelOperation& configuration);
void hash_pattern_model_configuration(codec::Sha256& producer_context,
                                      const PatternModelOperation& configuration);
void hash_building_model_configuration(codec::Sha256& producer_context,
                                       const BuildingModelOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
