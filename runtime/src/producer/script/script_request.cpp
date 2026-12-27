// Script operation parameter decoding and result validation.
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/script/script_operation.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <numeric>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

bool read_id_catalog(const InputValue& parameters, std::string_view field_name,
                     std::vector<std::uint32_t>& ids) {
    std::vector<const InputValue*> values;
    if (!input_array(field(parameters.as_table(), field_name), values))
        return false;
    for (const InputValue* value : values) {
        std::uint32_t id = 0;
        if (!input_u32(value, id))
            return false;
        ids.push_back(id);
    }
    return std::is_sorted(ids.begin(), ids.end()) &&
           std::adjacent_find(ids.begin(), ids.end()) == ids.end();
}

Result<std::monostate> read_source_map_catalog(const InputValue& parameters, SourcePlan& plan) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> records;
    if (!input_array(field(parameter_table, "mapCatalog"), records) || records.empty())
        return Result<std::monostate>::failure(invalid("source-plan map catalog is invalid"));
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                                   "mapSection", "mapSectionNativeId", "followMode",
                                   "momCallIntroParam", "outgoingCalls", "incomingCalls"}))
            return Result<std::monostate>::failure(invalid("source-plan map record is invalid"));
        const auto& map = value->as_table();
        SourceMapRecord record{};
        std::uint32_t section_id = 0;
        if (!input_u32(field(map, "id"), record.id) ||
            !input_string(field(map, "symbol"), record.symbol) ||
            !input_string(field(map, "mapCode"), record.map_code) ||
            !input_u32(field(map, "matrixMemberId"), record.matrix_member_id) ||
            !input_u32(field(map, "areaDataMemberId"), record.area_data_member_id) ||
            !input_string(field(map, "mapSection"), record.map_section) ||
            !input_u32(field(map, "mapSectionNativeId"), section_id) || section_id > 65535 ||
            !input_string(field(map, "followMode"), record.follow_mode) ||
            !input_u32(field(map, "momCallIntroParam"), record.mom_call_intro_param) ||
            !input_boolean(field(map, "outgoingCalls"), record.outgoing_calls) ||
            !input_boolean(field(map, "incomingCalls"), record.incoming_calls) ||
            (!plan.map_catalog.empty() && plan.map_catalog.back().id >= record.id))
            return Result<std::monostate>::failure(
                invalid("source-plan map catalog is not canonical"));
        record.map_section_native_id = static_cast<std::uint16_t>(section_id);
        plan.map_catalog.push_back(std::move(record));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_source_std_catalog(const InputValue& parameters, SourcePlan& plan) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* std_value = field(parameter_table, "stdScriptCatalog");
    if (std_value == nullptr || !exact_fields(*std_value, {"names", "groups"}))
        return Result<std::monostate>::failure(
            invalid("source-plan standard-script catalog is invalid"));
    const auto& std_table = std_value->as_table();
    std::vector<const InputValue*> std_records;
    if (!input_array(field(std_table, "names"), std_records))
        return Result<std::monostate>::failure(
            invalid("source-plan standard-script names are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<std::monostate>::failure(
                invalid("source-plan standard-script name is invalid"));
        const auto& entry = value->as_table();
        SourceScriptName script_name{};
        if (!input_u32(field(entry, "id"), script_name.id) ||
            !input_string(field(entry, "value"), script_name.value) ||
            (!plan.std_script_names.empty() && plan.std_script_names.back().id >= script_name.id))
            return Result<std::monostate>::failure(
                invalid("source-plan standard-script names are not canonical"));
        plan.std_script_names.push_back(std::move(script_name));
    }
    std_records.clear();
    if (!input_array(field(std_table, "groups"), std_records))
        return Result<std::monostate>::failure(
            invalid("source-plan standard-script groups are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"threshold", "member"}))
            return Result<std::monostate>::failure(
                invalid("source-plan standard-script group is invalid"));
        const auto& entry = value->as_table();
        SourceScriptGroup group{};
        if (!input_u32(field(entry, "threshold"), group.threshold) ||
            !input_u32(field(entry, "member"), group.member) ||
            (!plan.std_script_groups.empty() &&
             plan.std_script_groups.back().threshold >= group.threshold))
            return Result<std::monostate>::failure(
                invalid("source-plan standard-script groups are not canonical"));
        plan.std_script_groups.push_back(group);
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_source_script_banks(const InputValue& parameters, SourcePlan& plan) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> std_records;
    if (!input_array(field(parameter_table, "scriptMemberBanks"), std_records))
        return Result<std::monostate>::failure(
            invalid("source-plan script member banks are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"memberId", "bankId"}))
            return Result<std::monostate>::failure(
                invalid("source-plan script bank record is invalid"));
        const auto& entry = value->as_table();
        SourceScriptBank bank{};
        if (!input_u32(field(entry, "memberId"), bank.member_id) ||
            !input_u32(field(entry, "bankId"), bank.bank_id) ||
            (!plan.script_member_banks.empty() &&
             plan.script_member_banks.back().member_id >= bank.member_id))
            return Result<std::monostate>::failure(
                invalid("source-plan script bank records are not canonical"));
        plan.script_member_banks.push_back(bank);
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_source_sequence_symbols(const InputValue& parameters,
                                                    SourcePlan& plan) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> std_records;
    if (!input_array(field(parameter_table, "sequenceSymbols"), std_records))
        return Result<std::monostate>::failure(invalid("source-plan sequence symbols are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"sequenceId", "symbol"}))
            return Result<std::monostate>::failure(
                invalid("source-plan sequence symbol is invalid"));
        const auto& entry = value->as_table();
        SourceSequenceSymbol sequence{};
        if (!input_u32(field(entry, "sequenceId"), sequence.sequence_id) ||
            !input_string(field(entry, "symbol"), sequence.symbol) ||
            (!plan.sequence_symbols.empty() && std::tie(plan.sequence_symbols.back().sequence_id,
                                                        plan.sequence_symbols.back().symbol) >=
                                                   std::tie(sequence.sequence_id, sequence.symbol)))
            return Result<std::monostate>::failure(
                invalid("source-plan sequence symbols are not canonical"));
        plan.sequence_symbols.push_back(std::move(sequence));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_source_script_config(const InputValue& parameters, SourcePlan& plan) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* script_config = field(parameter_table, "scriptConfig");
    if (script_config == nullptr ||
        !exact_fields(*script_config,
                      {"cacheFormat", "indexSchema", "memberSchema", "commandCatalog", "stdCatalog",
                       "memberBanks", "archiveSymbol", "archiveAlias", "archiveNarcId"}))
        return Result<std::monostate>::failure(invalid("source-plan script identity is invalid"));
    const auto& config = script_config->as_table();
    std::uint32_t narc_id = 0;
    if (!input_string(field(config, "cacheFormat"), plan.script_config.cache_format) ||
        !input_string(field(config, "indexSchema"), plan.script_config.index_schema) ||
        !input_string(field(config, "memberSchema"), plan.script_config.member_schema) ||
        !input_string(field(config, "commandCatalog"), plan.script_config.command_catalog) ||
        !input_string(field(config, "stdCatalog"), plan.script_config.std_catalog) ||
        !input_string(field(config, "memberBanks"), plan.script_config.member_banks) ||
        !input_string(field(config, "archiveSymbol"), plan.script_config.archive_symbol) ||
        !input_string(field(config, "archiveAlias"), plan.script_config.archive_alias) ||
        !input_u32(field(config, "archiveNarcId"), narc_id) ||
        plan.script_config.cache_format.empty() || plan.script_config.index_schema.empty() ||
        plan.script_config.member_schema.empty() || plan.script_config.command_catalog.empty() ||
        plan.script_config.std_catalog.empty() || plan.script_config.member_banks.empty() ||
        plan.script_config.archive_symbol.empty() || plan.script_config.archive_alias.empty())
        return Result<std::monostate>::failure(invalid("source-plan script identity is malformed"));
    plan.script_config.archive_narc_id = narc_id;
    return Result<std::monostate>::success();
}

bool script_parameters_valid(const InputValue& parameters) {
    if (!parameters.is_table())
        return false;
    constexpr std::array<std::string_view, 10> allowed{
        "commandCatalog", "movementCatalog", "productionNeeds", "stdScriptNames", "variableNames",
        "spawnNames",     "badgeKeys",       "ribbonFields",    "eventKeys",      "memberBanks"};
    constexpr std::array<std::string_view, 5> required{
        "commandCatalog", "movementCatalog", "productionNeeds", "stdScriptNames", "variableNames"};
    const auto& table = parameters.as_table();
    if (table.keys.size() < required.size() || table.keys.size() > allowed.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(allowed.begin(), allowed.end(), *key) == allowed.end())
            return false;
    }
    for (const std::string_view name : required)
        if (!seen.contains(name))
            return false;
    return true;
}

bool read_widths(const InputValue* value, std::vector<std::uint8_t>& widths) {
    std::vector<const InputValue*> values;
    if (value == nullptr || !input_array(value, values))
        return false;
    for (const InputValue* width_value : values) {
        std::uint32_t width = 0;
        if (!input_u32(width_value, width) || (width != 1U && width != 2U && width != 4U))
            return false;
        widths.push_back(static_cast<std::uint8_t>(width));
    }
    return true;
}

bool read_optional_u32(const InputValue* value, std::optional<std::uint32_t>& out) {
    if (value == nullptr)
        return true;
    std::uint32_t parsed = 0;
    if (!input_u32(value, parsed))
        return false;
    out = parsed;
    return true;
}

bool read_optional_string(const InputValue* value, std::optional<std::string>& out) {
    if (value == nullptr)
        return true;
    std::string parsed;
    if (!input_string(value, parsed) || parsed.empty())
        return false;
    out = std::move(parsed);
    return true;
}

Result<std::monostate> read_script_command_catalog(const InputValue& parameters,
                                                   ScriptMemberOperation& operation) {
    std::vector<const InputValue*> catalog_records;
    if (!input_array(field(parameters.as_table(), "commandCatalog"), catalog_records) ||
        catalog_records.empty())
        return Result<std::monostate>::failure(invalid("script-member command catalog is invalid"));
    for (const InputValue* record_value : catalog_records) {
        if (!exact_fields(*record_value, {"id", "value"}))
            return Result<std::monostate>::failure(
                invalid("script-member command catalog record is invalid"));
        const auto& record = record_value->as_table();
        const InputValue* value = field(record, "value");
        ScriptCommandRecord command{};
        if (value == nullptr || !value->is_table() ||
            !input_u32(field(record, "id"), command.opcode) ||
            !optional_fields(*value,
                             {"name", "widths", "classification", "variants", "feature",
                              "disposition", "deferredReason", "deferredNote"},
                             {"name", "widths"}) ||
            !input_string(field(value->as_table(), "name"), command.name) || command.name.empty() ||
            !read_widths(field(value->as_table(), "widths"), command.widths) ||
            !read_optional_string(field(value->as_table(), "classification"),
                                  command.classification) ||
            (command.classification && *command.classification != "continue_same_tick" &&
             *command.classification != "native_wait" &&
             *command.classification != "yield_next_tick" &&
             *command.classification != "yield_to_task" && *command.classification != "stop") ||
            !read_optional_string(field(value->as_table(), "feature"), command.feature) ||
            !read_optional_string(field(value->as_table(), "disposition"), command.disposition) ||
            (command.disposition && *command.disposition != "supported" &&
             *command.disposition != "partial" && *command.disposition != "deferred") ||
            !read_optional_string(field(value->as_table(), "deferredReason"),
                                  command.deferred_reason) ||
            !read_optional_string(field(value->as_table(), "deferredNote"),
                                  command.deferred_note) ||
            (!operation.command_catalog.empty() &&
             operation.command_catalog.back().opcode >= command.opcode))
            return Result<std::monostate>::failure(
                invalid("script-member command catalog record is invalid"));
        if (const InputValue* variants = field(value->as_table(), "variants")) {
            std::vector<const InputValue*> variant_values;
            if (!input_array(variants, variant_values) || variant_values.empty())
                return Result<std::monostate>::failure(
                    invalid("script-member command variant list is invalid"));
            for (const InputValue* variant_value : variant_values) {
                if (!exact_fields(*variant_value, {"extra", "when"}))
                    return Result<std::monostate>::failure(
                        invalid("script-member command variant is invalid"));
                const auto& variant_table = variant_value->as_table();
                const InputValue* when = field(variant_table, "when");
                ScriptCommandVariant variant{};
                if (when == nullptr || !when->is_table() ||
                    !optional_fields(*when, {"equal", "notEqual", "min", "max", "values"}, {}) ||
                    !read_widths(field(variant_table, "extra"), variant.extra_widths) ||
                    !read_optional_u32(field(when->as_table(), "equal"), variant.equal) ||
                    !read_optional_u32(field(when->as_table(), "notEqual"), variant.not_equal) ||
                    !read_optional_u32(field(when->as_table(), "min"), variant.min) ||
                    !read_optional_u32(field(when->as_table(), "max"), variant.max))
                    return Result<std::monostate>::failure(
                        invalid("script-member command variant is invalid"));
                if (const InputValue* values = field(when->as_table(), "values")) {
                    std::vector<const InputValue*> candidates;
                    if (!input_array(values, candidates) || candidates.empty())
                        return Result<std::monostate>::failure(
                            invalid("script-member command variant is invalid"));
                    for (const InputValue* candidate : candidates) {
                        std::uint32_t parsed = 0;
                        if (!input_u32(candidate, parsed))
                            return Result<std::monostate>::failure(
                                invalid("script-member command variant is invalid"));
                        variant.values.push_back(parsed);
                    }
                    variant.has_values = true;
                }
                command.variants.push_back(std::move(variant));
            }
        }
        operation.command_catalog.push_back(std::move(command));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_movement_catalog(const InputValue& parameters,
                                                    ScriptMemberOperation& operation) {
    std::vector<const InputValue*> movement_records;
    if (!input_array(field(parameters.as_table(), "movementCatalog"), movement_records) ||
        movement_records.empty())
        return Result<std::monostate>::failure(
            invalid("script-member movement catalog is invalid"));
    for (const InputValue* record_value : movement_records) {
        if (!exact_fields(*record_value, {"id", "value"}))
            return Result<std::monostate>::failure(
                invalid("script-member movement catalog record is invalid"));
        const auto& record = record_value->as_table();
        const InputValue* value = field(record, "value");
        ScriptMovementRecord movement{};
        if (value == nullptr || !exact_fields(*value, {"name", "args"}) ||
            !input_u32(field(record, "id"), movement.code) ||
            !input_string(field(value->as_table(), "name"), movement.name) ||
            movement.name.empty() || !input_u32(field(value->as_table(), "args"), movement.args) ||
            movement.args > 16U ||
            (!operation.movement_catalog.empty() &&
             operation.movement_catalog.back().code >= movement.code))
            return Result<std::monostate>::failure(
                invalid("script-member movement catalog record is invalid"));
        operation.movement_catalog.push_back(std::move(movement));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_production_needs(const InputValue& parameters,
                                                    ScriptMemberOperation& operation) {
    std::vector<const InputValue*> production_needs;
    if (!input_array(field(parameters.as_table(), "productionNeeds"), production_needs) ||
        production_needs.empty())
        return Result<std::monostate>::failure(
            invalid("script-member production needs are invalid"));
    for (const InputValue* value : production_needs) {
        if (!exact_fields(*value, {"operation", "needs"}))
            return Result<std::monostate>::failure(
                invalid("script-member production need record is invalid"));
        ScriptProductionNeed record{};
        std::vector<const InputValue*> needs;
        if (!input_string(field(value->as_table(), "operation"), record.operation) ||
            !input_array(field(value->as_table(), "needs"), needs) || needs.empty() ||
            (!operation.production_needs.empty() &&
             operation.production_needs.back().operation >= record.operation))
            return Result<std::monostate>::failure(
                invalid("script-member production need record is not canonical"));
        for (const InputValue* need : needs) {
            if (!exact_fields(*need, {"kind", "id"}))
                return Result<std::monostate>::failure(
                    invalid("script-member asset need record is invalid"));
            std::string kind;
            std::string id;
            if (!input_string(field(need->as_table(), "kind"), kind) || kind.empty() ||
                kind.find(':') != std::string::npos ||
                !input_string(field(need->as_table(), "id"), id) || id.empty())
                return Result<std::monostate>::failure(
                    invalid("script-member asset need identity is invalid"));
            std::string key = kind;
            key += ":";
            key += id;
            if ((!record.asset_keys.empty() && record.asset_keys.back() >= key))
                return Result<std::monostate>::failure(
                    invalid("script-member asset needs are not canonical"));
            record.asset_keys.push_back(key);
        }
        operation.production_needs.push_back(std::move(record));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_name_catalog(const InputValue* field_value,
                                                std::vector<SourceScriptName>& names,
                                                const char* catalog_message,
                                                const char* record_message,
                                                const char* canonical_message) {
    std::vector<const InputValue*> records;
    if (field_value == nullptr || !input_array(field_value, records))
        return Result<std::monostate>::failure(invalid(catalog_message));
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<std::monostate>::failure(invalid(record_message));
        const auto& entry = value->as_table();
        SourceScriptName name_record{};
        if (!input_u32(field(entry, "id"), name_record.id) ||
            !input_string(field(entry, "value"), name_record.value) || name_record.value.empty() ||
            (!names.empty() && names.back().id >= name_record.id))
            return Result<std::monostate>::failure(invalid(canonical_message));
        names.push_back(std::move(name_record));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_badge_keys(const InputValue& parameters,
                                              ScriptMemberOperation& operation) {
    if (const InputValue* badge_keys = field(parameters.as_table(), "badgeKeys");
        badge_keys != nullptr) {
        std::vector<const InputValue*> badge_names;
        if (!input_array(badge_keys, badge_names))
            return Result<std::monostate>::failure(invalid("script-member badge keys are invalid"));
        for (const InputValue* value : badge_names) {
            std::string key;
            if (!input_string(value, key) || key.empty())
                return Result<std::monostate>::failure(
                    invalid("script-member badge key is invalid"));
            operation.badge_keys.push_back(std::move(key));
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_ribbon_fields(const InputValue& parameters,
                                                 ScriptMemberOperation& operation) {
    if (const InputValue* ribbon_fields = field(parameters.as_table(), "ribbonFields");
        ribbon_fields != nullptr) {
        std::vector<const InputValue*> field_rows;
        if (!input_array(ribbon_fields, field_rows) || field_rows.empty())
            return Result<std::monostate>::failure(
                invalid("script-member ribbon fields are invalid"));
        for (const InputValue* value : field_rows) {
            if (value == nullptr || !exact_fields(*value, {"bitGroup", "bit"}))
                return Result<std::monostate>::failure(
                    invalid("script-member ribbon field is invalid"));
            const auto& entry = value->as_table();
            ScriptRibbonField ribbon{};
            if (!input_string(field(entry, "bitGroup"), ribbon.bit_group) ||
                (ribbon.bit_group != "gba" && ribbon.bit_group != "ds1" &&
                 ribbon.bit_group != "ds2") ||
                !input_u32(field(entry, "bit"), ribbon.bit))
                return Result<std::monostate>::failure(
                    invalid("script-member ribbon field is invalid"));
            operation.ribbon_fields.push_back(std::move(ribbon));
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_event_keys(const InputValue& parameters,
                                              ScriptMemberOperation& operation) {
    if (const InputValue* event_keys = field(parameters.as_table(), "eventKeys");
        event_keys != nullptr) {
        std::vector<const InputValue*> key_rows;
        if (!input_array(event_keys, key_rows) || key_rows.empty())
            return Result<std::monostate>::failure(invalid("script-member event keys are invalid"));
        for (const InputValue* value : key_rows) {
            if (value == nullptr || !exact_fields(*value, {"variable", "magic"}))
                return Result<std::monostate>::failure(
                    invalid("script-member event key is invalid"));
            const auto& entry = value->as_table();
            ScriptEventKey event_key{};
            if (!input_string(field(entry, "variable"), event_key.variable) ||
                event_key.variable.empty() || !input_u32(field(entry, "magic"), event_key.magic))
                return Result<std::monostate>::failure(
                    invalid("script-member event key is invalid"));
            operation.event_keys.push_back(std::move(event_key));
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> read_script_member_banks(const InputValue& parameters,
                                                ScriptMemberOperation& operation) {
    if (const InputValue* banks = field(parameters.as_table(), "memberBanks"); banks != nullptr) {
        std::vector<const InputValue*> bank_records;
        if (!input_array(banks, bank_records))
            return Result<std::monostate>::failure(invalid("script-member banks are invalid"));
        for (const InputValue* value : bank_records) {
            if (!exact_fields(*value, {"memberId", "bankId"}))
                return Result<std::monostate>::failure(
                    invalid("script-member bank record is invalid"));
            const auto& entry = value->as_table();
            SourceScriptBank bank{};
            if (!input_u32(field(entry, "memberId"), bank.member_id) ||
                !input_u32(field(entry, "bankId"), bank.bank_id) ||
                (!operation.member_banks.empty() &&
                 operation.member_banks.back().member_id >= bank.member_id))
                return Result<std::monostate>::failure(
                    invalid("script-member bank records are not canonical"));
            operation.member_banks.push_back(bank);
        }
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<Operation> decode_source_plan(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    if (!empty_record(outputs) || !exact_fields(sources, {"mapMatrices", "scripts", "sound"}) ||
        !exact_fields(parameters, {"mapCatalog", "messageBankIds", "mapDataIds", "stdScriptCatalog",
                                   "scriptMemberBanks", "sequenceSymbols", "scriptConfig"}))
        return Result<Operation>::failure(invalid("source-plan inputs are invalid"));

    SourcePlan plan;
    const auto& source_table = sources.as_table();
    if (!input_source_path(field(source_table, "mapMatrices"), plan.map_matrices_path) ||
        !input_source_path(field(source_table, "scripts"), plan.scripts_path) ||
        !input_source_path(field(source_table, "sound"), plan.sound_path))
        return Result<Operation>::failure(invalid("source-plan source reference is invalid"));

    if (!read_id_catalog(parameters, "messageBankIds", plan.message_bank_ids) ||
        !read_id_catalog(parameters, "mapDataIds", plan.map_data_ids))
        return Result<Operation>::failure(invalid("source-plan static ID catalogs are invalid"));

    if (const auto source_map_catalog = read_source_map_catalog(parameters, plan);
        !source_map_catalog)
        return Result<Operation>::failure(source_map_catalog.error());

    if (const auto source_std_catalog = read_source_std_catalog(parameters, plan);
        !source_std_catalog)
        return Result<Operation>::failure(source_std_catalog.error());

    if (const auto source_script_banks = read_source_script_banks(parameters, plan);
        !source_script_banks)
        return Result<Operation>::failure(source_script_banks.error());

    if (const auto source_sequence_symbols = read_source_sequence_symbols(parameters, plan);
        !source_sequence_symbols)
        return Result<Operation>::failure(source_sequence_symbols.error());

    if (const auto source_script_config = read_source_script_config(parameters, plan);
        !source_script_config)
        return Result<Operation>::failure(source_script_config.error());

    return Result<Operation>::success(Operation{std::move(plan)});
}

Result<Operation> decode_script_member(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!exact_fields(sources, {"scripts"}) || !script_parameters_valid(parameters) ||
        !exact_fields(outputs, {"bundle"}))
        return Result<Operation>::failure(invalid("script-member profile is invalid"));
    ScriptMemberOperation operation{};
    if (!input_source_path(field(sources.as_table(), "scripts"), operation.scripts_path))
        return Result<Operation>::failure(invalid("script-member source is invalid"));
    if (const auto command_catalog = read_script_command_catalog(parameters, operation);
        !command_catalog)
        return Result<Operation>::failure(command_catalog.error());
    if (const auto movement_catalog = read_script_movement_catalog(parameters, operation);
        !movement_catalog)
        return Result<Operation>::failure(movement_catalog.error());
    if (const auto production_needs = read_script_production_needs(parameters, operation);
        !production_needs)
        return Result<Operation>::failure(production_needs.error());

    if (const auto std_names = read_script_name_catalog(
            field(parameters.as_table(), "stdScriptNames"), operation.std_script_names,
            "script-member standard-script catalog is invalid",
            "script-member standard-script name is invalid",
            "script-member standard-script names are not canonical");
        !std_names)
        return Result<Operation>::failure(std_names.error());
    if (const auto variable_names = read_script_name_catalog(
            field(parameters.as_table(), "variableNames"), operation.variable_names,
            "script-member variable catalog is invalid", "script-member variable name is invalid",
            "script-member variable names are not canonical");
        !variable_names)
        return Result<Operation>::failure(variable_names.error());
    if (const InputValue* spawn_field = field(parameters.as_table(), "spawnNames");
        spawn_field != nullptr) {
        if (const auto spawn_names = read_script_name_catalog(
                spawn_field, operation.spawn_names, "script-member spawn catalog is invalid",
                "script-member spawn name is invalid",
                "script-member spawn names are not canonical");
            !spawn_names)
            return Result<Operation>::failure(spawn_names.error());
    }
    if (const auto badge_keys = read_script_badge_keys(parameters, operation); !badge_keys)
        return Result<Operation>::failure(badge_keys.error());
    if (const auto ribbon_fields = read_script_ribbon_fields(parameters, operation); !ribbon_fields)
        return Result<Operation>::failure(ribbon_fields.error());
    if (const auto event_keys = read_script_event_keys(parameters, operation); !event_keys)
        return Result<Operation>::failure(event_keys.error());
    if (const auto member_banks = read_script_member_banks(parameters, operation); !member_banks)
        return Result<Operation>::failure(member_banks.error());

    const InputValue* binding = field(outputs.as_table(), "bundle");
    std::string kind;
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}) ||
        !input_string(field(binding->as_table(), "kind"), kind) || kind != "key" ||
        !input_string(field(binding->as_table(), "directory"), operation.bundle.directory) ||
        !input_string(field(binding->as_table(), "suffix"), operation.bundle.suffix) ||
        operation.bundle.directory != script_generations_directory ||
        operation.bundle.suffix != ".lua" ||
        !valid_generated_file_path(operation.bundle.directory + std::string(40, '0') + "/0000" +
                                   operation.bundle.suffix))
        return Result<Operation>::failure(invalid("script-member output binding is invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_script_summary(const InputValue& sources, const InputValue& parameters,
                                        const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(parameters) ||
        !exact_fields(outputs, {"index", "coverage"}))
        return Result<Operation>::failure(invalid("script-summary profile is invalid"));
    const auto read_file = [](const InputValue* value, std::string_view expected) {
        if (value == nullptr || !exact_fields(*value, {"kind", "path"}))
            return false;
        std::string kind;
        std::string path;
        return input_string(field(value->as_table(), "kind"), kind) && kind == "file" &&
               input_string(field(value->as_table(), "path"), path) && path == expected &&
               valid_generated_file_path(path);
    };
    if (!read_file(field(outputs.as_table(), "index"), script_index_path) ||
        !read_file(field(outputs.as_table(), "coverage"), script_coverage_path))
        return Result<Operation>::failure(invalid("script-summary output paths are invalid"));
    return Result<Operation>::success(
        Operation{ScriptSummaryOperation{FileOutput{std::string(script_index_path)},
                                         FileOutput{std::string(script_coverage_path)}}});
}

Result<OperationSelector> validate_script_member_selector(const InputValue& selector) {
    ScriptMemberSelector selected{};
    if (!exact_fields(selector, {"memberId"}) ||
        !input_u32(field(selector.as_table(), "memberId"), selected.member_id))
        return Result<OperationSelector>::failure(invalid("script-member selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}
Result<std::monostate> validate_source_plan_result(const OperationResult& result) {
    const auto* inventory = std::get_if<SourceInventory>(&result);
    if (inventory == nullptr)
        return Result<std::monostate>::failure(invalid("source-plan result is required"));
    return validate_source_inventory(*inventory);
}
Result<std::monostate> validate_script_summary_result(const OperationResult& result) {
    const auto* summary = std::get_if<ScriptSummaryResult>(&result);
    if (summary == nullptr || summary->generation_key.size() != 40U || summary->marker.empty() ||
        !std::all_of(summary->generation_key.begin(), summary->generation_key.end(),
                     [](unsigned char value) {
                         return (value >= '0' && value <= '9') || (value >= 'a' && value <= 'f');
                     }) ||
        !summary->marker.ends_with(":" + summary->generation_key) || summary->member_ids.empty() ||
        !std::is_sorted(summary->member_ids.begin(), summary->member_ids.end()) ||
        std::adjacent_find(summary->member_ids.begin(), summary->member_ids.end()) !=
            summary->member_ids.end())
        return Result<std::monostate>::failure(invalid("script-summary result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_script_member_selected_result(const OperationSelector& selector,
                                                              const OperationResult& result) {
    const auto* selected = std::get_if<ScriptMemberSelector>(&selector);
    const auto* member = std::get_if<ScriptMemberResult>(&result);
    if (selected == nullptr || member == nullptr || member->member_id != selected->member_id ||
        member->generation_key.size() != 40U || member->marker.empty() ||
        !std::all_of(member->generation_key.begin(), member->generation_key.end(),
                     [](unsigned char value) {
                         return (value >= '0' && value <= '9') || (value >= 'a' && value <= 'f');
                     }) ||
        member->marker != member->generation_key + ":member:" + std::to_string(member->member_id) ||
        member->resources.empty() || member->resources.size() != member->source_offsets.size() ||
        member->resources.size() != member->resource_facts.size() ||
        member->instruction_count < member->resources.size() ||
        !std::is_sorted(
            member->unsupported.begin(), member->unsupported.end(),
            [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                return left.source_offset < right.source_offset;
            }) ||
        !std::is_sorted(member->audio_sequences.begin(), member->audio_sequences.end()) ||
        std::adjacent_find(member->audio_sequences.begin(), member->audio_sequences.end()) !=
            member->audio_sequences.end() ||
        !std::is_sorted(member->script_targets.begin(), member->script_targets.end()) ||
        std::adjacent_find(member->script_targets.begin(), member->script_targets.end()) !=
            member->script_targets.end() ||
        !std::is_sorted(member->asset_needs.begin(), member->asset_needs.end()) ||
        std::adjacent_find(member->asset_needs.begin(), member->asset_needs.end()) !=
            member->asset_needs.end() ||
        !std::all_of(
            member->asset_needs.begin(), member->asset_needs.end(),
            [](const std::string& key) {
                const std::size_t separator = key.find(':');
                return separator != std::string::npos && separator != 0U &&
                       separator + 1U < key.size();
            })) {
        return Result<std::monostate>::failure(invalid("script-member result is invalid"));
    }
    for (const ScriptUnsupported& unsupported : member->unsupported) {
        if (unsupported.original_name.empty() || unsupported.source_offset == 0U)
            return Result<std::monostate>::failure(
                invalid("script-member unsupported provenance is invalid"));
    }
    std::set<std::string> resource_audio;
    std::set<std::string> resource_targets;
    std::set<std::string> resource_assets;
    std::vector<ScriptUnsupported> resource_unsupported;
    for (std::size_t index = 0; index < member->resources.size(); ++index) {
        const ScriptMemberResourceFacts& facts = member->resource_facts[index];
        const auto sorted_unique = [](const std::vector<std::string>& values) {
            return std::is_sorted(values.begin(), values.end()) &&
                   std::adjacent_find(values.begin(), values.end()) == values.end();
        };
        if (member->resources[index].script_index != index ||
            member->resources[index].resource_id.empty() ||
            facts.script_index != member->resources[index].script_index ||
            facts.resource_id != member->resources[index].resource_id ||
            facts.source_offset != member->source_offsets[index] || facts.instruction_count == 0U ||
            facts.reachable_instruction_count > facts.instruction_count ||
            facts.unsupported.size() > facts.reachable_instruction_count || facts.opcodes.empty() ||
            !sorted_unique(facts.audio_sequences) || !sorted_unique(facts.script_targets) ||
            !sorted_unique(facts.asset_needs) ||
            !std::is_sorted(
                facts.opcodes.begin(), facts.opcodes.end(),
                [](const ScriptOpcodeCoverage& left, const ScriptOpcodeCoverage& right) {
                    return left.opcode < right.opcode;
                }))
            return Result<std::monostate>::failure(
                invalid("script-member resource facts are invalid"));
        for (const ScriptOpcodeCoverage& opcode : facts.opcodes) {
            if (opcode.name.empty() || opcode.occurrences == 0U ||
                opcode.unsupported_occurrences > opcode.occurrences)
                return Result<std::monostate>::failure(
                    invalid("script-member opcode coverage is invalid"));
        }
        for (const ScriptUnsupported& unsupported : facts.unsupported) {
            if (unsupported.original_name.empty() || unsupported.source_offset == 0U)
                return Result<std::monostate>::failure(
                    invalid("script-member resource provenance is invalid"));
            resource_unsupported.push_back(unsupported);
        }
        resource_audio.insert(facts.audio_sequences.begin(), facts.audio_sequences.end());
        resource_targets.insert(facts.script_targets.begin(), facts.script_targets.end());
        resource_assets.insert(facts.asset_needs.begin(), facts.asset_needs.end());
    }
    const std::uint64_t fact_reachable_count = std::accumulate(
        member->resource_facts.begin(), member->resource_facts.end(), std::uint64_t{0},
        [](std::uint64_t total, const ScriptMemberResourceFacts& facts) {
            return total + facts.reachable_instruction_count;
        });
    if (fact_reachable_count != member->reachable_instruction_count)
        return Result<std::monostate>::failure(
            invalid("script-member reachable totals do not match resource facts"));
    const std::uint64_t fact_instruction_count = std::accumulate(
        member->resource_facts.begin(), member->resource_facts.end(), std::uint64_t{0},
        [](std::uint64_t total, const ScriptMemberResourceFacts& facts) {
            return total + facts.instruction_count;
        });
    if (fact_instruction_count != member->instruction_count)
        return Result<std::monostate>::failure(
            invalid("script-member instruction totals do not match resource facts"));
    std::sort(resource_unsupported.begin(), resource_unsupported.end(),
              [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                  return left.source_offset < right.source_offset;
              });
    if (std::vector<std::string>(resource_audio.begin(), resource_audio.end()) !=
            member->audio_sequences ||
        std::vector<std::string>(resource_targets.begin(), resource_targets.end()) !=
            member->script_targets ||
        std::vector<std::string>(resource_assets.begin(), resource_assets.end()) !=
            member->asset_needs ||
        resource_unsupported != member->unsupported)
        return Result<std::monostate>::failure(
            invalid("script-member aggregate differs from ordered resource facts"));
    return Result<std::monostate>::success();
}
Result<std::monostate>
validate_script_summary_result_paths(const OperationResult&,
                                     const std::vector<std::string>& output_paths) {
    const std::vector<std::string> required{std::string(script_index_path),
                                            std::string(script_coverage_path)};
    std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == required.size() && actual.size() == required.size() &&
                   std::all_of(required.begin(), required.end(),
                               [&](const std::string& path) { return actual.contains(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("script-summary output paths are invalid"));
}

} // namespace portemon::runtime::producer::operation_detail
