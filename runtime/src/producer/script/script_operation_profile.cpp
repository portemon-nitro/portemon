// Script member/summary and source-plan operation profile validation and identity hashing.
#include "runtime/src/producer/script/script_operation.hpp"

#include "runtime/src/codec/hash.hpp"

#include <algorithm>
#include <string_view>

namespace portemon::runtime::producer::operation_detail {

namespace {

bool valid_asset_need_key(std::string_view key) noexcept {
    const std::size_t separator = key.find(':');
    return separator != std::string_view::npos && separator != 0U && separator + 1U < key.size();
}

} // namespace

bool valid_source_plan_configuration(const SourcePlan& configuration) {
    if (!valid_rom_file_path(configuration.map_matrices_path) ||
        !valid_rom_file_path(configuration.scripts_path) ||
        !valid_rom_file_path(configuration.sound_path) || configuration.map_catalog.empty())
        return false;
    const auto canonical_ids = [](const auto& values) {
        return std::is_sorted(values.begin(), values.end()) &&
               std::adjacent_find(values.begin(), values.end()) == values.end();
    };
    if (!canonical_ids(configuration.message_bank_ids) ||
        !canonical_ids(configuration.map_data_ids))
        return false;
    if (configuration.script_config.cache_format != "script-cache-v8" ||
        configuration.script_config.index_schema != "g4-script-index-v6" ||
        configuration.script_config.member_schema != "g4-script-member-v1" ||
        configuration.script_config.command_catalog.empty() ||
        configuration.script_config.std_catalog.empty() ||
        configuration.script_config.member_banks.empty() ||
        configuration.script_config.archive_symbol.empty() ||
        configuration.script_config.archive_alias != "field_scripts")
        return false;
    for (std::size_t index = 0; index < configuration.map_catalog.size(); ++index) {
        const auto& map = configuration.map_catalog[index];
        if (map.symbol.empty() || map.map_code.empty() || map.map_section.empty() ||
            (map.follow_mode != "ALLOW" && map.follow_mode != "HEIGHT_RESTRICT" &&
             map.follow_mode != "PREVENT") ||
            (index != 0 && configuration.map_catalog[index - 1].id >= map.id))
            return false;
    }
    return true;
}
bool valid_script_member_configuration(const ScriptMemberOperation& configuration) {
    const bool catalog_valid =
        !configuration.command_catalog.empty() &&
        std::is_sorted(configuration.command_catalog.begin(), configuration.command_catalog.end(),
                       [](const ScriptCommandRecord& left, const ScriptCommandRecord& right) {
                           return left.opcode < right.opcode;
                       }) &&
        std::adjacent_find(configuration.command_catalog.begin(),
                           configuration.command_catalog.end(),
                           [](const ScriptCommandRecord& left, const ScriptCommandRecord& right) {
                               return left.opcode == right.opcode;
                           }) == configuration.command_catalog.end() &&
        std::all_of(
            configuration.command_catalog.begin(), configuration.command_catalog.end(),
            [](const ScriptCommandRecord& command) {
                const auto widths_valid = [](const std::vector<std::uint8_t>& widths) {
                    return std::all_of(widths.begin(), widths.end(), [](std::uint8_t width) {
                        return width == 1U || width == 2U || width == 4U;
                    });
                };
                const auto optional_valid = [](const std::optional<std::string>& value) {
                    return !value || !value->empty();
                };
                return !command.name.empty() && widths_valid(command.widths) &&
                       optional_valid(command.classification) &&
                       (!command.classification ||
                        *command.classification == "continue_same_tick" ||
                        *command.classification == "native_wait" ||
                        *command.classification == "yield_next_tick" ||
                        *command.classification == "yield_to_task" ||
                        *command.classification == "stop") &&
                       optional_valid(command.feature) && optional_valid(command.disposition) &&
                       (!command.disposition || *command.disposition == "supported" ||
                        *command.disposition == "partial" || *command.disposition == "deferred") &&
                       optional_valid(command.deferred_reason) &&
                       optional_valid(command.deferred_note) &&
                       std::all_of(command.variants.begin(), command.variants.end(),
                                   [&](const ScriptCommandVariant& variant) {
                                       return widths_valid(variant.extra_widths) &&
                                              (!variant.has_values || !variant.values.empty());
                                   });
            }) &&
        !configuration.movement_catalog.empty() &&
        std::is_sorted(configuration.movement_catalog.begin(), configuration.movement_catalog.end(),
                       [](const ScriptMovementRecord& left, const ScriptMovementRecord& right) {
                           return left.code < right.code;
                       }) &&
        std::adjacent_find(configuration.movement_catalog.begin(),
                           configuration.movement_catalog.end(),
                           [](const ScriptMovementRecord& left, const ScriptMovementRecord& right) {
                               return left.code == right.code;
                           }) == configuration.movement_catalog.end() &&
        std::all_of(configuration.movement_catalog.begin(), configuration.movement_catalog.end(),
                    [](const ScriptMovementRecord& movement) {
                        return !movement.name.empty() && movement.args <= 16U;
                    }) &&
        std::any_of(
            configuration.command_catalog.begin(), configuration.command_catalog.end(),
            [](const ScriptCommandRecord& command) { return command.name == "ScrCmd_End"; }) &&
        std::any_of(
            configuration.command_catalog.begin(), configuration.command_catalog.end(),
            [](const ScriptCommandRecord& command) { return command.name == "ScrCmd_GoTo"; });
    const bool needs_valid =
        !configuration.production_needs.empty() &&
        std::is_sorted(configuration.production_needs.begin(), configuration.production_needs.end(),
                       [](const ScriptProductionNeed& left, const ScriptProductionNeed& right) {
                           return left.operation < right.operation;
                       }) &&
        std::adjacent_find(configuration.production_needs.begin(),
                           configuration.production_needs.end(),
                           [](const ScriptProductionNeed& left, const ScriptProductionNeed& right) {
                               return left.operation == right.operation;
                           }) == configuration.production_needs.end() &&
        std::all_of(configuration.production_needs.begin(), configuration.production_needs.end(),
                    [](const ScriptProductionNeed& record) {
                        return !record.operation.empty() && !record.asset_keys.empty() &&
                               std::is_sorted(record.asset_keys.begin(), record.asset_keys.end()) &&
                               std::adjacent_find(record.asset_keys.begin(),
                                                  record.asset_keys.end()) ==
                                   record.asset_keys.end() &&
                               std::all_of(record.asset_keys.begin(), record.asset_keys.end(),
                                           valid_asset_need_key);
                    });
    const bool banks_valid =
        std::is_sorted(configuration.member_banks.begin(), configuration.member_banks.end(),
                       [](const SourceScriptBank& left, const SourceScriptBank& right) {
                           return left.member_id < right.member_id;
                       }) &&
        std::adjacent_find(configuration.member_banks.begin(), configuration.member_banks.end(),
                           [](const SourceScriptBank& left, const SourceScriptBank& right) {
                               return left.member_id == right.member_id;
                           }) == configuration.member_banks.end();
    const bool ribbons_valid =
        std::all_of(configuration.ribbon_fields.begin(), configuration.ribbon_fields.end(),
                    [](const ScriptRibbonField& field) {
                        return (field.bit_group == "gba" || field.bit_group == "ds1" ||
                                field.bit_group == "ds2") &&
                               field.bit <= 255U;
                    });
    const bool event_keys_valid =
        std::all_of(configuration.event_keys.begin(), configuration.event_keys.end(),
                    [](const ScriptEventKey& key) { return !key.variable.empty(); });
    return catalog_valid && needs_valid && banks_valid && ribbons_valid && event_keys_valid &&
           valid_rom_file_path(configuration.scripts_path) &&
           configuration.bundle.directory == "data/generated/script/generations/" &&
           configuration.bundle.suffix == ".lua";
}
bool valid_script_summary_configuration(const ScriptSummaryOperation& configuration) {
    return configuration.index.path == "data/generated/script/active/index.lua" &&
           configuration.coverage.path == "data/generated/script/active/coverage.md";
}
void hash_script_member_configuration(codec::Sha256& producer_context,
                                      const ScriptMemberOperation& configuration) {
    producer_context.update_string(configuration.scripts_path);
    for (const ScriptCommandRecord& command : configuration.command_catalog) {
        producer_context.update_u64(command.opcode);
        producer_context.update_string(command.name);
        producer_context.update_u64(command.widths.size());
        for (const std::uint8_t width : command.widths)
            producer_context.update_u64(width);
        const auto hash_optional = [&producer_context](const std::optional<std::string>& value) {
            producer_context.update_u64(value ? 1U : 0U);
            if (value)
                producer_context.update_string(*value);
        };
        hash_optional(command.classification);
        producer_context.update_u64(command.variants.size());
        for (const ScriptCommandVariant& variant : command.variants) {
            producer_context.update_u64(variant.extra_widths.size());
            for (const std::uint8_t width : variant.extra_widths)
                producer_context.update_u64(width);
            const auto hash_test = [&producer_context](const std::optional<std::uint32_t>& value) {
                producer_context.update_u64(value ? 1U : 0U);
                if (value)
                    producer_context.update_u64(*value);
            };
            hash_test(variant.equal);
            hash_test(variant.not_equal);
            hash_test(variant.min);
            hash_test(variant.max);
            producer_context.update_u64(variant.has_values ? 1U : 0U);
            producer_context.update_u64(variant.values.size());
            for (const std::uint32_t candidate : variant.values)
                producer_context.update_u64(candidate);
        }
        hash_optional(command.feature);
        hash_optional(command.disposition);
        hash_optional(command.deferred_reason);
        hash_optional(command.deferred_note);
    }
    producer_context.update_u64(configuration.movement_catalog.size());
    for (const ScriptMovementRecord& movement : configuration.movement_catalog) {
        producer_context.update_u64(movement.code);
        producer_context.update_string(movement.name);
        producer_context.update_u64(movement.args);
    }
    for (const ScriptProductionNeed& need : configuration.production_needs) {
        producer_context.update_string(need.operation);
        for (const std::string& asset : need.asset_keys)
            producer_context.update_string(asset);
    }
    for (const SourceScriptName& name : configuration.std_script_names) {
        producer_context.update_u64(name.id);
        producer_context.update_string(name.value);
    }
    producer_context.update_u64(configuration.member_banks.size());
    for (const SourceScriptBank& bank : configuration.member_banks) {
        producer_context.update_u64(bank.member_id);
        producer_context.update_u64(bank.bank_id);
    }
    producer_context.update_u64(configuration.ribbon_fields.size());
    for (const ScriptRibbonField& field : configuration.ribbon_fields) {
        producer_context.update_string(field.bit_group);
        producer_context.update_u64(field.bit);
    }
    producer_context.update_u64(configuration.event_keys.size());
    for (const ScriptEventKey& key : configuration.event_keys) {
        producer_context.update_string(key.variable);
        producer_context.update_u64(key.magic);
    }
    producer_context.update_string(configuration.bundle.directory);
    producer_context.update_string(configuration.bundle.suffix);
}
void hash_script_summary_configuration(codec::Sha256& producer_context,
                                       const ScriptSummaryOperation& configuration) {
    producer_context.update_string(configuration.index.path);
    producer_context.update_string(configuration.coverage.path);
}
void hash_source_plan_configuration(codec::Sha256& producer_context,
                                    const SourcePlan& configuration) {
    producer_context.update_string(configuration.map_matrices_path);
    producer_context.update_string(configuration.scripts_path);
    producer_context.update_string(configuration.sound_path);
    for (const SourceMapRecord& map : configuration.map_catalog) {
        producer_context.update_u64(map.id);
        producer_context.update_string(map.symbol);
        producer_context.update_string(map.map_code);
        producer_context.update_u64(map.matrix_member_id);
        producer_context.update_u64(map.area_data_member_id);
        producer_context.update_string(map.map_section);
        producer_context.update_u64(map.map_section_native_id);
        producer_context.update_string(map.follow_mode);
        producer_context.update_u64(map.mom_call_intro_param);
        producer_context.update_u64(map.outgoing_calls ? 1U : 0U);
        producer_context.update_u64(map.incoming_calls ? 1U : 0U);
    }
    const auto hash_ids = [&producer_context](const auto& ids) {
        producer_context.update_u64(ids.size());
        for (const std::uint32_t id : ids)
            producer_context.update_u64(id);
    };
    hash_ids(configuration.message_bank_ids);
    hash_ids(configuration.map_data_ids);
    for (const SourceScriptName& name : configuration.std_script_names) {
        producer_context.update_u64(name.id);
        producer_context.update_string(name.value);
    }
    for (const SourceScriptGroup& group : configuration.std_script_groups) {
        producer_context.update_u64(group.threshold);
        producer_context.update_u64(group.member);
    }
    for (const SourceScriptBank& bank : configuration.script_member_banks) {
        producer_context.update_u64(bank.member_id);
        producer_context.update_u64(bank.bank_id);
    }
    for (const SourceSequenceSymbol& sequence : configuration.sequence_symbols) {
        producer_context.update_u64(sequence.sequence_id);
        producer_context.update_string(sequence.symbol);
    }
    producer_context.update_string(configuration.script_config.cache_format);
    producer_context.update_string(configuration.script_config.index_schema);
    producer_context.update_string(configuration.script_config.member_schema);
    producer_context.update_string(configuration.script_config.command_catalog);
    producer_context.update_string(configuration.script_config.std_catalog);
    producer_context.update_string(configuration.script_config.member_banks);
    producer_context.update_string(configuration.script_config.archive_symbol);
    producer_context.update_string(configuration.script_config.archive_alias);
    producer_context.update_u64(configuration.script_config.archive_narc_id);
}

} // namespace portemon::runtime::producer::operation_detail
