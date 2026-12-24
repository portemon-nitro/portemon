// Encounters, battle-data and trainers operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_encounters(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_battle_data(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs);
[[nodiscard]] Result<Operation>
decode_trainers(const InputValue& sources, const InputValue& parameters, const InputValue& outputs);

[[nodiscard]] Result<PreparedArtifact>
execute_encounters(const EncountersOperation& encounters_operation,
                   OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_battle_data(const BattleDataOperation& battle_operation, OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_trainers(const TrainersOperation& trainers_operation,
                                                        OperationExecutionContext context);

[[nodiscard]] bool valid_encounters_configuration(const EncountersOperation& configuration);
[[nodiscard]] bool valid_battle_data_configuration(const BattleDataOperation& configuration);
[[nodiscard]] bool valid_trainers_configuration(const TrainersOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
