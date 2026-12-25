// Script member/summary and source-plan operation profile validation.
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/script/script_operation.hpp"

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
    if (configuration.script_config.cache_format != schema_ids::script_cache_format ||
        configuration.script_config.index_schema != schema_ids::script_index_schema ||
        configuration.script_config.member_schema != schema_ids::script_member_schema ||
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
} // namespace portemon::runtime::producer::operation_detail
