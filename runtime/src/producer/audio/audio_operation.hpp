// Audio bank/catalog/summary operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_audio_bank(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_audio_catalog(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_audio_summary(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);

[[nodiscard]] Result<OperationSelector> validate_audio_bank_selector(const InputValue& selector);
[[nodiscard]] Result<std::monostate> validate_audio_catalog_result(const AudioCatalogOperation&,
                                                                   const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_audio_summary_result(const AudioSummaryOperation&,
                                                                   const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_audio_bank_result(const OperationSelector& selector,
                                                                const OperationResult& result);

[[nodiscard]] Result<PreparedArtifact> execute_audio_bank(const AudioBankOperation& audio_operation,
                                                          OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact>
execute_audio_catalog(const AudioCatalogOperation& catalog_operation,
                      OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact>
execute_audio_summary(const AudioSummaryOperation& summary_operation,
                      OperationExecutionContext context);

[[nodiscard]] bool valid_audio_bank_configuration(const AudioBankOperation& configuration);
[[nodiscard]] bool valid_audio_catalog_configuration(const AudioCatalogOperation& configuration);
[[nodiscard]] bool valid_audio_summary_configuration(const AudioSummaryOperation& configuration);
void hash_audio_bank_configuration(codec::Sha256& producer_context,
                                   const AudioBankOperation& configuration);
void hash_audio_catalog_configuration(codec::Sha256& producer_context,
                                      const AudioCatalogOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
