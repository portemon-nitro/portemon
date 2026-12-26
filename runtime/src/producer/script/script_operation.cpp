// Script member/summary and source-plan operation arms.
#include "runtime/src/producer/script/script_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <map>
#include <numeric>
#include <set>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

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

    const auto& parameter_table = parameters.as_table();
    const auto read_ids = [&](std::string_view field_name, std::vector<std::uint32_t>& ids) {
        std::vector<const InputValue*> values;
        if (!input_array(field(parameter_table, field_name), values))
            return false;
        for (const InputValue* value : values) {
            std::uint32_t id = 0;
            if (!input_u32(value, id))
                return false;
            ids.push_back(id);
        }
        return std::is_sorted(ids.begin(), ids.end()) &&
               std::adjacent_find(ids.begin(), ids.end()) == ids.end();
    };
    if (!read_ids("messageBankIds", plan.message_bank_ids) ||
        !read_ids("mapDataIds", plan.map_data_ids))
        return Result<Operation>::failure(invalid("source-plan static ID catalogs are invalid"));

    std::vector<const InputValue*> records;
    if (!input_array(field(parameter_table, "mapCatalog"), records) || records.empty())
        return Result<Operation>::failure(invalid("source-plan map catalog is invalid"));
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                                   "mapSection", "mapSectionNativeId", "followMode",
                                   "momCallIntroParam", "outgoingCalls", "incomingCalls"}))
            return Result<Operation>::failure(invalid("source-plan map record is invalid"));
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
            return Result<Operation>::failure(invalid("source-plan map catalog is not canonical"));
        record.map_section_native_id = static_cast<std::uint16_t>(section_id);
        plan.map_catalog.push_back(std::move(record));
    }

    const InputValue* std_value = field(parameter_table, "stdScriptCatalog");
    if (std_value == nullptr || !exact_fields(*std_value, {"names", "groups"}))
        return Result<Operation>::failure(
            invalid("source-plan standard-script catalog is invalid"));
    const auto& std_table = std_value->as_table();
    std::vector<const InputValue*> std_records;
    if (!input_array(field(std_table, "names"), std_records))
        return Result<Operation>::failure(invalid("source-plan standard-script names are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<Operation>::failure(
                invalid("source-plan standard-script name is invalid"));
        const auto& entry = value->as_table();
        SourceScriptName script_name{};
        if (!input_u32(field(entry, "id"), script_name.id) ||
            !input_string(field(entry, "value"), script_name.value) ||
            (!plan.std_script_names.empty() && plan.std_script_names.back().id >= script_name.id))
            return Result<Operation>::failure(
                invalid("source-plan standard-script names are not canonical"));
        plan.std_script_names.push_back(std::move(script_name));
    }
    std_records.clear();
    if (!input_array(field(std_table, "groups"), std_records))
        return Result<Operation>::failure(
            invalid("source-plan standard-script groups are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"threshold", "member"}))
            return Result<Operation>::failure(
                invalid("source-plan standard-script group is invalid"));
        const auto& entry = value->as_table();
        SourceScriptGroup group{};
        if (!input_u32(field(entry, "threshold"), group.threshold) ||
            !input_u32(field(entry, "member"), group.member) ||
            (!plan.std_script_groups.empty() &&
             plan.std_script_groups.back().threshold >= group.threshold))
            return Result<Operation>::failure(
                invalid("source-plan standard-script groups are not canonical"));
        plan.std_script_groups.push_back(group);
    }

    std_records.clear();
    if (!input_array(field(parameter_table, "scriptMemberBanks"), std_records))
        return Result<Operation>::failure(invalid("source-plan script member banks are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"memberId", "bankId"}))
            return Result<Operation>::failure(invalid("source-plan script bank record is invalid"));
        const auto& entry = value->as_table();
        SourceScriptBank bank{};
        if (!input_u32(field(entry, "memberId"), bank.member_id) ||
            !input_u32(field(entry, "bankId"), bank.bank_id) ||
            (!plan.script_member_banks.empty() &&
             plan.script_member_banks.back().member_id >= bank.member_id))
            return Result<Operation>::failure(
                invalid("source-plan script bank records are not canonical"));
        plan.script_member_banks.push_back(bank);
    }
    std_records.clear();
    if (!input_array(field(parameter_table, "sequenceSymbols"), std_records))
        return Result<Operation>::failure(invalid("source-plan sequence symbols are invalid"));
    for (const InputValue* value : std_records) {
        if (!exact_fields(*value, {"sequenceId", "symbol"}))
            return Result<Operation>::failure(invalid("source-plan sequence symbol is invalid"));
        const auto& entry = value->as_table();
        SourceSequenceSymbol sequence{};
        if (!input_u32(field(entry, "sequenceId"), sequence.sequence_id) ||
            !input_string(field(entry, "symbol"), sequence.symbol) ||
            (!plan.sequence_symbols.empty() && std::tie(plan.sequence_symbols.back().sequence_id,
                                                        plan.sequence_symbols.back().symbol) >=
                                                   std::tie(sequence.sequence_id, sequence.symbol)))
            return Result<Operation>::failure(
                invalid("source-plan sequence symbols are not canonical"));
        plan.sequence_symbols.push_back(std::move(sequence));
    }
    const InputValue* script_config = field(parameter_table, "scriptConfig");
    if (script_config == nullptr ||
        !exact_fields(*script_config,
                      {"cacheFormat", "indexSchema", "memberSchema", "commandCatalog", "stdCatalog",
                       "memberBanks", "archiveSymbol", "archiveAlias", "archiveNarcId"}))
        return Result<Operation>::failure(invalid("source-plan script identity is invalid"));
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
        return Result<Operation>::failure(invalid("source-plan script identity is malformed"));
    plan.script_config.archive_narc_id = narc_id;
    return Result<Operation>::success(Operation{std::move(plan)});
}
Result<Operation> decode_script_member(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    const auto script_parameters_valid = [&parameters]() {
        if (!parameters.is_table())
            return false;
        constexpr std::array<std::string_view, 10> allowed{
            "commandCatalog", "movementCatalog", "productionNeeds", "stdScriptNames",
            "variableNames",  "spawnNames",      "badgeKeys",       "ribbonFields",
            "eventKeys",      "memberBanks"};
        constexpr std::array<std::string_view, 5> required{"commandCatalog", "movementCatalog",
                                                           "productionNeeds", "stdScriptNames",
                                                           "variableNames"};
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
    };
    if (!exact_fields(sources, {"scripts"}) || !script_parameters_valid() ||
        !exact_fields(outputs, {"bundle"}))
        return Result<Operation>::failure(invalid("script-member profile is invalid"));
    ScriptMemberOperation operation{};
    if (!input_source_path(field(sources.as_table(), "scripts"), operation.scripts_path))
        return Result<Operation>::failure(invalid("script-member source is invalid"));
    const auto read_widths = [](const InputValue* value, std::vector<std::uint8_t>& widths) {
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
    };
    const auto read_optional_u32 = [](const InputValue* value, std::optional<std::uint32_t>& out) {
        if (value == nullptr)
            return true;
        std::uint32_t parsed = 0;
        if (!input_u32(value, parsed))
            return false;
        out = parsed;
        return true;
    };
    const auto read_optional_string = [](const InputValue* value, std::optional<std::string>& out) {
        if (value == nullptr)
            return true;
        std::string parsed;
        if (!input_string(value, parsed) || parsed.empty())
            return false;
        out = std::move(parsed);
        return true;
    };
    std::vector<const InputValue*> catalog_records;
    if (!input_array(field(parameters.as_table(), "commandCatalog"), catalog_records) ||
        catalog_records.empty())
        return Result<Operation>::failure(invalid("script-member command catalog is invalid"));
    for (const InputValue* record_value : catalog_records) {
        if (!exact_fields(*record_value, {"id", "value"}))
            return Result<Operation>::failure(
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
            return Result<Operation>::failure(
                invalid("script-member command catalog record is invalid"));
        if (const InputValue* variants = field(value->as_table(), "variants")) {
            std::vector<const InputValue*> variant_values;
            if (!input_array(variants, variant_values) || variant_values.empty())
                return Result<Operation>::failure(
                    invalid("script-member command variant list is invalid"));
            for (const InputValue* variant_value : variant_values) {
                if (!exact_fields(*variant_value, {"extra", "when"}))
                    return Result<Operation>::failure(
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
                    return Result<Operation>::failure(
                        invalid("script-member command variant is invalid"));
                if (const InputValue* values = field(when->as_table(), "values")) {
                    std::vector<const InputValue*> candidates;
                    if (!input_array(values, candidates) || candidates.empty())
                        return Result<Operation>::failure(
                            invalid("script-member command variant is invalid"));
                    for (const InputValue* candidate : candidates) {
                        std::uint32_t parsed = 0;
                        if (!input_u32(candidate, parsed))
                            return Result<Operation>::failure(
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
    std::vector<const InputValue*> movement_records;
    if (!input_array(field(parameters.as_table(), "movementCatalog"), movement_records) ||
        movement_records.empty())
        return Result<Operation>::failure(invalid("script-member movement catalog is invalid"));
    for (const InputValue* record_value : movement_records) {
        if (!exact_fields(*record_value, {"id", "value"}))
            return Result<Operation>::failure(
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
            return Result<Operation>::failure(
                invalid("script-member movement catalog record is invalid"));
        operation.movement_catalog.push_back(std::move(movement));
    }
    std::vector<const InputValue*> production_needs;
    if (!input_array(field(parameters.as_table(), "productionNeeds"), production_needs) ||
        production_needs.empty())
        return Result<Operation>::failure(invalid("script-member production needs are invalid"));
    for (const InputValue* value : production_needs) {
        if (!exact_fields(*value, {"operation", "needs"}))
            return Result<Operation>::failure(
                invalid("script-member production need record is invalid"));
        ScriptProductionNeed record{};
        std::vector<const InputValue*> needs;
        if (!input_string(field(value->as_table(), "operation"), record.operation) ||
            !input_array(field(value->as_table(), "needs"), needs) || needs.empty() ||
            (!operation.production_needs.empty() &&
             operation.production_needs.back().operation >= record.operation))
            return Result<Operation>::failure(
                invalid("script-member production need record is not canonical"));
        for (const InputValue* need : needs) {
            if (!exact_fields(*need, {"kind", "id"}))
                return Result<Operation>::failure(
                    invalid("script-member asset need record is invalid"));
            std::string kind;
            std::string id;
            if (!input_string(field(need->as_table(), "kind"), kind) || kind.empty() ||
                kind.find(':') != std::string::npos ||
                !input_string(field(need->as_table(), "id"), id) || id.empty())
                return Result<Operation>::failure(
                    invalid("script-member asset need identity is invalid"));
            std::string key = kind;
            key += ":";
            key += id;
            if ((!record.asset_keys.empty() && record.asset_keys.back() >= key))
                return Result<Operation>::failure(
                    invalid("script-member asset needs are not canonical"));
            record.asset_keys.push_back(key);
        }
        operation.production_needs.push_back(std::move(record));
    }
    std::vector<const InputValue*> std_names;
    if (!input_array(field(parameters.as_table(), "stdScriptNames"), std_names))
        return Result<Operation>::failure(
            invalid("script-member standard-script catalog is invalid"));
    for (const InputValue* value : std_names) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<Operation>::failure(
                invalid("script-member standard-script name is invalid"));
        SourceScriptName name_record{};
        if (!input_u32(field(value->as_table(), "id"), name_record.id) ||
            !input_string(field(value->as_table(), "value"), name_record.value) ||
            name_record.value.empty() ||
            (!operation.std_script_names.empty() &&
             operation.std_script_names.back().id >= name_record.id))
            return Result<Operation>::failure(
                invalid("script-member standard-script names are not canonical"));
        operation.std_script_names.push_back(std::move(name_record));
    }
    std::vector<const InputValue*> variable_names;
    if (!input_array(field(parameters.as_table(), "variableNames"), variable_names))
        return Result<Operation>::failure(invalid("script-member variable catalog is invalid"));
    for (const InputValue* value : variable_names) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<Operation>::failure(invalid("script-member variable name is invalid"));
        SourceScriptName name_record{};
        if (!input_u32(field(value->as_table(), "id"), name_record.id) ||
            !input_string(field(value->as_table(), "value"), name_record.value) ||
            name_record.value.empty() ||
            (!operation.variable_names.empty() &&
             operation.variable_names.back().id >= name_record.id))
            return Result<Operation>::failure(
                invalid("script-member variable names are not canonical"));
        operation.variable_names.push_back(std::move(name_record));
    }
    if (const InputValue* spawn_field = field(parameters.as_table(), "spawnNames");
        spawn_field != nullptr) {
        std::vector<const InputValue*> spawn_names;
        if (!input_array(spawn_field, spawn_names))
            return Result<Operation>::failure(invalid("script-member spawn catalog is invalid"));
        for (const InputValue* value : spawn_names) {
            if (!exact_fields(*value, {"id", "value"}))
                return Result<Operation>::failure(invalid("script-member spawn name is invalid"));
            SourceScriptName name_record{};
            if (!input_u32(field(value->as_table(), "id"), name_record.id) ||
                !input_string(field(value->as_table(), "value"), name_record.value) ||
                name_record.value.empty() ||
                (!operation.spawn_names.empty() &&
                 operation.spawn_names.back().id >= name_record.id))
                return Result<Operation>::failure(
                    invalid("script-member spawn names are not canonical"));
            operation.spawn_names.push_back(std::move(name_record));
        }
    }
    if (const InputValue* badge_keys = field(parameters.as_table(), "badgeKeys");
        badge_keys != nullptr) {
        std::vector<const InputValue*> badge_names;
        if (!input_array(badge_keys, badge_names))
            return Result<Operation>::failure(invalid("script-member badge keys are invalid"));
        for (const InputValue* value : badge_names) {
            std::string key;
            if (!input_string(value, key) || key.empty())
                return Result<Operation>::failure(invalid("script-member badge key is invalid"));
            operation.badge_keys.push_back(std::move(key));
        }
    }
    if (const InputValue* ribbon_fields = field(parameters.as_table(), "ribbonFields");
        ribbon_fields != nullptr) {
        std::vector<const InputValue*> field_rows;
        if (!input_array(ribbon_fields, field_rows) || field_rows.empty())
            return Result<Operation>::failure(invalid("script-member ribbon fields are invalid"));
        for (const InputValue* value : field_rows) {
            if (value == nullptr || !exact_fields(*value, {"bitGroup", "bit"}))
                return Result<Operation>::failure(invalid("script-member ribbon field is invalid"));
            const auto& entry = value->as_table();
            ScriptRibbonField ribbon{};
            if (!input_string(field(entry, "bitGroup"), ribbon.bit_group) ||
                (ribbon.bit_group != "gba" && ribbon.bit_group != "ds1" &&
                 ribbon.bit_group != "ds2") ||
                !input_u32(field(entry, "bit"), ribbon.bit))
                return Result<Operation>::failure(invalid("script-member ribbon field is invalid"));
            operation.ribbon_fields.push_back(std::move(ribbon));
        }
    }
    if (const InputValue* event_keys = field(parameters.as_table(), "eventKeys");
        event_keys != nullptr) {
        std::vector<const InputValue*> key_rows;
        if (!input_array(event_keys, key_rows) || key_rows.empty())
            return Result<Operation>::failure(invalid("script-member event keys are invalid"));
        for (const InputValue* value : key_rows) {
            if (value == nullptr || !exact_fields(*value, {"variable", "magic"}))
                return Result<Operation>::failure(invalid("script-member event key is invalid"));
            const auto& entry = value->as_table();
            ScriptEventKey event_key{};
            if (!input_string(field(entry, "variable"), event_key.variable) ||
                event_key.variable.empty() || !input_u32(field(entry, "magic"), event_key.magic))
                return Result<Operation>::failure(invalid("script-member event key is invalid"));
            operation.event_keys.push_back(std::move(event_key));
        }
    }
    if (const InputValue* banks = field(parameters.as_table(), "memberBanks"); banks != nullptr) {
        std::vector<const InputValue*> bank_records;
        if (!input_array(banks, bank_records))
            return Result<Operation>::failure(invalid("script-member banks are invalid"));
        for (const InputValue* value : bank_records) {
            if (!exact_fields(*value, {"memberId", "bankId"}))
                return Result<Operation>::failure(invalid("script-member bank record is invalid"));
            const auto& entry = value->as_table();
            SourceScriptBank bank{};
            if (!input_u32(field(entry, "memberId"), bank.member_id) ||
                !input_u32(field(entry, "bankId"), bank.bank_id) ||
                (!operation.member_banks.empty() &&
                 operation.member_banks.back().member_id >= bank.member_id))
                return Result<Operation>::failure(
                    invalid("script-member bank records are not canonical"));
            operation.member_banks.push_back(bank);
        }
    }
    const InputValue* binding = field(outputs.as_table(), "bundle");
    std::string kind;
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}) ||
        !input_string(field(binding->as_table(), "kind"), kind) || kind != "key" ||
        !input_string(field(binding->as_table(), "directory"), operation.bundle.directory) ||
        !input_string(field(binding->as_table(), "suffix"), operation.bundle.suffix) ||
        operation.bundle.directory != "data/generated/script/generations/" ||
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
    if (!read_file(field(outputs.as_table(), "index"), "data/generated/script/active/index.lua") ||
        !read_file(field(outputs.as_table(), "coverage"),
                   "data/generated/script/active/coverage.md"))
        return Result<Operation>::failure(invalid("script-summary output paths are invalid"));
    return Result<Operation>::success(
        Operation{ScriptSummaryOperation{FileOutput{"data/generated/script/active/index.lua"},
                                         FileOutput{"data/generated/script/active/coverage.md"}}});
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
    const std::vector<std::string> required{"data/generated/script/active/index.lua",
                                            "data/generated/script/active/coverage.md"};
    std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == required.size() && actual.size() == required.size() &&
                   std::all_of(required.begin(), required.end(),
                               [&](const std::string& path) { return actual.contains(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("script-summary output paths are invalid"));
}

namespace {

Result<std::string> lua_string_literal(std::string_view value) {
    auto encoded = codec::encode_lua_data(literal_string(std::string(value)));
    if (!encoded)
        return Result<std::string>::failure(encoded.error());
    if (encoded.value().size() < 8U || !encoded.value().starts_with("return ") ||
        encoded.value().back() != '\n')
        return Result<std::string>::failure(
            invalid("Lua string encoder returned malformed output"));
    return Result<std::string>::success(encoded.value().substr(7U, encoded.value().size() - 8U));
}

// One lowered script step: op name, ordered fields, provenance offsets/opcodes.
struct ScriptStep final {
    std::string_view op;
    std::vector<std::pair<std::string_view, LiteralValue>> fields;
    std::vector<std::uint32_t> offsets;
    std::vector<std::uint32_t> opcodes;
};

enum class ScriptOperandKind {
    variable,
    actor,
    direction,
    message,
    literal,
    raw,
    boolean,
    external_message
};

struct ScriptFieldSpec final {
    std::string_view name;
    std::int32_t operand = -1;
    ScriptOperandKind kind = ScriptOperandKind::raw;
    std::string_view raw;
};

struct ScriptSimpleArm final {
    std::string_view command;
    std::size_t operand_count;
    std::string_view op;
    std::array<ScriptFieldSpec, 8> fields;
};

Result<std::string> render_step_value(const LiteralValue& value) {
    if (std::holds_alternative<std::monostate>(value.value))
        return Result<std::string>::success("nil");
    if (const auto* boolean = std::get_if<bool>(&value.value))
        return Result<std::string>::success(*boolean ? "true" : "false");
    if (const auto* number = std::get_if<double>(&value.value)) {
        if (*number == static_cast<double>(static_cast<std::int64_t>(*number)))
            return Result<std::string>::success(std::to_string(static_cast<std::int64_t>(*number)));
        auto encoded = codec::encode_lua_data(value);
        if (!encoded)
            return Result<std::string>::failure(encoded.error());
        return Result<std::string>::success(
            encoded.value().substr(7U, encoded.value().size() - 8U));
    }
    if (const auto* string = std::get_if<std::string>(&value.value))
        return lua_string_literal(*string);
    const auto& owner = std::get<LiteralValue::TableOwner>(value.value);
    if (!owner)
        return Result<std::string>::failure(invalid("script step table owner is empty"));
    if (owner->entries.empty())
        return Result<std::string>::success("{}");
    std::string rendered = "{ ";
    bool first = true;
    for (const LiteralEntry& entry : owner->entries) {
        if (!first)
            rendered += ", ";
        first = false;
        if (const auto* key = std::get_if<std::string>(&entry.key.value)) {
            const bool identifier = !key->empty() &&
                                    ((*key)[0] == '_' || ((*key)[0] >= 'A' && (*key)[0] <= 'Z') ||
                                     ((*key)[0] >= 'a' && (*key)[0] <= 'z')) &&
                                    std::all_of(key->begin(), key->end(), [](char ch) {
                                        return ch == '_' || (ch >= 'A' && ch <= 'Z') ||
                                               (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
                                    });
            if (identifier) {
                rendered += *key;
            } else {
                auto quoted = lua_string_literal(*key);
                if (!quoted)
                    return Result<std::string>::failure(quoted.error());
                rendered += "[" + quoted.value() + "]";
            }
        } else {
            rendered += "[" + std::to_string(std::get<std::int64_t>(entry.key.value)) + "]";
        }
        auto field_value = render_step_value(entry.value);
        if (!field_value)
            return field_value;
        rendered += " = " + field_value.value();
    }
    rendered += " }";
    return Result<std::string>::success(std::move(rendered));
}

Result<std::string> serialize_script_step(const ScriptStep& step) {
    auto op = lua_string_literal(step.op);
    if (!op)
        return Result<std::string>::failure(op.error());
    std::string serialized = "        { op = " + op.value();
    for (const auto& [name, value] : step.fields) {
        auto rendered = render_step_value(value);
        if (!rendered)
            return Result<std::string>::failure(rendered.error());
        serialized += ", " + std::string(name) + " = " + rendered.value();
    }
    if (!step.offsets.empty()) {
        serialized += ", provenance = { offsets = {";
        for (std::size_t index = 0; index < step.offsets.size(); ++index) {
            if (index != 0U)
                serialized += ",";
            serialized +=
                " [" + std::to_string(index + 1U) + "] = " + std::to_string(step.offsets[index]);
        }
        serialized += " }, opcodes = {";
        for (std::size_t index = 0; index < step.opcodes.size(); ++index) {
            if (index != 0U)
                serialized += ",";
            serialized +=
                " [" + std::to_string(index + 1U) + "] = " + std::to_string(step.opcodes[index]);
        }
        serialized += " } }";
    }
    serialized += " },\n";
    return Result<std::string>::success(std::move(serialized));
}

inline constexpr std::array<ScriptSimpleArm, 329> script_simple_arms{{
    {"ScrCmd_AddVar",
     2U,
     "add_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_AdjustPokeathlonStat11",
     2U,
     "pokeathlon_adjust_fan_count",
     {{{"subtract", 0, ScriptOperandKind::boolean, ""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_AnimApricornTree",
     1U,
     "apricorn_tree_anim",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ApricornTreeGetApricorn",
     1U,
     "apricorn_tree_color",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_AzaleaGymSpinarak",
     1U,
     "gym_spinarak",
     {{{"selector", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_AzaleaGymSwitch",
     1U,
     "gym_switch",
     {{{"switchNumber", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BankOrWalletIsFull",
     2U,
     "bank_overflow_check",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BankTransaction",
     2U,
     "bank_transaction",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BattleTowerClaimRecordMilestone",
     2U,
     "battle_tower_milestone_claim",
     {{{"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BattleTowerGetRecordMilestone",
     2U,
     "battle_tower_milestone_read",
     {{{"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferApricornName",
     2U,
     "apricorn_name",
     {{{"slot", 0, ScriptOperandKind::literal, ""},
       {"color", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferBugContestMonNick",
     2U,
     "bug_contest_nickname_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferBugContestWinner",
     1U,
     "bug_contest_winner_buffer",
     {{{"rank", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferDaycareMonGrowth",
     2U,
     "daycare_growth",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferDaycareMonStats",
     4U,
     "daycare_mon_stats",
     {{{"nicknameBuffer", 0, ScriptOperandKind::variable, ""},
       {"levelBuffer", 1, ScriptOperandKind::variable, ""},
       {"genderBuffer", 2, ScriptOperandKind::variable, ""},
       {"slot", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferDaycareWithdrawCost",
     2U,
     "daycare_withdraw_cost",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferEasyChatWord",
     2U,
     "easy_chat_buffer",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"word", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferMonSize",
     3U,
     "buffer_mon_size",
     {{{"wholeBuffer", 0, ScriptOperandKind::variable, ""},
       {"fractionBuffer", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferPlayerUnionAvatarClassName",
     1U,
     "buffer_union_avatar_class",
     {{{"slot", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferRecordSize",
     3U,
     "buffer_record_size",
     {{{"wholeBuffer", 0, ScriptOperandKind::variable, ""},
       {"fractionBuffer", 1, ScriptOperandKind::variable, ""},
       {"species", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferRibbonName",
     2U,
     "buffer_ribbon_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"ribbon", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferSafariZoneObjectName",
     2U,
     "safari_object_name_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"objectId", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferStatName",
     2U,
     "buffer_stat_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"stat", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferTypeName",
     2U,
     "buffer_type_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"type", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BufferUnionRoomPartnerLanguage",
     1U,
     "union_partner_language",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BugContestAction",
     2U,
     "bug_contest_action",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"weekday", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_BugContestGetTimeLeft",
     1U,
     "bug_contest_time_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CameronPhoto",
     1U,
     "cameron_photo",
     {{{"photoId", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CanGiveAccessory",
     3U,
     "can_give_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Capitalize",
     1U,
     "buffer_capitalize",
     {{{"slot", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckAllTrendySayingsUnlocked",
     1U,
     "easy_chat_all_trendy",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckAthletePoints",
     2U,
     "athlete_points_check",
     {{{"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckBankBalance",
     2U,
     "bank_balance_check",
     {{{"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckBattlePoints",
     2U,
     "battle_points_check",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckBattleWon",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"native_won\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckCoinsImmediate",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"balance\""},
       {"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckCoinsVar",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"balance\""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckDaycareEgg",
     1U,
     "daycare_check_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckEasyChatWordsMatchFixedPhrase",
     5U,
     "easy_chat_fixed_phrase",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckGameClearFlag",
     1U,
     "check_game_clear",
     {{{"flag", -1, ScriptOperandKind::raw, "\"FLAG_GAME_CLEAR\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckGiftAccessoriesFull",
     1U,
     "check_gift_accessories_full",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckGiveCoins",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"can_give\""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckHallOfFameSaveInvalid",
     1U,
     "pc_hof_status",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckHasAllBackdrops",
     1U,
     "check_has_all_backdrops",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckJohtoDexComplete",
     1U,
     "pokedex_complete",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckKyogreGroudonInParty",
     1U,
     "check_kyogre_groudon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckMonSeen",
     2U,
     "has_seen_species",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckNationalDexComplete",
     1U,
     "pokedex_complete",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckPokeathlonDailyMartHasStock",
     1U,
     "mart_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"athlete_available\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckPokedex",
     1U,
     "has_pokedex",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckRegisteredPhoneNumber",
     2U,
     "pokegear_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"contact_registered\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckReturnLoanMon",
     3U,
     "check_return_loan_mon",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckRunningShoes",
     1U,
     "check_running_shoes",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckSafariObjectPlacement",
     1U,
     "safari_placement_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckSafariZoneChallengeCompleted",
     2U,
     "safari_challenge_check",
     {{{"stage", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckSafariZoneLinked",
     1U,
     "safari_linked_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CheckSeenAllLetterUnown",
     1U,
     "caught_all_unown_letters",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ChoosePartyMonForDayCare",
     1U,
     "party_select",
     {{{"policy", -1, ScriptOperandKind::raw, "\"daycare_store\""},
       {"initialSlot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CianwoodGymTurnWinch",
     1U,
     "gym_winch",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ClearFlag",
     1U,
     "clear_flag",
     {{{"flag", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ClearFlagVar",
     1U,
     "clear_flag",
     {{{"flag", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ClearPhoneRematchSeeking",
     1U,
     "pokegear_update",
     {{{"kind", -1, ScriptOperandKind::raw, "\"clear_rematch_seeking\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CopyVar",
     2U,
     "copy_var",
     {{{"destination", 0, ScriptOperandKind::variable, ""},
       {"source", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountAliveMons",
     2U,
     "count_alive_mons",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"excludeSlot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountAliveMonsAndPC",
     1U,
     "count_alive_mons_and_pc",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountBadges",
     1U,
     "count_badges",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountFossils",
     1U,
     "count_fossils",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountJohtoDexOwned",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"kind", -1, ScriptOperandKind::raw, "\"caught\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountJohtoDexSeen",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"kind", -1, ScriptOperandKind::raw, "\"seen\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountMailboxMessages",
     1U,
     "pc_count",
     {{{"kind", -1, ScriptOperandKind::raw, "\"mailbox\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountMonMoves",
     2U,
     "count_mon_moves",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountNationalDexOwned",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"kind", -1, ScriptOperandKind::raw, "\"caught\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountNationalDexSeen",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"kind", -1, ScriptOperandKind::raw, "\"seen\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountPCEmptySpace",
     1U,
     "pc_empty_space",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountPartyMonsOfSpecies",
     2U,
     "count_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountPokeathlonDataCardsBought",
     1U,
     "mart_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"card_prefix\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountSavedPhotos",
     1U,
     "pc_count",
     {{{"kind", -1, ScriptOperandKind::raw, "\"photos\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CountUnownLettersRegistered",
     1U,
     "caught_unown_count",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CreateCameraTarget",
     2U,
     "camera_focus_set",
     {{{"fieldX", 0, ScriptOperandKind::variable, ""},
       {"fieldZ", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_CreateRoamer",
     1U,
     "create_roamer",
     {{{"slot", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_DaycareSanitizeMon",
     2U,
     "daycare_sanitize_mon",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_DebugWatch",
     1U,
     "discard_value",
     {{{"value", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_DecorationMart",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"decoration\""},
       {"selector", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_DoorAnimationClose",
     1U,
     "prop_animation_play",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"direction", -1, ScriptOperandKind::raw, "\"reverse\""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_DoorAnimationOpen",
     1U,
     "prop_animation_play",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"direction", -1, ScriptOperandKind::raw, "\"forward\""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_EcruteakGymExtinguishCandle",
     1U,
     "gym_candle_extinguish",
     {{{"useLastInteracted", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_EditBattleGreeting",
     1U,
     "easy_chat_greeting",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ElevatorAnim",
     2U,
     "elevator_anim",
     {{{"direction", 0, ScriptOperandKind::variable, ""},
       {"length", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ElevatorCurFloorBox",
     4U,
     "floor_window_show",
     {{{"tileX", 0, ScriptOperandKind::literal, ""},
       {"tileY", 1, ScriptOperandKind::literal, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"floor", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_EncounterMusic",
     1U,
     "trainer_encounter_music",
     {{{"trainer", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FadeInBGM",
     1U,
     "fade_music_in",
     {{{"durationTicks", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FadeOutBGM",
     2U,
     "fade_music_out",
     {{{"target", 0, ScriptOperandKind::literal, ""},
       {"durationTicks", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FashionEntrySetMailWord",
     1U,
     "fashion_title_word",
     {{{"word", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FirstAliveMonHasType",
     2U,
     "party_lead_has_type",
     {{{"type", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonAddMood",
     1U,
     "follower_add_mood",
     {{{"amount", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonFlash",
     2U,
     "follower_gesture",
     {{{"gesture", -1, ScriptOperandKind::raw, "\"flash\""},
       {"a", 0, ScriptOperandKind::literal, ""},
       {"b", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonIsActive",
     1U,
     "follower_is_active",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonIsInactiveOrVisible",
     1U,
     "follower_inactive_or_visible",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonIsLarge",
     1U,
     "follower_partner_state",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonIsNextToPlayer",
     1U,
     "follower_is_next_to_player",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonJumpOnSpot",
     1U,
     "follower_gesture",
     {{{"gesture", -1, ScriptOperandKind::raw, "\"jump\""},
       {"a", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowMonSetPositionNextToPlayer",
     2U,
     "follower_reposition",
     {{{"a", 0, ScriptOperandKind::literal, ""},
       {"b", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_FollowerPokeIsEventTrigger",
     3U,
     "follower_is_event_trigger",
     {{{"kind", 0, ScriptOperandKind::literal, ""},
       {"param", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetApricornJuiceOffer",
     4U,
     "juice_stand_offer",
     {{{"source", 0, ScriptOperandKind::variable, ""},
       {"juiceIndex", 1, ScriptOperandKind::variable, ""},
       {"price", 2, ScriptOperandKind::variable, ""},
       {"richness", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetBattlePoints",
     1U,
     "battle_points_read",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetBuenasPassword",
     2U,
     "buena_password",
     {{{"firstWord", 0, ScriptOperandKind::variable, ""},
       {"correct", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetCoinAmount",
     1U,
     "coin_read",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetCurrentHour",
     1U,
     "field_clock_hour",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetCurrentMapId",
     1U,
     "current_map_id",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetCurrentTimeOfDay",
     1U,
     "time_of_day",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetDayCarePartySelection",
     2U,
     "party_select_result",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"action", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetDaycareCompatibility",
     1U,
     "daycare_compatibility",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetDaycareState",
     1U,
     "daycare_state",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetDynamicWarpFloorNo",
     1U,
     "get_dynamic_warp_floor",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetEVTotal",
     2U,
     "ev_total",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetEyeTrainerNum",
     2U,
     "trainer_engagement_number",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetFacingSafariObject",
     2U,
     "safari_facing_object",
     {{{"resultId", 0, ScriptOperandKind::variable, ""},
       {"resultIndex", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetFollowPokePartyIndex",
     1U,
     "party_lead_alive",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetFossilMinimumAmount",
     3U,
     "fossil_minimum_amount",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"index", 1, ScriptOperandKind::variable, ""},
       {"amount", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetFossilPokemon",
     2U,
     "fossil_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"item", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetGameVersion",
     1U,
     "game_version",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetHallOfFameEntryCount",
     1U,
     "pc_hof_count",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetHiddenPowerType",
     2U,
     "hidden_power_type",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetItemPocket",
     2U,
     "item_get_pocket",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetItemQuantity",
     2U,
     "bag_get_quantity",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetKurtApricornQuantity",
     1U,
     "apricorn_kurt_quantity",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetKurtBall",
     1U,
     "apricorn_kurt_ball",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetLearnForgetMoveResult",
     1U,
     "get_learn_forget_move_result",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetMenuChoice",
     1U,
     "context_choice",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetMonTypes",
     3U,
     "party_mon_types",
     {{{"type1", 0, ScriptOperandKind::variable, ""},
       {"type2", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetMoveSelection",
     2U,
     "get_move_selection",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetNPCTradeUnusedFlag",
     1U,
     "npc_trade_unused_flag",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetObjectMovementType",
     2U,
     "object_movement_type",
     {{{"actor", 1, ScriptOperandKind::actor, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetOfferedSpecies",
     1U,
     "npc_trade_offered_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyCount",
     1U,
     "party_count",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyLead",
     1U,
     "party_lead",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyLeadAlive",
     1U,
     "party_lead_alive",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyMonForm",
     2U,
     "party_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyMonForm2",
     2U,
     "party_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyMonSpecies",
     2U,
     "party_mon_species",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartyRibbonCount",
     1U,
     "party_ribbon_count",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartySelection",
     1U,
     "party_select_result",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartySlotWithFatefulEncounter",
     2U,
     "party_slot_with_fateful_encounter",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartySlotWithMove",
     2U,
     "party_slot_with_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartySlotWithNature",
     2U,
     "party_slot_with_nature",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"nature", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPartySlotWithSpecies",
     2U,
     "party_slot_with_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPersonCoords",
     3U,
     "get_object_coords",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"x", 1, ScriptOperandKind::variable, ""},
       {"z", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPhoneBookRematch",
     2U,
     "pokegear_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"rematch_trainer\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPlayerCoords",
     2U,
     "get_player_coords",
     {{{"x", 0, ScriptOperandKind::variable, ""},
       {"z", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPlayerFacing",
     1U,
     "get_player_facing",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPlayerState",
     1U,
     "player_state",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetPokeathlonStat",
     2U,
     "pokeathlon_stat",
     {{{"stat", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetRandomGiftAccessory",
     1U,
     "get_random_gift_accessory",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetRandomGivableAccessory",
     1U,
     "get_random_givable_accessory",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetRandomMissingBackdrop",
     1U,
     "get_random_missing_backdrop",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetRematchMsgParams",
     3U,
     "trainer_rematch_message_params",
     {{{"intro", 0, ScriptOperandKind::variable, ""},
       {"after", 1, ScriptOperandKind::variable, ""},
       {"shortIntro", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetShinyLeafCount",
     2U,
     "party_mon_shiny_leaf_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetStarterChoice",
     1U,
     "copy_var",
     {{{"destination", 0, ScriptOperandKind::variable, ""},
       {"source", -1, ScriptOperandKind::raw, "\"VAR_PLAYER_STARTER\""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetStaticEncounterOutcome",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"static_encounter_outcome\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetStdMsgNaix",
     2U,
     "get_std_message",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTailDaycareMonSpeciesAndNick",
     1U,
     "daycare_tail_mon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTotalApricornCount",
     1U,
     "apricorn_total",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTrainerEyeType",
     1U,
     "trainer_encounter_type",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTrainerMsgParams",
     3U,
     "trainer_message_params",
     {{{"intro", 0, ScriptOperandKind::variable, ""},
       {"after", 1, ScriptOperandKind::variable, ""},
       {"shortIntro", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTrainerNum",
     1U,
     "trainer_active_number",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTrainerPathToPlayer",
     1U,
     "trainer_approach_start",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTrcardStars",
     1U,
     "trainer_card_stars",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetTutorMoveListPageCount",
     3U,
     "tutor_move_page_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"tutorNpc", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetUnionRoomOwnChatMsg",
     1U,
     "union_own_chat_message",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetVar4041",
     1U,
     "get_var_4041",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GetWeekday",
     1U,
     "weekday",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveAccessory",
     2U,
     "give_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveApricornFromTree",
     3U,
     "apricorn_give",
     {{{"color", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveAthletePoints",
     1U,
     "athlete_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveBattlePoints",
     1U,
     "battle_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveCoins",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveContestBackground",
     1U,
     "give_contest_background",
     {{{"background", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveEgg",
     2U,
     "give_egg",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"locationOffset", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveItem",
     3U,
     "bag_add_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_GiveLoanMon",
     3U,
     "give_loan_mon",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""},
       {"level", 1, ScriptOperandKind::literal, ""},
       {"mapId", 2, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HOFCredits",
     1U,
     "hof_credits",
     {{{"vsRed", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HallOfFameAnim",
     1U,
     "hall_of_fame_anim",
     {{{"count", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasAccessoryCount",
     3U,
     "has_accessory_count",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasEnoughMoneyImmediate",
     2U,
     "money_check",
     {{{"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasEnoughMoneyVar",
     2U,
     "money_check",
     {{{"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasItem",
     3U,
     "bag_has_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasSpaceForItem",
     3U,
     "bag_has_space",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HasWallpaper",
     2U,
     "has_wallpaper",
     {{{"background", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_HidePerson",
     1U,
     "hide_object",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_IsBugContestantRegistered",
     2U,
     "bug_contest_registered",
     {{{"npcId", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ItemIsTMOrHM",
     2U,
     "item_is_tmhm",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_JudgeBugContest",
     3U,
     "bug_contest_judge",
     {{{"placement", 0, ScriptOperandKind::variable, ""},
       {"prize", 1, ScriptOperandKind::variable, ""},
       {"species", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_KenyaCheck",
     3U,
     "kenya_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"exact", 2, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_KenyaCheckPartyOrMailbox",
     1U,
     "kenya_check_party",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LanceFlyAway",
     2U,
     "lance_departure",
     {{{"first", 0, ScriptOperandKind::variable, ""},
       {"second", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LatiCaughtCheck",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"latis_caught\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LaunchApricornBoxForJuice",
     2U,
     "juice_stand_launch",
     {{{"juiceIndex", 0, ScriptOperandKind::variable, ""},
       {"used", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LoadNPCTrade",
     1U,
     "npc_trade_load",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LoadPhoneDat",
     2U,
     "phone_resolve_contact",
     {{{"trainer", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Lock",
     1U,
     "lock_actor",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LotoIDGet",
     1U,
     "loto_id_get",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_LotoIDSearch",
     4U,
     "loto_id_search",
     {{{"position", 0, ScriptOperandKind::variable, ""},
       {"count", 1, ScriptOperandKind::variable, ""},
       {"kind", 2, ScriptOperandKind::variable, ""},
       {"id", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MakeObjectInvisible",
     1U,
     "set_object_hidden",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"hidden", -1, ScriptOperandKind::raw, "true"},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MakeObjectVisible",
     1U,
     "set_object_hidden",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"hidden", -1, ScriptOperandKind::raw, "false"},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MapEventKeyAction",
     2U,
     "map_event_key",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"action", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MenuItemAdd",
     3U,
     "menu_add",
     {{{"messageId", 0, ScriptOperandKind::variable, ""},
       {"vanillaMetadata", 1, ScriptOperandKind::variable, ""},
       {"value", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MomGiftCheck",
     1U,
     "mom_gift_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonAddContestValue",
     3U,
     "mon_add_contest_value",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"contestType", 1, ScriptOperandKind::variable, ""},
       {"amount", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonAddFriendship",
     2U,
     "mon_add_friendship",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonCanLearnHeadbuttFromTutor",
     2U,
     "headbutt_tutor_eligible",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonForgetMove",
     2U,
     "mon_forget_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetContestValue",
     3U,
     "party_mon_contest_value",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"contestType", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetFriendship",
     2U,
     "party_mon_friendship",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetGender",
     2U,
     "party_mon_gender",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetLevel",
     2U,
     "party_mon_level",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetMove",
     3U,
     "mon_get_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"moveSlot", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetNature",
     2U,
     "party_mon_nature",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonGetRibbonCount",
     2U,
     "party_mon_ribbon_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonHasItem",
     2U,
     "party_has_held_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonHasMove",
     3U,
     "mon_has_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonHasRelearnableMoves",
     2U,
     "mon_has_relearnable_moves",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonHasRibbon",
     3U,
     "mon_has_ribbon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"ribbon", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonIsFromTogepiEgg",
     2U,
     "mon_is_from_togepi_egg",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MonSubtractFriendship",
     2U,
     "mon_sub_friendship",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MovePerson",
     3U,
     "set_object_position",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MoveRelearnerGetResult",
     1U,
     "move_relearner_get_result",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MoveRelearnerInit",
     1U,
     "move_relearner_init",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MoveTutorChooseMove",
     4U,
     "tutor_choose_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"tutorNpc", 1, ScriptOperandKind::variable, ""},
       {"page", 2, ScriptOperandKind::variable, ""},
       {"result", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MoveTutorInit",
     2U,
     "move_tutor_init",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MoveWarp",
     3U,
     "move_warp_event",
     {{{"warpId", 0, ScriptOperandKind::variable, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MsgBoxFrontierOpponentIntro",
     1U,
     "frontier_intro_message",
     {{{"index", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MsgFont3",
     1U,
     "message",
     {{{"message", 0, ScriptOperandKind::message, ""},
       {"waitForPrint", -1, ScriptOperandKind::raw, "true"},
       {"font", -1, ScriptOperandKind::raw, "3"},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MultichoiceItemAdd",
     2U,
     "menu_add",
     {{{"messageId", 0, ScriptOperandKind::literal, ""},
       {"value", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_MultichoiceSetAnchorRight",
     1U,
     "menu_anchor_right",
     {{{"enabled", 0, ScriptOperandKind::boolean, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_NPCTradeExec",
     1U,
     "npc_trade_exec",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_NPCTradeGetReqSpecies",
     1U,
     "npc_trade_requested_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_NameRival",
     1U,
     "rival_naming",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_NicknameInput",
     2U,
     "pokemon_nickname_input",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_NopVar490",
     1U,
     "discard_value",
     {{{"value", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_OpenLearnForgetMove",
     1U,
     "open_learn_forget_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_OpenPCBox",
     1U,
     "pc_open",
     {{{"app", -1, ScriptOperandKind::raw, "\"storage\""},
       {"mode", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyCheckForDouble",
     1U,
     "party_can_double_battle",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyCountEgg",
     1U,
     "party_count_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyCountMonsAtOrBelowLevel",
     2U,
     "party_count_at_or_below_level",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"level", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyCountNotEgg",
     1U,
     "party_count_not_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyHasPokerus",
     1U,
     "party_has_pokerus",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyLegalCheck",
     1U,
     "party_legal_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PartyMonIsMine",
     2U,
     "party_mon_is_mine",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PeekMomGift",
     2U,
     "mom_gift_head",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PhotoAlbumIsFull",
     1U,
     "pc_photo_full",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PlayCry",
     2U,
     "play_cry",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"pattern", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PlayFieldMoveCutIn",
     1U,
     "field_move_cut_in",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PlayTrapEffect",
     1U,
     "rocket_trap_effect",
     {{{"kind", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PlayerHasSpecies",
     2U,
     "player_has_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PlayerOnBikeCheck",
     1U,
     "player_on_bike_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PokeCenAnim",
     1U,
     "pokemon_center_heal",
     {{{"count", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PokemonSummaryScreen",
     3U,
     "pokemon_summary_screen",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"moveToLearn", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PrimoPasswordCheck1",
     5U,
     "primo_password",
     {{{"kind", -1, ScriptOperandKind::raw, "\"wallpaper\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PrimoPasswordCheck2",
     5U,
     "primo_password",
     {{{"kind", -1, ScriptOperandKind::raw, "\"egg\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PromptEasyChat",
     3U,
     "easy_chat_edit",
     {{{"kind", -1, ScriptOperandKind::raw, "1"},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PromptEasyChatOneWord",
     3U,
     "easy_chat_edit",
     {{{"kind", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"word1", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_PutMonInDaycare",
     1U,
     "daycare_deposit",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Random",
     2U,
     "random",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"maxExclusive", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RegisterGearNumber",
     1U,
     "pokegear_update",
     {{{"kind", -1, ScriptOperandKind::raw, "\"register_contact\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Release",
     1U,
     "release_actor",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RemoveSafariObject",
     1U,
     "safari_remove_object",
     {{{"objectIndex", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RetrieveDaycareMon",
     2U,
     "daycare_retrieve_mon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ReturnLoanMon",
     1U,
     "return_loan_mon",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RockClimb",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"rock_climb\""},
       {"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RockSmashItemCheck",
     3U,
     "rock_smash_item_check",
     {{{"followerUsing", 0, ScriptOperandKind::variable, ""},
       {"found", 1, ScriptOperandKind::variable, ""},
       {"item", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_RocketCostumeFlagCheck",
     1U,
     "rocket_costume_check",
     {{{"flag", -1, ScriptOperandKind::raw, "\"FLAG_SYS_ROCKET_COSTUME\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SafariZoneAction",
     2U,
     "safari_zone_action",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"areaSet", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SealMart",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"seal\""},
       {"selector", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetDynamicWarp",
     5U,
     "set_dynamic_warp",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"warpId", 1, ScriptOperandKind::variable, ""},
       {"fieldX", 2, ScriptOperandKind::variable, ""},
       {"fieldZ", 3, ScriptOperandKind::variable, ""},
       {"direction", 4, ScriptOperandKind::direction, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetFlag",
     1U,
     "set_flag",
     {{{"flag", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetFlagVar",
     1U,
     "set_flag",
     {{{"flag", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetMonForm",
     2U,
     "set_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"form", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetMonMove",
     3U,
     "set_mon_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""},
       {"move", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetMonSeenFlag",
     1U,
     "observe_species",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetObjectFacing",
     2U,
     "set_object_default_facing",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"direction", 1, ScriptOperandKind::direction, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetObjectFacingAndUpdateDraw",
     2U,
     "set_object_facing",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"direction", 1, ScriptOperandKind::direction, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetOrCopyVar",
     2U,
     "set_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"value", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetPartyDeoxysForm",
     1U,
     "set_party_deoxys_form",
     {{{"form", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetPhoneCall",
     3U,
     "phone_set_call",
     {{{"contact", 0, ScriptOperandKind::variable, ""},
       {"scriptedCall", 1, ScriptOperandKind::variable, ""},
       {"callScriptID", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetPlayerProfileAvatar",
     1U,
     "set_union_avatar",
     {{{"sprite", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetSpecialSpawnWarp",
     3U,
     "set_special_spawn",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""},
       {"warpId", -1, ScriptOperandKind::raw, "-1"},
       {"direction", -1, ScriptOperandKind::raw, "\"south\""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetStarterChoice",
     1U,
     "set_var",
     {{{"variable", -1, ScriptOperandKind::raw, "\"VAR_PLAYER_STARTER\""},
       {"value", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SetVar",
     2U,
     "set_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"value", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowLegendaryWing",
     1U,
     "legend_wing",
     {{{"kind", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowMoneyBox",
     2U,
     "money_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"tileX", 0, ScriptOperandKind::variable, ""},
       {"tileY", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowPerson",
     1U,
     "show_object",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowPointsBox",
     3U,
     "points_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"valueType", 0, ScriptOperandKind::literal, ""},
       {"tileX", 1, ScriptOperandKind::variable, ""},
       {"tileY", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowPokemonPicWindow",
     2U,
     "mon_picture_show",
     {{{"species", 0, ScriptOperandKind::literal, ""},
       {"gender", 1, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowSavingsBox",
     2U,
     "savings_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"tileX", 0, ScriptOperandKind::variable, ""},
       {"tileY", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ShowTrainerHouseIntroMessage",
     1U,
     "trainer_house_intro_message",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SinjohGetEggCutscene",
     1U,
     "sinjoh_egg_cutscene",
     {{{"choice", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SinjohSetChosenLegend",
     1U,
     "gym_sinjoh_choose",
     {{{"choice", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SizeRecordCompare",
     2U,
     "size_record_compare",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SizeRecordUpdate",
     1U,
     "size_record_update",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SpecialMartBuy",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"special\""},
       {"selector", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_StartSafariDecoration",
     1U,
     "safari_decoration",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_StatJudge",
     4U,
     "stat_judge",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"total", 1, ScriptOperandKind::variable, ""},
       {"message", 2, ScriptOperandKind::variable, ""},
       {"highest", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_SubVar",
     2U,
     "sub_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Surf",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"surf\""},
       {"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeAthletePoints",
     1U,
     "athlete_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeBattlePoints",
     1U,
     "battle_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeCoins",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeCoinsVar",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeFashionAccessory",
     2U,
     "take_fashion_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TakeItem",
     3U,
     "bag_take_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_ToggleFollowingPokemonMovement",
     1U,
     "follower_set_paused",
     {{{"paused", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TrainerIsDoubleBattle",
     1U,
     "trainer_is_double",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TrainerMessage",
     2U,
     "trainer_message",
     {{{"trainer", 0, ScriptOperandKind::variable, ""},
       {"kind", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TrainerStepTowardsPlayer",
     2U,
     "trainer_approach_step",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TrainerTips",
     2U,
     "trainer_tips_print",
     {{{"message", 0, ScriptOperandKind::external_message, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TryGiveShinyLeafCrown",
     1U,
     "try_give_shiny_leaf_crown",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TryHeadbuttEncounter",
     1U,
     "try_headbutt_encounter",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TutorMoveGetPrice",
     2U,
     "tutor_move_price",
     {{{"move", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_TutorMoveTeachInSlot",
     3U,
     "tutor_move_teach",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""},
       {"move", 2, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_UnionRoomAvatarIdxToSprite",
     2U,
     "union_avatar_choice",
     {{{"choice", 0, ScriptOperandKind::variable, ""},
       {"attribute", -1, ScriptOperandKind::raw, "\"sprite\""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_UnionRoomAvatarIdxToTrainerClass",
     2U,
     "union_avatar_choice",
     {{{"choice", 0, ScriptOperandKind::variable, ""},
       {"attribute", -1, ScriptOperandKind::raw, "\"class\""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_UnlockRandomTrendySaying",
     2U,
     "easy_chat_unlock_trendy",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_UpdatePointsBox",
     1U,
     "points_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"update\""},
       {"valueType", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_UpdateRotomForm",
     4U,
     "update_rotom_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"defaultMoveSlot", 1, ScriptOperandKind::variable, ""},
       {"unused", 2, ScriptOperandKind::variable, ""},
       {"form", 3, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_WaitButtonOrDelay",
     1U,
     "wait_input_or_ticks",
     {{{"ticks", 0, ScriptOperandKind::literal, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_WaitSignpost",
     1U,
     "wait_signpost",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Warp",
     5U,
     "warp",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"warp", 1, ScriptOperandKind::variable, ""},
       {"fieldX", 2, ScriptOperandKind::variable, ""},
       {"fieldZ", 3, ScriptOperandKind::variable, ""},
       {"facing", 4, ScriptOperandKind::direction, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Waterfall",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"waterfall\""},
       {"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
    {"ScrCmd_Whirlpool",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"whirlpool\""},
       {"slot", 0, ScriptOperandKind::variable, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""},
       {"", -1, ScriptOperandKind::raw, ""}}}},
}};

Result<std::pair<ScriptMemberResult, std::string>>
compile_script_member_single(const SourceInventory& inventory,
                             const SourceScriptResource& planned_resource,
                             const ScriptMemberOperation& operation, std::uint32_t member_id,
                             std::size_t member_script_count, std::span<const std::byte> bytes,
                             const rom::SourceOwner& source) {
    if (inventory.script_generation_key.size() != 40U || inventory.script_marker.empty() ||
        inventory.script_member_schema.empty())
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member requires a complete source-plan identity"));
    if (bytes.size() < 8U || member_script_count > (bytes.size() - 4U) / 4U ||
        u16(bytes, member_script_count * 4U) != 0xfd13U)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member entry table is malformed"));
    const std::size_t entry_offset = static_cast<std::size_t>(planned_resource.script_index) * 4U;
    if (entry_offset > bytes.size() || bytes.size() - entry_offset < 4U)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member entry table is truncated"));
    const std::size_t relative = u32(bytes, entry_offset);
    if (relative > bytes.size() - entry_offset - 4U)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member entry points outside its source bytes"));
    const std::size_t source_offset = entry_offset + 4U + relative;
    if (source_offset > bytes.size() || bytes.size() - source_offset < 2U)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member instruction is truncated"));
    struct ScriptInstruction final {
        std::uint32_t opcode;
        std::uint32_t offset;
        std::vector<std::uint32_t> operands;
        std::optional<std::uint32_t> branch_target;
        std::optional<std::string> call_target;
        std::optional<std::string> audio_sequence;
        std::optional<std::uint32_t> wait_ticks;
        std::optional<std::string> countdown_variable;
        // Absolute CFG successor target for relative branch/call opcodes
        // (22/23/24/25/26/28/29), and the movement-block target for opcode
        // 94. Branch/call operands keep their raw stored values except the
        // GoTo/GoToIf label rewrite above.
        std::optional<std::int64_t> cfg_target;
        std::optional<std::int64_t> movement_target;
        std::string movement_actor;
        std::vector<std::string> movement_fragments;
        bool movement_complete = false;
    };
    std::vector<ScriptInstruction> instructions;
    std::vector<std::string> script_targets;
    std::vector<std::string> audio_sequences;
    std::vector<std::string> asset_needs;
    const auto decode_segment = [&](std::size_t segment_start, bool continuation) -> Result<bool> {
        std::size_t cursor = segment_start;
        bool terminated = false;
        while (cursor <= bytes.size() && bytes.size() - cursor >= 2U) {
            const std::uint32_t command = u16(bytes, cursor);
            const auto spec = std::lower_bound(
                operation.command_catalog.begin(), operation.command_catalog.end(), command,
                [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                    return candidate.opcode < value;
                });
            if (spec == operation.command_catalog.end() || spec->opcode != command) {
                // Continuation segments stop at the first undecodable word:
                // past the justified target the bytes may be movement data
                // or another entry's dead zone, never this script's code.
                if (continuation)
                    return Result<bool>::success(terminated);
                return Result<bool>::failure(Error{
                    ErrorCode::invalid_input,
                    "script-member command catalog has no width for opcode " +
                        std::to_string(command) + " at source offset " + std::to_string(cursor)});
            }
            const bool deferred = spec->disposition && *spec->disposition == "deferred";
            cursor += 2U;
            ScriptInstruction instruction{command, static_cast<std::uint32_t>(cursor - 2U),
                                          {},      {},
                                          {},      {},
                                          {},      {},
                                          {},      {},
                                          {},      {},
                                          false};
            // Relative-target operand positions follow the pinned binary format
            // (GoTo/Call operand 1; ObjectGoTo/BGGoTo/DirectionGoTo/GoToIf/
            // CallIf/ApplyMovement operand 2); the GoTo/GoToIf label rewrite of
            // the stored operand is unchanged, every other relative operand
            // keeps its raw stored value for unsupported-node arguments.
            std::optional<std::size_t> relative_index;
            switch (command) {
            case 22U:
            case 26U:
                relative_index = 1U;
                break;
            case 23U:
            case 24U:
            case 25U:
            case 28U:
            case 29U:
            case 94U:
                relative_index = 2U;
                break;
            default:
                break;
            }
            std::optional<std::uint32_t> first_raw;
            std::size_t operand_index = 0;
            const auto read_operand = [&](std::uint8_t operand_width) -> std::optional<Error> {
                const std::size_t width = operand_width;
                ++operand_index;
                if (cursor > bytes.size() || bytes.size() - cursor < width)
                    return invalid("script-member command operand is truncated");
                std::uint32_t raw = 0;
                if (width == 1U) {
                    raw = std::to_integer<std::uint32_t>(bytes[cursor]);
                } else if (width == 2U) {
                    raw = u16(bytes, cursor);
                } else {
                    raw = u32(bytes, cursor);
                }
                if (operand_index == 1U)
                    first_raw = raw;
                if (relative_index && operand_index == *relative_index && width == 4U) {
                    const std::int64_t signed_relative =
                        raw <= 0x7fffffffU ? static_cast<std::int64_t>(raw)
                                           : static_cast<std::int64_t>(raw) - 0x100000000LL;
                    const std::int64_t target =
                        static_cast<std::int64_t>(cursor + width) + signed_relative;
                    if (command == 94U) {
                        instruction.movement_target = target;
                        instruction.operands.push_back(raw);
                    } else if (spec->name == "ScrCmd_GoTo" || spec->name == "ScrCmd_GoToIf" ||
                               spec->name == "ScrCmd_CallIf") {
                        if (target < 0 || target > std::numeric_limits<std::uint32_t>::max())
                            return invalid(
                                "script-member branch target is outside the source member");
                        instruction.branch_target = static_cast<std::uint32_t>(target);
                        instruction.cfg_target = target;
                        instruction.operands.push_back(static_cast<std::uint32_t>(target));
                    } else {
                        instruction.cfg_target = target;
                        instruction.operands.push_back(raw);
                    }
                } else {
                    instruction.operands.push_back(raw);
                }
                cursor += width;
                return std::nullopt;
            };
            for (const std::uint8_t operand_width : spec->widths) {
                if (const auto error = read_operand(operand_width))
                    return Result<bool>::failure(*error);
            }
            // Width variants append in catalog order against the first decoded
            // operand; the first matching variant wins, no match keeps the base
            // widths (mirrors the oracle variantExtraWidths walk).
            if (!spec->variants.empty() && first_raw) {
                for (const ScriptCommandVariant& variant : spec->variants) {
                    const std::uint32_t value = *first_raw;
                    bool matched = true;
                    if (matched && variant.equal)
                        matched = value == *variant.equal;
                    if (matched && variant.not_equal)
                        matched = value != *variant.not_equal;
                    if (matched && variant.min)
                        matched = value >= *variant.min;
                    if (matched && variant.max)
                        matched = value <= *variant.max;
                    if (matched && variant.has_values)
                        matched = std::find(variant.values.begin(), variant.values.end(), value) !=
                                  variant.values.end();
                    if (!matched)
                        continue;
                    for (const std::uint8_t operand_width : variant.extra_widths) {
                        if (const auto error = read_operand(operand_width))
                            return Result<bool>::failure(*error);
                    }
                    break;
                }
            }
            if (!deferred && spec->name == "ScrCmd_PlayBGM") {
                if (instruction.operands.size() != 1U)
                    return Result<bool>::failure(
                        invalid("script-member PlayBGM operands are invalid"));
                const auto sequence =
                    std::lower_bound(inventory.audio_sequences.begin(),
                                     inventory.audio_sequences.end(), instruction.operands.front(),
                                     [](const SourceAudioSequence& candidate, std::uint32_t value) {
                                         return candidate.sequence_id < value;
                                     });
                if (sequence == inventory.audio_sequences.end() ||
                    sequence->sequence_id != instruction.operands.front() || !sequence->symbol)
                    return Result<bool>::failure(
                        invalid("script-member music sequence is not source selected"));
                instruction.audio_sequence = *sequence->symbol;
                audio_sequences.push_back(*sequence->symbol);
            }
            if (!deferred && spec->name == "ScrCmd_TempBGM") {
                if (instruction.operands.size() != 1U)
                    return Result<bool>::failure(
                        invalid("script-member TempBGM operands are invalid"));
                const auto sequence =
                    std::lower_bound(inventory.audio_sequences.begin(),
                                     inventory.audio_sequences.end(), instruction.operands.front(),
                                     [](const SourceAudioSequence& candidate, std::uint32_t value) {
                                         return candidate.sequence_id < value;
                                     });
                if (sequence == inventory.audio_sequences.end() ||
                    sequence->sequence_id != instruction.operands.front() || !sequence->symbol)
                    return Result<bool>::failure(
                        invalid("script-member temporary music sequence is not source selected"));
                instruction.audio_sequence = *sequence->symbol;
                audio_sequences.push_back(*sequence->symbol);
            }
            if (!deferred && spec->name == "ScrCmd_PlaySE") {
                if (instruction.operands.size() != 1U)
                    return Result<bool>::failure(
                        invalid("script-member PlaySE operands are invalid"));
                const std::uint32_t sequence_id = instruction.operands.front();
                if ((sequence_id >= 0x4000U && sequence_id < 0x4400U) ||
                    (sequence_id >= 0x8000U && sequence_id < 0x8100U))
                    return Result<bool>::failure(
                        invalid("script-member variable-valued PlaySE dependency is unsupported"));
                const auto sequence = std::lower_bound(
                    inventory.audio_sequences.begin(), inventory.audio_sequences.end(), sequence_id,
                    [](const SourceAudioSequence& candidate, std::uint32_t value) {
                        return candidate.sequence_id < value;
                    });
                if (sequence == inventory.audio_sequences.end() ||
                    sequence->sequence_id != sequence_id || !sequence->symbol)
                    return Result<bool>::failure(
                        invalid("script-member sound sequence is not source selected"));
                instruction.audio_sequence = *sequence->symbol;
                audio_sequences.push_back(*sequence->symbol);
            }
            if (!deferred &&
                (spec->name == "ScrCmd_PlayFanfare" || spec->name == "ScrCmd_StopSE" ||
                 spec->name == "ScrCmd_WaitSE") &&
                instruction.operands.size() == 1U) {
                // Sound-sequence operands canonicalize to their SEQ symbol
                // (the oracle SOUND_OPERANDS rule); var-range operands stay
                // variable references, and unresolved immediates keep their
                // numeric form.
                const std::uint32_t sequence_id = instruction.operands.front();
                const bool var_range = (sequence_id >= 0x4000U && sequence_id < 0x4400U) ||
                                       (sequence_id >= 0x8000U && sequence_id < 0x8100U);
                if (var_range && spec->name == "ScrCmd_PlayFanfare") {
                    // A variable fanfare operand resolves dynamically; the
                    // pinned retail pair (member 148) is the only source-
                    // selected closure for it.
                    if (member_id != 148U)
                        return Result<bool>::failure(
                            invalid("script-member dynamic fanfare source is unsupported"));
                    audio_sequences.push_back("SEQ_ME_HYOUKA1");
                    audio_sequences.push_back("SEQ_ME_HYOUKA6");
                }
                if (!var_range) {
                    const auto sequence = std::lower_bound(
                        inventory.audio_sequences.begin(), inventory.audio_sequences.end(),
                        sequence_id, [](const SourceAudioSequence& candidate, std::uint32_t value) {
                            return candidate.sequence_id < value;
                        });
                    if (sequence != inventory.audio_sequences.end() &&
                        sequence->sequence_id == sequence_id && sequence->symbol) {
                        instruction.audio_sequence = *sequence->symbol;
                        audio_sequences.push_back(*sequence->symbol);
                    }
                }
            }
            if (!deferred && spec->name == "ScrCmd_Wait") {
                if (instruction.operands.size() != 2U)
                    return Result<bool>::failure(
                        invalid("script-member Wait operands are invalid"));
                const std::uint32_t ticks = instruction.operands[0];
                if (ticks == 0U || (ticks >= 0x4000U && ticks < 0x4400U) ||
                    (ticks >= 0x8000U && ticks < 0x8100U))
                    return Result<bool>::failure(
                        invalid("script-member Wait tick count must be a positive literal"));
                instruction.wait_ticks = ticks;
                const std::uint32_t countdown = instruction.operands[1];
                if ((countdown >= 0x4000U && countdown < 0x4400U) ||
                    (countdown >= 0x8000U && countdown < 0x8100U)) {
                    const auto variable = std::lower_bound(
                        operation.variable_names.begin(), operation.variable_names.end(), countdown,
                        [](const SourceScriptName& candidate, std::uint32_t value) {
                            return candidate.id < value;
                        });
                    if (variable != operation.variable_names.end() && variable->id == countdown) {
                        instruction.countdown_variable = variable->value;
                    } else {
                        constexpr std::string_view digits = "0123456789ABCDEF";
                        std::string name = "VAR_0x";
                        for (int shift = 12; shift >= 0; shift -= 4)
                            name.push_back(digits[(countdown >> shift) & 0x0fU]);
                        instruction.countdown_variable = std::move(name);
                    }
                }
            }
            if (!deferred && spec->name == "ScrCmd_CallStd") {
                if (instruction.operands.size() != 1U)
                    return Result<bool>::failure(
                        invalid("script-member standard call operands are invalid"));
                const std::uint32_t standard_id = instruction.operands.front();
                const auto name = std::lower_bound(
                    operation.std_script_names.begin(), operation.std_script_names.end(),
                    standard_id, [](const SourceScriptName& candidate, std::uint32_t value) {
                        return candidate.id < value;
                    });
                if (name == operation.std_script_names.end() || name->id != standard_id)
                    return Result<bool>::failure(
                        invalid("script-member standard call is absent from the source catalog"));
                instruction.call_target = "common." + name->value;
                const bool selected_target =
                    std::any_of(inventory.script_members.begin(), inventory.script_members.end(),
                                [&](const SourceScriptMember& candidate) {
                                    return std::any_of(
                                        candidate.resources.begin(), candidate.resources.end(),
                                        [&](const SourceScriptResource& resource) {
                                            return resource.resource_id == *instruction.call_target;
                                        });
                                });
                if (!selected_target)
                    return Result<bool>::failure(
                        invalid("script-member standard call target is not source selected"));
                script_targets.push_back(*instruction.call_target);
            }
            if (!deferred && spec->name == "ScrCmd_ApplyMovement") {
                if (instruction.operands.size() != 2U || !instruction.movement_target)
                    return Result<bool>::failure(
                        invalid("script-member ApplyMovement operands are invalid"));
                // Actor reference mirrors the oracle actorRef normalization over
                // the decoded numeric operand: pinned specials stay symbolic,
                // variable-range operands resolve through the supplied variable
                // catalog, everything else is a literal map index.
                const std::uint32_t actor = instruction.operands.front();
                if (actor == 255U || actor == 253U || actor == 241U || actor == 0x800dU) {
                    const auto special = actor == 255U   ? "player"
                                         : actor == 253U ? "partner"
                                         : actor == 241U ? "camera_target"
                                                         : "last_talked";
                    instruction.movement_actor =
                        std::string("{ ref = \"actor\", special = \"") + special + "\" }";
                } else if ((actor >= 0x4000U && actor < 0x4400U) ||
                           (actor >= 0x8000U && actor < 0x8100U)) {
                    const auto variable = std::lower_bound(
                        operation.variable_names.begin(), operation.variable_names.end(), actor,
                        [](const SourceScriptName& candidate, std::uint32_t value) {
                            return candidate.id < value;
                        });
                    std::string name;
                    if (variable != operation.variable_names.end() && variable->id == actor &&
                        variable->value != "VAR_SPECIAL_LAST_TALKED") {
                        name = variable->value;
                    } else if (variable != operation.variable_names.end() &&
                               variable->id == actor) {
                        instruction.movement_actor =
                            "{ ref = \"actor\", special = \"last_talked\" }";
                        name.clear();
                    } else {
                        constexpr std::string_view digits = "0123456789ABCDEF";
                        name = "VAR_0x";
                        for (int shift = 12; shift >= 0; shift -= 4)
                            name.push_back(digits[(actor >> shift) & 0x0fU]);
                    }
                    if (!name.empty()) {
                        const auto id = lua_string_literal(name);
                        if (!id)
                            return Result<bool>::failure(id.error());
                        instruction.movement_actor =
                            "{ ref = \"actor\", mapIndex = { id = " + id.value() +
                            ", value = \"var\" } }";
                    }
                } else {
                    instruction.movement_actor =
                        "{ ref = \"actor\", mapIndex = " + std::to_string(actor) + " }";
                }
                const std::int64_t block_target = *instruction.movement_target;
                const auto unsupported_fragment = [&](std::uint32_t code, std::uint32_t count,
                                                      const std::string& original) {
                    return std::string("{ action = \"unsupported\", code = ") +
                           std::to_string(code) + ", count = " + std::to_string(count) +
                           ", originalName = \"" + original + "\" }";
                };
                if (block_target < 0 || block_target > static_cast<std::int64_t>(bytes.size())) {
                    instruction.movement_fragments.push_back(unsupported_fragment(
                        0, 0, "_" + [&] {
                            std::string label{"_"};
                            const auto value = static_cast<std::uint32_t>(block_target);
                            constexpr std::string_view digits = "0123456789ABCDEF";
                            for (int shift = 28; shift >= 0; shift -= 4)
                                label.push_back(digits[(value >> shift) & 0x0fU]);
                            return label;
                        }()));
                } else {
                    std::size_t block_cursor = static_cast<std::size_t>(block_target);
                    bool block_terminated = false;
                    while (block_cursor + 1U < bytes.size()) {
                        const std::uint32_t code = u16(bytes, block_cursor);
                        if (code == 254U) {
                            if (block_cursor + 4U <= bytes.size())
                                block_terminated = true;
                            break;
                        }
                        const auto movement = std::lower_bound(
                            operation.movement_catalog.begin(), operation.movement_catalog.end(),
                            code, [](const ScriptMovementRecord& candidate, std::uint32_t value) {
                                return candidate.code < value;
                            });
                        if (movement == operation.movement_catalog.end() ||
                            movement->code != code ||
                            block_cursor + 2U + 2U * movement->args > bytes.size())
                            break;
                        const std::uint32_t count =
                            movement->args >= 1U ? u16(bytes, block_cursor + 2U) : 1U;
                        block_cursor += 2U + 2U * movement->args;
                        // Semantic action table mirroring the oracle movement
                        // decoder: family ranges by code with mod-4 direction,
                        // singles, and trajectory expansions cloned per count.
                        // The supplied catalog above drives only the block walk
                        // (names/arg counts), as in the oracle owner.
                        const auto direction = [&]() -> std::string_view {
                            constexpr std::array<std::string_view, 4> directions{"north", "south",
                                                                                 "west", "east"};
                            return directions[code % 4U];
                        };
                        struct TrajectorySegment final {
                            std::int32_t delta_x;
                            std::int32_t surface_band_delta;
                            std::int32_t delta_z;
                            std::string_view direction;
                            std::uint32_t ticks;
                        };
                        static constexpr std::array<TrajectorySegment, 5> trajectory_105{
                            {{0, 1, 5, "south", 15},
                             {4, 0, 0, "east", 12},
                             {0, 0, -5, "north", 15},
                             {-2, 0, -3, "north", 9},
                             {-4, 1, -4, "west", 12}}};
                        static constexpr std::array<TrajectorySegment, 4> trajectory_106{
                            {{2, 1, 0, "east", 6},
                             {-1, 0, 5, "south", 12},
                             {-3, 0, 0, "west", 6},
                             {-3, 0, 0, "west", 9}}};
                        static constexpr std::array<TrajectorySegment, 7> trajectory_107{
                            {{3, 1, -1, "east", 6},
                             {0, 0, 4, "south", 9},
                             {-4, 0, 0, "west", 12},
                             {0, -1, -4, "north", 6},
                             {1, 1, -3, "north", 9},
                             {3, 0, 0, "east", 9},
                             {0, 0, 4, "south", 12}}};
                        static constexpr std::array<TrajectorySegment, 7> trajectory_109{
                            {{3, 1, -1, "east", 6},
                             {0, 0, 4, "south", 9},
                             {-4, 0, 0, "west", 12},
                             {0, -1, -4, "north", 6},
                             {1, 1, -3, "north", 9},
                             {3, 0, 0, "east", 9},
                             {0, 0, 5, "south", 12}}};
                        static constexpr std::array<TrajectorySegment, 2> trajectory_108{
                            {{2, 1, 5, "south", 9}, {1, 0, 5, "south", 12}}};
                        static constexpr std::array<TrajectorySegment, 2> trajectory_110{
                            {{2, 1, 4, "south", 9}, {1, 0, 5, "south", 12}}};
                        static constexpr std::array<TrajectorySegment, 10> trajectory_111{
                            {{0, 0, 2, "south", 6},
                             {2, 0, 0, "east", 6},
                             {3, 0, 0, "east", 9},
                             {0, 0, 2, "south", 6},
                             {0, 0, 2, "south", 6},
                             {-3, 0, 0, "west", 9},
                             {-3, 0, 0, "west", 9},
                             {0, 0, -2, "north", 6},
                             {0, 0, -3, "north", 9},
                             {3, 0, 1, "south", 9}}};
                        static constexpr std::array<TrajectorySegment, 3> trajectory_112{
                            {{4, 0, 0, "east", 9}, {4, 0, 0, "east", 9}, {4, 0, 0, "east", 9}}};
                        const auto append_trajectory = [&](const auto& segments) {
                            for (std::uint32_t repeat = 0; repeat < count; ++repeat) {
                                for (const TrajectorySegment& segment : segments) {
                                    instruction.movement_fragments.push_back(
                                        "{ action = \"trajectory_segment\", deltaX = " +
                                        std::to_string(segment.delta_x) + ", surfaceBandDelta = " +
                                        std::to_string(segment.surface_band_delta) +
                                        ", deltaZ = " + std::to_string(segment.delta_z) +
                                        ", direction = \"" + std::string(segment.direction) +
                                        "\", ticks = " + std::to_string(segment.ticks) + " }");
                                }
                            }
                        };
                        const auto quoted = [&](std::string_view value) {
                            return lua_string_literal(value);
                        };
                        bool decoded = true;
                        if (code == 105U) {
                            append_trajectory(trajectory_105);
                        } else if (code == 106U) {
                            append_trajectory(trajectory_106);
                        } else if (code == 107U) {
                            append_trajectory(trajectory_107);
                        } else if (code == 108U) {
                            append_trajectory(trajectory_108);
                        } else if (code == 109U) {
                            append_trajectory(trajectory_109);
                        } else if (code == 110U) {
                            append_trajectory(trajectory_110);
                        } else if (code == 111U) {
                            append_trajectory(trajectory_111);
                        } else if (code == 112U) {
                            append_trajectory(trajectory_112);
                        } else if (code == 67U || code == 68U || code == 75U || code == 100U ||
                                   code == 102U || code == 103U || code == 104U || code == 153U) {
                            const auto single_name = [&]() -> Result<std::string> {
                                switch (code) {
                                case 67U:
                                    return quoted("warp_out");
                                case 68U:
                                    return quoted("warp_in");
                                case 75U:
                                    return quoted("exclamation");
                                case 100U:
                                    return quoted("nurse_bow");
                                case 102U:
                                    return quoted("give");
                                case 103U:
                                    return quoted("question");
                                case 104U:
                                    return quoted("receive");
                                default:
                                    return quoted("exclamation_alt");
                                }
                            }();
                            if (!single_name)
                                return Result<bool>::failure(single_name.error());
                            const std::string action =
                                (code == 67U || code == 68U || code == 100U || code == 102U ||
                                 code == 104U)
                                    ? "gesture"
                                    : "emote";
                            instruction.movement_fragments.push_back(
                                "{ action = \"" + action + "\", name = " + single_name.value() +
                                ", count = " + std::to_string(count) + " }");
                        } else if (code == 69U || code == 70U) {
                            instruction.movement_fragments.push_back(
                                std::string("{ action = \"set_visible\", visible = ") +
                                (code == 70U ? "true" : "false") + " }");
                        } else if (code == 71U) {
                            instruction.movement_fragments.push_back(
                                "{ action = \"lock_facing\" }");
                        } else if (code == 72U) {
                            instruction.movement_fragments.push_back(
                                "{ action = \"unlock_facing\" }");
                        } else if (code == 73U) {
                            instruction.movement_fragments.push_back(
                                "{ action = \"pause_animation\" }");
                        } else if (code == 74U || code == 101U) {
                            instruction.movement_fragments.push_back(
                                code == 74U ? "{ action = \"resume_animation\" }"
                                            : "{ action = \"reveal_trainer\" }");
                        } else if (code == 94U || code == 95U) {
                            instruction.movement_fragments.push_back(
                                "{ action = \"jump\", direction = \"" + std::string(direction()) +
                                "\", distance = \"farther\", speed = \"fast\", count = " +
                                std::to_string(count) + " }");
                        } else if (code <= 3U) {
                            instruction.movement_fragments.push_back(
                                "{ action = \"face\", direction = \"" + std::string(direction()) +
                                "\", count = " + std::to_string(count) + " }");
                        } else if (code >= 60U && code <= 66U) {
                            constexpr std::array<std::uint32_t, 7> delay_ticks{1,  2,  4, 8,
                                                                               15, 16, 32};
                            instruction.movement_fragments.push_back(
                                "{ action = \"delay\", ticks = " +
                                std::to_string(delay_ticks[code - 60U]) +
                                ", count = " + std::to_string(count) + " }");
                        } else if ((code >= 44U && code <= 59U)) {
                            const auto distance = [&]() -> std::string_view {
                                return code <= 51U ? "zero" : (code <= 55U ? "near" : "far");
                            }();
                            const std::string speed = code >= 48U ? "fast" : "slow";
                            instruction.movement_fragments.push_back(
                                "{ action = \"jump\", direction = \"" + std::string(direction()) +
                                "\", distance = \"" + std::string(distance) + "\", speed = \"" +
                                speed + "\", count = " + std::to_string(count) + " }");
                        } else if (code >= 24U && code <= 43U) {
                            constexpr std::array<std::string_view, 5> speeds{
                                "slower", "slow", "normal", "fast", "faster"};
                            instruction.movement_fragments.push_back(
                                "{ action = \"walk_in_place\", direction = \"" +
                                std::string(direction()) + "\", speed = \"" +
                                std::string(speeds[(code - 24U) / 4U]) +
                                "\", count = " + std::to_string(count) + " }");
                        } else if ((code >= 4U && code <= 23U) || (code >= 76U && code <= 83U) ||
                                   (code >= 88U && code <= 91U)) {
                            const auto speed = [&]() -> std::string_view {
                                if (code >= 88U)
                                    return "run";
                                if (code >= 80U)
                                    return "slightly_faster";
                                if (code >= 76U)
                                    return "slightly_fast";
                                switch ((code - 4U) / 4U) {
                                case 0U:
                                    return "slower";
                                case 1U:
                                    return "slow";
                                case 2U:
                                    return "normal";
                                case 3U:
                                    return "fast";
                                default:
                                    return "faster";
                                }
                            }();
                            instruction.movement_fragments.push_back(
                                "{ action = \"walk\", direction = \"" + std::string(direction()) +
                                "\", speed = \"" + std::string(speed) +
                                "\", tiles = " + std::to_string(count) + " }");
                        } else {
                            decoded = false;
                        }
                        if (!decoded) {
                            const auto original = lua_string_literal(movement->name);
                            if (!original)
                                return Result<bool>::failure(original.error());
                            std::string body = original.value();
                            if (body.size() >= 2U && body.front() == '"' && body.back() == '"')
                                body = body.substr(1U, body.size() - 2U);
                            instruction.movement_fragments.push_back(
                                unsupported_fragment(code, count, body));
                        }
                    }
                    instruction.movement_complete = block_terminated;
                }
            }
            if (!continuation || std::none_of(instructions.begin(), instructions.end(),
                                              [&instruction](const ScriptInstruction& known) {
                                                  return known.offset == instruction.offset;
                                              }))
                instructions.push_back(std::move(instruction));
            if (command == 21U && bytes.size() - cursor >= 2U && u16(bytes, cursor) == 2U)
                continue;
            // A block ends at End, RestartCurrentScript, GoTo or Return;
            // bytes past those opcodes are justified only as branch targets.
            if (command == 2U || command == 21U || command == 22U || command == 27U) {
                terminated = true;
                break;
            }
        }
        // Discovery ends at the member bound too: loop scripts whose last
        // real instruction is an unconditional branch fall through into
        // padding with no End (the retired decoder accepted the bound).
        return Result<bool>::success(terminated || bytes.size() - cursor < 2U);
    };
    auto first_segment = decode_segment(source_offset, false);
    if (!first_segment)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(first_segment.error());
    bool terminated = first_segment.value();
    if (!terminated || instructions.empty())
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member instruction stream has no End command"));

    // Retail scripts branch past their first End into later entry bodies;
    // decode justified GoTo/GoToIf targets as continuation segments until
    // every branch target names a decoded instruction (the retired
    // whole-member discovery decoder followed the same targets). CFG
    // reachability below still restricts emission to reachable code.
    for (std::size_t guard = 0; guard <= instructions.size(); ++guard) {
        std::set<std::uint32_t> known_offsets;
        for (const ScriptInstruction& decoded : instructions)
            known_offsets.insert(decoded.offset);
        std::vector<std::uint32_t> missing_targets;
        const auto note_missing = [&](std::optional<std::uint32_t> target) {
            if (target && !known_offsets.contains(*target) &&
                std::find(missing_targets.begin(), missing_targets.end(), *target) ==
                    missing_targets.end())
                missing_targets.push_back(*target);
        };
        for (const ScriptInstruction& decoded : instructions) {
            note_missing(decoded.branch_target);
            // Call (26) and the conditional go-to opcodes (23/24/25) keep
            // their raw stored operands, so their CFG targets are justified
            // branch targets just like Call bodies were in the retired
            // decoder.
            if ((decoded.opcode == 23U || decoded.opcode == 24U || decoded.opcode == 25U ||
                 decoded.opcode == 26U) &&
                decoded.cfg_target && *decoded.cfg_target >= 0 &&
                *decoded.cfg_target <= std::numeric_limits<std::uint32_t>::max())
                note_missing(static_cast<std::uint32_t>(*decoded.cfg_target));
        }
        if (missing_targets.empty())
            break;
        for (const std::uint32_t target : missing_targets) {
            auto segment = decode_segment(target, true);
            if (!segment)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(segment.error());
        }
    }

    std::sort(
        instructions.begin(), instructions.end(),
        [](const ScriptInstruction& a, const ScriptInstruction& b) { return a.offset < b.offset; });
    const std::size_t entry_index = static_cast<std::size_t>(
        std::find_if(instructions.begin(), instructions.end(),
                     [&](const ScriptInstruction& i) { return i.offset == source_offset; }) -
        instructions.begin());
    constexpr std::string_view hex_digits = "0123456789ABCDEF";
    std::map<std::uint32_t, std::string> labels;
    std::vector<std::uint32_t> label_targets;
    if (entry_index != 0U)
        label_targets.push_back(static_cast<std::uint32_t>(source_offset));
    for (const ScriptInstruction& instruction : instructions) {
        if (instruction.branch_target)
            label_targets.push_back(*instruction.branch_target);
        if ((instruction.opcode == 23U || instruction.opcode == 24U || instruction.opcode == 25U ||
             instruction.opcode == 26U) &&
            instruction.cfg_target && *instruction.cfg_target >= 0 &&
            *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max())
            label_targets.push_back(static_cast<std::uint32_t>(*instruction.cfg_target));
    }
    for (const std::uint32_t target : label_targets) {
        const bool local_target = std::any_of(
            instructions.begin(), instructions.end(),
            [&](const ScriptInstruction& candidate) { return candidate.offset == target; });
        if (!local_target)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member local branch target does not name an instruction"));
        std::string label{"_"};
        for (int shift = 12; shift >= 0; shift -= 4)
            label.push_back(hex_digits[(target >> shift) & 0x0fU]);
        labels.emplace(target, std::move(label));
    }
    // CFG reachability following the oracle successor rules: GoTo takes
    // only its branch edge; ObjectGoTo/BGGoTo/DirectionGoTo/GoToIf/Call/
    // CallIf take fallthrough plus branch; Return/End take neither; every
    // other opcode falls through. Coverage totals and unsupported
    // attribution count reachable instructions only; raw occurrence counts
    // still cover every walked instruction.
    std::map<std::uint32_t, std::size_t> index_by_offset;
    for (std::size_t index = 0; index < instructions.size(); ++index)
        index_by_offset[instructions[index].offset] = index;
    std::vector<bool> reachable(instructions.size(), false);
    std::vector<std::size_t> pending{entry_index};
    reachable[entry_index] = true;
    const auto reachable_target =
        [&](const ScriptInstruction& candidate) -> std::optional<std::size_t> {
        if (!candidate.cfg_target || *candidate.cfg_target < 0 ||
            *candidate.cfg_target > std::numeric_limits<std::uint32_t>::max())
            return std::nullopt;
        const auto found = index_by_offset.find(static_cast<std::uint32_t>(*candidate.cfg_target));
        return found == index_by_offset.end() ? std::nullopt
                                              : std::optional<std::size_t>(found->second);
    };
    while (!pending.empty()) {
        const std::size_t index = pending.back();
        pending.pop_back();
        const ScriptInstruction& candidate = instructions[index];
        const auto visit = [&](std::optional<std::size_t> target) {
            if (target && !reachable[*target]) {
                reachable[*target] = true;
                pending.push_back(*target);
            }
        };
        const std::optional<std::size_t> fallthrough = index + 1U < instructions.size()
                                                           ? std::optional<std::size_t>(index + 1U)
                                                           : std::nullopt;
        switch (candidate.opcode) {
        case 22U:
            visit(reachable_target(candidate));
            break;
        case 23U:
        case 24U:
        case 25U:
        case 26U:
        case 28U:
        case 29U:
            visit(fallthrough);
            visit(reachable_target(candidate));
            break;
        case 27U:
        case 2U:
            break;
        default:
            visit(fallthrough);
            break;
        }
    }
    const std::uint32_t reachable_count =
        static_cast<std::uint32_t>(std::count(reachable.begin(), reachable.end(), true));
    std::vector<ScriptUnsupported> unsupported;
    std::map<std::uint32_t, std::uint32_t> unsupported_occurrences;
    // Unsupported attribution is recomputed from the steps the emitter
    // actually produced (below), never from a maintained supported list.
    std::sort(audio_sequences.begin(), audio_sequences.end());
    audio_sequences.erase(std::unique(audio_sequences.begin(), audio_sequences.end()),
                          audio_sequences.end());
    std::sort(script_targets.begin(), script_targets.end());
    script_targets.erase(std::unique(script_targets.begin(), script_targets.end()),
                         script_targets.end());
    std::sort(asset_needs.begin(), asset_needs.end());
    asset_needs.erase(std::unique(asset_needs.begin(), asset_needs.end()), asset_needs.end());

    ScriptMemberResult result{member_id,
                              inventory.script_generation_key,
                              inventory.script_generation_key +
                                  ":member:" + std::to_string(member_id),
                              {planned_resource},
                              {static_cast<std::uint32_t>(source_offset)},
                              {},
                              std::move(audio_sequences),
                              std::move(script_targets),
                              std::move(asset_needs),
                              static_cast<std::uint32_t>(instructions.size()),
                              reachable_count,
                              std::move(unsupported)};
    const auto resource_id = lua_string_literal(planned_resource.resource_id);
    const auto source_id = lua_string_literal("hgss.scr_seq." + zero_padded(member_id, 4) + "." +
                                              zero_padded(planned_resource.script_index, 3));
    if (!resource_id || !source_id)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            !resource_id ? resource_id.error() : source_id.error());

    std::string bundle;
    bundle += "-- Generated script member: every script of one script archive member in\n";
    bundle += "-- source order. Do not edit by hand.\n";
    bundle += "local S = require(\"gen4.script\")\n\nreturn {\n";
    bundle += "  schema = \"" + inventory.script_member_schema + "\",\n";
    bundle += "  scripts = {\n    S.script {\n      api = 1,\n      id = " + resource_id.value() +
              ",\n      metadata = { generated = true },\n      steps = {\n";
    const auto variable_reference = [&](std::uint32_t value) -> Result<std::string> {
        if (!((value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U)))
            return Result<std::string>::success(std::to_string(value));
        const auto variable = std::lower_bound(
            operation.variable_names.begin(), operation.variable_names.end(), value,
            [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                return candidate.id < candidate_id;
            });
        if (variable != operation.variable_names.end() && variable->id == value) {
            const auto id = lua_string_literal(variable->value);
            if (!id)
                return Result<std::string>::failure(id.error());
            return Result<std::string>::success("{ value = \"var\", id = " + id.value() + " }");
        }
        return Result<std::string>::success("{ value = \"var\", id = " + std::to_string(value) +
                                            " }");
    };
    const auto actor_reference = [&](std::uint32_t value) -> Result<std::string> {
        const auto special = [&]() -> std::string {
            switch (value) {
            case 255U:
                return "player";
            case 253U:
                return "partner";
            case 241U:
                return "camera_target";
            case 0x800DU:
                return "last_talked";
            default:
                return {};
            }
        }();
        if (!special.empty())
            return Result<std::string>::success("{ ref = \"actor\", special = \"" + special +
                                                "\" }");
        if ((value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U)) {
            auto reference = variable_reference(value);
            if (!reference)
                return Result<std::string>::failure(reference.error());
            return Result<std::string>::success(
                "{ ref = \"actor\", mapIndex = " + reference.value() + " }");
        }
        return Result<std::string>::success(
            "{ ref = \"actor\", mapIndex = " + std::to_string(value) + " }");
    };
    const auto direction_reference = [&](std::uint32_t value) -> Result<std::string> {
        if ((value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U))
            return variable_reference(value);
        constexpr std::array<std::string_view, 4> directions{"north", "south", "west", "east"};
        if (value >= directions.size())
            return Result<std::string>::failure(invalid("script-member direction is invalid"));
        return Result<std::string>::success("\"" + std::string(directions[value]) + "\"");
    };
    // Message operands carry a bare index into the member's pinned message
    // bank (script_members catalog); the bank itself comes from the
    // memberBanks operation parameter, mirroring the retired decoder's
    // canonicalizeMessageOperands step.
    const auto member_bank = [&]() -> Result<std::uint32_t> {
        const auto bank =
            std::lower_bound(operation.member_banks.begin(), operation.member_banks.end(),
                             member_id, [](const SourceScriptBank& candidate, std::uint32_t value) {
                                 return candidate.member_id < value;
                             });
        if (bank == operation.member_banks.end() || bank->member_id != member_id)
            return Result<std::uint32_t>::failure(
                invalid("script-member message bank is missing for a message operand"));
        return Result<std::uint32_t>::success(bank->bank_id);
    };
    const auto message_reference = [&](std::uint32_t index) -> Result<std::string> {
        const auto bank = member_bank();
        if (!bank)
            return Result<std::string>::failure(bank.error());
        return lua_string_literal("msg.hgss." + zero_padded(bank.value(), 4) + "." +
                                  zero_padded(index, 5));
    };
    const auto external_message = [&](std::uint32_t index) -> Result<std::string> {
        const auto bank = member_bank();
        if (!bank)
            return Result<std::string>::failure(bank.error());
        return Result<std::string>::success(
            "{ message = \"external\", bank = " + std::to_string(bank.value()) +
            ", id = " + std::to_string(index) + " }");
    };
    const auto sixteenths = [](std::uint32_t value) -> std::string {
        std::string text = std::to_string(value / 16U);
        const std::uint32_t remainder = value % 16U;
        if (remainder == 0U)
            return text;
        std::string fraction = std::to_string(remainder * 625U);
        fraction.insert(fraction.begin(), 4U - fraction.size(), '0');
        while (!fraction.empty() && fraction.back() == '0')
            fraction.pop_back();
        return text + "." + fraction;
    };
    const auto object_movement_type_name =
        [](std::uint32_t selector) -> std::optional<std::string_view> {
        static constexpr std::array<std::string_view, 57> movement_types{
            "stationary",
            "player",
            "look_around",
            "wander_around",
            "wander_north_south",
            "wander_west_east",
            "look_north_west",
            "look_north_east",
            "look_south_west",
            "look_south_east",
            "look_north_south_west",
            "look_north_south_east",
            "look_north_west_east",
            "look_south_west_east",
            "look_north",
            "look_south",
            "look_west",
            "look_east",
            "rotate_counterclockwise",
            "rotate_clockwise",
            "walk_back_and_forth",
            "walk_north_east_west_south",
            "walk_east_west_south_north",
            "walk_south_north_east_west",
            "walk_west_south_north_east",
            "walk_west_east_south_north",
            "walk_north_west_east_south",
            "walk_south_north_west_east",
            "walk_east_south_north_west",
            "walk_west_north_south_east",
            "walk_north_south_east_west",
            "walk_east_west_north_south",
            "walk_south_east_west_north",
            "walk_east_north_south_west",
            "walk_north_south_west_east",
            "walk_west_east_north_south",
            "walk_south_west_east_north",
            "walk_north_west_south_east",
            "walk_south_east_north_west",
            "walk_west_south_east_north",
            "walk_east_north_west_south",
            "walk_north_east_south_west",
            "walk_south_west_north_east",
            "walk_west_north_east_south",
            "walk_east_south_west_north",
            "look_north_south",
            "look_west_east",
            "null_slot",
            "follow_player",
            "vs_seeker_spin",
            "follow_partner",
            "disguise_snow",
            "disguise_sand",
            "disguise_rock",
            "disguise_grass",
            "follow_transition_a",
            "follow_transition_b",
        };
        return selector < movement_types.size()
                   ? std::optional<std::string_view>{movement_types[selector]}
                   : std::nullopt;
    };
    const auto is_var_operand = [](std::uint32_t value) {
        return (value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U);
    };
    const auto provenance_suffix = [](const ScriptInstruction& ins) -> std::string {
        return ", provenance = { offsets = { [1] = " + std::to_string(ins.offset) +
               " }, opcodes = { [1] = " + std::to_string(ins.opcode) + " } }";
    };
    const auto variable_literal = [&](std::uint32_t value) -> Result<LiteralValue> {
        if (!is_var_operand(value))
            return Result<LiteralValue>::success(literal_number(value));
        const auto variable = std::lower_bound(
            operation.variable_names.begin(), operation.variable_names.end(), value,
            [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                return candidate.id < candidate_id;
            });
        if (variable != operation.variable_names.end() && variable->id == value)
            return Result<LiteralValue>::success(literal_record(
                {{"value", literal_string("var")}, {"id", literal_string(variable->value)}}));
        return Result<LiteralValue>::success(
            literal_record({{"value", literal_string("var")}, {"id", literal_number(value)}}));
    };
    const auto actor_literal = [&](std::uint32_t value) -> Result<LiteralValue> {
        const auto literal_record_of =
            [](std::vector<std::pair<std::string, LiteralValue>> fields) {
                return Result<LiteralValue>::success(literal_record(std::move(fields)));
            };
        switch (value) {
        case 255U:
            return literal_record_of(
                {{"ref", literal_string("actor")}, {"special", literal_string("player")}});
        case 253U:
            return literal_record_of(
                {{"ref", literal_string("actor")}, {"special", literal_string("partner")}});
        case 241U:
            return literal_record_of(
                {{"ref", literal_string("actor")}, {"special", literal_string("camera_target")}});
        case 0x800DU:
            return literal_record_of(
                {{"ref", literal_string("actor")}, {"special", literal_string("last_talked")}});
        default:
            break;
        }
        if (is_var_operand(value)) {
            auto reference = variable_literal(value);
            if (!reference)
                return Result<LiteralValue>::failure(reference.error());
            return literal_record_of(
                {{"ref", literal_string("actor")}, {"mapIndex", std::move(reference.value())}});
        }
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"mapIndex", literal_number(value)}});
    };
    const auto direction_literal = [&](std::uint32_t value) -> Result<LiteralValue> {
        if (is_var_operand(value))
            return variable_literal(value);
        constexpr std::array<std::string_view, 4> directions{"north", "south", "west", "east"};
        if (value >= directions.size())
            return Result<LiteralValue>::failure(invalid("script-member direction is invalid"));
        return Result<LiteralValue>::success(literal_string(std::string(directions[value])));
    };
    const auto message_literal = [&](std::uint32_t index) -> Result<LiteralValue> {
        const auto bank = member_bank();
        if (!bank)
            return Result<LiteralValue>::failure(bank.error());
        return Result<LiteralValue>::success(literal_string(
            "msg.hgss." + zero_padded(bank.value(), 4) + "." + zero_padded(index, 5)));
    };
    const auto raw_literal = [](std::string_view raw) -> Result<LiteralValue> {
        if (raw == "true")
            return Result<LiteralValue>::success(literal_boolean(true));
        if (raw == "false")
            return Result<LiteralValue>::success(literal_boolean(false));
        if (!raw.empty() && raw.front() == '"') {
            std::string text;
            for (std::size_t index = 1; index + 1U < raw.size(); ++index) {
                if (raw[index] == '\\' && index + 1U < raw.size()) {
                    ++index;
                    text.push_back(raw[index] == 'n'   ? '\n'
                                   : raw[index] == 't' ? '\t'
                                   : raw[index] == 'r' ? '\r'
                                                       : raw[index]);
                } else {
                    text.push_back(raw[index]);
                }
            }
            return Result<LiteralValue>::success(literal_string(std::move(text)));
        }
        std::int64_t number = 0;
        const auto converted = std::from_chars(raw.data(), raw.data() + raw.size(), number);
        if (converted.ec != std::errc{} || converted.ptr != raw.data() + raw.size())
            return Result<LiteralValue>::failure(invalid("script step raw field is not a literal"));
        return Result<LiteralValue>::success(literal_number(number));
    };
    const auto lower_simple_step =
        [&](const ScriptInstruction& ins,
            std::string_view command) -> Result<std::optional<std::string>> {
        const auto arm =
            std::lower_bound(script_simple_arms.begin(), script_simple_arms.end(), command,
                             [](const ScriptSimpleArm& candidate, std::string_view value) {
                                 return candidate.command < value;
                             });
        if (arm == script_simple_arms.end() || arm->command != command ||
            ins.operands.size() != arm->operand_count)
            return Result<std::optional<std::string>>::success(std::nullopt);
        ScriptStep step{arm->op, {}, {ins.offset}, {ins.opcode}};
        for (const ScriptFieldSpec& field : arm->fields) {
            if (field.name.empty())
                break;
            Result<LiteralValue> value =
                Result<LiteralValue>::failure(invalid("script step field has no value"));
            switch (field.kind) {
            case ScriptOperandKind::variable:
                value = variable_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
                break;
            case ScriptOperandKind::actor:
                value = actor_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
                break;
            case ScriptOperandKind::direction:
                value = direction_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
                break;
            case ScriptOperandKind::message:
                value = message_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
                break;
            case ScriptOperandKind::literal:
                value = Result<LiteralValue>::success(
                    literal_number(ins.operands[static_cast<std::size_t>(field.operand)]));
                break;
            case ScriptOperandKind::raw:
                value = raw_literal(field.raw);
                break;
            case ScriptOperandKind::boolean:
                value = Result<LiteralValue>::success(
                    literal_boolean(ins.operands[static_cast<std::size_t>(field.operand)] != 0U));
                break;
            case ScriptOperandKind::external_message: {
                const auto bank = member_bank();
                if (!bank) {
                    value = Result<LiteralValue>::failure(bank.error());
                } else {
                    value = Result<LiteralValue>::success(literal_record(
                        {{"message", literal_string("external")},
                         {"bank", literal_number(bank.value())},
                         {"id",
                          literal_number(ins.operands[static_cast<std::size_t>(field.operand)])}}));
                }
                break;
            }
            }
            if (!value)
                return Result<std::optional<std::string>>::failure(value.error());
            step.fields.push_back({field.name, std::move(value.value())});
        }
        auto serialized = serialize_script_step(step);
        if (!serialized)
            return Result<std::optional<std::string>>::failure(serialized.error());
        return Result<std::optional<std::string>>::success(
            std::optional<std::string>{std::move(serialized.value())});
    };
    // Opcodes whose remaining variants have no semantic lowering in the
    // script schema: MysteryGift delivery variants (489) and
    // SetSavedBottomScreenApp selectors other than 0/3 (815) emit an
    // unsupported step instead of failing the member. Every other opcode
    // without a lowering arm fails the job. (2 opcodes)
    static constexpr std::array<std::uint32_t, 160> deferred_opcodes{
        48U,  89U,  90U,  91U,  92U,  133U, 134U, 135U, 151U, 152U, 154U, 155U, 159U, 160U, 161U,
        162U, 165U, 166U, 226U, 227U, 230U, 232U, 233U, 234U, 235U, 237U, 252U, 253U, 254U, 255U,
        257U, 258U, 261U, 262U, 263U, 265U, 266U, 267U, 268U, 269U, 270U, 271U, 272U, 273U, 274U,
        283U, 284U, 286U, 347U, 350U, 378U, 408U, 409U, 410U, 411U, 412U, 413U, 414U, 415U, 416U,
        417U, 418U, 419U, 420U, 425U, 428U, 435U, 444U, 445U, 448U, 449U, 450U, 451U, 455U, 463U,
        465U, 489U, 491U, 508U, 509U, 510U, 511U, 512U, 513U, 517U, 528U, 547U, 548U, 549U, 564U,
        565U, 572U, 576U, 579U, 580U, 585U, 586U, 587U, 592U, 593U, 594U, 611U, 622U, 627U, 628U,
        629U, 630U, 631U, 633U, 634U, 635U, 636U, 637U, 638U, 639U, 640U, 641U, 642U, 643U, 644U,
        645U, 646U, 649U, 650U, 651U, 662U, 663U, 671U, 673U, 674U, 680U, 682U, 689U, 691U, 692U,
        693U, 694U, 702U, 712U, 722U, 723U, 743U, 744U, 798U, 799U, 800U, 801U, 802U, 803U, 804U,
        806U, 807U, 808U, 822U, 823U, 837U, 839U, 840U, 846U, 850U};
    std::vector<bool> emitted_unsupported(instructions.size(), false);
    // Irregular (non-table-row) opcode lowerings: one named function per
    // former else-if arm, dispatched by command name. A function returns
    // false without emitting when its guard does not hold, so several
    // functions registered for one name try in chain order; the first
    // match wins and may consume following instructions through
    // LoweringContext::index (multi-instruction folds).
    struct LoweringContext final {
        const ScriptInstruction& instruction;
        std::size_t& index;
        const ScriptCommandRecord* spec;
    };
    std::map<std::string_view, std::vector<std::function<Result<bool>(LoweringContext&)>>>
        lowering_dispatch;
    const auto register_lowering = [&](std::string_view name, const auto& lowering) {
        lowering_dispatch[name].push_back(lowering);
    };
    const auto lower_compare_var_to_value = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_CompareVarToValue" || spec->name == "ScrCmd_CompareVarToVar" ||
               spec->name == "ScrCmd_CheckTrainerFlag") &&
              lowering_context.index + 1U < instructions.size() &&
              instructions[lowering_context.index + 1U].opcode == 28U &&
              instructions[lowering_context.index + 1U].branch_target))
            return Result<bool>::success(false);

        const ScriptInstruction& branch = instructions[lowering_context.index + 1U];
        const std::uint32_t condition_code = branch.operands.front();
        constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
        if (condition_code >= operators.size() ||
            instruction.operands.size() != (spec->name == "ScrCmd_CheckTrainerFlag" ? 1U : 2U))
            return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
        std::string left_text;
        std::string right_text;
        if (spec->name == "ScrCmd_CheckTrainerFlag") {
            auto trainer = variable_reference(instruction.operands.front());
            if (!trainer)
                return Result<bool>::failure(trainer.error());
            left_text =
                "{ value = \"flag_value\", flag = { value = \"trainer_flag_id\", trainer = " +
                trainer.value() + " } }";
            right_text = "1";
        } else {
            auto left = variable_reference(instruction.operands[0]);
            auto right = variable_reference(instruction.operands[1]);
            if (!left || !right)
                return Result<bool>::failure(!left ? left.error() : right.error());
            left_text = left.value();
            right_text = right.value();
        }
        const std::string& target = labels.at(*branch.branch_target);
        bundle +=
            "        { op = \"goto_if\", condition = { condition = \"compare\", operator = \"";
        bundle += operators[condition_code];
        bundle += "\", left = ";
        bundle += left_text;
        bundle += ", right = ";
        bundle += right_text;
        bundle += " }, target = \"" + target +
                  "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  ", [2] = " + std::to_string(branch.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
                  ", [2] = " + std::to_string(branch.opcode) + " } } },\n";
        ++lowering_context.index;
        return Result<bool>::success(true);
    };
    const auto lower_check_flag = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckFlag" &&
              lowering_context.index + 1U < instructions.size() &&
              instructions[lowering_context.index + 1U].opcode == 28U &&
              instructions[lowering_context.index + 1U].branch_target &&
              !instructions[lowering_context.index + 1U].operands.empty() &&
              (instructions[lowering_context.index + 1U].operands.front() == 0U ||
               instructions[lowering_context.index + 1U].operands.front() == 1U ||
               instructions[lowering_context.index + 1U].operands.front() == 5U) &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const ScriptInstruction& branch = instructions[lowering_context.index + 1U];
        const bool expected = branch.operands.front() == 1U;
        auto flag = variable_reference(instruction.operands.front());
        if (!flag)
            return Result<bool>::failure(flag.error());
        const std::string& target = labels.at(*branch.branch_target);
        bundle +=
            "        { op = \"goto_if\", condition = { condition = \"flag\", id = " + flag.value() +
            ", expected = " + (expected ? "true" : "false") + " }, target = \"" + target +
            "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
            ", [2] = " + std::to_string(branch.offset) +
            " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
            ", [2] = " + std::to_string(branch.opcode) + " } } },\n";
        ++lowering_context.index;
        return Result<bool>::success(true);
    };
    const auto lower_npc_msg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_NPCMsg" || spec->name == "ScrCmd_GenderMsgBox" ||
               spec->name == "ScrCmd_NPCMsgVar") &&
              lowering_context.index + 2U < instructions.size() &&
              instructions[lowering_context.index + 1U].opcode == 50U &&
              instructions[lowering_context.index + 2U].opcode == 53U &&
              labels.find(instructions[lowering_context.index + 1U].offset) == labels.end() &&
              labels.find(instructions[lowering_context.index + 2U].offset) == labels.end() &&
              !instruction.operands.empty()))
            return Result<bool>::success(false);

        // NPCMsg/GenderMsgBox/NPCMsgVar + WaitButton + CloseMsg folds to
        // `say`; a label on either consumed instruction keeps the three
        // separate.
        std::string message;
        if (spec->name == "ScrCmd_NPCMsgVar") {
            if (instruction.operands.size() != 1U)
                return Result<bool>::failure(
                    invalid("script-member variable message operands are invalid"));
            const auto bank = member_bank();
            auto message_id = variable_reference(instruction.operands.front());
            if (!bank || !message_id)
                return Result<bool>::failure(!bank ? bank.error() : message_id.error());
            message = "{ message = \"external\", bank = " + std::to_string(bank.value()) +
                      ", id = " + message_id.value() + " }";
        } else if (spec->name == "ScrCmd_GenderMsgBox") {
            if (instruction.operands.size() != 2U)
                return Result<bool>::failure(
                    invalid("script-member gendered message operands are invalid"));
            auto male = message_reference(instruction.operands[0]);
            auto female = message_reference(instruction.operands[1]);
            if (!male || !female)
                return Result<bool>::failure(!male ? male.error() : female.error());
            message = "{ text = \"gendered_message\", male = " + male.value() +
                      ", female = " + female.value() + " }";
        } else {
            auto reference = message_reference(instruction.operands.front());
            if (!reference)
                return Result<bool>::failure(reference.error());
            message = reference.value();
        }
        const ScriptInstruction& wait_ins = instructions[lowering_context.index + 1U];
        const ScriptInstruction& close_ins = instructions[lowering_context.index + 2U];
        bundle += "        { op = \"say\", message = " + message +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  ", [2] = " + std::to_string(wait_ins.offset) +
                  ", [3] = " + std::to_string(close_ins.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
                  ", [2] = " + std::to_string(wait_ins.opcode) +
                  ", [3] = " + std::to_string(close_ins.opcode) + " } } },\n";
        lowering_context.index += 2U;
        return Result<bool>::success(true);
    };
    const auto lower_end = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_End"))
            return Result<bool>::success(false);

        bundle += "        { op = \"stop\", provenance = { offsets = { [1] = " +
                  std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_go_to = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GoTo"))
            return Result<bool>::success(false);

        const std::string& target = labels.at(*instruction.branch_target);
        bundle += "        { op = \"goto\", target = \"" + target +
                  "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_call_std = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CallStd"))
            return Result<bool>::success(false);

        assert(instruction.call_target.has_value());
        const auto target = lua_string_literal(*instruction.call_target);
        if (!target)
            return Result<bool>::failure(target.error());
        bundle += "        { op = \"call_common\", target = " + target.value() +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_play_bgm = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlayBGM"))
            return Result<bool>::success(false);

        assert(instruction.audio_sequence.has_value());
        auto music = lua_string_literal(*instruction.audio_sequence);
        if (!music)
            return Result<bool>::failure(music.error());
        bundle += "        { op = \"play_music\", music = " + music.value() +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_play_se = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlaySE"))
            return Result<bool>::success(false);

        assert(instruction.audio_sequence.has_value());
        auto sound = lua_string_literal(*instruction.audio_sequence);
        if (!sound)
            return Result<bool>::failure(sound.error());
        bundle += "        { op = \"play_sound\", sound = " + sound.value() +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_Wait"))
            return Result<bool>::success(false);

        assert(instruction.wait_ticks.has_value());
        bundle +=
            "        { op = \"wait_ticks\", ticks = " + std::to_string(*instruction.wait_ticks);
        if (instruction.countdown_variable) {
            const auto variable = lua_string_literal(*instruction.countdown_variable);
            if (!variable)
                return Result<bool>::failure(variable.error());
            bundle += ", countdownVariable = { value = \"var\", id = " + variable.value() + " }";
        }
        bundle += ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_apply_movement = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ApplyMovement"))
            return Result<bool>::success(false);

        bundle += "        { op = \"apply_movement\", actor = " + instruction.movement_actor +
                  ", movement = {";
        for (const std::string& fragment : instruction.movement_fragments)
            bundle += " " + fragment + ",";
        bundle += " }, provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_movement = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitMovement"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_movement\", provenance = { offsets = { [1] = " +
                  std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_go_to_if = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GoToIf" && instruction.branch_target &&
              !instruction.operands.empty()))
            return Result<bool>::success(false);

        constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
        const std::uint32_t condition_code = instruction.operands.front();
        const std::string_view operator_name =
            condition_code < operators.size() ? operators[condition_code] : "eq";
        const std::string& target = labels.at(*instruction.branch_target);
        bundle += "        { op = \"goto_compared\", operator = \"" + std::string(operator_name) +
                  "\", target = \"" + target +
                  "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_get_friend_sprite = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GetFriendSprite" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto variable = variable_reference(instruction.operands.front());
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle += "        { op = \"set_var\", variable = " + variable.value() +
                  ", value = { value = \"friend_sprite_value\" }" +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_check_badge = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckBadge" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        const std::uint32_t badge_index = instruction.operands[0];
        if (badge_index >= operation.badge_keys.size())
            return Result<bool>::failure(invalid("script-member badge index is invalid"));
        auto badge = lua_string_literal(operation.badge_keys[badge_index]);
        auto badge_result = variable_reference(instruction.operands[1]);
        if (!badge || !badge_result)
            return Result<bool>::failure(!badge ? badge.error() : badge_result.error());
        bundle += "        { op = \"check_badge\", badge = " + badge.value() +
                  ", result = " + badge_result.value() +
                  ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_move_person_facing = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MovePersonFacing" && instruction.operands.size() == 5U))
            return Result<bool>::success(false);

        auto actor = actor_reference(instruction.operands[0]);
        auto field_x = variable_reference(instruction.operands[1]);
        auto world_y = variable_reference(instruction.operands[2]);
        auto field_z = variable_reference(instruction.operands[3]);
        auto direction = direction_reference(instruction.operands[4]);
        if (!actor || !field_x || !world_y || !field_z || !direction)
            return Result<bool>::failure(!actor     ? actor.error()
                                         : !field_x ? field_x.error()
                                         : !world_y ? world_y.error()
                                         : !field_z ? field_z.error()
                                                    : direction.error());
        const std::string provenance =
            ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
            " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } }";
        bundle += "        { op = \"set_object_position\", actor = " + actor.value() +
                  ", fieldX = " + field_x.value() + ", worldY = " + world_y.value() +
                  ", fieldZ = " + field_z.value() + provenance + " },\n";
        bundle += "        { op = \"set_object_facing\", actor = " + actor.value() +
                  ", direction = " + direction.value() + provenance + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_compare_var_to_value_2 =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_CompareVarToValue" || spec->name == "ScrCmd_CompareVarToVar" ||
               spec->name == "ScrCmd_CheckFlag" || spec->name == "ScrCmd_CheckTrainerFlag") &&
              lowering_context.index + 1U < instructions.size() &&
              instructions[lowering_context.index + 1U].opcode == 29U &&
              instructions[lowering_context.index + 1U].branch_target))
            return Result<bool>::success(false);

        const ScriptInstruction& branch = instructions[lowering_context.index + 1U];
        constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
        const std::uint32_t condition_code =
            branch.operands.empty() ? 99U : branch.operands.front();
        std::string condition;
        if (spec->name == "ScrCmd_CheckTrainerFlag") {
            if (condition_code >= operators.size() || instruction.operands.size() != 1U)
                return Result<bool>::failure(
                    invalid("script-member conditional operands are invalid"));
            auto trainer = variable_reference(instruction.operands.front());
            if (!trainer)
                return Result<bool>::failure(trainer.error());
            condition = "{ condition = \"compare\", operator = \"" +
                        std::string(operators[condition_code]) +
                        "\", left = { value = \"flag_value\", flag = { value = "
                        "\"trainer_flag_id\", trainer = " +
                        trainer.value() + " } }, right = 1 }";
        } else if (spec->name == "ScrCmd_CheckFlag") {
            if (instruction.operands.size() != 1U ||
                (condition_code != 0U && condition_code != 1U && condition_code != 5U))
                return Result<bool>::failure(
                    invalid("script-member conditional operands are invalid"));
            auto flag = variable_reference(instruction.operands.front());
            if (!flag)
                return Result<bool>::failure(flag.error());
            condition = "{ condition = \"flag\", id = " + flag.value() +
                        ", expected = " + (condition_code == 1U ? "true" : "false") + " }";
        } else {
            if (condition_code >= operators.size() || instruction.operands.size() != 2U)
                return Result<bool>::failure(
                    invalid("script-member conditional operands are invalid"));
            auto left = variable_reference(instruction.operands[0]);
            auto right = variable_reference(instruction.operands[1]);
            if (!left || !right)
                return Result<bool>::failure(!left ? left.error() : right.error());
            condition = "{ condition = \"compare\", operator = \"" +
                        std::string(operators[condition_code]) + "\", left = " + left.value() +
                        ", right = " + right.value() + " }";
        }
        const std::string& target = labels.at(*branch.branch_target);
        bundle += "        { op = \"if\", condition = ";
        bundle += condition;
        bundle += ", provenance = { offsets = { [1] = ";
        bundle += std::to_string(instruction.offset);
        bundle += ", [2] = ";
        bundle += std::to_string(branch.offset);
        bundle += " }, opcodes = { [1] = ";
        bundle += std::to_string(instruction.opcode);
        bundle += ", [2] = ";
        bundle += std::to_string(branch.opcode);
        bundle += " } }, yes = { { op = \"call\", target = \"";
        bundle += target;
        bundle += "\" } }, no = {} },\n";
        ++lowering_context.index;
        return Result<bool>::success(true);
    };
    const auto lower_lock_all = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_LockAll" || spec->name == "ScrCmd_FollowMonFacePlayer" ||
               spec->name == "ScrCmd_FollowMonInteract")))
            return Result<bool>::success(false);

        bundle += std::string("        { op = \"") +
                  (spec->name == "ScrCmd_LockAll"               ? "lock_all"
                   : spec->name == "ScrCmd_FollowMonFacePlayer" ? "follower_face_player"
                                                                : "follower_interact") +
                  "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        return Result<bool>::success(true);
    };
    const auto lower_release_all = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ReleaseAll"))
            return Result<bool>::success(false);

        bundle += "        { op = \"release_all\", provenance = { offsets = { [1] = " +
                  std::to_string(instruction.offset) +
                  " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        bundle += "        { op = \"yield_tick\" },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_flag_unk975 = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_SetFlagUnk975" || spec->name == "ScrCmd_ClearFlagUnk975") &&
              instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += std::string("        { op = \"") +
                  (spec->name == "ScrCmd_SetFlagUnk975" ? "set_flag" : "clear_flag") +
                  "\", flag = \"FLAG_UNK_975\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_random_chance = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RandomChance" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        // Byte limit first, then the result pointer (ScrCmd_RandomChance
        // reads the limit first); the limit is a literal operand.
        auto chance_result = variable_reference(instruction.operands[1]);
        if (!chance_result)
            return Result<bool>::failure(chance_result.error());
        bundle += "        { op = \"random_chance\", chance = " +
                  std::to_string(instruction.operands[0]) + ", result = " + chance_result.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_fashion_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_BufferFashionName" ||
               spec->name == "ScrCmd_BufferFashionNameIndef") &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle += std::string("        { op = \"buffer_text\", slot = ") +
                  std::to_string(instruction.operands[0]) + ", value = { text = \"" +
                  (spec->name == "ScrCmd_BufferFashionName" ? "fashion_name"
                                                            : "fashion_name_indefinite") +
                  "\", value = " + value.value() + " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_background_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferBackgroundName" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"background_name\", value = " + value.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        bundle += "        { op = \"yield_tick\" },\n";
        return Result<bool>::success(true);
    };
    const auto lower_non_npc_msg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_NonNPCMsg" || spec->name == "ScrCmd_NPCMsg" ||
               spec->name == "ScrCmd_GenderMsgBox") &&
              !instruction.operands.empty()))
            return Result<bool>::success(false);

        std::string message;
        if (spec->name == "ScrCmd_GenderMsgBox") {
            if (instruction.operands.size() != 2U)
                return Result<bool>::failure(
                    invalid("script-member gendered message operands are invalid"));
            auto male = message_reference(instruction.operands[0]);
            auto female = message_reference(instruction.operands[1]);
            if (!male || !female)
                return Result<bool>::failure(!male ? male.error() : female.error());
            message = "{ text = \"gendered_message\", male = " + male.value() +
                      ", female = " + female.value() + " }";
        } else {
            auto reference = message_reference(instruction.operands.front());
            if (!reference)
                return Result<bool>::failure(reference.error());
            message = reference.value();
        }
        bundle += "        { op = \"message\", message = " + message +
                  ", waitForPrint = " + (spec->name == "ScrCmd_NonNPCMsg" ? "false" : "true") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_screen_shake = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ScreenShake" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        const auto variable_shaped = [](std::uint32_t value) {
            return (value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U);
        };
        if (variable_shaped(instruction.operands[0]) || variable_shaped(instruction.operands[1]) ||
            variable_shaped(instruction.operands[2]) || variable_shaped(instruction.operands[3])) {
            emitted_unsupported[lowering_context.index] = true;
            bundle += "        { op = \"unsupported\", command = 561, arguments = {";
            for (std::size_t operand = 0; operand < instruction.operands.size(); ++operand)
                bundle += " [" + std::to_string(operand + 1U) +
                          "] = " + std::to_string(instruction.operands[operand]) + ",";
            bundle += " }, sourceOffset = " + std::to_string(instruction.offset) +
                      ", reason = \"ScrCmd_ScreenShake variable shake operands are unsupported\"";
            bundle += provenance_suffix(instruction) + " },\n";
        } else {
            bundle += "        { op = \"shake_camera\", amplitudeX = " +
                      std::to_string(instruction.operands[0]) +
                      ", amplitudeY = " + std::to_string(instruction.operands[1]) +
                      ", count = " + std::to_string(instruction.operands[2]) +
                      ", intervalTicks = " + std::to_string(instruction.operands[3]) +
                      provenance_suffix(instruction) + " },\n";
        }
        return Result<bool>::success(true);
    };
    const auto lower_casino_game = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CasinoGame" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        if (instruction.operands[0] > 255U || instruction.operands[1] > 1U)
            return Result<bool>::failure(invalid("script-member casino game operands are invalid"));
        bundle += "        { op = \"voltorb_flip\", machine = " +
                  std::to_string(instruction.operands[0]) +
                  ", city = " + std::to_string(instruction.operands[1]) +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_alph_puzzle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_AlphPuzzle" || spec->name == "ScrCmd_OpenAlphHiddenRoom") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        if (instruction.operands[0] > 3U)
            return Result<bool>::failure(invalid("script-member alph application id is invalid"));
        bundle += std::string("        { op = \"") +
                  (spec->name == "ScrCmd_AlphPuzzle" ? "alph_puzzle\", puzzleId = "
                                                     : "alph_inscription\", clueId = ") +
                  std::to_string(instruction.operands[0]) + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_launch_safari_area_customizer =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LaunchSafariAreaCustomizer"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"safari_area_customizer\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_non_npc_msg_extern = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_NonNPCMsgExtern" || spec->name == "ScrCmd_MsgBoxExtern") &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto bank = variable_reference(instruction.operands[0]);
        auto entry = variable_reference(instruction.operands[1]);
        if (!bank || !entry)
            return Result<bool>::failure(!bank ? bank.error() : entry.error());
        bundle += "        { op = \"message\", message = { message = \"external\", bank = " +
                  bank.value() + ", id = " + entry.value() +
                  " }, waitForPrint = " + (spec->name == "ScrCmd_MsgBoxExtern" ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_button = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitButton"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }"
                  ", allowDpad = true, turnPlayerOnDpad = true" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_button_or_dpad = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitButtonOrDpad"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }"
                  ", allowDpad = true, turnPlayerOnDpad = false" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_open_msg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_OpenMsg"))
            return Result<bool>::success(false);

        bundle += "        { op = \"open_message\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_close_msg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CloseMsg"))
            return Result<bool>::success(false);

        bundle += "        { op = \"close_message\", erase = true" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_call = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_Call" && instruction.cfg_target &&
              *instruction.cfg_target >= 0 &&
              *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max() &&
              labels.find(static_cast<std::uint32_t>(*instruction.cfg_target)) != labels.end()))
            return Result<bool>::success(false);

        bundle += "        { op = \"call\", target = \"" +
                  labels.at(static_cast<std::uint32_t>(*instruction.cfg_target)) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_return = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_Return"))
            return Result<bool>::success(false);

        bundle += "        { op = \"return\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_face_player = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FacePlayer"))
            return Result<bool>::success(false);

        bundle += "        { op = \"face_player\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_direction_signpost = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_DirectionSignpost" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        // The fourth operand is audited unused by the source handler
        // and is erased from the semantic node.
        auto message = external_message(instruction.operands[0]);
        if (!message)
            return Result<bool>::failure(message.error());
        bundle += "        { op = \"signpost_direction\", message = " + message.value() +
                  ", sourceAppearance = { game = \"hgss\", type = " +
                  std::to_string(instruction.operands[1]) +
                  ", map = " + std::to_string(instruction.operands[2]) + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_signpost_map = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetSignpostMap" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        bundle += "        { op = \"signpost_set\", sourceAppearance = { game = \"hgss\", type = " +
                  std::to_string(instruction.operands[0]) +
                  ", map = " + std::to_string(instruction.operands[1]) + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_signpost_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetSignpostAction" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        // Pinned MAPSIGNCOMMAND_* codes 0..4 (signpost_commands catalog).
        constexpr std::array<std::string_view, 5> commands{"nop", "show", "wipe_out", "wipe_in",
                                                           "hide"};
        if (instruction.operands.front() >= commands.size())
            return Result<bool>::failure(invalid("script-member signpost command code is invalid"));
        bundle += std::string("        { op = \"signpost_command\", command = \"") +
                  std::string(commands[instruction.operands.front()]) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_signpost_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitSignpostAction"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"wait_signpost_action\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_players_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_BufferPlayersName" ||
               spec->name == "ScrCmd_BufferRivalsName" ||
               spec->name == "ScrCmd_BufferFriendsName") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const std::string_view text = spec->name == "ScrCmd_BufferPlayersName"  ? "player_name"
                                      : spec->name == "ScrCmd_BufferRivalsName" ? "rival_name"
                                                                                : "friend_name";
        bundle += "        { op = \"buffer_text\", slot = " +
                  std::to_string(instruction.operands.front()) + ", value = { text = \"" +
                  std::string(text) + "\" }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_mon_species_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_BufferMonSpeciesName" ||
               spec->name == "ScrCmd_BufferPartyMonNick") &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto position = variable_reference(instruction.operands[1]);
        if (!position)
            return Result<bool>::failure(position.error());
        const std::string_view text =
            spec->name == "ScrCmd_BufferMonSpeciesName" ? "party_species_name" : "party_nickname";
        bundle += "        { op = \"buffer_text\", slot = " +
                  std::to_string(instruction.operands.front()) + ", value = { text = \"" +
                  std::string(text) + "\", position = " + position.value() + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_int = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_BufferInt" || spec->name == "ScrCmd_BufferSpeciesName" ||
               spec->name == "ScrCmd_BufferItemNamePlural") &&
              instruction.operands.size() >= 2U &&
              (spec->name == "ScrCmd_BufferSpeciesName" || instruction.operands.size() == 2U)))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        const std::string_view text = spec->name == "ScrCmd_BufferInt" ? "integer"
                                      : spec->name == "ScrCmd_BufferSpeciesName"
                                          ? "species_name"
                                          : "item_name_plural";
        bundle += std::string("        { op = \"buffer_text\", slot = ") +
                  std::to_string(instruction.operands[0]) + ", value = { text = \"" +
                  std::string(text) + "\", value = " + value.value() + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_int_ex = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferIntEx" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        const std::uint32_t mode = instruction.operands[2];
        if (mode > 2U)
            return Result<bool>::failure(invalid("script-member integer printing mode is invalid"));
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"integer\", value = " + value.value();
        if (mode != 0U)
            bundle += ", width = " + std::to_string(instruction.operands[3]) + ", pad = \"" +
                      (mode == 1U ? "space" : "zero") + "\"";
        bundle += " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_unset_phone_call_trigger =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "UnsetPhoneCallTrigger" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        if (instruction.operands.front() > 255U)
            return Result<bool>::failure(invalid("script-member phone trigger slot is invalid"));
        bundle += "        { op = \"pokegear_set_trigger\", trigger = \"gear.trigger." +
                  std::to_string(instruction.operands.front()) + "\", active = false" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_choose_starter = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ChooseStarter"))
            return Result<bool>::success(false);

        bundle += "        { op = \"choose_starter\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_play_fanfare = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlayFanfare" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        std::string fanfare_text;
        if (instruction.audio_sequence) {
            auto fanfare_name = lua_string_literal(*instruction.audio_sequence);
            if (!fanfare_name)
                return Result<bool>::failure(fanfare_name.error());
            fanfare_text = fanfare_name.value();
        } else {
            auto fanfare = variable_reference(instruction.operands.front());
            if (!fanfare)
                return Result<bool>::failure(fanfare.error());
            fanfare_text = fanfare.value();
        }
        bundle += "        { op = \"play_fanfare\", fanfare = " + fanfare_text +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_fanfare = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitFanfare"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_fanfare\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_se = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitSE" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        std::string sound_text;
        if (instruction.audio_sequence) {
            auto sound_name = lua_string_literal(*instruction.audio_sequence);
            if (!sound_name)
                return Result<bool>::failure(sound_name.error());
            sound_text = sound_name.value();
        } else {
            auto sound = variable_reference(instruction.operands.front());
            if (!sound)
                return Result<bool>::failure(sound.error());
            sound_text = sound.value();
        }
        bundle += "        { op = \"wait_sound\", sound = " + sound_text +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_fade_screen = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FadeScreen" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        const std::string_view direction = instruction.operands[2] == 0U   ? "out"
                                           : instruction.operands[2] == 1U ? "in"
                                                                           : "";
        const std::string_view color = instruction.operands[3] == 0U       ? "black"
                                       : instruction.operands[3] == 32767U ? "white"
                                                                           : "";
        if (direction.empty() || color.empty())
            return Result<bool>::failure(invalid("script-member fade screen operands are invalid"));
        bundle += "        { op = \"fade_screen\", duration = " +
                  std::to_string(instruction.operands[0]) +
                  ", speed = " + std::to_string(instruction.operands[1]) + ", direction = \"" +
                  std::string(direction) + "\", color = \"" + std::string(color) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_fade = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitFade"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_fade\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_recall = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonRecall"))
            return Result<bool>::success(false);

        bundle += "        { op = \"follower_recall\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_following_pokemon_movement =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitFollowingPokemonMovement"))
            return Result<bool>::success(false);

        bundle += "        { op = \"follower_wait\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_following_pokemon_movement =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowingPokemonMovement" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        // Pinned object-movement types (HgssObjectMovement SOURCE_TYPES):
        // only the three follower modes are valid selectors here.
        const std::string_view movement_type =
            instruction.operands.front() == 48U   ? "follow_player"
            : instruction.operands.front() == 55U ? "follow_transition_a"
            : instruction.operands.front() == 56U ? "follow_transition_b"
                                                  : "";
        if (movement_type.empty())
            return Result<bool>::failure(
                invalid("script-member follower movement selector is not a follower mode"));
        bundle += "        { op = \"follower_set_movement_type\", movementType = \"" +
                  std::string(movement_type) + "\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_spawn_release_ball =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonSpawnReleaseBall"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"follower_transition\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_reset_movement =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonResetMovement"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"follower_reset_movement\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_place_starter_balls_in_elms_lab =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlaceStarterBallsInElmsLab"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"place_starter_balls\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_touchscreen_menu_hide =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_TouchscreenMenuHide" ||
               spec->name == "ScrCmd_TouchscreenMenuShow")))
            return Result<bool>::success(false);

        bundle += std::string("        { op = \"set_auxiliary_ui_visible\", visible = ") +
                  (spec->name == "ScrCmd_TouchscreenMenuShow" ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_stop_se = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_StopSE" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        std::string sound_text;
        if (instruction.audio_sequence) {
            auto sound_name = lua_string_literal(*instruction.audio_sequence);
            if (!sound_name)
                return Result<bool>::failure(sound_name.error());
            sound_text = sound_name.value();
        } else {
            auto sound = variable_reference(instruction.operands.front());
            if (!sound)
                return Result<bool>::failure(sound.error());
            sound_text = sound.value();
        }
        bundle += "        { op = \"stop_sound\", sound = " + sound_text +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_cry = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitCry"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_cry\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_stop_bgm = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_StopBGM"))
            return Result<bool>::success(false);

        // The pinned StopBGM ignores its operand entirely.
        bundle += "        { op = \"stop_music\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_reset_bgm = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ResetBGM"))
            return Result<bool>::success(false);

        bundle += "        { op = \"reset_music\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_temp_bgm = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_TempBGM" && instruction.operands.size() == 1U &&
              instruction.audio_sequence))
            return Result<bool>::success(false);

        const auto music = lua_string_literal(*instruction.audio_sequence);
        if (!music)
            return Result<bool>::failure(music.error());
        bundle += "        { op = \"temporary_music\", music = " + music.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_restart_current_script =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RestartCurrentScript"))
            return Result<bool>::success(false);

        bundle += "        { op = \"signal_caller\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_start_field_move_effect =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_StartFieldMoveEffect" && instruction.operands.size() == 2U &&
              instruction.operands[0] <= 5U &&
              ((instruction.operands[1] >= 0x4000U && instruction.operands[1] < 0x4400U) ||
               (instruction.operands[1] >= 0x8000U && instruction.operands[1] < 0x8100U))))
            return Result<bool>::success(false);

        auto done = variable_reference(instruction.operands[1]);
        if (!done)
            return Result<bool>::failure(done.error());
        bundle += "        { op = \"field_move_effect\", effect = " +
                  std::to_string(instruction.operands[0]) + ", done = " + done.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_trainer_battle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_TrainerBattle" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        auto trainer = variable_reference(instruction.operands[0]);
        auto trainer2 = variable_reference(instruction.operands[1]);
        if (!trainer || !trainer2)
            return Result<bool>::failure(!trainer ? trainer.error() : trainer2.error());
        bundle += "        { op = \"battle_launch\", kind = \"trainer\", details = { trainer = " +
                  trainer.value() + ", trainer2 = " + trainer2.value() +
                  ", healOnLoss = " + std::to_string(instruction.operands[2]) +
                  ", followSlot = " + std::to_string(instruction.operands[3]) + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_swap_player_and_follow_mon_positions =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SwapPlayerAndFollowMonPositions" &&
              instruction.operands.size() == 1U && instruction.operands.front() == 1U))
            return Result<bool>::success(false);

        bundle += "        { op = \"follower_swap_with_player\"" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_release_next_to_player =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonReleaseNextToPlayer"))
            return Result<bool>::success(false);

        bundle += "        { op = \"follower_release_next_to_player\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_flash_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FlashAction" && !instruction.operands.empty() &&
              instruction.operands.front() <= 2U &&
              (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
            return Result<bool>::success(false);

        const std::uint32_t mode = instruction.operands.front();
        if (mode == 2U) {
            auto variable = variable_reference(instruction.operands[1]);
            if (!variable)
                return Result<bool>::failure(variable.error());
            bundle += "        { op = \"set_var\", variable = " + variable.value() +
                      ", value = { value = \"flag_value\", flag = \"FLAG_SYS_FLASH\" }" +
                      provenance_suffix(instruction) + " },\n";
        } else {
            bundle += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                      "\", flag = \"FLAG_SYS_FLASH\"" + provenance_suffix(instruction) + " },\n";
        }
        return Result<bool>::success(true);
    };
    const auto lower_flash_effect = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FlashEffect"))
            return Result<bool>::success(false);

        bundle += "        { op = \"change_weather\", weatherId = 12" +
                  provenance_suffix(instruction) + " },\n";
        bundle += "        { op = \"yield_tick\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_non_npc_msg_var = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_NonNPCMsgVar" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const auto bank = member_bank();
        auto message_id = variable_reference(instruction.operands.front());
        if (!bank || !message_id)
            return Result<bool>::failure(!bank ? bank.error() : message_id.error());
        bundle += "        { op = \"message\", message = { message = \"external\", bank = " +
                  std::to_string(bank.value()) + ", id = " + message_id.value() +
                  " }, waitForPrint = false" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_avatar_state = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateAvatarState"))
            return Result<bool>::success(false);

        bundle += "        { op = \"apply_avatar_transitions\"" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_item_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_BufferItemName" || spec->name == "ScrCmd_BufferPocketName" ||
               spec->name == "ScrCmd_BufferTMHMMoveName" || spec->name == "ScrCmd_BufferMoveName" ||
               spec->name == "ScrCmd_BufferItemNameIndef") &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        const std::string_view text = spec->name == "ScrCmd_BufferItemName"       ? "item_name"
                                      : spec->name == "ScrCmd_BufferPocketName"   ? "pocket_name"
                                      : spec->name == "ScrCmd_BufferTMHMMoveName" ? "tmhm_move_name"
                                      : spec->name == "ScrCmd_BufferMoveName"
                                          ? "move_name"
                                          : "item_name_indefinite";
        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"" + std::string(text) + "\", value = " + value.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_strength_flag_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_StrengthFlagAction" && !instruction.operands.empty() &&
              instruction.operands.front() <= 2U &&
              (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
            return Result<bool>::success(false);

        const std::uint32_t mode = instruction.operands.front();
        if (mode == 2U) {
            auto variable = variable_reference(instruction.operands[1]);
            if (!variable)
                return Result<bool>::failure(variable.error());
            bundle += "        { op = \"set_var\", variable = " + variable.value() +
                      ", value = { value = \"flag_value\", flag = \"FLAG_STRENGTH_ACTIVE\" }" +
                      provenance_suffix(instruction) + " },\n";
        } else {
            bundle += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                      "\", flag = \"FLAG_STRENGTH_ACTIVE\"" + provenance_suffix(instruction) +
                      " },\n";
        }
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_grow_and_shrink =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonGrowAndShrink"))
            return Result<bool>::success(false);

        bundle += "        { op = \"follower_gesture\", gesture = \"grow_shrink\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_check_escort_mode = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckEscortMode" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto variable = variable_reference(instruction.operands.front());
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle += "        { op = \"set_var\", variable = " + variable.value() +
                  ", value = { value = \"flag_value\", flag = \"FLAG_HAVE_FOLLOWER\" }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_ecruteak_gym_init = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_EcruteakGymInit" || spec->name == "ScrCmd_CianwoodGymInit" ||
               spec->name == "ScrCmd_VioletGymInit" || spec->name == "ScrCmd_AzaleaGymInit" ||
               spec->name == "ScrCmd_BlackthornGymInit" ||
               spec->name == "ScrCmd_MystriStageGymmickInit")))
            return Result<bool>::success(false);

        const std::string_view kind = spec->name == "ScrCmd_EcruteakGymInit"     ? "ecruteak"
                                      : spec->name == "ScrCmd_CianwoodGymInit"   ? "cianwood"
                                      : spec->name == "ScrCmd_VioletGymInit"     ? "violet"
                                      : spec->name == "ScrCmd_AzaleaGymInit"     ? "azalea"
                                      : spec->name == "ScrCmd_BlackthornGymInit" ? "blackthorn"
                                                                                 : "sinjoh";
        bundle += "        { op = \"gym_init\", kind = \"" + std::string(kind) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_ecruteak_gym_bind_candle_to_trainer =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_EcruteakGymBindCandleToTrainer"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_candle_bind\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_ecruteak_gym_unbind_candle_from_trainer =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_EcruteakGymUnbindCandleFromTrainer"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_candle_unbind\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_violet_gym_elevator = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_VioletGymElevator"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_elevator\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_party_select_ui = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PartySelectUI"))
            return Result<bool>::success(false);

        bundle += "        { op = \"party_select\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_choose_party_mon_for_trade =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ChoosePartyMonForTrade"))
            return Result<bool>::success(false);

        bundle += "        { op = \"party_select\", policy = \"npc_trade\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_unown_circle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UnownCircle"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"sinjoh_unown_circle\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_map_prop_anims_from_flag96_b =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateMapPropAnimsFromFlag96B"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"rocket_power_props\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_daycare_mon_objects =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateDaycareMonObjects"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"daycare_update_objects\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_togepi_egg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveTogepiEgg"))
            return Result<bool>::success(false);

        bundle += "        { op = \"give_togepi_egg\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_script_overlay_cmd = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ScriptOverlayCmd"))
            return Result<bool>::success(false);

        bundle += "        { op = \"noop\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_avatar_bits = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetAvatarBits" && instruction.operands.size() == 1U &&
              (instruction.operands.front() & 0x8U) == 0U))
            return Result<bool>::success(false);

        // Pinned player-avatar queue mask (player_avatar catalog):
        // source bits in order, bit 3's movement side effect unmodeled
        // (handled above by falling through to the unsupported node).
        constexpr std::array<std::string_view, 15> transitions{
            "walking",    "cycling",        "surfing",      "",       "watering", "fishing",
            "poketch",    "saving",         "heal",         "ladder", "rocket",   "rocket_heal",
            "pokeathlon", "apricorn_shake", "rocket_saving"};
        const std::uint32_t mask = instruction.operands.front();
        for (std::size_t bit = 0; bit < transitions.size(); ++bit) {
            if ((mask & (1U << bit)) != 0U && !transitions[bit].empty())
                bundle += "        { op = \"queue_avatar_transition\", transition = \"" +
                          std::string(transitions[bit]) + "\"" + provenance_suffix(instruction) +
                          " },\n";
        }
        bundle += "        { op = \"yield_tick\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_nop = [&](LoweringContext& lowering_context) -> Result<bool> {
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_Nop" || spec->name == "ScrCmd_Dummy" ||
               spec->name == "ScrCmd_Dummy247")))
            return Result<bool>::success(false);

        // Oracle erasure: Nop/Dummy instructions emit no step.
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_hop_into_ball =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonHopIntoBall"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"follower_hop_into_ball\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_heal_party = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_HealParty"))
            return Result<bool>::success(false);

        bundle += "        { op = \"heal_party\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_leave_overworld = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LeaveOverworld"))
            return Result<bool>::success(false);

        bundle += "        { op = \"overworld_leave\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_restore_overworld = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RestoreOverworld"))
            return Result<bool>::success(false);

        bundle += "        { op = \"restore_overworld\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_phone_call_trigger =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetPhoneCallTrigger" && instruction.operands.size() == 2U &&
              instruction.operands[0] <= 255U && instruction.operands[1] <= 255U))
            return Result<bool>::success(false);

        // The second byte is the ring-soon hurry, never an on/off
        // switch: this opcode always sets the trigger.
        bundle += "        { op = \"pokegear_set_trigger\", trigger = \"gear.trigger." +
                  std::to_string(instruction.operands[0]) + "\", active = true, ringSoon = " +
                  std::string(instruction.operands[1] != 0U ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wait_ab_press = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WaitABPress"))
            return Result<bool>::success(false);

        bundle += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_union_room_avatar_choices =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferUnionRoomAvatarChoices"))
            return Result<bool>::success(false);

        bundle += "        { op = \"buffer_union_avatar_choices\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_white_out = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_WhiteOut" || spec->name == "ScrCmd_OverworldWhiteOut")))
            return Result<bool>::success(false);

        bundle += "        { op = \"whiteout\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_egg_hatch_anim = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_EggHatchAnim"))
            return Result<bool>::success(false);

        bundle += "        { op = \"egg_hatch_anim\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_ribbon = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveRibbon" && instruction.operands.size() == 2U &&
              instruction.operands[1] <= 255U &&
              instruction.operands[1] < operation.ribbon_fields.size()))
            return Result<bool>::success(false);

        auto slot = variable_reference(instruction.operands[0]);
        if (!slot)
            return Result<bool>::failure(slot.error());
        const auto& ribbon = operation.ribbon_fields[instruction.operands[1]];
        auto field_name = lua_string_literal(ribbon.bit_group);
        if (!field_name)
            return Result<bool>::failure(field_name.error());
        bundle += "        { op = \"give_ribbon\", slot = " + slot.value() +
                  ", ribbonField = " + field_name.value() +
                  ", ribbonBit = " + std::to_string(ribbon.bit) + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_check_event_key = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckEventKey" && instruction.operands.size() == 2U &&
              instruction.operands[0] < operation.event_keys.size()))
            return Result<bool>::success(false);

        auto result_ref = variable_reference(instruction.operands[1]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        const auto& event_key = operation.event_keys[instruction.operands[0]];
        auto variable_name = lua_string_literal(event_key.variable);
        if (!variable_name)
            return Result<bool>::failure(variable_name.error());
        bundle += "        { op = \"check_event_key\", variable = " + variable_name.value() +
                  ", magic = " + std::to_string(event_key.magic) +
                  ", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_spin_object = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SpinObject" && instruction.operands.size() == 5U &&
              !is_var_operand(instruction.operands[3]) && !is_var_operand(instruction.operands[4])))
            return Result<bool>::success(false);

        auto actor = actor_reference(instruction.operands[0]);
        auto cycles = variable_reference(instruction.operands[1]);
        auto degrees = variable_reference(instruction.operands[2]);
        if (!actor || !cycles || !degrees)
            return Result<bool>::failure(!actor    ? actor.error()
                                         : !cycles ? cycles.error()
                                                   : degrees.error());
        bundle += "        { op = \"actor_oscillate\", actor = " + actor.value() +
                  ", cycles = " + cycles.value() + ", degreesPerTick = " + degrees.value() +
                  ", amplitudeX = " + sixteenths(instruction.operands[3]) +
                  ", amplitudeZ = " + sixteenths(instruction.operands[4]) +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_multi_battle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MultiBattle" && instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        auto partner = variable_reference(instruction.operands[0]);
        auto trainer = variable_reference(instruction.operands[1]);
        auto trainer2 = variable_reference(instruction.operands[2]);
        if (!partner || !trainer || !trainer2)
            return Result<bool>::failure(!partner   ? partner.error()
                                         : !trainer ? trainer.error()
                                                    : trainer2.error());
        bundle += "        { op = \"battle_launch\", kind = \"trainer\", details = { partner = " +
                  partner.value() + ", trainer = " + trainer.value() +
                  ", trainer2 = " + trainer2.value() +
                  ", followSlot = " + std::to_string(instruction.operands[3]) + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_multichoice_init_std_gmm =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_MultichoiceInitStdGmm" ||
               spec->name == "ScrCmd_MultichoiceInit" || spec->name == "ScrCmd_MenuInitStdGmm" ||
               spec->name == "ScrCmd_MenuInit") &&
              instruction.operands.size() == 5U))
            return Result<bool>::success(false);

        const bool multichoice = spec->name.starts_with("ScrCmd_Multichoice");
        const bool script_source =
            spec->name == "ScrCmd_MultichoiceInit" || spec->name == "ScrCmd_MenuInit";
        auto result_ref = variable_reference(instruction.operands[4]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        std::string message_source;
        if (script_source) {
            auto bank = member_bank();
            if (!bank)
                return Result<bool>::failure(bank.error());
            message_source = "{ kind = \"script\", bank = " + std::to_string(bank.value()) + " }";
        } else {
            message_source = "\"standard\"";
        }
        bundle += "        { op = \"menu_begin\"";
        if (multichoice)
            bundle +=
                ", kind = \"multichoice\", tileX = " + std::to_string(instruction.operands[0]) +
                ", tileY = " + std::to_string(instruction.operands[1]);
        bundle +=
            ", messageSource = " + message_source +
            ", initialCursor = " + std::to_string(instruction.operands[2]) +
            ", cancellable = " + std::string(instruction.operands[3] != 0U ? "true" : "false") +
            ", cancelValue = 65534, result = " + result_ref.value() +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_multichoice_exec = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_MultichoiceExec" || spec->name == "ScrCmd_MenuExec")))
            return Result<bool>::success(false);

        bundle += "        { op = \"menu_exec\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_get_phone_contact_msg_ids =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GetPhoneContactMsgIds" && instruction.operands.size() == 3U))
            return Result<bool>::success(false);

        if (instruction.operands[0] > 4U)
            return Result<bool>::failure(invalid("script-member phone message kind is invalid"));
        auto contact = variable_reference(0x4010U);
        auto bank = variable_reference(instruction.operands[1]);
        auto entry = variable_reference(instruction.operands[2]);
        if (!contact || !bank || !entry)
            return Result<bool>::failure(!contact ? contact.error()
                                         : !bank  ? bank.error()
                                                  : entry.error());
        bundle += "        { op = \"phone_contact_message\", contact = " + contact.value() +
                  ", kind = " + std::to_string(instruction.operands[0]) +
                  ", bank = " + bank.value() + ", entry = " + entry.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_get_phone_contact_random_gift_berry =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_GetPhoneContactRandomGiftBerry" ||
               spec->name == "ScrCmd_GetPhoneContactGiftItem") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto contact = variable_reference(0x4010U);
        auto result_ref = variable_reference(instruction.operands.front());
        if (!contact || !result_ref)
            return Result<bool>::failure(!contact ? contact.error() : result_ref.error());
        bundle += std::string("        { op = \"phone_contact_gift\", contact = ") +
                  contact.value() + ", kind = \"" +
                  (spec->name == "ScrCmd_GetPhoneContactRandomGiftBerry" ? "berry" : "item") +
                  "\", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_wild_battle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_WildBattle" && instruction.operands.size() == 3U))
            return Result<bool>::success(false);

        auto species = variable_reference(instruction.operands[0]);
        auto level = variable_reference(instruction.operands[1]);
        if (!species || !level)
            return Result<bool>::failure(!species ? species.error() : level.error());
        bundle += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
                  species.value() + ", level = " + level.value() + ", args = { " +
                  std::to_string(instruction.operands[2]) + " } }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_fateful_wild_battle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FatefulWildBattle" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto species = variable_reference(instruction.operands[0]);
        auto level = variable_reference(instruction.operands[1]);
        if (!species || !level)
            return Result<bool>::failure(!species ? species.error() : level.error());
        bundle += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
                  species.value() + ", level = " + level.value() + ", fateful = true }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_static_wild_won_or_caught_check =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_StaticWildWonOrCaughtCheck" &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto result_ref = variable_reference(instruction.operands[0]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += "        { op = \"battle_result\", context = \"static_wild_won_or_caught\""
                  ", result = " +
                  result_ref.value() +
                  ", useResultVariable = " + (instruction.operands[1] == 1U ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_rocket_trap_battle = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RocketTrapBattle" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto species = variable_reference(instruction.operands[0]);
        auto level = variable_reference(instruction.operands[1]);
        if (!species || !level)
            return Result<bool>::failure(!species ? species.error() : level.error());
        bundle += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
                  species.value() + ", level = " + level.value() + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_add_special_game_stat =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_AddSpecialGameStat" && instruction.operands.size() == 1U &&
              instruction.operands.front() < 40U))
            return Result<bool>::success(false);

        bundle += "        { op = \"game_score_event\", event = " +
                  std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_close_pokemon_pic_window =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ClosePokemonPicWindow"))
            return Result<bool>::success(false);

        bundle += "        { op = \"mon_picture_close\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_object_movement_type =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetObjectMovementType" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        const auto movement_type = object_movement_type_name(instruction.operands[1]);
        if (!movement_type)
            return Result<bool>::failure(
                invalid("script-member object movement selector is invalid"));
        auto actor = actor_reference(instruction.operands[0]);
        if (!actor)
            return Result<bool>::failure(actor.error());
        bundle += "        { op = \"set_object_movement_type\", actor = " + actor.value() +
                  ", movementType = \"" + std::string(*movement_type) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_check_trainer_flag = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckTrainerFlag" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto trainer = variable_reference(instruction.operands.front());
        if (!trainer)
            return Result<bool>::failure(trainer.error());
        bundle += "        { op = \"compare\", left = { value = \"flag_value\", flag = { value "
                  "= \"trainer_flag_id\", trainer = " +
                  trainer.value() + " } }, right = 1" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_trainer_flag = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_SetTrainerFlag" || spec->name == "ScrCmd_ClearTrainerFlag") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto trainer = variable_reference(instruction.operands.front());
        if (!trainer)
            return Result<bool>::failure(trainer.error());
        bundle += std::string("        { op = \"") +
                  (spec->name == "ScrCmd_SetTrainerFlag" ? "set_flag" : "clear_flag") +
                  "\", flag = { value = \"trainer_flag_id\", trainer = " + trainer.value() + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_hide_money_box = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_HideMoneyBox"))
            return Result<bool>::success(false);

        bundle += "        { op = \"money_box\", action = \"hide\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_hide_points_box = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_HidePointsBox"))
            return Result<bool>::success(false);

        bundle += "        { op = \"points_box\", action = \"hide\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_add_money = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_AddMoney" || spec->name == "ScrCmd_SubMoneyImmediate" ||
               spec->name == "ScrCmd_SubMoneyVar") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        std::string amount;
        if (spec->name == "ScrCmd_SubMoneyVar") {
            auto amount_ref = variable_reference(instruction.operands[0]);
            if (!amount_ref)
                return Result<bool>::failure(amount_ref.error());
            amount = amount_ref.value();
        } else {
            amount = std::to_string(instruction.operands[0]);
        }
        bundle += std::string("        { op = \"money_change\", action = \"") +
                  (spec->name == "ScrCmd_AddMoney" ? "add" : "subtract") +
                  "\", amount = " + amount + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_money_box = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateMoneyBox"))
            return Result<bool>::success(false);

        bundle += "        { op = \"money_box\", action = \"update\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_door_animation_load = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_DoorAnimationLoad" && instruction.operands.size() == 5U))
            return Result<bool>::success(false);

        auto local_x = variable_reference(instruction.operands[2]);
        auto local_z = variable_reference(instruction.operands[3]);
        if (!local_x || !local_z)
            return Result<bool>::failure(!local_x ? local_x.error() : local_z.error());
        bundle += "        { op = \"prop_animation_load\", fieldX = { value = "
                  "\"scaled_coordinate\", coordinate = " +
                  local_x.value() + ", chunkOffset = " + std::to_string(instruction.operands[0]) +
                  " }, fieldZ = { value = \"scaled_coordinate\", coordinate = " + local_z.value() +
                  ", chunkOffset = " + std::to_string(instruction.operands[1]) +
                  " }, slot = " + std::to_string(instruction.operands[4]) +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_door_animation_wait = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_DoorAnimationWait" ||
               spec->name == "ScrCmd_DoorAnimationUnload") &&
              instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const bool terminal = instruction.operands[0] == 90U;
        const bool wait = spec->name == "ScrCmd_DoorAnimationWait";
        bundle +=
            std::string("        { op = \"") +
            (terminal
                 ? (wait ? "pc_terminal_effect\", action = \"wait\", prop = \"pc_terminal\""
                         : "pc_terminal_effect\", action = \"release\", prop = \"pc_terminal\"")
                 : (wait
                        ? "prop_animation_wait\", slot = " + std::to_string(instruction.operands[0])
                        : "prop_animation_unload\", slot = " +
                              std::to_string(instruction.operands[0]))) +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_add_waiting_icon = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_AddWaitingIcon" || spec->name == "ScrCmd_RemoveWaitingIcon")))
            return Result<bool>::success(false);

        bundle +=
            std::string("        { op = \"") +
            (spec->name == "ScrCmd_AddWaitingIcon" ? "show_waiting_icon" : "hide_waiting_icon") +
            "\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_nat_dex_flag_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_NatDexFlagAction" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        if (instruction.operands[0] != 1U && instruction.operands[0] != 2U)
            return Result<bool>::failure(invalid("script-member national dex action is invalid"));
        auto result_ref = variable_reference(instruction.operands[1]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += std::string("        { op = \"national_pokedex\", action = \"") +
                  (instruction.operands[0] == 1U ? "enable" : "check") +
                  "\", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_safari_zone_igt =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateSafariZoneIGT"))
            return Result<bool>::success(false);

        bundle += "        { op = \"safari_igt_update\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_launch_apricorn_box_for_kurt =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LaunchApricornBoxForKurt"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"apricorn_box_select\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_hide_savings_box = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_HideSavingsBox"))
            return Result<bool>::success(false);

        bundle += "        { op = \"savings_box\", action = \"hide\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_last_talked_trainer_movement =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetLastTalkedTrainerMovement"))
            return Result<bool>::success(false);

        bundle += "        { op = \"trainer_last_talked_movement\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_legend_cutscene_clear_bell_anim_begin =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_LegendCutsceneClearBellAnimBegin" ||
               spec->name == "ScrCmd_LegendCutsceneClearBellAnimEnd")))
            return Result<bool>::success(false);

        bundle +=
            std::string("        { op = \"") +
            (spec->name == "ScrCmd_LegendCutsceneClearBellAnimBegin" ? "legend_cutscene_bell_begin"
                                                                     : "legend_cutscene_bell_end") +
            "\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_check_flag_var = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CheckFlagVar" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto flag = variable_reference(instruction.operands[0]);
        auto variable = variable_reference(instruction.operands[1]);
        if (!flag || !variable)
            return Result<bool>::failure(!flag ? flag.error() : variable.error());
        bundle += "        { op = \"set_var\", variable = " + variable.value() +
                  ", value = { value = \"flag_value\", flag = " + flag.value() + " }" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_get_player_gender = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GetPlayerGender" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        auto variable = variable_reference(instruction.operands.front());
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle += "        { op = \"set_var\", variable = " + variable.value() +
                  ", value = { value = \"player_gender_value\" }" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_badge = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveBadge" && !instruction.operands.empty()))
            return Result<bool>::success(false);

        if (instruction.operands.front() >= operation.badge_keys.size())
            return Result<bool>::failure(invalid("script-member badge index is invalid"));
        auto badge = lua_string_literal(operation.badge_keys[instruction.operands.front()]);
        if (!badge)
            return Result<bool>::failure(badge.error());
        bundle += "        { op = \"award_badge\", badge = " + badge.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_hold_msg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_HoldMsg"))
            return Result<bool>::success(false);

        bundle += "        { op = \"hold_message\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_yes_no = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_YesNo" && !instruction.operands.empty()))
            return Result<bool>::success(false);

        auto result_ref = variable_reference(instruction.operands.front());
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += "        { op = \"ask_yes_no\", result = " + result_ref.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_reopen_start_menu_on_end =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ReopenStartMenuOnEnd"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"request_start_menu\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_mon = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveMon" && instruction.operands.size() >= 6U))
            return Result<bool>::success(false);

        auto species = variable_reference(instruction.operands[0]);
        auto level = variable_reference(instruction.operands[1]);
        auto held_item = variable_reference(instruction.operands[2]);
        auto form = variable_reference(instruction.operands[3]);
        auto result_ref = variable_reference(instruction.operands[5]);
        if (!species || !level || !held_item || !form || !result_ref)
            return Result<bool>::failure(!species     ? species.error()
                                         : !level     ? level.error()
                                         : !held_item ? held_item.error()
                                         : !form      ? form.error()
                                                      : result_ref.error());
        bundle += "        { op = \"give_mon\", species = " + species.value() +
                  ", level = " + level.value() + ", heldItem = " + held_item.value() +
                  ", form = " + form.value();
        if (instruction.operands[4] != 0U && instruction.operands[4] != 0xffffU) {
            auto ability = variable_reference(instruction.operands[4]);
            if (!ability)
                return Result<bool>::failure(ability.error());
            bundle += ", ability = " + ability.value();
        }
        bundle += ", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_open_ball_capsule_editor =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_OpenBallCapsuleEditor"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_capsules\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_open_hall_of_fame_showcase =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_OpenHallOfFameShowcase"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_hof_open\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_open_mailbox = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_OpenMailbox"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_open\", app = \"mailbox\"" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_open_photo_album = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_OpenPhotoAlbum"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_open\", app = \"photoAlbum\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_saved_bottom_screen_app =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetSavedBottomScreenApp" && instruction.operands.size() == 1U &&
              (instruction.operands.front() == 0U || instruction.operands.front() == 3U)))
            return Result<bool>::success(false);

        bundle += std::string("        { op = \"set_saved_auxiliary_ui_visible\", visible = ") +
                  (instruction.operands.front() == 0U ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_spiky_ear_pichu = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveSpikyEarPichu"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"give_spiky_ear_pichu\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_run_phone_call = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RunPhoneCall"))
            return Result<bool>::success(false);

        bundle += "        { op = \"phone_run_call\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_npc_trade_end = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_NPCTradeEnd"))
            return Result<bool>::success(false);

        bundle += "        { op = \"npc_trade_end\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_follow_mon_move_to_player =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FollowMonMoveToPlayer"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"follower_move_to_player\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_remove_camera_target = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RemoveCameraTarget"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"camera_focus_clear\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_process_soundplate = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ProcessSoundplate"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"process_soundplate\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_load_event_sound_effects =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LoadEventSoundEffects"))
            return Result<bool>::success(false);

        bundle += "        { op = \"load_event_sound_effects\"" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_celebi_time_travel = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CelebiTimeTravel"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"celebi_time_travel\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_sinjoh_freeze_all_models =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SinjohFreezeAllModels"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_sinjoh_freeze\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_lighthouse_light_up = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LighthouseLightUp"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"lighthouse_light_up\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_town_map = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_TownMap"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pokegear_open\", mode = \"townMap\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_player_on_bike_set = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlayerOnBikeSet" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        bundle += "        { op = \"player_on_bike_set\", riding = " +
                  std::string(instruction.operands.front() == 1U ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_bike_state_lock = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetBikeStateLock" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        bundle += "        { op = \"bike_state_lock\", locked = " +
                  std::string(instruction.operands.front() == 1U ? "true" : "false") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_spawn = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetSpawn" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const std::uint32_t spawn_id = instruction.operands[0];
        const auto spawn =
            std::lower_bound(operation.spawn_names.begin(), operation.spawn_names.end(), spawn_id,
                             [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                                 return candidate.id < candidate_id;
                             });
        std::string spawn_name;
        if (spawn != operation.spawn_names.end() && spawn->id == spawn_id) {
            spawn_name = spawn->value;
        } else {
            char fallback[32];
            std::snprintf(fallback, sizeof(fallback), "SPAWN_0x%04X",
                          static_cast<unsigned>(spawn_id));
            spawn_name = fallback;
        }
        const auto spawn_literal = lua_string_literal(spawn_name);
        if (!spawn_literal)
            return Result<bool>::failure(spawn_literal.error());
        bundle += "        { op = \"set_spawn\", spawn = " + spawn_literal.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_vermilion_gym_init = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_VermilionGymInit"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_init\", kind = \"vermilion\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_fuchsia_gym_init = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_FuchsiaGymInit"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_init\", kind = \"fuchsia\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_viridian_gym_init = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ViridianGymInit"))
            return Result<bool>::success(false);

        bundle += "        { op = \"gym_init\", kind = \"viridian\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_vermilion_gym_lock_action =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_VermilionGymLockAction" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        if (instruction.operands[0] > 255U || instruction.operands[1] > 255U)
            return Result<bool>::failure(
                invalid("script-member vermilion lock selector must be a byte"));
        bundle += "        { op = \"gym_vermilion_lock\", lockno = " +
                  std::to_string(instruction.operands[0]) +
                  ", relock = " + std::to_string(instruction.operands[1]) +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_vermilion_gym_can_check =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_VermilionGymCanCheck" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        if (instruction.operands[0] > 255U)
            return Result<bool>::failure(
                invalid("script-member vermilion can selector must be a byte"));
        auto result_ref = variable_reference(instruction.operands[1]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += "        { op = \"gym_vermilion_can_check\", canId = " +
                  std::to_string(instruction.operands[0]) + ", result = " + result_ref.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_resample_vermilion_gym_cans =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ResampleVermilionGymCans"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"gym_vermilion_resample\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_follow_mon_inhibit_state =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetFollowMonInhibitState" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        if (instruction.operands.front() > 255U)
            return Result<bool>::failure(
                invalid("script-member follow-mon inhibit selector must be a byte"));
        bundle += "        { op = \"follower_set_inhibited\", inhibited = " +
                  std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_flag99_a = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetFlag99A"))
            return Result<bool>::success(false);

        bundle += "        { op = \"set_flag\", flag = \"FLAG_UNK_99A\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pc_prop_load_animation =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PCPropLoadAnimation"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_terminal_effect\", action = \"start\", prop = "
                  "\"pc_terminal\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pc_prop_power_on = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PCPropPowerOn"))
            return Result<bool>::success(false);

        bundle += "        { op = \"pc_terminal_effect\", action = \"on\", prop = \"pc_terminal\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pc_prop_power_off = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PCPropPowerOff"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"pc_terminal_effect\", action = \"off\", prop = \"pc_terminal\"" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_trainer_class_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferTrainerClassName" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"trainer_class_name\", value = " + value.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_starter_species_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferStarterSpeciesName" && instruction.operands.size() >= 1U))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"starter_species_name\" }" + provenance_suffix(instruction) +
            " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_map_sec_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferMapSecName" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"map_name\", value = " + std::to_string(instruction.operands[1]) +
            " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_pokeathlon_course_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferPokeathlonCourseName" &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"pokeathlon_course_name\", value = " + value.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_dept_store_floor_no =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferDeptStoreFloorNo" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"dept_store_floor_no\", floor = " +
            std::to_string(instruction.operands[1]) + " }" + provenance_suffix(instruction) +
            " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_mart_buy = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MartBuy"))
            return Result<bool>::success(false);

        bundle += "        { op = \"mart_open\", kind = \"standard\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pokeathlon_daily_mart =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PokeathlonDailyMart"))
            return Result<bool>::success(false);

        bundle += "        { op = \"mart_open\", kind = \"athlete\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_mart_sell = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MartSell"))
            return Result<bool>::success(false);

        bundle += "        { op = \"mart_open\", kind = \"sell\"" + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_register_pokegear_card =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RegisterPokegearCard" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        static constexpr std::array<std::string_view, 3> cards{"phone", "map", "radio"};
        if (instruction.operands.front() >= cards.size())
            return Result<bool>::failure(
                invalid("script-member pokegear card selector is invalid"));
        bundle += "        { op = \"pokegear_register_card\", card = \"" +
                  std::string(cards[instruction.operands.front()]) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_radio_music_is_playing =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RadioMusicIsPlaying" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        if (instruction.operands[0] != 5U)
            return Result<bool>::failure(
                invalid("script-member radio music effect code is unknown"));
        auto result_ref = variable_reference(instruction.operands[1]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += "        { op = \"radio_music_query\", effect = \"pokeflute\", result = " +
                  result_ref.value() + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_mystery_gift = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MysteryGift" && !instruction.operands.empty() &&
              (instruction.operands.front() == 0U || instruction.operands.front() == 7U)))
            return Result<bool>::success(false);

        bundle += "        { op = \"noop\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_mystery_gift_2 = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_MysteryGift" && instruction.operands.size() >= 2U &&
              instruction.operands.front() == 1U))
            return Result<bool>::success(false);

        auto result_ref = variable_reference(instruction.operands[1]);
        if (!result_ref)
            return Result<bool>::failure(result_ref.error());
        bundle += "        { op = \"mystery_gift_has_gift\", result = " + result_ref.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_legend_cutscene_clear_bell_rise_from_bag =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_LegendCutsceneClearBellRiseFromBag" ||
               spec->name == "ScrCmd_LegendCutsceneClearBellShimmer" ||
               spec->name == "ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect" ||
               spec->name == "ScrCmd_LegendCutsceneMoveCameraTo" ||
               spec->name == "ScrCmd_LegendCutscenePanCameraTo" ||
               spec->name == "ScrCmd_LegendCutsceneWaitCameraPan" ||
               spec->name == "ScrCmd_LegendCutsceneBirdFinalApproach" ||
               spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin" ||
               spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd" ||
               spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectBegin" ||
               spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectEnd" ||
               spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan" ||
               spec->name == "ScrCmd_Cinematic")))
            return Result<bool>::success(false);

        const std::string_view cutscene_op =
            spec->name == "ScrCmd_LegendCutsceneClearBellRiseFromBag" ? "legend_cutscene_bell_rise"
            : spec->name == "ScrCmd_LegendCutsceneClearBellShimmer" ? "legend_cutscene_bell_shimmer"
            : spec->name == "ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect"
                ? "legend_cutscene_lugia_eye_glimmer"
            : spec->name == "ScrCmd_LegendCutsceneMoveCameraTo"  ? "legend_cutscene_camera_move"
            : spec->name == "ScrCmd_LegendCutscenePanCameraTo"   ? "legend_cutscene_camera_pan"
            : spec->name == "ScrCmd_LegendCutsceneWaitCameraPan" ? "legend_cutscene_camera_wait"
            : spec->name == "ScrCmd_LegendCutsceneBirdFinalApproach"
                ? "legend_cutscene_bird_approach"
            : spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin"
                ? "legend_cutscene_effect_begin"
            : spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd"
                ? "legend_cutscene_effect_end"
            : spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectBegin"
                ? "legend_cutscene_lugia_arrives_begin"
            : spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectEnd"
                ? "legend_cutscene_lugia_arrives_end"
            : spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan"
                ? "legend_cutscene_lugia_arrives_camera_pan"
                : "legend_cinematic";
        bundle += std::string("        { op = \"") + std::string(cutscene_op) + "\"";
        if (!instruction.operands.empty())
            bundle += ", destination = " + std::to_string(instruction.operands.front());
        bundle += provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_change_object_movement =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ChangeObjectMovement" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        const auto movement_type = object_movement_type_name(instruction.operands[1]);
        if (!movement_type)
            return Result<bool>::failure(
                invalid("script-member object movement selector is invalid"));
        auto actor = actor_reference(instruction.operands[0]);
        if (!actor)
            return Result<bool>::failure(actor.error());
        bundle += "        { op = \"set_object_movement_type\", actor = " + actor.value() +
                  ", movementType = \"" + std::string(*movement_type) +
                  "\", changeMovement = true" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_get_dex_eval_result = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GetDexEvalResult" && instruction.operands.size() == 3U))
            return Result<bool>::success(false);

        auto result_ref = variable_reference(instruction.operands[1]);
        auto music_result = variable_reference(instruction.operands[2]);
        if (!result_ref || !music_result)
            return Result<bool>::failure(!result_ref ? result_ref.error() : music_result.error());
        bundle += "        { op = \"pokedex_evaluate\", mode = " +
                  std::string(instruction.operands[0] == 0U ? "\"johto\"" : "\"national\"") +
                  ", result = " + result_ref.value() + ", musicResult = " + music_result.value() +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pokeathlon_data_card_mart =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PokeathlonDataCardMart"))
            return Result<bool>::success(false);

        bundle += "        { op = \"mart_open\", kind = \"data_cards\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_game_clear_flag = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetGameClearFlag"))
            return Result<bool>::success(false);

        bundle += "        { op = \"set_game_clear\", flag = \"FLAG_GAME_CLEAR\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_pokedex = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GivePokedex"))
            return Result<bool>::success(false);

        bundle += "        { op = \"give_pokedex\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_running_shoes = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveRunningShoes"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"award_running_shoes\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_play_hideout_alarm = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PlayHideoutAlarm"))
            return Result<bool>::success(false);

        bundle += "        { op = \"rocket_alarm\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_set_mystery_gift_active =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_SetMysteryGiftActive"))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"set_mystery_gift_active\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_rocket_costume_flag_action =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_RocketCostumeFlagAction" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        if (instruction.operands.front() > 255U)
            return Result<bool>::failure(
                invalid("script-member rocket costume selector must be a byte"));
        bundle += "        { op = \"rocket_costume_action\", flag = "
                  "\"FLAG_SYS_ROCKET_COSTUME\", mode = " +
                  std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
                  " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_party_mon_species_name_indef =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferPartyMonSpeciesNameIndef" &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto position = variable_reference(instruction.operands[1]);
        if (!position)
            return Result<bool>::failure(position.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"party_species_name\", position = " + position.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_trainer_class_name_indef =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferTrainerClassNameIndef" &&
              instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"trainer_class_name_indefinite\", value = " + value.value() +
            " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_object_go_to = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_ObjectGoTo" || spec->name == "ScrCmd_BGGoTo" ||
               spec->name == "ScrCmd_DirectionGoTo") &&
              instruction.operands.size() == 2U && instruction.cfg_target &&
              *instruction.cfg_target >= 0 &&
              *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max() &&
              labels.find(static_cast<std::uint32_t>(*instruction.cfg_target)) != labels.end()))
            return Result<bool>::success(false);

        const std::string_view left =
            spec->name == "ScrCmd_ObjectGoTo"
                ? "{ value = \"object_id\", ref = { ref = \"actor\", special = \"self\" } }"
            : spec->name == "ScrCmd_BGGoTo" ? "{ value = \"trigger_background_id\" }"
                                            : "{ value = \"trigger_direction\" }";
        bundle += "        { op = \"goto_if\", condition = { condition = \"compare\", operator = "
                  "\"eq\", left = " +
                  std::string(left) + ", right = " + std::to_string(instruction.operands[0]) +
                  " }, target = \"" +
                  labels.at(static_cast<std::uint32_t>(*instruction.cfg_target)) + "\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_npc_msg_var = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_NPCMsgVar" && instruction.operands.size() == 1U))
            return Result<bool>::success(false);

        const auto bank = member_bank();
        auto message_id = variable_reference(instruction.operands.front());
        if (!bank || !message_id)
            return Result<bool>::failure(!bank ? bank.error() : message_id.error());
        bundle += "        { op = \"message\", message = { message = \"external\", bank = " +
                  std::to_string(bank.value()) + ", id = " + message_id.value() +
                  " }, waitForPrint = true" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_catching_tutorial = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_CatchingTutorial" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"battle_launch\", kind = \"tutorial\", details = {}" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_daycare_mon_nicks =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferDaycareMonNicks" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"daycare_mon_nicknames\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_berry_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferBerryName" && instruction.operands.size() == 3U))
            return Result<bool>::success(false);

        auto item = variable_reference(instruction.operands[1]);
        auto quantity = variable_reference(instruction.operands[2]);
        if (!item || !quantity)
            return Result<bool>::failure(!item ? item.error() : quantity.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"berry_name\", item = " + item.value() +
            ", quantity = " + quantity.value() + " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_nature_name = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferNatureName" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto value = variable_reference(instruction.operands[1]);
        if (!value)
            return Result<bool>::failure(value.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"nature_name\", value = " + value.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_reset_daycare_egg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ResetDaycareEgg" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"daycare_reset_egg\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_give_daycare_egg = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_GiveDaycareEgg" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"daycare_give_egg\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_party_mon_move_name =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferPartyMonMoveName" && instruction.operands.size() == 3U))
            return Result<bool>::success(false);

        auto position = variable_reference(instruction.operands[1]);
        auto move_slot = variable_reference(instruction.operands[2]);
        if (!position || !move_slot)
            return Result<bool>::failure(!position ? position.error() : move_slot.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"party_mon_move_name\", position = " + position.value() +
            ", moveSlot = " + move_slot.value() + " }" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_defog_action = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_DefogAction" && !instruction.operands.empty() &&
              instruction.operands.front() <= 2U &&
              (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
            return Result<bool>::success(false);

        const std::uint32_t mode = instruction.operands.front();
        if (mode == 2U) {
            auto variable = variable_reference(instruction.operands[1]);
            if (!variable)
                return Result<bool>::failure(variable.error());
            bundle += "        { op = \"set_var\", variable = " + variable.value() +
                      ", value = { value = \"flag_value\", flag = \"FLAG_SYS_DEFOG\" }" +
                      provenance_suffix(instruction) + " },\n";
        } else {
            bundle += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                      "\", flag = \"FLAG_SYS_DEFOG\"" + provenance_suffix(instruction) + " },\n";
        }
        return Result<bool>::success(true);
    };
    const auto lower_non_npc_msg_easy_chat =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!((spec->name == "ScrCmd_NonNPCMsgEasyChat" || spec->name == "ScrCmd_MsgBoxEasyChat") &&
              instruction.operands.size() == 4U))
            return Result<bool>::success(false);

        const bool npc = spec->name == "ScrCmd_MsgBoxEasyChat";
        bundle += "        { op = \"message\", message = { message = \"easy_chat\", bank = " +
                  std::to_string(instruction.operands[0]) +
                  ", number = " + std::to_string(instruction.operands[1]) + ", words = { " +
                  std::to_string(instruction.operands[2]) + ", " +
                  std::to_string(instruction.operands[3]) + " } }" +
                  (npc ? ", waitForPrint = true" : ", waitForPrint = false, instant = true") +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_enable_pokedex_form_detection =
        [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_EnablePokedexFormDetection" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"enable_pokedex_form_detection\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_loto_id_set = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LotoIDSet" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"loto_id_set\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_buffer_box_mon_nick = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_BufferBoxMonNick" && instruction.operands.size() == 2U))
            return Result<bool>::success(false);

        auto box_slot = variable_reference(instruction.operands[1]);
        if (!box_slot)
            return Result<bool>::failure(box_slot.error());
        bundle +=
            "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
            ", value = { text = \"box_mon_nickname\", boxSlot = " + box_slot.value() + " }" +
            provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_lock_last_talked = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_LockLastTalked" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"lock_actor\", actor = { ref = \"actor\", special = "
                  "\"last_talked\" }"
                  ", waitUntilPausable = true" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_clear_kurt_apricorn = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_ClearKurtApricorn" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle +=
            "        { op = \"apricorn_kurt_clear\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_update_savings_box = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_UpdateSavingsBox" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"savings_box\", action = \"update\"" +
                  provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    const auto lower_pop_mom_gift = [&](LoweringContext& lowering_context) -> Result<bool> {
        const ScriptInstruction& instruction = lowering_context.instruction;
        const auto spec = lowering_context.spec;
        if (!(spec->name == "ScrCmd_PopMomGift" && instruction.operands.empty()))
            return Result<bool>::success(false);

        bundle += "        { op = \"mom_gift_take\"" + provenance_suffix(instruction) + " },\n";
        return Result<bool>::success(true);
    };
    register_lowering("ScrCmd_CompareVarToValue", lower_compare_var_to_value);
    register_lowering("ScrCmd_CompareVarToVar", lower_compare_var_to_value);
    register_lowering("ScrCmd_CheckTrainerFlag", lower_compare_var_to_value);
    register_lowering("ScrCmd_CheckFlag", lower_check_flag);
    register_lowering("ScrCmd_NPCMsg", lower_npc_msg);
    register_lowering("ScrCmd_GenderMsgBox", lower_npc_msg);
    register_lowering("ScrCmd_NPCMsgVar", lower_npc_msg);
    register_lowering("ScrCmd_End", lower_end);
    register_lowering("ScrCmd_GoTo", lower_go_to);
    register_lowering("ScrCmd_CallStd", lower_call_std);
    register_lowering("ScrCmd_PlayBGM", lower_play_bgm);
    register_lowering("ScrCmd_PlaySE", lower_play_se);
    register_lowering("ScrCmd_Wait", lower_wait);
    register_lowering("ScrCmd_ApplyMovement", lower_apply_movement);
    register_lowering("ScrCmd_WaitMovement", lower_wait_movement);
    register_lowering("ScrCmd_GoToIf", lower_go_to_if);
    register_lowering("ScrCmd_GetFriendSprite", lower_get_friend_sprite);
    register_lowering("ScrCmd_CheckBadge", lower_check_badge);
    register_lowering("ScrCmd_MovePersonFacing", lower_move_person_facing);
    register_lowering("ScrCmd_CompareVarToValue", lower_compare_var_to_value_2);
    register_lowering("ScrCmd_CompareVarToVar", lower_compare_var_to_value_2);
    register_lowering("ScrCmd_CheckFlag", lower_compare_var_to_value_2);
    register_lowering("ScrCmd_CheckTrainerFlag", lower_compare_var_to_value_2);
    register_lowering("ScrCmd_LockAll", lower_lock_all);
    register_lowering("ScrCmd_FollowMonFacePlayer", lower_lock_all);
    register_lowering("ScrCmd_FollowMonInteract", lower_lock_all);
    register_lowering("ScrCmd_ReleaseAll", lower_release_all);
    register_lowering("ScrCmd_SetFlagUnk975", lower_set_flag_unk975);
    register_lowering("ScrCmd_ClearFlagUnk975", lower_set_flag_unk975);
    register_lowering("ScrCmd_RandomChance", lower_random_chance);
    register_lowering("ScrCmd_BufferFashionName", lower_buffer_fashion_name);
    register_lowering("ScrCmd_BufferFashionNameIndef", lower_buffer_fashion_name);
    register_lowering("ScrCmd_BufferBackgroundName", lower_buffer_background_name);
    register_lowering("ScrCmd_NonNPCMsg", lower_non_npc_msg);
    register_lowering("ScrCmd_NPCMsg", lower_non_npc_msg);
    register_lowering("ScrCmd_GenderMsgBox", lower_non_npc_msg);
    register_lowering("ScrCmd_ScreenShake", lower_screen_shake);
    register_lowering("ScrCmd_CasinoGame", lower_casino_game);
    register_lowering("ScrCmd_AlphPuzzle", lower_alph_puzzle);
    register_lowering("ScrCmd_OpenAlphHiddenRoom", lower_alph_puzzle);
    register_lowering("ScrCmd_LaunchSafariAreaCustomizer", lower_launch_safari_area_customizer);
    register_lowering("ScrCmd_NonNPCMsgExtern", lower_non_npc_msg_extern);
    register_lowering("ScrCmd_MsgBoxExtern", lower_non_npc_msg_extern);
    register_lowering("ScrCmd_WaitButton", lower_wait_button);
    register_lowering("ScrCmd_WaitButtonOrDpad", lower_wait_button_or_dpad);
    register_lowering("ScrCmd_OpenMsg", lower_open_msg);
    register_lowering("ScrCmd_CloseMsg", lower_close_msg);
    register_lowering("ScrCmd_Call", lower_call);
    register_lowering("ScrCmd_Return", lower_return);
    register_lowering("ScrCmd_FacePlayer", lower_face_player);
    register_lowering("ScrCmd_DirectionSignpost", lower_direction_signpost);
    register_lowering("ScrCmd_SetSignpostMap", lower_set_signpost_map);
    register_lowering("ScrCmd_SetSignpostAction", lower_set_signpost_action);
    register_lowering("ScrCmd_WaitSignpostAction", lower_wait_signpost_action);
    register_lowering("ScrCmd_BufferPlayersName", lower_buffer_players_name);
    register_lowering("ScrCmd_BufferRivalsName", lower_buffer_players_name);
    register_lowering("ScrCmd_BufferFriendsName", lower_buffer_players_name);
    register_lowering("ScrCmd_BufferMonSpeciesName", lower_buffer_mon_species_name);
    register_lowering("ScrCmd_BufferPartyMonNick", lower_buffer_mon_species_name);
    register_lowering("ScrCmd_BufferInt", lower_buffer_int);
    register_lowering("ScrCmd_BufferSpeciesName", lower_buffer_int);
    register_lowering("ScrCmd_BufferItemNamePlural", lower_buffer_int);
    register_lowering("ScrCmd_BufferIntEx", lower_buffer_int_ex);
    register_lowering("UnsetPhoneCallTrigger", lower_unset_phone_call_trigger);
    register_lowering("ScrCmd_ChooseStarter", lower_choose_starter);
    register_lowering("ScrCmd_PlayFanfare", lower_play_fanfare);
    register_lowering("ScrCmd_WaitFanfare", lower_wait_fanfare);
    register_lowering("ScrCmd_WaitSE", lower_wait_se);
    register_lowering("ScrCmd_FadeScreen", lower_fade_screen);
    register_lowering("ScrCmd_WaitFade", lower_wait_fade);
    register_lowering("ScrCmd_FollowMonRecall", lower_follow_mon_recall);
    register_lowering("ScrCmd_WaitFollowingPokemonMovement", lower_wait_following_pokemon_movement);
    register_lowering("ScrCmd_FollowingPokemonMovement", lower_following_pokemon_movement);
    register_lowering("ScrCmd_FollowMonSpawnReleaseBall", lower_follow_mon_spawn_release_ball);
    register_lowering("ScrCmd_FollowMonResetMovement", lower_follow_mon_reset_movement);
    register_lowering("ScrCmd_PlaceStarterBallsInElmsLab", lower_place_starter_balls_in_elms_lab);
    register_lowering("ScrCmd_TouchscreenMenuHide", lower_touchscreen_menu_hide);
    register_lowering("ScrCmd_TouchscreenMenuShow", lower_touchscreen_menu_hide);
    register_lowering("ScrCmd_StopSE", lower_stop_se);
    register_lowering("ScrCmd_WaitCry", lower_wait_cry);
    register_lowering("ScrCmd_StopBGM", lower_stop_bgm);
    register_lowering("ScrCmd_ResetBGM", lower_reset_bgm);
    register_lowering("ScrCmd_TempBGM", lower_temp_bgm);
    register_lowering("ScrCmd_RestartCurrentScript", lower_restart_current_script);
    register_lowering("ScrCmd_StartFieldMoveEffect", lower_start_field_move_effect);
    register_lowering("ScrCmd_TrainerBattle", lower_trainer_battle);
    register_lowering("ScrCmd_SwapPlayerAndFollowMonPositions",
                      lower_swap_player_and_follow_mon_positions);
    register_lowering("ScrCmd_FollowMonReleaseNextToPlayer",
                      lower_follow_mon_release_next_to_player);
    register_lowering("ScrCmd_FlashAction", lower_flash_action);
    register_lowering("ScrCmd_FlashEffect", lower_flash_effect);
    register_lowering("ScrCmd_NonNPCMsgVar", lower_non_npc_msg_var);
    register_lowering("ScrCmd_UpdateAvatarState", lower_update_avatar_state);
    register_lowering("ScrCmd_BufferItemName", lower_buffer_item_name);
    register_lowering("ScrCmd_BufferPocketName", lower_buffer_item_name);
    register_lowering("ScrCmd_BufferTMHMMoveName", lower_buffer_item_name);
    register_lowering("ScrCmd_BufferMoveName", lower_buffer_item_name);
    register_lowering("ScrCmd_BufferItemNameIndef", lower_buffer_item_name);
    register_lowering("ScrCmd_StrengthFlagAction", lower_strength_flag_action);
    register_lowering("ScrCmd_FollowMonGrowAndShrink", lower_follow_mon_grow_and_shrink);
    register_lowering("ScrCmd_CheckEscortMode", lower_check_escort_mode);
    register_lowering("ScrCmd_EcruteakGymInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_CianwoodGymInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_VioletGymInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_AzaleaGymInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_BlackthornGymInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_MystriStageGymmickInit", lower_ecruteak_gym_init);
    register_lowering("ScrCmd_EcruteakGymBindCandleToTrainer",
                      lower_ecruteak_gym_bind_candle_to_trainer);
    register_lowering("ScrCmd_EcruteakGymUnbindCandleFromTrainer",
                      lower_ecruteak_gym_unbind_candle_from_trainer);
    register_lowering("ScrCmd_VioletGymElevator", lower_violet_gym_elevator);
    register_lowering("ScrCmd_PartySelectUI", lower_party_select_ui);
    register_lowering("ScrCmd_ChoosePartyMonForTrade", lower_choose_party_mon_for_trade);
    register_lowering("ScrCmd_UnownCircle", lower_unown_circle);
    register_lowering("ScrCmd_UpdateMapPropAnimsFromFlag96B",
                      lower_update_map_prop_anims_from_flag96_b);
    register_lowering("ScrCmd_UpdateDaycareMonObjects", lower_update_daycare_mon_objects);
    register_lowering("ScrCmd_GiveTogepiEgg", lower_give_togepi_egg);
    register_lowering("ScrCmd_ScriptOverlayCmd", lower_script_overlay_cmd);
    register_lowering("ScrCmd_SetAvatarBits", lower_set_avatar_bits);
    register_lowering("ScrCmd_Nop", lower_nop);
    register_lowering("ScrCmd_Dummy", lower_nop);
    register_lowering("ScrCmd_Dummy247", lower_nop);
    register_lowering("ScrCmd_FollowMonHopIntoBall", lower_follow_mon_hop_into_ball);
    register_lowering("ScrCmd_HealParty", lower_heal_party);
    register_lowering("ScrCmd_LeaveOverworld", lower_leave_overworld);
    register_lowering("ScrCmd_RestoreOverworld", lower_restore_overworld);
    register_lowering("ScrCmd_SetPhoneCallTrigger", lower_set_phone_call_trigger);
    register_lowering("ScrCmd_WaitABPress", lower_wait_ab_press);
    register_lowering("ScrCmd_BufferUnionRoomAvatarChoices",
                      lower_buffer_union_room_avatar_choices);
    register_lowering("ScrCmd_WhiteOut", lower_white_out);
    register_lowering("ScrCmd_OverworldWhiteOut", lower_white_out);
    register_lowering("ScrCmd_EggHatchAnim", lower_egg_hatch_anim);
    register_lowering("ScrCmd_GiveRibbon", lower_give_ribbon);
    register_lowering("ScrCmd_CheckEventKey", lower_check_event_key);
    register_lowering("ScrCmd_SpinObject", lower_spin_object);
    register_lowering("ScrCmd_MultiBattle", lower_multi_battle);
    register_lowering("ScrCmd_MultichoiceInitStdGmm", lower_multichoice_init_std_gmm);
    register_lowering("ScrCmd_MultichoiceInit", lower_multichoice_init_std_gmm);
    register_lowering("ScrCmd_MenuInitStdGmm", lower_multichoice_init_std_gmm);
    register_lowering("ScrCmd_MenuInit", lower_multichoice_init_std_gmm);
    register_lowering("ScrCmd_MultichoiceExec", lower_multichoice_exec);
    register_lowering("ScrCmd_MenuExec", lower_multichoice_exec);
    register_lowering("ScrCmd_GetPhoneContactMsgIds", lower_get_phone_contact_msg_ids);
    register_lowering("ScrCmd_GetPhoneContactRandomGiftBerry",
                      lower_get_phone_contact_random_gift_berry);
    register_lowering("ScrCmd_GetPhoneContactGiftItem", lower_get_phone_contact_random_gift_berry);
    register_lowering("ScrCmd_WildBattle", lower_wild_battle);
    register_lowering("ScrCmd_FatefulWildBattle", lower_fateful_wild_battle);
    register_lowering("ScrCmd_StaticWildWonOrCaughtCheck", lower_static_wild_won_or_caught_check);
    register_lowering("ScrCmd_RocketTrapBattle", lower_rocket_trap_battle);
    register_lowering("ScrCmd_AddSpecialGameStat", lower_add_special_game_stat);
    register_lowering("ScrCmd_ClosePokemonPicWindow", lower_close_pokemon_pic_window);
    register_lowering("ScrCmd_SetObjectMovementType", lower_set_object_movement_type);
    register_lowering("ScrCmd_CheckTrainerFlag", lower_check_trainer_flag);
    register_lowering("ScrCmd_SetTrainerFlag", lower_set_trainer_flag);
    register_lowering("ScrCmd_ClearTrainerFlag", lower_set_trainer_flag);
    register_lowering("ScrCmd_HideMoneyBox", lower_hide_money_box);
    register_lowering("ScrCmd_HidePointsBox", lower_hide_points_box);
    register_lowering("ScrCmd_AddMoney", lower_add_money);
    register_lowering("ScrCmd_SubMoneyImmediate", lower_add_money);
    register_lowering("ScrCmd_SubMoneyVar", lower_add_money);
    register_lowering("ScrCmd_UpdateMoneyBox", lower_update_money_box);
    register_lowering("ScrCmd_DoorAnimationLoad", lower_door_animation_load);
    register_lowering("ScrCmd_DoorAnimationWait", lower_door_animation_wait);
    register_lowering("ScrCmd_DoorAnimationUnload", lower_door_animation_wait);
    register_lowering("ScrCmd_AddWaitingIcon", lower_add_waiting_icon);
    register_lowering("ScrCmd_RemoveWaitingIcon", lower_add_waiting_icon);
    register_lowering("ScrCmd_NatDexFlagAction", lower_nat_dex_flag_action);
    register_lowering("ScrCmd_UpdateSafariZoneIGT", lower_update_safari_zone_igt);
    register_lowering("ScrCmd_LaunchApricornBoxForKurt", lower_launch_apricorn_box_for_kurt);
    register_lowering("ScrCmd_HideSavingsBox", lower_hide_savings_box);
    register_lowering("ScrCmd_SetLastTalkedTrainerMovement",
                      lower_set_last_talked_trainer_movement);
    register_lowering("ScrCmd_LegendCutsceneClearBellAnimBegin",
                      lower_legend_cutscene_clear_bell_anim_begin);
    register_lowering("ScrCmd_LegendCutsceneClearBellAnimEnd",
                      lower_legend_cutscene_clear_bell_anim_begin);
    register_lowering("ScrCmd_CheckFlagVar", lower_check_flag_var);
    register_lowering("ScrCmd_GetPlayerGender", lower_get_player_gender);
    register_lowering("ScrCmd_GiveBadge", lower_give_badge);
    register_lowering("ScrCmd_HoldMsg", lower_hold_msg);
    register_lowering("ScrCmd_YesNo", lower_yes_no);
    register_lowering("ScrCmd_ReopenStartMenuOnEnd", lower_reopen_start_menu_on_end);
    register_lowering("ScrCmd_GiveMon", lower_give_mon);
    register_lowering("ScrCmd_OpenBallCapsuleEditor", lower_open_ball_capsule_editor);
    register_lowering("ScrCmd_OpenHallOfFameShowcase", lower_open_hall_of_fame_showcase);
    register_lowering("ScrCmd_OpenMailbox", lower_open_mailbox);
    register_lowering("ScrCmd_OpenPhotoAlbum", lower_open_photo_album);
    register_lowering("ScrCmd_SetSavedBottomScreenApp", lower_set_saved_bottom_screen_app);
    register_lowering("ScrCmd_GiveSpikyEarPichu", lower_give_spiky_ear_pichu);
    register_lowering("ScrCmd_RunPhoneCall", lower_run_phone_call);
    register_lowering("ScrCmd_NPCTradeEnd", lower_npc_trade_end);
    register_lowering("ScrCmd_FollowMonMoveToPlayer", lower_follow_mon_move_to_player);
    register_lowering("ScrCmd_RemoveCameraTarget", lower_remove_camera_target);
    register_lowering("ScrCmd_ProcessSoundplate", lower_process_soundplate);
    register_lowering("ScrCmd_LoadEventSoundEffects", lower_load_event_sound_effects);
    register_lowering("ScrCmd_CelebiTimeTravel", lower_celebi_time_travel);
    register_lowering("ScrCmd_SinjohFreezeAllModels", lower_sinjoh_freeze_all_models);
    register_lowering("ScrCmd_LighthouseLightUp", lower_lighthouse_light_up);
    register_lowering("ScrCmd_TownMap", lower_town_map);
    register_lowering("ScrCmd_PlayerOnBikeSet", lower_player_on_bike_set);
    register_lowering("ScrCmd_SetBikeStateLock", lower_set_bike_state_lock);
    register_lowering("ScrCmd_SetSpawn", lower_set_spawn);
    register_lowering("ScrCmd_VermilionGymInit", lower_vermilion_gym_init);
    register_lowering("ScrCmd_FuchsiaGymInit", lower_fuchsia_gym_init);
    register_lowering("ScrCmd_ViridianGymInit", lower_viridian_gym_init);
    register_lowering("ScrCmd_VermilionGymLockAction", lower_vermilion_gym_lock_action);
    register_lowering("ScrCmd_VermilionGymCanCheck", lower_vermilion_gym_can_check);
    register_lowering("ScrCmd_ResampleVermilionGymCans", lower_resample_vermilion_gym_cans);
    register_lowering("ScrCmd_SetFollowMonInhibitState", lower_set_follow_mon_inhibit_state);
    register_lowering("ScrCmd_SetFlag99A", lower_set_flag99_a);
    register_lowering("ScrCmd_PCPropLoadAnimation", lower_pc_prop_load_animation);
    register_lowering("ScrCmd_PCPropPowerOn", lower_pc_prop_power_on);
    register_lowering("ScrCmd_PCPropPowerOff", lower_pc_prop_power_off);
    register_lowering("ScrCmd_BufferTrainerClassName", lower_buffer_trainer_class_name);
    register_lowering("ScrCmd_BufferStarterSpeciesName", lower_buffer_starter_species_name);
    register_lowering("ScrCmd_BufferMapSecName", lower_buffer_map_sec_name);
    register_lowering("ScrCmd_BufferPokeathlonCourseName", lower_buffer_pokeathlon_course_name);
    register_lowering("ScrCmd_BufferDeptStoreFloorNo", lower_buffer_dept_store_floor_no);
    register_lowering("ScrCmd_MartBuy", lower_mart_buy);
    register_lowering("ScrCmd_PokeathlonDailyMart", lower_pokeathlon_daily_mart);
    register_lowering("ScrCmd_MartSell", lower_mart_sell);
    register_lowering("ScrCmd_RegisterPokegearCard", lower_register_pokegear_card);
    register_lowering("ScrCmd_RadioMusicIsPlaying", lower_radio_music_is_playing);
    register_lowering("ScrCmd_MysteryGift", lower_mystery_gift);
    register_lowering("ScrCmd_MysteryGift", lower_mystery_gift_2);
    register_lowering("ScrCmd_LegendCutsceneClearBellRiseFromBag",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneClearBellShimmer",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneMoveCameraTo",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutscenePanCameraTo",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneWaitCameraPan",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneBirdFinalApproach",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneLugiaArrivesEffectBegin",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneLugiaArrivesEffectEnd",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan",
                      lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_Cinematic", lower_legend_cutscene_clear_bell_rise_from_bag);
    register_lowering("ScrCmd_ChangeObjectMovement", lower_change_object_movement);
    register_lowering("ScrCmd_GetDexEvalResult", lower_get_dex_eval_result);
    register_lowering("ScrCmd_PokeathlonDataCardMart", lower_pokeathlon_data_card_mart);
    register_lowering("ScrCmd_SetGameClearFlag", lower_set_game_clear_flag);
    register_lowering("ScrCmd_GivePokedex", lower_give_pokedex);
    register_lowering("ScrCmd_GiveRunningShoes", lower_give_running_shoes);
    register_lowering("ScrCmd_PlayHideoutAlarm", lower_play_hideout_alarm);
    register_lowering("ScrCmd_SetMysteryGiftActive", lower_set_mystery_gift_active);
    register_lowering("ScrCmd_RocketCostumeFlagAction", lower_rocket_costume_flag_action);
    register_lowering("ScrCmd_BufferPartyMonSpeciesNameIndef",
                      lower_buffer_party_mon_species_name_indef);
    register_lowering("ScrCmd_BufferTrainerClassNameIndef", lower_buffer_trainer_class_name_indef);
    register_lowering("ScrCmd_ObjectGoTo", lower_object_go_to);
    register_lowering("ScrCmd_BGGoTo", lower_object_go_to);
    register_lowering("ScrCmd_DirectionGoTo", lower_object_go_to);
    register_lowering("ScrCmd_NPCMsgVar", lower_npc_msg_var);
    register_lowering("ScrCmd_CatchingTutorial", lower_catching_tutorial);
    register_lowering("ScrCmd_BufferDaycareMonNicks", lower_buffer_daycare_mon_nicks);
    register_lowering("ScrCmd_BufferBerryName", lower_buffer_berry_name);
    register_lowering("ScrCmd_BufferNatureName", lower_buffer_nature_name);
    register_lowering("ScrCmd_ResetDaycareEgg", lower_reset_daycare_egg);
    register_lowering("ScrCmd_GiveDaycareEgg", lower_give_daycare_egg);
    register_lowering("ScrCmd_BufferPartyMonMoveName", lower_buffer_party_mon_move_name);
    register_lowering("ScrCmd_DefogAction", lower_defog_action);
    register_lowering("ScrCmd_NonNPCMsgEasyChat", lower_non_npc_msg_easy_chat);
    register_lowering("ScrCmd_MsgBoxEasyChat", lower_non_npc_msg_easy_chat);
    register_lowering("ScrCmd_EnablePokedexFormDetection", lower_enable_pokedex_form_detection);
    register_lowering("ScrCmd_LotoIDSet", lower_loto_id_set);
    register_lowering("ScrCmd_BufferBoxMonNick", lower_buffer_box_mon_nick);
    register_lowering("ScrCmd_LockLastTalked", lower_lock_last_talked);
    register_lowering("ScrCmd_ClearKurtApricorn", lower_clear_kurt_apricorn);
    register_lowering("ScrCmd_UpdateSavingsBox", lower_update_savings_box);
    register_lowering("ScrCmd_PopMomGift", lower_pop_mom_gift);

    if (entry_index != 0U)
        bundle += "        { op = \"goto\", target = \"" +
                  labels.at(static_cast<std::uint32_t>(source_offset)) + "\" },\n";
    for (std::size_t instruction_index = 0; instruction_index < instructions.size();
         ++instruction_index) {
        const ScriptInstruction& instruction = instructions[instruction_index];
        const auto label = labels.find(instruction.offset);
        if (label != labels.end())
            bundle += "        { op = \"label\", name = \"" + label->second + "\" },\n";
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), instruction.opcode,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        const bool force_unsupported =
            spec->disposition && *spec->disposition == "deferred" &&
            spec->name != "ScrCmd_GetFollowPokePartyIndex" &&
            spec->name != "ScrCmd_SwapPlayerAndFollowMonPositions" &&
            !(instruction_index + 1U < instructions.size() &&
              instructions[instruction_index + 1U].opcode == 28U &&
              instructions[instruction_index + 1U].branch_target &&
              (spec->name == "ScrCmd_CompareVarToValue" || spec->name == "ScrCmd_CompareVarToVar" ||
               spec->name == "ScrCmd_CheckTrainerFlag"));
        if (!force_unsupported) {
            auto lowered = lower_simple_step(instruction, spec->name);
            if (!lowered)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(lowered.error());
            if (lowered.value()) {
                bundle += *lowered.value();
                continue;
            }
        }
        bool matched_irregular = false;
        if (!force_unsupported) {
            const auto lowering_found = lowering_dispatch.find(spec->name);
            if (lowering_found != lowering_dispatch.end()) {
                LoweringContext lowering_context{instruction, instruction_index, &*spec};
                for (const auto& lower_irregular : lowering_found->second) {
                    auto lowered_irregular = lower_irregular(lowering_context);
                    if (!lowered_irregular)
                        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                            lowered_irregular.error());
                    if (lowered_irregular.value()) {
                        matched_irregular = true;
                        break;
                    }
                }
            }
        }
        if (!matched_irregular) {
            const bool deferred_opcode =
                (spec->disposition && *spec->disposition == "deferred") ||
                std::binary_search(deferred_opcodes.begin(), deferred_opcodes.end(),
                                   instruction.opcode);
            if (!deferred_opcode)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                    Error{ErrorCode::invalid_input,
                          "script-member opcode has no semantic lowering: " + spec->name +
                              " at source offset " + std::to_string(instruction.offset)});
            emitted_unsupported[instruction_index] = true;
            const auto name = lua_string_literal(spec->name);
            if (!name)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(name.error());
            bundle +=
                "        { op = \"unsupported\", command = " + std::to_string(instruction.opcode) +
                ", originalName = " + name.value() + ", arguments = {";
            for (std::size_t operand = 0; operand < instruction.operands.size(); ++operand)
                bundle += " [" + std::to_string(operand + 1U) +
                          "] = " + std::to_string(instruction.operands[operand]) + ",";
            const auto reason = lua_string_literal(
                spec->deferred_reason ? std::string_view(*spec->deferred_reason)
                                      : std::string_view("opcode has no semantic lowering"));
            if (!reason)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(reason.error());
            bundle += " }, sourceOffset = " + std::to_string(instruction.offset) +
                      ", reason = " + reason.value() +
                      ", provenance = { offsets = { "
                      "[1] = " +
                      std::to_string(instruction.offset) +
                      " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        }
    }
    bundle += "      },\n    },\n  },\n";
    // Coverage and asset needs derive from the emitted steps: unsupported
    // attribution counts exactly the instructions whose lowering produced
    // an unsupported step, and every emitted op is looked up once in the
    // recipe production-needs table.
    result.unsupported.clear();
    unsupported_occurrences.clear();
    for (std::size_t index = 0; index < instructions.size(); ++index) {
        if (!emitted_unsupported[index] || !reachable[index])
            continue;
        const ScriptInstruction& instruction = instructions[index];
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), instruction.opcode,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        result.unsupported.push_back({instruction.opcode, spec->name, instruction.offset});
        ++unsupported_occurrences[instruction.opcode];
    }
    for (std::size_t cursor = 0;;) {
        const std::size_t step = bundle.find("{ op = \"", cursor);
        if (step == std::string::npos)
            break;
        const std::size_t name_begin = step + 8U;
        const std::size_t name_end = bundle.find('"', name_begin);
        if (name_end == std::string::npos)
            break;
        const std::string_view emitted_op{bundle.data() + name_begin, name_end - name_begin};
        const auto need = std::lower_bound(
            operation.production_needs.begin(), operation.production_needs.end(), emitted_op,
            [](const ScriptProductionNeed& candidate, std::string_view value) {
                return candidate.operation < value;
            });
        if (need != operation.production_needs.end() && need->operation == emitted_op)
            result.asset_needs.insert(result.asset_needs.end(), need->asset_keys.begin(),
                                      need->asset_keys.end());
        cursor = name_end + 1U;
    }
    std::sort(result.asset_needs.begin(), result.asset_needs.end());
    result.asset_needs.erase(std::unique(result.asset_needs.begin(), result.asset_needs.end()),
                             result.asset_needs.end());
    bundle += "  direct = {\n    [0] = {\n      audioSequences = {";
    for (std::size_t index = 0; index < result.audio_sequences.size(); ++index) {
        const auto sequence = lua_string_literal(result.audio_sequences[index]);
        if (!sequence)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(sequence.error());
        bundle += " [" + std::to_string(index + 1U) + "] = " + sequence.value() + ",";
    }
    bundle += " },\n";
    bundle += "      scriptTargets = {";
    for (std::size_t index = 0; index < result.script_targets.size(); ++index) {
        const auto target = lua_string_literal(result.script_targets[index]);
        if (!target)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(target.error());
        bundle += " [" + std::to_string(index + 1U) + "] = " + target.value() + ",";
    }
    bundle += " },\n      assetNeeds = {";
    for (std::size_t index = 0; index < result.asset_needs.size(); ++index) {
        const auto need = lua_string_literal(result.asset_needs[index]);
        if (!need)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(need.error());
        bundle += " [" + std::to_string(index + 1U) + "] = " + need.value() + ",";
    }
    bundle += " },\n    },\n  },\n";
    std::map<std::uint32_t, std::uint32_t> opcode_occurrences;
    for (const ScriptInstruction& instruction : instructions)
        ++opcode_occurrences[instruction.opcode];
    std::sort(result.unsupported.begin(), result.unsupported.end(),
              [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                  return left.source_offset < right.source_offset;
              });
    ScriptMemberResourceFacts resource_facts{result.resources.front().script_index,
                                             result.resources.front().resource_id,
                                             result.source_offsets.front(),
                                             result.instruction_count,
                                             result.reachable_instruction_count,
                                             result.audio_sequences,
                                             result.script_targets,
                                             result.asset_needs,
                                             result.unsupported,
                                             {}};
    for (const auto& [command, occurrences] : opcode_occurrences) {
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), command,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        resource_facts.opcodes.push_back(
            {command, spec->name, occurrences, unsupported_occurrences[command]});
    }
    result.resource_facts.push_back(std::move(resource_facts));
    bundle += "  coverage = {\n    opcodes = {\n";
    for (const auto& [command, occurrences] : opcode_occurrences) {
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), command,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        const std::uint32_t unsupported_count = unsupported_occurrences[command];
        const bool is_unsupported = unsupported_count == occurrences;
        const std::string_view coverage_status =
            unsupported_count == 0U ? "supported" : (is_unsupported ? "unsupported" : "mixed");
        const auto name = lua_string_literal(spec->name);
        if (!name)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(name.error());
        bundle += "      [" + std::to_string(command) + "] = { name = " + name.value() +
                  ", occurrences = " + std::to_string(occurrences) + ", scripts = 1, status = \"" +
                  std::string(coverage_status) +
                  "\", unsupportedOccurrences = " + std::to_string(unsupported_count) + " },\n";
    }
    bundle += "    },\n";
    bundle += "    scripts = {\n      [1] = { publicId = " + resource_id.value() +
              ", sourceId = " + source_id.value() + ", status = \"" +
              (result.unsupported.empty() ? "complete" : "partial") + "\", unsupported = {";
    for (std::size_t index = 0; index < result.unsupported.size(); ++index) {
        const ScriptUnsupported& entry = result.unsupported[index];
        bundle += " [" + std::to_string(index + 1U) +
                  "] = { command = " + std::to_string(entry.opcode) + ", originalName = \"" +
                  entry.original_name +
                  "\", sourceOffset = " + std::to_string(entry.source_offset) + " },";
    }
    bundle += " } },\n    },\n";
    bundle += "    source = { repository = \"portemon\", romSha1 = \"" + source->sha1() + "\" },\n";
    bundle += "    totals = { members = 1, reachableInstructions = " +
              std::to_string(result.reachable_instruction_count) +
              ", scripts = 1, supportedInstructions = " +
              std::to_string(result.reachable_instruction_count -
                             static_cast<std::uint32_t>(result.unsupported.size())) +
              ", unsupportedInstructions = " + std::to_string(result.unsupported.size()) +
              " },\n  },\n}\n";
    return Result<std::pair<ScriptMemberResult, std::string>>::success(
        {std::move(result), std::move(bundle)});
}

Result<std::pair<ScriptMemberResult, std::string>>
compile_script_member(const SourceInventory& inventory, const ScriptMemberOperation& operation,
                      std::uint32_t member_id, const rom::SourceOwner& source,
                      const std::shared_ptr<storage::ByteAccounting>& accounting) {
    const auto planned =
        std::lower_bound(inventory.script_members.begin(), inventory.script_members.end(),
                         member_id, [](const SourceScriptMember& candidate, std::uint32_t value) {
                             return candidate.member_id < value;
                         });
    if (planned == inventory.script_members.end() || planned->member_id != member_id ||
        planned->resources.empty())
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member selector has no planned resources"));
    auto decoded_member =
        rom::read_narc_member(source, operation.scripts_path, member_id, accounting);
    if (!decoded_member)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(decoded_member.error());
    const std::span<const std::byte> member_bytes = decoded_member.value()->bytes();
    if (planned->resources.size() == 1U)
        return compile_script_member_single(inventory, planned->resources.front(), operation,
                                            member_id, planned->resources.size(), member_bytes,
                                            source);

    ScriptMemberResult result{member_id,
                              inventory.script_generation_key,
                              inventory.script_generation_key +
                                  ":member:" + std::to_string(member_id),
                              planned->resources,
                              {},
                              {},
                              {},
                              {},
                              {},
                              0U,
                              0U,
                              {}};
    struct OpcodeTotals final {
        std::string name;
        std::uint32_t occurrences = 0;
        std::uint32_t unsupported_occurrences = 0;
        std::set<std::uint32_t> scripts;
    };
    std::map<std::uint32_t, OpcodeTotals> opcode_totals;
    std::vector<std::string> script_blocks;
    for (const SourceScriptResource& resource : planned->resources) {
        auto one = compile_script_member_single(inventory, resource, operation, member_id,
                                                planned->resources.size(), member_bytes, source);
        if (!one)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(one.error());
        ScriptMemberResult& member = one.value().first;
        if (member.resource_facts.size() != 1U || member.resources.size() != 1U ||
            member.resources.front() != resource)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member compiler returned mismatched source-slot facts"));
        result.source_offsets.push_back(member.source_offsets.front());
        result.instruction_count += member.instruction_count;
        result.reachable_instruction_count += member.reachable_instruction_count;
        result.unsupported.insert(result.unsupported.end(), member.unsupported.begin(),
                                  member.unsupported.end());
        result.audio_sequences.insert(result.audio_sequences.end(), member.audio_sequences.begin(),
                                      member.audio_sequences.end());
        result.script_targets.insert(result.script_targets.end(), member.script_targets.begin(),
                                     member.script_targets.end());
        result.asset_needs.insert(result.asset_needs.end(), member.asset_needs.begin(),
                                  member.asset_needs.end());
        const ScriptMemberResourceFacts& facts = member.resource_facts.front();
        result.resource_facts.push_back(facts);
        for (const ScriptOpcodeCoverage& opcode : facts.opcodes) {
            auto& total = opcode_totals[opcode.opcode];
            if (total.name.empty())
                total.name = opcode.name;
            else if (total.name != opcode.name)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                    invalid("script-member opcode identity differs across planned resources"));
            total.occurrences += opcode.occurrences;
            total.unsupported_occurrences += opcode.unsupported_occurrences;
            total.scripts.insert(resource.script_index);
        }
        constexpr std::string_view script_start{"    S.script {"};
        constexpr std::string_view script_end{"\n  },\n  direct = {"};
        const std::size_t begin = one.value().second.find(script_start);
        const std::size_t end = one.value().second.find(script_end, begin);
        if (begin == std::string::npos || end == std::string::npos)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member serializer did not produce one script block"));
        std::string script_block = one.value().second.substr(begin, end - begin);
        if (script_block.empty() || script_block.back() != ',')
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member serializer returned an incomplete script block"));
        script_block.pop_back();
        script_blocks.push_back(std::move(script_block));
    }
    const auto canonicalize = [](std::vector<std::string>& values) {
        std::sort(values.begin(), values.end());
        values.erase(std::unique(values.begin(), values.end()), values.end());
    };
    canonicalize(result.audio_sequences);
    canonicalize(result.script_targets);
    canonicalize(result.asset_needs);
    std::sort(result.unsupported.begin(), result.unsupported.end(),
              [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                  return left.source_offset < right.source_offset;
              });

    // Identical step bodies repeat across a member's cloned scripts
    // (hidden-item pickups): emitting each copy inline repeats every
    // literal and overflows the chunk constant table, so byte-identical
    // bodies used more than once hoist into shared locals, exactly as
    // the retired Lua emitter grouped them.
    constexpr std::string_view steps_open{"      steps = {\n"};
    constexpr std::string_view steps_close{"\n      },"};
    struct StepsSegment {
        std::size_t begin = 0;
        std::size_t body_begin = 0;
        std::size_t body_end = 0;
        std::size_t end = 0;
    };
    std::vector<StepsSegment> segments;
    std::vector<std::string> step_bodies;
    std::map<std::string, std::size_t> group_first;
    std::map<std::string, std::size_t> group_count;
    std::vector<std::string> group_order;
    for (std::size_t index = 0; index < script_blocks.size(); ++index) {
        const std::string& block = script_blocks[index];
        const std::size_t begin = block.find(steps_open);
        const std::size_t body_begin =
            begin == std::string::npos ? begin : begin + steps_open.size();
        const std::size_t body_end =
            body_begin == std::string::npos ? body_begin : block.find(steps_close, body_begin);
        if (begin == std::string::npos || body_end == std::string::npos)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member serializer returned a script block without a steps table"));
        segments.push_back(
            StepsSegment{begin, body_begin, body_end, body_end + steps_close.size()});
        std::string body = block.substr(body_begin, body_end - body_begin);
        if (!body.empty()) {
            if (group_count[body] == 0U) {
                group_first[body] = index;
                group_order.push_back(body);
            }
            ++group_count[body];
        }
        step_bodies.push_back(std::move(body));
    }
    std::string shared_steps;
    std::map<std::string, std::string> group_names;
    for (const std::string& body : group_order) {
        if (group_count[body] < 2U)
            continue;
        const std::size_t first = group_first[body];
        const std::string name =
            "sharedSteps_" + std::to_string(result.resource_facts[first].script_index);
        group_names[body] = name;
        shared_steps += "local ";
        shared_steps += name;
        shared_steps += " = {\n";
        shared_steps += body;
        shared_steps += "\n}\n\n";
    }
    for (std::size_t index = 0; index < script_blocks.size(); ++index) {
        const auto name = group_names.find(step_bodies[index]);
        if (name == group_names.end())
            continue;
        const StepsSegment& segment = segments[index];
        std::string& block = script_blocks[index];
        block.replace(segment.begin, segment.end - segment.begin,
                      "      steps = " + name->second + ",");
    }

    std::string bundle;
    bundle += "-- Generated script member: every script of one script archive member in\n";
    bundle += "-- source order. Do not edit by hand.\n";
    bundle += "local S = require(\"gen4.script\")\n\n";
    bundle += shared_steps;
    bundle += "return {\n";
    bundle += "  schema = \"" + inventory.script_member_schema + "\",\n  scripts = {\n";
    // Each script builds inside its own function prototype: inline, a
    // large member's nested tables share the main chunk's constant
    // table and overflow it (member 141's 256 cloned pickups), while a
    // prototype resets the budget per script.
    for (const std::string& script : script_blocks)
        bundle += "(function() return " + script + " end)(),\n";
    bundle += "  },\n  direct = {\n";
    for (const ScriptMemberResourceFacts& facts : result.resource_facts) {
        bundle += "    [" + std::to_string(facts.script_index) + "] = { audioSequences = {";
        for (std::size_t index = 0; index < facts.audio_sequences.size(); ++index) {
            const auto value = lua_string_literal(facts.audio_sequences[index]);
            if (!value)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(value.error());
            bundle += " [" + std::to_string(index + 1U) + "] = " + value.value() + ",";
        }
        bundle += " }, scriptTargets = {";
        for (std::size_t index = 0; index < facts.script_targets.size(); ++index) {
            const auto value = lua_string_literal(facts.script_targets[index]);
            if (!value)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(value.error());
            bundle += " [" + std::to_string(index + 1U) + "] = " + value.value() + ",";
        }
        bundle += " }, assetNeeds = {";
        for (std::size_t index = 0; index < facts.asset_needs.size(); ++index) {
            const auto value = lua_string_literal(facts.asset_needs[index]);
            if (!value)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(value.error());
            bundle += " [" + std::to_string(index + 1U) + "] = " + value.value() + ",";
        }
        bundle += " } },\n";
    }
    bundle += "  },\n  coverage = {\n    opcodes = {\n";
    for (const auto& [opcode, total] : opcode_totals) {
        const std::string_view status = total.unsupported_occurrences == 0U ? "supported"
                                        : total.unsupported_occurrences == total.occurrences
                                            ? "unsupported"
                                            : "mixed";
        const auto name = lua_string_literal(total.name);
        if (!name)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(name.error());
        bundle += "      [" + std::to_string(opcode) + "] = { name = " + name.value() +
                  ", occurrences = " + std::to_string(total.occurrences) +
                  ", scripts = " + std::to_string(total.scripts.size()) + ", status = \"" +
                  std::string(status) +
                  "\", unsupportedOccurrences = " + std::to_string(total.unsupported_occurrences) +
                  " },\n";
    }
    bundle += "    },\n    scripts = {\n";
    for (std::size_t index = 0; index < result.resource_facts.size(); ++index) {
        const ScriptMemberResourceFacts& facts = result.resource_facts[index];
        const auto id = lua_string_literal(facts.resource_id);
        if (!id)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(id.error());
        bundle += "      [" + std::to_string(index + 1U) + "] = { publicId = " + id.value() +
                  ", sourceId = \"hgss.scr_seq." + zero_padded(member_id, 4U) + "." +
                  zero_padded(facts.script_index, 3U) + "\", status = \"" +
                  (facts.unsupported.empty() ? "complete" : "partial") + "\", unsupported = {";
        for (std::size_t unsupported_index = 0; unsupported_index < facts.unsupported.size();
             ++unsupported_index) {
            const ScriptUnsupported& unsupported = facts.unsupported[unsupported_index];
            const auto original = lua_string_literal(unsupported.original_name);
            if (!original)
                return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                    original.error());
            bundle += " [" + std::to_string(unsupported_index + 1U) +
                      "] = { command = " + std::to_string(unsupported.opcode) +
                      ", originalName = " + original.value() +
                      ", sourceOffset = " + std::to_string(unsupported.source_offset) + " },";
        }
        bundle += " } },\n";
    }
    bundle += "    },\n    source = { repository = \"portemon\", romSha1 = \"" + source->sha1() +
              "\" },\n    totals = { members = 1, reachableInstructions = " +
              std::to_string(result.reachable_instruction_count) +
              ", scripts = " + std::to_string(result.resources.size()) +
              ", supportedInstructions = " +
              std::to_string(result.reachable_instruction_count - result.unsupported.size()) +
              ", unsupportedInstructions = " + std::to_string(result.unsupported.size()) +
              " },\n  },\n}\n";
    return Result<std::pair<ScriptMemberResult, std::string>>::success(
        {std::move(result), std::move(bundle)});
}

} // namespace

Result<PreparedArtifact> execute_script_member(const ScriptMemberOperation& script_operation,
                                               OperationExecutionContext context) {
    const auto* selected = std::get_if<ScriptMemberSelector>(&context.selector);
    if (selected == nullptr || !context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("script-member requires its context.selector and verified ROM"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (dependency.job.family == "source-plan" && dependency.job.selector.empty() &&
            dependency.result) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("script-member has ambiguous source-plan dependencies"));
            inventory = std::get_if<SourceInventory>(dependency.result.get());
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("script-member requires the source-plan dependency result"));
    auto inventory_valid = validate_source_inventory(*inventory);
    if (!inventory_valid)
        return Result<PreparedArtifact>::failure(inventory_valid.error());
    if (!std::binary_search(inventory->script_member_ids.begin(),
                            inventory->script_member_ids.end(), selected->member_id) ||
        script_operation.scripts_path.empty())
        return Result<PreparedArtifact>::failure(
            invalid("script-member context.selector or source path is not source selected"));
    auto compiled = compile_script_member(*inventory, script_operation, selected->member_id,
                                          context.source_owner, context.accounting);
    if (!compiled)
        return Result<PreparedArtifact>::failure(compiled.error());
    const std::string path = script_operation.bundle.directory + inventory->script_generation_key +
                             "/" + zero_padded(selected->member_id, 4U) +
                             script_operation.bundle.suffix;
    OperationResult result{std::move(compiled.value().first)};
    auto valid = validate_operation_result(context.operation, context.selector, result);
    if (!valid)
        return Result<PreparedArtifact>::failure(valid.error());
    auto logical = make_buffer(compiled.value().second, context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<std::string> paths{path};
    auto paths_valid = validate_operation_result_paths(result, paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_script_summary(const ScriptSummaryOperation& script_summary,
                                                OperationExecutionContext context) {
    const SourceInventory* inventory = nullptr;
    std::size_t source_plan_count = 0;
    std::map<std::uint32_t, const DependencyArtifact*> members;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (!dependency.result)
            return Result<PreparedArtifact>::failure(
                invalid("script-summary dependency result is missing"));
        if (dependency.job.family == "source-plan") {
            ++source_plan_count;
            if (!dependency.job.selector.empty())
                return Result<PreparedArtifact>::failure(
                    invalid("script-summary source-plan context.selector is invalid"));
            inventory = std::get_if<SourceInventory>(dependency.result.get());
            if (inventory == nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("script-summary source-plan result is invalid"));
        } else if (dependency.job.family == "script-member") {
            std::uint32_t member_id = 0;
            constexpr std::string_view prefix{"script-member:"};
            const std::string_view key = dependency.job.selector;
            const std::string_view id =
                key.starts_with(prefix) ? key.substr(prefix.size()) : std::string_view{};
            const auto parsed = std::from_chars(id.data(), id.data() + id.size(), member_id);
            const auto* result = std::get_if<ScriptMemberResult>(dependency.result.get());
            if (!key.starts_with(prefix) || parsed.ec != std::errc{} ||
                parsed.ptr != id.data() + id.size() || result == nullptr ||
                result->member_id != member_id || !members.emplace(member_id, &dependency).second)
                return Result<PreparedArtifact>::failure(
                    invalid("script-summary member dependency is invalid"));
        } else {
            return Result<PreparedArtifact>::failure(
                invalid("script-summary has an unexpected dependency"));
        }
    }
    if (source_plan_count != 1U || inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("script-summary requires exactly one source-plan result"));
    auto inventory_valid = validate_source_inventory(*inventory);
    if (!inventory_valid)
        return Result<PreparedArtifact>::failure(inventory_valid.error());
    if (members.size() != inventory->script_member_ids.size())
        return Result<PreparedArtifact>::failure(
            invalid("script-summary member coverage is incomplete"));
    std::vector<JobRef> expected{{"source-plan", ""}};
    std::vector<LiteralValue> resources;
    std::vector<std::pair<std::string, LiteralValue>> audio_closure;
    std::vector<std::pair<std::string, LiteralValue>> asset_closure;
    std::vector<std::uint32_t> script_ids;
    std::set<std::string> selected_script_resources;
    std::map<std::string, std::uint32_t> resource_members;
    for (const SourceScriptMember& planned : inventory->script_members) {
        for (const SourceScriptResource& resource : planned.resources) {
            if (!selected_script_resources.insert(resource.resource_id).second)
                return Result<PreparedArtifact>::failure(
                    invalid("script-summary source plan repeats a resource identity"));
            resource_members.emplace(resource.resource_id, planned.member_id);
        }
    }
    std::map<std::uint32_t, std::set<std::string>> audio_by_member;
    std::map<std::uint32_t, std::set<std::string>> assets_by_member;
    std::map<std::uint32_t, std::set<std::uint32_t>> targets_by_member;
    std::uint32_t reachable_instruction_count = 0;
    std::uint32_t unsupported_instruction_count = 0;
    for (const SourceScriptMember& planned : inventory->script_members) {
        const auto found = members.find(planned.member_id);
        if (found == members.end())
            return Result<PreparedArtifact>::failure(
                invalid("script-summary selected member is missing"));
        const auto* compiled = std::get_if<ScriptMemberResult>(found->second->result.get());
        if (compiled == nullptr || compiled->generation_key != inventory->script_generation_key ||
            compiled->marker !=
                inventory->script_generation_key + ":member:" + std::to_string(planned.member_id) ||
            compiled->resources != planned.resources ||
            compiled->source_offsets.size() != planned.resources.size() ||
            compiled->resource_facts.size() != planned.resources.size() ||
            compiled->instruction_count < compiled->resources.size())
            return Result<PreparedArtifact>::failure(
                invalid("script-summary member facts do not match the source plan"));
        audio_by_member[planned.member_id].insert(compiled->audio_sequences.begin(),
                                                  compiled->audio_sequences.end());
        assets_by_member[planned.member_id].insert(compiled->asset_needs.begin(),
                                                   compiled->asset_needs.end());
        for (const std::string& target : compiled->script_targets) {
            const auto target_member = resource_members.find(target);
            if (target_member == resource_members.end())
                return Result<PreparedArtifact>::failure(
                    invalid("script-summary member target is not source selected"));
            targets_by_member[planned.member_id].insert(target_member->second);
        }
        const DependencyArtifact& member_artifact = *found->second;
        if (member_artifact.outputs.size() != 1U ||
            member_artifact.outputs.front().path !=
                "data/generated/script/generations/" + inventory->script_generation_key + "/" +
                    zero_padded(planned.member_id, 4U) + ".lua" ||
            !member_artifact.outputs.front().blob.materialize())
            return Result<PreparedArtifact>::failure(
                invalid("script-summary member output is missing or corrupt"));
        expected.push_back({"script-member", "script-member:" + std::to_string(planned.member_id)});
        for (const SourceScriptResource& resource : planned.resources) {
            resources.push_back(
                literal_record({{"id", literal_string(resource.resource_id)},
                                {"member", literal_number(planned.member_id)},
                                {"scriptIndex", literal_number(resource.script_index)}}));
            script_ids.push_back(planned.member_id);
        }
        reachable_instruction_count += compiled->reachable_instruction_count;
        unsupported_instruction_count += static_cast<std::uint32_t>(compiled->unsupported.size());
    }
    bool closure_changed = true;
    while (closure_changed) {
        closure_changed = false;
        for (const SourceScriptMember& planned : inventory->script_members) {
            for (const std::uint32_t target : targets_by_member[planned.member_id]) {
                for (const std::string& sequence : audio_by_member[target])
                    closure_changed |= audio_by_member[planned.member_id].insert(sequence).second;
                for (const std::string& asset : assets_by_member[target])
                    closure_changed |= assets_by_member[planned.member_id].insert(asset).second;
            }
        }
    }
    for (const SourceScriptMember& planned : inventory->script_members) {
        const std::string member_key = std::to_string(planned.member_id);
        std::vector<LiteralValue> audio;
        std::vector<LiteralValue> assets;
        for (const std::string& sequence : audio_by_member[planned.member_id])
            audio.push_back(literal_string(sequence));
        for (const std::string& asset : assets_by_member[planned.member_id])
            assets.push_back(literal_string(asset));
        audio_closure.emplace_back(member_key, literal_array(std::move(audio)));
        asset_closure.emplace_back(member_key, literal_array(std::move(assets)));
    }
    if (context.depends.size() != expected.size() ||
        std::any_of(expected.begin(), expected.end(), [&](const JobRef& ref) {
            return std::find(context.depends.begin(), context.depends.end(), ref) ==
                   context.depends.end();
        }))
        return Result<PreparedArtifact>::failure(
            invalid("script-summary dependency roster is incomplete"));
    LiteralValue index = literal_record(
        {{"schema", literal_string("g4-script-index-v6")},
         {"version", literal_string(std::string(context.version_id))},
         {"generation", literal_string(inventory->script_generation_key)},
         {"marker", literal_string(inventory->script_marker)},
         {"memberCount",
          literal_number(static_cast<std::uint32_t>(inventory->script_member_ids.size() +
                                                    inventory->skipped_script_member_ids.size()))},
         {"scriptMemberCount",
          literal_number(static_cast<std::uint32_t>(inventory->script_member_ids.size()))},
         {"skippedMemberCount",
          literal_number(static_cast<std::uint32_t>(inventory->skipped_script_member_ids.size()))},
         {"scriptCount", literal_number(static_cast<std::uint32_t>(resources.size()))},
         {"resourceCount", literal_number(static_cast<std::uint32_t>(resources.size()))},
         {"resources", literal_array(std::move(resources))},
         {"memberAudioSequences", literal_record(std::move(audio_closure))},
         {"memberAssetNeeds", literal_record(std::move(asset_closure))}});
    auto encoded_index = codec::encode_lua_data(index);
    const std::string_view marker = inventory->script_marker;
    const std::size_t first_separator = marker.find(':');
    const std::size_t last_separator = marker.rfind(':');
    if (first_separator == std::string_view::npos || last_separator == first_separator ||
        last_separator - first_separator - 1U != 40U)
        return Result<PreparedArtifact>::failure(
            invalid("script-summary source-plan marker has no ROM identity"));
    const std::string rom_sha1(
        marker.substr(first_separator + 1U, last_separator - first_separator - 1U));
    std::string coverage =
        "# HGSS script coverage\n\nSource: portemon@" + rom_sha1 +
        "\n\n| Metric | Count |\n|---|---:|\n| Members | " +
        std::to_string(inventory->script_member_ids.size()) + " |\n| Scripts | " +
        std::to_string(script_ids.size()) + " |\n| Reachable instructions | " +
        std::to_string(reachable_instruction_count) + " |\n| Supported instructions | " +
        std::to_string(reachable_instruction_count - unsupported_instruction_count) +
        " |\n| Unsupported instructions | " + std::to_string(unsupported_instruction_count) +
        " |\n";
    if (!encoded_index)
        return Result<PreparedArtifact>::failure(encoded_index.error());
    const std::string path = script_summary.index.path;
    const std::string coverage_path = script_summary.coverage.path;
    std::vector<std::string> paths{path, coverage_path};
    ScriptSummaryResult result{inventory->script_generation_key, inventory->script_marker,
                               inventory->script_member_ids};
    OperationResult operation_result{std::move(result)};
    auto result_valid =
        validate_operation_result(context.operation, context.selector, operation_result);
    if (!result_valid)
        return Result<PreparedArtifact>::failure(result_valid.error());
    auto paths_valid = validate_operation_result_paths(operation_result, paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    for (const auto& [output_path, bytes] : std::array<std::pair<std::string, std::string>, 2>{
             std::pair{path, std::move(encoded_index).value()},
             std::pair{coverage_path, std::move(coverage)}}) {
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        outputs.push_back({output_path, std::move(packed).value()});
    }
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

namespace {

Result<SourceInventory>
discover_source_maps(const SourcePlan& plan, const rom::SourceOwner& source,
                     const std::shared_ptr<storage::ByteAccounting>& accounting) {
    SourceInventory inventory;
    inventory.message_bank_ids = plan.message_bank_ids;
    inventory.map_data_ids = plan.map_data_ids;
    const auto selector_less = [](const auto& left, const auto& right) {
        return left.matrix_member_id < right.matrix_member_id ||
               (left.matrix_member_id == right.matrix_member_id && left.index < right.index);
    };
    std::map<SourceCellSelector, bool, decltype(selector_less)> cells(selector_less);
    std::map<std::uint32_t, SourceMapCells> maps;
    std::map<std::uint32_t, std::uint32_t> area_data_by_header;
    std::map<std::uint32_t, std::uint32_t> matrix_owner_counts;
    for (const SourceMapRecord& record : plan.map_catalog) {
        area_data_by_header.emplace(record.id, record.area_data_member_id);
        ++matrix_owner_counts[record.matrix_member_id];
    }
    std::set<std::uint32_t> indexed_matrices;
    for (const SourceMapRecord& record : plan.map_catalog) {
        auto member = rom::read_narc_member(source, plan.map_matrices_path, record.matrix_member_id,
                                            accounting);
        if (!member)
            return Result<SourceInventory>::failure(member.error());
        const auto bytes = member.value()->bytes();
        if (bytes.size() < 5)
            return Result<SourceInventory>::failure(invalid("map matrix header is truncated"));
        const std::size_t width = std::to_integer<unsigned>(bytes[0]);
        const std::size_t height = std::to_integer<unsigned>(bytes[1]);
        const unsigned has_headers = std::to_integer<unsigned>(bytes[2]);
        const unsigned has_altitudes = std::to_integer<unsigned>(bytes[3]);
        const std::size_t name_length = std::to_integer<unsigned>(bytes[4]);
        const std::size_t count = width * height;
        if (width == 0 || height == 0 || count > 799 || has_headers > 1 || has_altitudes > 1 ||
            name_length > 16 || name_length > bytes.size() - 5)
            return Result<SourceInventory>::failure(invalid("map matrix header is invalid"));
        std::size_t cursor = 5 + name_length;
        if (has_headers != 0 && count > (bytes.size() - cursor) / 2)
            return Result<SourceInventory>::failure(invalid("map matrix headers are truncated"));
        const std::size_t headers_offset = cursor;
        if (has_headers != 0)
            cursor += count * 2;
        const std::size_t altitudes_offset = cursor;
        if (has_altitudes != 0) {
            if (count > bytes.size() - cursor)
                return Result<SourceInventory>::failure(
                    invalid("map matrix altitudes are truncated"));
            cursor += count;
        }
        if (count > (bytes.size() - cursor) / 2)
            return Result<SourceInventory>::failure(invalid("map matrix model IDs are truncated"));
        const std::size_t models_offset = cursor;
        if (indexed_matrices.insert(record.matrix_member_id).second) {
            SourceCellMatrix matrix{record.matrix_member_id,
                                    static_cast<std::uint32_t>(width),
                                    static_cast<std::uint32_t>(height),
                                    {},
                                    {}};
            for (std::size_t index = 0; index < count; ++index) {
                const std::uint32_t header =
                    has_headers == 0 ? record.id : u16(bytes, headers_offset + index * 2);
                const auto area_data = area_data_by_header.find(header);
                const std::uint16_t land_data = u16(bytes, models_offset + index * 2);
                if (area_data == area_data_by_header.end() || land_data == 0xffffU)
                    continue;
                matrix.cells.push_back(SourceCellDescriptor{
                    {record.matrix_member_id, static_cast<std::uint32_t>(index)},
                    static_cast<std::uint32_t>(index % width),
                    static_cast<std::uint32_t>(index / width),
                    header,
                    has_altitudes == 0
                        ? 0U
                        : std::to_integer<std::uint32_t>(bytes[altitudes_offset + index]),
                    land_data,
                    area_data->second,
                    has_headers == 0 && matrix_owner_counts[record.matrix_member_id] > 1U,
                    std::nullopt});
            }
            if (record.matrix_member_id == 212U) {
                // Safari alternate descriptors: six inner slots keep
                // their canonical header/altitude/area identity while
                // the land member is substituted by 652 + areaType and
                // the index reserves past every canonical index. Slot
                // facts come from the raw source cells, never from the
                // canonical descriptor list (whose slot land members
                // are placeholders the runtime substitution replaces).
                constexpr std::uint32_t safari_matrix_member_id = 212U;
                constexpr std::uint32_t safari_area_type_count = 12U;
                constexpr std::uint32_t safari_first_land_member = 652U;
                if (has_headers == 0 || width < 4U || height < 3U)
                    return Result<SourceInventory>::failure(
                        invalid("safari matrix cannot publish variants"));
                const std::uint32_t base_count = static_cast<std::uint32_t>(count);
                for (std::uint32_t slot = 0; slot < 6U; ++slot) {
                    const std::uint32_t slot_x = 1U + slot % 3U;
                    const std::uint32_t slot_z = 1U + slot / 3U;
                    const std::size_t slot_index = slot_z * width + slot_x;
                    const std::uint32_t slot_header = u16(bytes, headers_offset + slot_index * 2);
                    const auto slot_area = area_data_by_header.find(slot_header);
                    if (slot_area == area_data_by_header.end())
                        return Result<SourceInventory>::failure(
                            invalid("safari variant slot header is invalid"));
                    const std::uint32_t slot_altitude =
                        has_altitudes == 0
                            ? 0U
                            : std::to_integer<std::uint32_t>(bytes[altitudes_offset + slot_index]);
                    for (std::uint32_t area_type = 0; area_type < safari_area_type_count;
                         ++area_type) {
                        matrix.safari_variants.push_back(SourceCellDescriptor{
                            {safari_matrix_member_id,
                             base_count + slot * safari_area_type_count + area_type},
                            slot_x,
                            slot_z,
                            slot_header,
                            slot_altitude,
                            safari_first_land_member + area_type,
                            slot_area->second,
                            false,
                            area_type});
                    }
                }
            }
            inventory.cell_index.push_back(std::move(matrix));
        }
        SourceMapCells map{record.id, {}};
        std::vector<std::size_t> matching_cells;
        for (std::size_t index = 0; index < count; ++index) {
            const std::uint32_t header =
                has_headers == 0 ? record.id : u16(bytes, headers_offset + index * 2);
            if (header == record.id)
                matching_cells.push_back(index);
        }
        if (record.id == 0) {
            inventory.excluded_maps.push_back({record.id, "default_header_filler"});
            continue;
        }
        if (matching_cells.empty()) {
            inventory.excluded_maps.push_back({record.id, "no_matching_cell"});
            continue;
        }
        for (const std::size_t index : matching_cells) {
            if (u16(bytes, models_offset + index * 2) == 0xffffU)
                continue;
            const SourceCellSelector selector{record.matrix_member_id,
                                              static_cast<std::uint32_t>(index)};
            map.cells.push_back(selector);
            cells.emplace(selector, true);
        }
        inventory.map_ids.push_back(record.id);
        maps.emplace(record.id, std::move(map));
    }
    for (const auto& [selector, _] : cells)
        inventory.cells.push_back(selector);
    std::sort(inventory.cell_index.begin(), inventory.cell_index.end(),
              [](const auto& left, const auto& right) {
                  return left.matrix_member_id < right.matrix_member_id;
              });
    for (auto& [_, map] : maps)
        inventory.map_cells.push_back(std::move(map));
    auto valid = validate_source_inventory(inventory);
    if (!valid)
        return Result<SourceInventory>::failure(valid.error());
    return Result<SourceInventory>::success(std::move(inventory));
}

struct ScriptDiscovery final {
    std::vector<std::uint32_t> member_ids;
    std::vector<SourceScriptMember> members;
    std::vector<std::uint32_t> skipped_member_ids;
};

std::string script_resource_id(const SourcePlan& plan, std::uint32_t member_id,
                               std::uint32_t script_index) {
    for (const SourceScriptGroup& group : plan.std_script_groups) {
        if (group.member != member_id ||
            script_index > std::numeric_limits<std::uint32_t>::max() - group.threshold)
            continue;
        const std::uint32_t name_id = group.threshold + script_index;
        const auto name = std::lower_bound(
            plan.std_script_names.begin(), plan.std_script_names.end(), name_id,
            [](const SourceScriptName& record, std::uint32_t id) { return record.id < id; });
        if (name != plan.std_script_names.end() && name->id == name_id)
            return "common." + name->value;
    }
    return "vanilla.hgss.scr_seq." + zero_padded(member_id, 4) + ".script_" +
           zero_padded(script_index, 3);
}

Result<ScriptDiscovery>
discover_script_members(const SourcePlan& plan, const rom::SourceOwner& source,
                        const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto directory = rom::inspect_narc(source, plan.scripts_path);
    if (!directory)
        return Result<ScriptDiscovery>::failure(directory.error());
    ScriptDiscovery discovery;
    for (const rom::NarcMember& record : directory.value()->members) {
        auto member =
            rom::read_narc_member(source, plan.scripts_path, record.member_id, accounting);
        if (!member)
            return Result<ScriptDiscovery>::failure(member.error());
        const auto bytes = member.value()->bytes();
        std::size_t position = 0;
        SourceScriptMember scripts{record.member_id, {}};
        while (position <= bytes.size() && bytes.size() - position >= 4) {
            if (u16(bytes, position) == 0xfd13U)
                break;
            const std::size_t relative = u32(bytes, position);
            const std::size_t remaining = bytes.size() - position - 4;
            if (relative >= remaining)
                break;
            if (scripts.resources.size() > std::numeric_limits<std::uint32_t>::max())
                return Result<ScriptDiscovery>::failure(
                    invalid("script member has too many entries"));
            const auto script_index = static_cast<std::uint32_t>(scripts.resources.size());
            scripts.resources.push_back(
                {script_index, script_resource_id(plan, record.member_id, script_index)});
            position += 4;
        }
        if (scripts.resources.empty()) {
            discovery.skipped_member_ids.push_back(record.member_id);
        } else {
            discovery.member_ids.push_back(record.member_id);
            discovery.members.push_back(std::move(scripts));
        }
    }
    return Result<ScriptDiscovery>::success(std::move(discovery));
}

Result<std::pair<std::string, std::string>>
script_generation_identity(const SourcePlan& plan, const rom::SourceOwner& source,
                           std::string_view producer_fingerprint, std::string_view version_id,
                           std::shared_ptr<storage::ByteAccounting> accounting) {
    auto file_id = rom::file_id_for_path(source, plan.scripts_path);
    if (!file_id)
        return Result<std::pair<std::string, std::string>>::failure(file_id.error());
    auto archive = rom::read_file(source, plan.scripts_path, std::move(accounting));
    if (!archive)
        return Result<std::pair<std::string, std::string>>::failure(archive.error());
    const SourceScriptConfig& config = plan.script_config;
    const LiteralValue dependencies = literal_record(
        {{"cacheFormat", literal_string(config.cache_format)},
         {"contract", literal_string(config.index_schema)},
         {"producerFingerprint", literal_string(std::string(producer_fingerprint))},
         {"commandCatalog", literal_string(config.command_catalog)},
         {"stdCatalog", literal_string(config.std_catalog)},
         {"memberBanks", literal_string(config.member_banks)},
         {"version", literal_string(std::string(version_id))},
         {"versionRomSha1", literal_string(source->sha1())},
         {"scrSeqNarc",
          literal_record({{"symbol", literal_string(config.archive_symbol)},
                          {"alias", literal_string(config.archive_alias)},
                          {"narcId", literal_number(config.archive_narc_id)},
                          {"fileId", literal_number(file_id.value())},
                          {"path", literal_string(plan.scripts_path)},
                          {"sha1", literal_string(codec::sha1_hex(archive.value()->bytes()))}})}});
    auto encoded = codec::encode_lua_data(dependencies);
    if (!encoded)
        return Result<std::pair<std::string, std::string>>::failure(encoded.error());
    const std::string key = codec::sha1_hex(std::as_bytes(std::span(encoded.value())));
    return Result<std::pair<std::string, std::string>>::success(
        {key, config.cache_format + ":" + source->sha1() + ":" + key});
}

Result<std::pair<std::vector<std::uint32_t>, std::vector<SourceAudioSequence>>>
discover_audio_plan(const SourcePlan& plan, const rom::SourceOwner& source,
                    std::shared_ptr<storage::ByteAccounting> accounting) {
    using AudioPlan = std::pair<std::vector<std::uint32_t>, std::vector<SourceAudioSequence>>;
    auto owner = rom::read_file(source, plan.sound_path, std::move(accounting));
    if (!owner)
        return Result<AudioPlan>::failure(owner.error());
    const auto bytes = owner.value()->bytes();
    const auto fail = [](const char* message) {
        return Result<AudioPlan>::failure(invalid(message));
    };
    auto closure = validate_sdat_file_closure(bytes);
    if (!closure)
        return Result<AudioPlan>::failure(closure.error());
    if (bytes.size() < 0x30 ||
        !std::equal(std::string_view("SDAT").begin(), std::string_view("SDAT").end(),
                    static_cast<const char*>(static_cast<const void*>(bytes.data()))) ||
        u16(bytes, 4) != 0xfeffU || u16(bytes, 6) != 0x0100U)
        return fail("source-plan SDAT header is malformed");
    const std::size_t declared_size = u32(bytes, 8);
    const std::size_t header_size = u16(bytes, 12);
    const std::size_t block_count = u16(bytes, 14);
    if (declared_size > bytes.size() || declared_size < 0x30 ||
        (block_count != 3 && block_count != 4) || header_size < 0x10 + block_count * 8 ||
        header_size > declared_size)
        return fail("source-plan SDAT bounds are invalid");
    const std::size_t info_offset = u32(bytes, 0x18);
    const std::size_t info_size = u32(bytes, 0x1c);
    if (info_offset < header_size || info_offset > declared_size ||
        info_size > declared_size - info_offset || info_size < 0x28 ||
        !std::equal(
            std::string_view("INFO").begin(), std::string_view("INFO").end(),
            static_cast<const char*>(static_cast<const void*>(bytes.data() + info_offset))) ||
        u32(bytes, info_offset + 4) != info_size)
        return fail("source-plan SDAT INFO block is malformed");

    const auto section_records = [&](std::size_t section_index, std::size_t record_size,
                                     std::vector<std::optional<std::size_t>>& records) {
        const std::size_t list_offset = u32(bytes, info_offset + 8 + section_index * 4);
        if (list_offset > info_size || info_size - list_offset < 4)
            return false;
        const std::size_t count = u32(bytes, info_offset + list_offset);
        if (count > (info_size - list_offset - 4) / 4)
            return false;
        records.reserve(count);
        for (std::size_t record_index = 0; record_index < count; ++record_index) {
            const std::size_t slot_offset =
                u32(bytes, info_offset + list_offset + 4 + record_index * 4);
            if (slot_offset != 0 &&
                (slot_offset > info_size || record_size > info_size - slot_offset))
                return false;
            records.push_back(slot_offset == 0 ? std::nullopt
                                               : std::optional<std::size_t>(slot_offset));
        }
        return true;
    };
    std::vector<std::optional<std::size_t>> sequence_records;
    std::vector<std::optional<std::size_t>> bank_records;
    if (!section_records(0, 12, sequence_records) || !section_records(2, 12, bank_records))
        return fail("source-plan SDAT INFO records exceed their block");
    std::vector<std::uint32_t> bank_ids;
    for (std::size_t bank_id = 0; bank_id < bank_records.size(); ++bank_id) {
        if (bank_records[bank_id])
            bank_ids.push_back(static_cast<std::uint32_t>(bank_id));
    }
    std::map<std::uint32_t, std::uint32_t> sequence_banks;
    for (std::size_t sequence_id = 0; sequence_id < sequence_records.size(); ++sequence_id) {
        if (!sequence_records[sequence_id])
            continue;
        const std::size_t record = info_offset + *sequence_records[sequence_id];
        const std::uint32_t bank_id = u16(bytes, record + 4);
        if (bank_id >= bank_records.size() || !bank_records[bank_id])
            return fail("source-plan SDAT sequence names an unused bank");
        sequence_banks.emplace(static_cast<std::uint32_t>(sequence_id), bank_id);
    }
    std::vector<SourceAudioSequence> sequences;
    for (const auto& [sequence_id, bank_id] : sequence_banks) {
        const auto first =
            std::lower_bound(plan.sequence_symbols.begin(), plan.sequence_symbols.end(),
                             sequence_id, [](const SourceSequenceSymbol& symbol, std::uint32_t id) {
                                 return symbol.sequence_id < id;
                             });
        const auto last =
            std::upper_bound(first, plan.sequence_symbols.end(), sequence_id,
                             [](std::uint32_t id, const SourceSequenceSymbol& symbol) {
                                 return id < symbol.sequence_id;
                             });
        if (first == last) {
            sequences.push_back({sequence_id, std::nullopt, bank_id});
        } else {
            for (auto symbol = first; symbol != last; ++symbol)
                sequences.push_back({sequence_id, symbol->symbol, bank_id});
        }
    }
    return Result<AudioPlan>::success({std::move(bank_ids), std::move(sequences)});
}

} // namespace

Result<PreparedArtifact> execute_source_plan(const SourcePlan& source_plan,
                                             OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("source-plan requires a verified ROM"));
    auto inventory = discover_source_maps(source_plan, context.source_owner, context.accounting);
    if (!inventory)
        return Result<PreparedArtifact>::failure(inventory.error());
    auto script_member_ids =
        discover_script_members(source_plan, context.source_owner, context.accounting);
    if (!script_member_ids)
        return Result<PreparedArtifact>::failure(script_member_ids.error());
    inventory.value().script_member_ids = std::move(script_member_ids.value().member_ids);
    inventory.value().script_members = std::move(script_member_ids.value().members);
    inventory.value().skipped_script_member_ids =
        std::move(script_member_ids.value().skipped_member_ids);
    auto script_identity =
        script_generation_identity(source_plan, context.source_owner, context.producer_fingerprint,
                                   context.version_id, context.accounting);
    if (!script_identity)
        return Result<PreparedArtifact>::failure(script_identity.error());
    inventory.value().script_generation_key = std::move(script_identity.value().first);
    inventory.value().script_marker = std::move(script_identity.value().second);
    inventory.value().script_member_schema = source_plan.script_config.member_schema;
    auto audio_plan = discover_audio_plan(source_plan, context.source_owner, context.accounting);
    if (!audio_plan)
        return Result<PreparedArtifact>::failure(audio_plan.error());
    inventory.value().audio_bank_ids = std::move(audio_plan.value().first);
    inventory.value().audio_sequences = std::move(audio_plan.value().second);
    auto valid = validate_source_inventory(inventory.value());
    if (!valid)
        return Result<PreparedArtifact>::failure(valid.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {},
                         OperationResult{std::move(inventory).value()}});
}

} // namespace portemon::runtime::producer::operation_detail
