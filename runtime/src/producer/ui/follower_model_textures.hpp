// Follower-model ending textures operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_follower_model_textures(const InputValue& sources,
                                                               const InputValue& parameters,
                                                               const InputValue& outputs);
[[nodiscard]] Result<std::monostate>
validate_follower_model_textures_result(const FollowerModelTexturesOperation& operation,
                                        const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_follower_model_textures_result_paths(const OperationResult& result,
                                              const std::vector<std::string>& output_paths);
[[nodiscard]] Result<PreparedArtifact>
execute_follower_model_textures(const FollowerModelTexturesOperation& operation,
                                OperationExecutionContext context);
[[nodiscard]] bool
valid_follower_model_textures_configuration(const FollowerModelTexturesOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
