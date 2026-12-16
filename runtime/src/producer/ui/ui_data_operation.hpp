// UI data message/font/easy-chat/pokedex/phonebook operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_message_entries(const InputValue& sources,
                                                       const InputValue& parameters,
                                                       const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_source_facts(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_easy_chat_data(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_pokedex_data(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_phonebook(const InputValue& sources,
                                                 const InputValue& parameters,
                                                 const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_overlay_words(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_field_font(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_message_bank(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_footprint_atlas(const InputValue& sources,
                                                           const InputValue& parameters,
                                                           const InputValue& outputs);

[[nodiscard]] Result<OperationSelector> validate_message_bank_selector(const InputValue& selector);
[[nodiscard]] Result<std::monostate>
validate_message_bank_selected_result(const OperationSelector& selector,
                                      const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_pokedex_data_result(const PokedexDataOperation& pokedex_operation,
                             const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_mon_footprint_atlas_result(const MonFootprintAtlasOperation& atlas_operation,
                                    const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_message_entries_result(const MessageEntriesOperation& messages_operation,
                                const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_field_font_result(const FieldFontOperation& font_operation, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_source_facts_result(const SourceFactsOperation& facts_operation,
                             const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_phonebook_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_overlay_words_result(const OverlayWordsOperation& overlay_operation,
                              const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_pokedex_data_result_paths(const OperationResult&,
                                   const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_mon_footprint_atlas_result_paths(const OperationResult& result,
                                          const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_message_entries_result_paths(const OperationResult&,
                                      const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_field_font_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_phonebook_result_paths(const OperationResult&,
                                const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_overlay_words_result_paths(const OperationResult&,
                                    const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_source_facts_result_paths(const OperationResult&,
                                   const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_message_entries(const MessageEntriesOperation& entries_operation,
                        OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_source_facts(const SourceFactsOperation& facts_operation,
                     OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_overlay_words(const OverlayWordsOperation& overlay_operation,
                      OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_phonebook(const PhonebookOperation& phonebook_operation, OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_footprint_atlas(const MonFootprintAtlasOperation& atlas_operation,
                            OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_field_font(const FieldFontOperation& font_operation,
                                                          OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_message_bank(const FieldMessageBankOperation& message_operation,
                     OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_easy_chat_data(const EasyChatDataOperation& easy_operation,
                       OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_pokedex_data(const PokedexDataOperation& pokedex_operation,
                     OperationExecutionContext context);

[[nodiscard]] bool valid_message_bank_configuration(const FieldMessageBankOperation& configuration);
[[nodiscard]] bool
valid_message_entries_configuration(const MessageEntriesOperation& configuration);
[[nodiscard]] bool valid_field_font_configuration(const FieldFontOperation& configuration);
[[nodiscard]] bool valid_source_facts_configuration(const SourceFactsOperation& configuration);
[[nodiscard]] bool valid_overlay_words_configuration(const OverlayWordsOperation& configuration);
[[nodiscard]] bool valid_phonebook_configuration(const PhonebookOperation& configuration);
[[nodiscard]] bool valid_easy_chat_data_configuration(const EasyChatDataOperation& configuration);
[[nodiscard]] bool valid_pokedex_data_configuration(const PokedexDataOperation& configuration);
[[nodiscard]] bool
valid_mon_footprint_atlas_configuration(const MonFootprintAtlasOperation& configuration);
void hash_message_bank_configuration(codec::Sha256& producer_context,
                                     const FieldMessageBankOperation& configuration);
void hash_message_entries_configuration(codec::Sha256& producer_context,
                                        const MessageEntriesOperation& configuration);
void hash_field_font_configuration(codec::Sha256& producer_context,
                                   const FieldFontOperation& configuration);
void hash_source_facts_configuration(codec::Sha256& producer_context,
                                     const SourceFactsOperation& configuration);
void hash_overlay_words_configuration(codec::Sha256& producer_context,
                                      const OverlayWordsOperation& configuration);
void hash_phonebook_configuration(codec::Sha256& producer_context,
                                  const PhonebookOperation& configuration);
void hash_easy_chat_data_configuration(codec::Sha256& producer_context,
                                       const EasyChatDataOperation& configuration);
void hash_pokedex_data_configuration(codec::Sha256& producer_context,
                                     const PokedexDataOperation& configuration);
void hash_mon_footprint_atlas_configuration(codec::Sha256& producer_context,
                                            const MonFootprintAtlasOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
