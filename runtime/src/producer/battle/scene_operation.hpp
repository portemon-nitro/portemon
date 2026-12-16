// Battle-scene operation arm declarations.
#pragma once

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_battle_scene(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<std::monostate>
validate_battle_scene_result(const BattleSceneOperation& scene_operation,
                             const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_battle_scene_result(const BattleSceneOperation& scene_operation,
                             const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_battle_scene_result_paths(const BattleSceneResult& result,
                                   const std::vector<std::string>& output_paths);
[[nodiscard]] Result<OperationSelector> validate_battle_scene_selector(const InputValue& selector);
[[nodiscard]] Result<PreparedArtifact>
execute_battle_scene(const BattleSceneOperation& scene_operation,
                     OperationExecutionContext context);
[[nodiscard]] bool valid_battle_scene_configuration(const BattleSceneOperation& configuration);
void hash_battle_scene_configuration(codec::Sha256& producer_context,
                                     const BattleSceneOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
