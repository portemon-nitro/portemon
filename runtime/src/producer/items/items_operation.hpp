// Items and pokemon-care operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation>
decode_items(const InputValue& sources, const InputValue& parameters, const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_pokemon_care(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);

[[nodiscard]] Result<std::monostate> validate_pokemon_care_result(const PokemonCareOperation&,
                                                                  const OperationResult& result);

[[nodiscard]] Result<PreparedArtifact> execute_items(const ItemsOperation& items_operation,
                                                     OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_pokemon_care(const PokemonCareOperation& care_operation, OperationExecutionContext context);

[[nodiscard]] bool valid_items_configuration(const ItemsOperation& configuration);
[[nodiscard]] bool valid_pokemon_care_configuration(const PokemonCareOperation& configuration);
void hash_items_configuration(codec::Sha256& producer_context, const ItemsOperation& configuration);
void hash_pokemon_care_configuration(codec::Sha256& producer_context,
                                     const PokemonCareOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
