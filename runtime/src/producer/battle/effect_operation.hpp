// Battle-effect operation arm declarations.
#pragma once

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_battle_effect(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<std::monostate>
validate_battle_effect_result(const BattleEffectOperation& effect_operation,
                              const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_battle_effect_result(const BattleEffectOperation& effect_operation,
                              const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_battle_effect_result_paths(const BattleEffectResult& result,
                                    const std::vector<std::string>& output_paths);
[[nodiscard]] Result<OperationSelector> validate_battle_effect_selector(const InputValue& selector);
[[nodiscard]] Result<PreparedArtifact>
execute_battle_effect(const BattleEffectOperation& effect_operation,
                      OperationExecutionContext context);
[[nodiscard]] bool valid_battle_effect_configuration(const BattleEffectOperation& configuration);
void hash_battle_effect_configuration(codec::Sha256& producer_context,
                                      const BattleEffectOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
