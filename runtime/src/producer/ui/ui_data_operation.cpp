// UI data message/font/easy-chat/pokedex/phonebook operation arms.
#include "runtime/src/producer/ui/ui_data_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <set>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

static Result<std::monostate>
decode_message_entries_resources(const InputValue& outputs,
                                 std::optional<SelectorIdOutput>& resources_output) {
    if (!empty_record(outputs)) {
        if (!exact_fields(outputs, {"resources"}))
            return Result<std::monostate>::failure(
                invalid("message-entries inputs or parameters are invalid"));
        const InputValue* binding = field(outputs.as_table(), "resources");
        if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}))
            return Result<std::monostate>::failure(
                invalid("message-entries inputs or parameters are invalid"));
        const auto& binding_table = binding->as_table();
        const InputValue* kind = field(binding_table, "kind");
        SelectorIdOutput parsed;
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
            !input_string(field(binding_table, "directory"), parsed.directory) ||
            !input_string(field(binding_table, "suffix"), parsed.suffix) ||
            !(parsed.directory.starts_with("assets/generated/") ||
              parsed.directory.starts_with("data/generated/")) ||
            !parsed.directory.ends_with('/') || parsed.suffix.empty() ||
            parsed.suffix.front() != '.' || parsed.suffix.find('/') != std::string::npos ||
            !valid_generated_file_path(parsed.directory + "key" + parsed.suffix))
            return Result<std::monostate>::failure(
                invalid("message-entries inputs or parameters are invalid"));
        resources_output = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_message_entries_source(const InputValue& sources, const InputValue::Table& parameter_table,
                              const InputValue* asset_value, MessageEntriesOperation& operation) {
    if (asset_value != nullptr) {
        auto ref = decode_asset_ref(*asset_value);
        if (!ref)
            return Result<std::monostate>::failure(ref.error());
        operation.asset_ref =
            RasterAssetRef{ref.value().job.family, ref.value().job.selector, ref.value().path};
        if (field(parameter_table, "bankId") != nullptr)
            return Result<std::monostate>::failure(
                invalid("message-entries bankId belongs to the archive form only"));
    } else {
        auto archive = decode_raster_source(*field(sources.as_table(), "archive"));
        if (!archive)
            return Result<std::monostate>::failure(archive.error());
        const auto& rom_source = archive.value().rom_source;
        const bool member_selected = rom_source && rom_source->member_id.has_value();
        operation.archive = std::move(archive).value();
        if (member_selected) {
            if (field(parameter_table, "bankId") != nullptr)
                return Result<std::monostate>::failure(
                    invalid("message-entries member archive source already selects the bank"));
        } else {
            std::uint32_t bank_id = 0;
            if (!input_u32(field(parameter_table, "bankId"), bank_id))
                return Result<std::monostate>::failure(
                    invalid("message-entries bankId is invalid"));
            operation.bank_id = bank_id;
        }
    }
    if (const InputValue* message_ids_value = field(parameter_table, "messageIds")) {
        if (!input_u32_array(message_ids_value, operation.message_ids) ||
            operation.message_ids.empty() || operation.message_ids.size() > 4096U)
            return Result<std::monostate>::failure(
                invalid("message-entries message ids are invalid"));
        std::vector<std::uint32_t> sorted = operation.message_ids;
        std::sort(sorted.begin(), sorted.end());
        if (std::adjacent_find(sorted.begin(), sorted.end()) != sorted.end())
            return Result<std::monostate>::failure(
                invalid("message-entries message ids must be unique"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_message_entries_charmap(const InputValue::Table& parameter_table,
                               MessageEntriesOperation& operation) {
    const InputValue* charmap = field(parameter_table, "charmap");
    std::uint32_t schema = 0;
    if (charmap == nullptr || !exact_fields(*charmap, {"schema", "glyphs", "controlNames"}) ||
        !input_u32(field(charmap->as_table(), "schema"), schema) || schema != 1U)
        return Result<std::monostate>::failure(invalid("message-entries charmap is invalid"));
    std::vector<const InputValue*> glyphs;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyphs) || glyphs.empty())
        return Result<std::monostate>::failure(invalid("message-entries glyph table is invalid"));
    for (const InputValue* value : glyphs) {
        std::uint32_t code = 0;
        std::string text;
        if (!exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "value"), text) || text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("message-entries glyph record is invalid"));
        operation.glyphs.push_back(
            FieldMessageGlyph{static_cast<std::uint16_t>(code), std::move(text)});
    }
    std::vector<const InputValue*> control_names;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_names) ||
        control_names.empty())
        return Result<std::monostate>::failure(
            invalid("message-entries control-name table is invalid"));
    for (const InputValue* value : control_names) {
        std::uint32_t code = 0;
        std::string name_value;
        if (!exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "value"), name_value) || name_value.empty() ||
            (!operation.control_names.empty() && operation.control_names.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("message-entries control-name record is invalid"));
        operation.control_names.push_back(
            FieldMessageControlName{static_cast<std::uint16_t>(code), std::move(name_value)});
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_message_entries(const InputValue& sources, const InputValue& parameters,
                                         const InputValue& outputs) {
    const bool archive_form = exact_fields(sources, {"archive"});
    std::optional<SelectorIdOutput> resources_output;
    if (auto step = decode_message_entries_resources(outputs, resources_output); !step)
        return Result<Operation>::failure(step.error());
    if ((!archive_form && !empty_record(sources)) ||
        !optional_fields(parameters,
                         {"bankId", "messageIds", "charmapVersion", "charmap", "assetRef",
                          "bankMode", "resourceKey"},
                         {"charmapVersion", "charmap"}))
        return Result<Operation>::failure(
            invalid("message-entries inputs or parameters are invalid"));
    const auto& parameter_table = parameters.as_table();
    const InputValue* asset_value = field(parameter_table, "assetRef");
    if (const InputValue* bank_mode_value = field(parameter_table, "bankMode")) {
        if (!bank_mode_value->is_boolean() || !bank_mode_value->as_boolean() ||
            asset_value != nullptr || field(parameter_table, "messageIds") != nullptr ||
            !archive_form)
            return Result<Operation>::failure(
                invalid("message-entries bank mode requires the archive form without messageIds"));
    }
    if (archive_form == (asset_value != nullptr))
        return Result<Operation>::failure(
            invalid("message-entries requires exactly one archive or asset input"));
    MessageEntriesOperation operation;
    operation.bank_mode = field(parameter_table, "bankMode") != nullptr;
    operation.resources_output = std::move(resources_output);
    if (const InputValue* key_value = field(parameter_table, "resourceKey")) {
        std::string key;
        if (!input_string(key_value, key) || key.empty() || key.size() > 512U)
            return Result<Operation>::failure(invalid("message-entries resource key is invalid"));
        operation.resource_key = std::move(key);
    }
    if (operation.resources_output.has_value() != operation.resource_key.has_value() ||
        (operation.resources_output && !operation.bank_mode))
        return Result<Operation>::failure(
            invalid("message-entries inputs or parameters are invalid"));
    if (auto step = decode_message_entries_source(sources, parameter_table, asset_value, operation);
        !step)
        return Result<Operation>::failure(step.error());
    if (!input_string(field(parameter_table, "charmapVersion"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<Operation>::failure(invalid("message-entries charmap version is invalid"));
    if (auto step = decode_message_entries_charmap(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_source_facts(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(outputs) ||
        !optional_fields(parameters, {"facts", "maxValueBytes", "valueKind"}, {"facts"}))
        return Result<Operation>::failure(invalid("source-facts inputs or parameters are invalid"));
    std::vector<const InputValue*> fact_values;
    if (!input_array(field(parameters.as_table(), "facts"), fact_values) || fact_values.empty() ||
        fact_values.size() > 128U)
        return Result<Operation>::failure(invalid("source-facts selections are invalid"));
    SourceFactsOperation operation;
    const InputValue* kind_value = field(parameters.as_table(), "valueKind");
    if (kind_value != nullptr) {
        if (!kind_value->is_string() || (kind_value->as_string() != "trainer-tables" &&
                                         kind_value->as_string() != "large-values"))
            return Result<Operation>::failure(invalid("source-facts value kind is invalid"));
        operation.trainer_table_values = true;
    }
    const InputValue* cap_value = field(parameters.as_table(), "maxValueBytes");
    if (operation.trainer_table_values && cap_value == nullptr)
        return Result<Operation>::failure(invalid("source-facts value cap is invalid"));
    if (cap_value != nullptr) {
        const std::uint32_t cap_bound = operation.trainer_table_values ? 65536U : 4096U;
        if (!input_u32(cap_value, operation.max_value_bytes) || operation.max_value_bytes == 0U ||
            operation.max_value_bytes > cap_bound)
            return Result<Operation>::failure(invalid("source-facts value cap is invalid"));
    }
    std::set<std::string> roles;
    for (const InputValue* fact_value : fact_values) {
        if (!optional_fields(*fact_value, {"role", "source", "values", "optionalValues"},
                             {"role", "source"}))
            return Result<Operation>::failure(invalid("source-facts selection fields are invalid"));
        SourceFactSelection selection;
        if (!input_string(field(fact_value->as_table(), "role"), selection.role) ||
            selection.role.empty() || !roles.insert(selection.role).second)
            return Result<Operation>::failure(invalid("source-facts role is invalid"));
        if (const InputValue* values_value = field(fact_value->as_table(), "values")) {
            if (!values_value->is_boolean() || !values_value->as_boolean() ||
                operation.max_value_bytes == 0U)
                return Result<Operation>::failure(invalid("source-facts values are invalid"));
            selection.values = true;
        }
        if (const InputValue* optional_value = field(fact_value->as_table(), "optionalValues")) {
            if (!input_boolean(optional_value, selection.optional_values) ||
                !selection.optional_values || !selection.values)
                return Result<Operation>::failure(invalid("source-facts values are invalid"));
        }
        auto source = decode_raster_source(*field(fact_value->as_table(), "source"));
        if (!source)
            return Result<Operation>::failure(source.error());
        selection.source = std::move(source).value();
        operation.selections.push_back(std::move(selection));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}
static Result<std::monostate> decode_easy_chat_identity(const InputValue& sources,
                                                        const InputValue::Table& parameter_table,
                                                        EasyChatDataOperation& operation) {
    if (!input_source_path(field(sources.as_table(), "messages"), operation.messages_path) ||
        operation.messages_path.empty() ||
        !input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(parameter_table, "cacheFormat"), operation.cache_format) ||
        operation.cache_format.empty() ||
        !input_string(field(parameter_table, "catalogSchema"), operation.catalog_schema) ||
        operation.catalog_schema.empty())
        return Result<std::monostate>::failure(invalid("easy-chat data identity is invalid"));
    auto provenance_source = decode_plain_literal(*field(parameter_table, "provenanceSource"));
    if (!provenance_source ||
        !std::holds_alternative<LiteralValue::TableOwner>(provenance_source.value().value))
        return Result<std::monostate>::failure(
            provenance_source ? invalid("easy-chat data provenance source is invalid")
                              : provenance_source.error());
    operation.provenance_source = std::move(provenance_source).value();
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_easy_chat_charmap(const InputValue* charmap,
                                                       EasyChatDataOperation& operation) {
    std::uint32_t schema = 0;
    if (charmap == nullptr || !exact_fields(*charmap, {"schema", "glyphs", "controlNames"}) ||
        !input_u32(field(charmap->as_table(), "schema"), schema) || schema != 1U)
        return Result<std::monostate>::failure(invalid("easy-chat data charmap is invalid"));
    std::vector<const InputValue*> glyph_values;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_values) || glyph_values.empty() ||
        glyph_values.size() > 8192U)
        return Result<std::monostate>::failure(invalid("easy-chat data glyph table is invalid"));
    for (const InputValue* value : glyph_values) {
        std::uint32_t code = 0;
        std::string text;
        if (value == nullptr || !exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "value"), text) || text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("easy-chat data glyph record is invalid"));
        operation.glyphs.push_back(
            FieldMessageGlyph{static_cast<std::uint16_t>(code), std::move(text)});
    }
    std::vector<const InputValue*> control_values;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_values) ||
        control_values.empty() || control_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("easy-chat data control table is invalid"));
    for (const InputValue* value : control_values) {
        std::uint32_t code = 0;
        std::string control_value;
        if (value == nullptr || !exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "value"), control_value) ||
            control_value.empty() ||
            (!operation.control_names.empty() && operation.control_names.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("easy-chat data control record is invalid"));
        operation.control_names.push_back(
            FieldMessageControlName{static_cast<std::uint16_t>(code), std::move(control_value)});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_easy_chat_banks(const InputValue::Table& parameter_table,
                                                     EasyChatDataOperation& operation) {
    std::set<std::uint32_t> bank_ids;
    std::vector<const InputValue*> word_bank_values;
    if (!input_array(field(parameter_table, "wordBanks"), word_bank_values) ||
        word_bank_values.empty() || word_bank_values.size() > 64U)
        return Result<std::monostate>::failure(invalid("easy-chat data word banks are invalid"));
    for (const InputValue* value : word_bank_values) {
        EasyChatWordBankSelection selection;
        if (value == nullptr ||
            !exact_fields(*value, {"messageBank", "firstWordId", "wordCount"}) ||
            !input_u32(field(value->as_table(), "messageBank"), selection.message_bank) ||
            !input_u32(field(value->as_table(), "firstWordId"), selection.first_word_id) ||
            !input_u32(field(value->as_table(), "wordCount"), selection.word_count) ||
            selection.word_count == 0U || selection.word_count > 4096U ||
            !bank_ids.insert(selection.message_bank).second)
            return Result<std::monostate>::failure(
                invalid("easy-chat data word bank record is invalid"));
        operation.word_banks.push_back(selection);
    }
    if (!input_u32_array(field(parameter_table, "templateBanks"), operation.template_banks) ||
        operation.template_banks.empty() || operation.template_banks.size() > 64U ||
        !input_u32(field(parameter_table, "templateMessages"), operation.template_messages) ||
        operation.template_messages == 0U || operation.template_messages > 4096U)
        return Result<std::monostate>::failure(
            invalid("easy-chat data template banks are invalid"));
    for (const std::uint32_t bank_id : operation.template_banks) {
        if (!bank_ids.insert(bank_id).second)
            return Result<std::monostate>::failure(
                invalid("easy-chat data template banks repeat a bank"));
    }
    if (!input_u32_array(field(parameter_table, "interfaceBanks"), operation.interface_banks) ||
        operation.interface_banks.empty() || operation.interface_banks.size() > 64U ||
        !input_u32(field(parameter_table, "groupLabelBank"), operation.group_label_bank) ||
        std::find(operation.interface_banks.begin(), operation.interface_banks.end(),
                  operation.group_label_bank) == operation.interface_banks.end())
        return Result<std::monostate>::failure(
            invalid("easy-chat data interface banks are invalid"));
    for (const std::uint32_t bank_id : operation.interface_banks) {
        if (!bank_ids.insert(bank_id).second)
            return Result<std::monostate>::failure(
                invalid("easy-chat data interface banks repeat a bank"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_easy_chat_selections(const InputValue::Table& parameter_table,
                                                          EasyChatDataOperation& operation) {
    const auto read_selection = [&parameter_table](std::string_view name,
                                                   EasyChatMessageSelection& selection) {
        const InputValue* value = field(parameter_table, name);
        return value != nullptr && exact_fields(*value, {"bankId", "messageId"}) &&
               input_u32(field(value->as_table(), "bankId"), selection.bank_id) &&
               input_u32(field(value->as_table(), "messageId"), selection.message_id);
    };
    const auto read_selections = [&parameter_table](std::string_view name,
                                                    std::vector<EasyChatMessageSelection>& out) {
        std::vector<const InputValue*> values;
        if (!input_array(field(parameter_table, name), values))
            return false;
        for (const InputValue* value : values) {
            EasyChatMessageSelection selection;
            if (value == nullptr || !exact_fields(*value, {"bankId", "messageId"}) ||
                !input_u32(field(value->as_table(), "bankId"), selection.bank_id) ||
                !input_u32(field(value->as_table(), "messageId"), selection.message_id))
                return false;
            out.push_back(selection);
        }
        return true;
    };
    if (!read_selection("categoryEmpty", operation.category_empty) ||
        !read_selections("tabs", operation.tabs) || operation.tabs.size() != 2U ||
        !read_selections("buttons", operation.buttons) || operation.buttons.size() != 3U ||
        !read_selection("promptAnswer", operation.prompt_answer) ||
        !read_selection("promptIncomplete", operation.prompt_incomplete) ||
        !read_selection("promptQuit", operation.prompt_quit) ||
        !read_selection("ordinary", operation.ordinary) ||
        !input_u32(field(parameter_table, "greetingBase"), operation.greeting_base) ||
        !input_u32(field(parameter_table, "greetingCount"), operation.greeting_count) ||
        operation.greeting_count == 0U || operation.greeting_count > 4096U ||
        !input_u32(field(parameter_table, "trendyBase"), operation.trendy_base) ||
        !input_u32(field(parameter_table, "trendyCount"), operation.trendy_count) ||
        operation.trendy_count == 0U || operation.trendy_count > 4096U ||
        !input_u32(field(parameter_table, "seenMaxWordId"), operation.seen_max_word_id) ||
        !input_u32(field(parameter_table, "gameClearMaxWordId"),
                   operation.game_clear_max_word_id) ||
        operation.seen_max_word_id > operation.game_clear_max_word_id)
        return Result<std::monostate>::failure(
            invalid("easy-chat data interface selections are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_easy_chat_groups_initials(const InputValue::Table& parameter_table,
                                 EasyChatDataOperation& operation) {
    std::vector<const InputValue*> group_values;
    if (!input_array(field(parameter_table, "groups"), group_values) || group_values.empty() ||
        group_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("easy-chat data groups are invalid"));
    std::set<std::string> group_keys;
    for (const InputValue* value : group_values) {
        EasyChatGroupSelection group;
        if (value == nullptr || !exact_fields(*value, {"key", "wordIds"}) ||
            !input_string(field(value->as_table(), "key"), group.key) || group.key.empty() ||
            !group_keys.insert(group.key).second ||
            !input_u32_array(field(value->as_table(), "wordIds"), group.word_ids) ||
            group.word_ids.empty() || group.word_ids.size() > 65536U)
            return Result<std::monostate>::failure(
                invalid("easy-chat data group record is invalid"));
        for (const std::uint32_t word_id : group.word_ids) {
            if (word_id > 0xffffU)
                return Result<std::monostate>::failure(
                    invalid("easy-chat data group word id is invalid"));
        }
        operation.groups.push_back(std::move(group));
    }
    std::vector<const InputValue*> initial_values;
    if (!input_array(field(parameter_table, "initials"), initial_values) ||
        initial_values.empty() || initial_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("easy-chat data initials are invalid"));
    std::set<std::string> initial_keys;
    for (const InputValue* value : initial_values) {
        EasyChatInitialSelection initial;
        if (value == nullptr || !exact_fields(*value, {"key", "candidates"}) ||
            !input_string(field(value->as_table(), "key"), initial.key) || initial.key.empty() ||
            !initial_keys.insert(initial.key).second)
            return Result<std::monostate>::failure(
                invalid("easy-chat data initial record is invalid"));
        std::vector<const InputValue*> candidate_values;
        if (!input_array(field(value->as_table(), "candidates"), candidate_values) ||
            candidate_values.empty() || candidate_values.size() > 65536U)
            return Result<std::monostate>::failure(
                invalid("easy-chat data initial record is invalid"));
        for (const InputValue* candidate_value : candidate_values) {
            EasyChatCandidateSelection candidate;
            std::uint32_t word_id = 0;
            if (input_u32(candidate_value, word_id)) {
                if (word_id > 0xffffU)
                    return Result<std::monostate>::failure(
                        invalid("easy-chat data initial candidate is invalid"));
                candidate.word_id = word_id;
            } else if (!input_u32_array(candidate_value, candidate.alternatives) ||
                       candidate.alternatives.empty() || candidate.alternatives.size() > 65536U) {
                return Result<std::monostate>::failure(
                    invalid("easy-chat data initial candidate is invalid"));
            } else {
                for (const std::uint32_t alternative : candidate.alternatives) {
                    if (alternative > 0xffffU)
                        return Result<std::monostate>::failure(
                            invalid("easy-chat data initial candidate is invalid"));
                }
            }
            initial.candidates.push_back(std::move(candidate));
        }
        operation.initials.push_back(std::move(initial));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_easy_chat_grid_avatar(const InputValue::Table& parameter_table,
                                                           EasyChatDataOperation& operation) {
    std::vector<const InputValue*> cell_values;
    if (!input_array(field(parameter_table, "gridCells"), cell_values) ||
        cell_values.size() != operation.initials.size())
        return Result<std::monostate>::failure(invalid("easy-chat data grid cells are invalid"));
    for (const InputValue* value : cell_values) {
        EasyChatGridCellSelection cell;
        if (value == nullptr ||
            !exact_fields(*value, {"char", "x", "y", "up", "down", "left", "right", "belowBack",
                                   "aboveBack"}) ||
            !input_u32(field(value->as_table(), "char"), cell.char_code) || cell.char_code == 0U ||
            cell.char_code > 0xffffU || !input_u32(field(value->as_table(), "x"), cell.x) ||
            !input_u32(field(value->as_table(), "y"), cell.y) ||
            !input_u32(field(value->as_table(), "up"), cell.up) ||
            !input_u32(field(value->as_table(), "down"), cell.down) ||
            !input_u32(field(value->as_table(), "left"), cell.left) ||
            !input_u32(field(value->as_table(), "right"), cell.right) ||
            !input_u32(field(value->as_table(), "belowBack"), cell.below_back) ||
            !input_u32(field(value->as_table(), "aboveBack"), cell.above_back))
            return Result<std::monostate>::failure(
                invalid("easy-chat data grid cell record is invalid"));
        operation.grid_cells.push_back(cell);
    }
    if (!input_u32_array(field(parameter_table, "primoWords"), operation.primo_words) ||
        operation.primo_words.empty() || operation.primo_words.size() > 65536U)
        return Result<std::monostate>::failure(invalid("easy-chat data primo words are invalid"));
    std::vector<const InputValue*> choice_values;
    if (!input_array(field(parameter_table, "avatarChoices"), choice_values) ||
        choice_values.empty() || choice_values.size() > 4096U)
        return Result<std::monostate>::failure(
            invalid("easy-chat data avatar choices are invalid"));
    for (const InputValue* value : choice_values) {
        std::vector<std::uint32_t> row;
        if (!input_u32_array(value, row) || row.empty() || row.size() > 4096U)
            return Result<std::monostate>::failure(
                invalid("easy-chat data avatar choice row is invalid"));
        operation.avatar_choices.push_back(std::move(row));
    }
    std::vector<const InputValue*> avatar_row_values;
    if (!input_array(field(parameter_table, "avatarRows"), avatar_row_values) ||
        avatar_row_values.empty() || avatar_row_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("easy-chat data avatar rows are invalid"));
    for (const InputValue* value : avatar_row_values) {
        std::uint32_t sprite_id = 0;
        std::uint32_t class_id = 0;
        if (value == nullptr || !exact_fields(*value, {"spriteId", "classId"}) ||
            !input_u32(field(value->as_table(), "spriteId"), sprite_id) ||
            !input_u32(field(value->as_table(), "classId"), class_id))
            return Result<std::monostate>::failure(
                invalid("easy-chat data avatar row record is invalid"));
        operation.avatar_rows.emplace_back(sprite_id, class_id);
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_easy_chat_data(const InputValue& sources, const InputValue& parameters,
                                        const InputValue& outputs) {
    constexpr std::array<std::string_view, 29> parameter_names{
        "versionId",      "cacheFormat",    "catalogSchema",      "provenanceSource",
        "charmap",        "wordBanks",      "templateBanks",      "templateMessages",
        "interfaceBanks", "groupLabelBank", "categoryEmpty",      "tabs",
        "buttons",        "promptAnswer",   "promptIncomplete",   "promptQuit",
        "ordinary",       "greetingBase",   "greetingCount",      "trendyBase",
        "trendyCount",    "seenMaxWordId",  "gameClearMaxWordId", "groups",
        "initials",       "gridCells",      "primoWords",         "avatarChoices",
        "avatarRows"};
    if (!exact_fields(sources, {"messages"}) || !exact_fields(parameters, parameter_names) ||
        !exact_fields(outputs, {"catalog", "provenance", "marker"}))
        return Result<Operation>::failure(
            invalid("easy-chat data inputs or parameters are invalid"));
    EasyChatDataOperation operation;
    const auto& parameter_table = parameters.as_table();
    if (auto step = decode_easy_chat_identity(sources, parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_easy_chat_charmap(field(parameter_table, "charmap"), operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_easy_chat_banks(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_easy_chat_selections(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_easy_chat_groups_initials(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_easy_chat_grid_avatar(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    auto catalog_output = decode_named_file_output(outputs, "catalog");
    auto provenance_output = decode_named_file_output(outputs, "provenance");
    auto marker_output = decode_named_file_output(outputs, "marker");
    if (!catalog_output || !provenance_output || !marker_output ||
        catalog_output.value().path == provenance_output.value().path ||
        catalog_output.value().path == marker_output.value().path ||
        provenance_output.value().path == marker_output.value().path)
        return Result<Operation>::failure(invalid("easy-chat data outputs are invalid"));
    operation.catalog_output = std::move(catalog_output).value();
    operation.provenance_output = std::move(provenance_output).value();
    operation.marker_output = std::move(marker_output).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}
static Result<std::monostate> decode_pokedex_identity(const InputValue& sources,
                                                      const InputValue::Table& parameter_table,
                                                      PokedexDataOperation& operation) {
    const auto& source_table = sources.as_table();
    const auto read_path = [&source_table](std::string_view name, std::string& output) {
        return input_source_path(field(source_table, name), output) && !output.empty();
    };
    if (!read_path("measuresBase", operation.measures_base_path) ||
        !read_path("measuresOrigin", operation.measures_origin_path) ||
        !read_path("slider", operation.slider_path) ||
        !read_path("habitat", operation.habitat_path) ||
        !read_path("johtoInverse", operation.johto_inverse_path) ||
        !read_path("portraitY", operation.portrait_y_path) ||
        !read_path("portraitYAlt", operation.portrait_y_alt_path) ||
        !input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(parameter_table, "language"), operation.language) ||
        operation.language.empty() ||
        !input_string(field(parameter_table, "cacheFormat"), operation.cache_format) ||
        operation.cache_format.empty() ||
        !input_string(field(parameter_table, "catalogSchema"), operation.catalog_schema) ||
        operation.catalog_schema.empty() ||
        !input_u32(field(parameter_table, "measuresMemberCount"),
                   operation.measures_member_count) ||
        operation.measures_member_count == 0U ||
        !input_u32(field(parameter_table, "sliderMemberCount"), operation.slider_member_count) ||
        operation.slider_member_count == 0U ||
        !input_u32(field(parameter_table, "habitatMemberCount"), operation.habitat_member_count) ||
        operation.habitat_member_count == 0U ||
        !input_u32(field(parameter_table, "inverseMemberCount"), operation.inverse_member_count) ||
        operation.inverse_member_count == 0U ||
        !input_u32(field(parameter_table, "portraitYMemberCount"),
                   operation.portrait_y_member_count) ||
        operation.portrait_y_member_count == 0U ||
        !input_u32(field(parameter_table, "portraitYAltMemberCount"),
                   operation.portrait_y_alt_member_count) ||
        operation.portrait_y_alt_member_count == 0U ||
        !input_u32(field(parameter_table, "speciesSlots"), operation.species_slots) ||
        operation.species_slots == 0U || operation.species_slots > 4096U ||
        !input_u32(field(parameter_table, "sliderRows"), operation.slider_rows) ||
        operation.slider_rows == 0U || operation.slider_rows > 4096U ||
        !input_u32(field(parameter_table, "johtoCount"), operation.johto_count) ||
        operation.johto_count == 0U || operation.johto_count > operation.species_slots)
        return Result<std::monostate>::failure(invalid("pokedex data identity is invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokedex_tables(const InputValue::Table& parameter_table,
                                                    PokedexDataOperation& operation) {
    const auto read_literal_table = [&parameter_table](std::string_view name,
                                                       LiteralValue& output) {
        const InputValue* value = field(parameter_table, name);
        if (value == nullptr)
            return false;
        auto decoded = decode_plain_literal(*value);
        if (!decoded)
            return false;
        if (!std::holds_alternative<LiteralValue::TableOwner>(decoded.value().value))
            return false;
        output = std::move(decoded).value();
        return true;
    };
    if (!read_literal_table("provenanceSource", operation.provenance_source) ||
        !read_literal_table("evaluation", operation.evaluation) ||
        !read_literal_table("textBindings", operation.text_bindings) ||
        !read_literal_table("searchText", operation.search_text) ||
        !read_literal_table("entryText", operation.entry_text) ||
        !read_literal_table("formNames", operation.form_names) ||
        !input_string_array(field(parameter_table, "speciesKeys"), operation.species_keys) ||
        operation.species_keys.size() != operation.species_slots ||
        !input_string_array(field(parameter_table, "letterOrder"), operation.letter_order) ||
        operation.letter_order.empty() || operation.letter_order.size() > 256U ||
        !input_string_array(field(parameter_table, "typeOrder"), operation.type_order) ||
        operation.type_order.empty() || operation.type_order.size() > 256U ||
        !input_string_array(field(parameter_table, "shapeOrder"), operation.shape_order) ||
        operation.shape_order.empty() || operation.shape_order.size() > 256U ||
        !input_string_array(field(parameter_table, "shapeOptionOrder"),
                            operation.shape_option_order) ||
        operation.shape_option_order.empty() || operation.shape_option_order.size() > 256U ||
        !input_string_array(field(parameter_table, "areaOrder"), operation.area_order) ||
        operation.area_order.size() != 93U ||
        !input_u32_array(field(parameter_table, "habitatBases"), operation.habitat_bases) ||
        operation.habitat_bases.size() != 8U ||
        !input_string_array(field(parameter_table, "personalityFamilies"),
                            operation.personality_families) ||
        operation.personality_families.size() > 4096U)
        return Result<std::monostate>::failure(invalid("pokedex data selections are invalid"));
    const InputValue* mask_bits = field(parameter_table, "maskBits");
    const InputValue* exclusions = field(parameter_table, "completionExclusions");
    const InputValue* fallback = field(parameter_table, "areaFallback");
    if (mask_bits == nullptr || !exact_fields(*mask_bits, {"unknown", "johto", "kanto"}) ||
        !input_u32(field(mask_bits->as_table(), "unknown"), operation.mask_unknown) ||
        !input_u32(field(mask_bits->as_table(), "johto"), operation.mask_johto) ||
        !input_u32(field(mask_bits->as_table(), "kanto"), operation.mask_kanto) ||
        exclusions == nullptr || !exact_fields(*exclusions, {"national", "johto"}) ||
        !input_string_array(field(exclusions->as_table(), "national"),
                            operation.completion_exclusions_national) ||
        !input_string_array(field(exclusions->as_table(), "johto"),
                            operation.completion_exclusions_johto) ||
        fallback == nullptr || !exact_fields(*fallback, {"x", "y", "width", "height"}) ||
        !input_u32(field(fallback->as_table(), "x"), operation.area_fallback_x) ||
        !input_u32(field(fallback->as_table(), "y"), operation.area_fallback_y) ||
        !input_u32(field(fallback->as_table(), "width"), operation.area_fallback_width) ||
        !input_u32(field(fallback->as_table(), "height"), operation.area_fallback_height))
        return Result<std::monostate>::failure(invalid("pokedex data tables are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokedex_policies(const InputValue::Table& parameter_table,
                                                      PokedexDataOperation& operation) {
    const auto read_bool = [](const InputValue* table_value, std::string_view name, bool& output) {
        const InputValue* value = field(table_value->as_table(), name);
        if (value == nullptr || !value->is_boolean())
            return false;
        output = value->as_boolean();
        return true;
    };
    std::vector<const InputValue*> policy_values;
    if (!input_array(field(parameter_table, "orderedPolicies"), policy_values) ||
        policy_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("pokedex ordered policies are invalid"));
    for (const InputValue* value : policy_values) {
        PokedexOrderedPolicySelection selection;
        if (value == nullptr ||
            !exact_fields(*value, {"key", "capacity", "rememberCaughtVariants", "gendered"}) ||
            !input_string(field(value->as_table(), "key"), selection.key) ||
            selection.key.empty() ||
            !input_u32(field(value->as_table(), "capacity"), selection.capacity) ||
            selection.capacity == 0U || selection.capacity > 4096U ||
            !read_bool(value, "rememberCaughtVariants", selection.remember_caught_variants) ||
            !read_bool(value, "gendered", selection.gendered))
            return Result<std::monostate>::failure(
                invalid("pokedex ordered policy record is invalid"));
        operation.ordered_policies.push_back(std::move(selection));
    }
    std::vector<const InputValue*> automatic_values;
    if (!input_array(field(parameter_table, "automaticFamilies"), automatic_values) ||
        automatic_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("pokedex automatic policies are invalid"));
    for (const InputValue* value : automatic_values) {
        PokedexAutomaticPolicySelection selection;
        if (value == nullptr || !exact_fields(*value, {"key", "count"}) ||
            !input_string(field(value->as_table(), "key"), selection.key) ||
            selection.key.empty() ||
            !input_u32(field(value->as_table(), "count"), selection.count) ||
            selection.count == 0U || selection.count > 4096U)
            return Result<std::monostate>::failure(
                invalid("pokedex automatic policy record is invalid"));
        operation.automatic_families.push_back(std::move(selection));
    }
    std::vector<const InputValue*> pichu_values;
    if (!input_array(field(parameter_table, "pichuVariants"), pichu_values) ||
        pichu_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("pokedex pichu variants are invalid"));
    for (const InputValue* value : pichu_values) {
        PokedexPichuVariantSelection selection;
        if (value == nullptr || !exact_fields(*value, {"id", "form", "gender"}) ||
            !input_u32(field(value->as_table(), "id"), selection.id) ||
            !input_u32(field(value->as_table(), "form"), selection.form) ||
            !input_string(field(value->as_table(), "gender"), selection.gender) ||
            (selection.gender != "male" && selection.gender != "female"))
            return Result<std::monostate>::failure(
                invalid("pokedex pichu variant record is invalid"));
        operation.pichu_variants.push_back(std::move(selection));
    }
    std::vector<const InputValue*> alt_values;
    if (!input_array(field(parameter_table, "altHeightFamilies"), alt_values) ||
        alt_values.size() > 4096U)
        return Result<std::monostate>::failure(invalid("pokedex alt height families are invalid"));
    for (const InputValue* value : alt_values) {
        PokedexAltHeightFamilySelection selection;
        if (value == nullptr ||
            !exact_fields(*value,
                          {"key", "base", "forms", "halfFacing", "doubleFacing", "stride"}) ||
            !input_string(field(value->as_table(), "key"), selection.key) ||
            selection.key.empty() || !input_u32(field(value->as_table(), "base"), selection.base) ||
            !input_u32(field(value->as_table(), "forms"), selection.forms) ||
            !read_bool(value, "halfFacing", selection.half_facing) ||
            !read_bool(value, "doubleFacing", selection.double_facing) ||
            !input_u32(field(value->as_table(), "stride"), selection.stride))
            return Result<std::monostate>::failure(invalid("pokedex alt height record is invalid"));
        operation.alt_height_families.push_back(std::move(selection));
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_pokedex_data(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    constexpr std::array<std::string_view, 36> parameter_names{"versionId",
                                                               "language",
                                                               "cacheFormat",
                                                               "catalogSchema",
                                                               "provenanceSource",
                                                               "measuresMemberCount",
                                                               "sliderMemberCount",
                                                               "habitatMemberCount",
                                                               "inverseMemberCount",
                                                               "portraitYMemberCount",
                                                               "portraitYAltMemberCount",
                                                               "speciesKeys",
                                                               "speciesSlots",
                                                               "sliderRows",
                                                               "johtoCount",
                                                               "letterOrder",
                                                               "typeOrder",
                                                               "shapeOrder",
                                                               "habitatBases",
                                                               "maskBits",
                                                               "completionExclusions",
                                                               "orderedPolicies",
                                                               "automaticFamilies",
                                                               "personalityFamilies",
                                                               "pichuVariants",
                                                               "altHeightFamilies",
                                                               "areaOutdoor",
                                                               "areaDungeon",
                                                               "areaFallback",
                                                               "evaluation",
                                                               "shapeOptionOrder",
                                                               "areaOrder",
                                                               "textBindings",
                                                               "searchText",
                                                               "entryText",
                                                               "formNames"};
    if (!exact_fields(sources, {"measuresBase", "measuresOrigin", "slider", "habitat",
                                "johtoInverse", "portraitY", "portraitYAlt"}) ||
        !exact_fields(parameters, parameter_names) ||
        !exact_fields(outputs, {"catalog", "provenance", "marker"}))
        return Result<Operation>::failure(invalid("pokedex data inputs or parameters are invalid"));
    PokedexDataOperation operation;
    const auto& parameter_table = parameters.as_table();
    if (auto step = decode_pokedex_identity(sources, parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_pokedex_tables(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = decode_pokedex_policies(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());
    const auto read_area_records = [&parameter_table](
                                       std::string_view name, bool dungeon,
                                       std::vector<PokedexAreaRecordSelection>& output) {
        std::vector<const InputValue*> values;
        if (!input_array(field(parameter_table, name), values))
            return false;
        for (const InputValue* value : values) {
            PokedexAreaRecordSelection record;
            const bool fields_valid =
                dungeon ? exact_fields(*value,
                                       {"bankId", "messageId", "shape", "offsetX", "offsetY"}) &&
                              input_u32(field(value->as_table(), "shape"), record.shape) &&
                              input_u32(field(value->as_table(), "offsetX"), record.offset_x) &&
                              input_u32(field(value->as_table(), "offsetY"), record.offset_y)
                        : optional_fields(
                              *value,
                              {"bankId", "messageId", "rectX", "rectY", "rectWidth", "rectHeight"},
                              {"bankId", "messageId"});
            if (value == nullptr || !fields_valid ||
                !input_u32(field(value->as_table(), "bankId"), record.bank_id) ||
                !input_u32(field(value->as_table(), "messageId"), record.message_id))
                return false;
            if (!dungeon) {
                std::uint32_t rect_value = 0;
                const auto read_rect = [&](std::string_view name,
                                           std::optional<std::uint32_t>& target) {
                    if (field(value->as_table(), name) == nullptr)
                        return true;
                    if (!input_u32(field(value->as_table(), name), rect_value))
                        return false;
                    target = rect_value;
                    return true;
                };
                if (!read_rect("rectX", record.rect_x) || !read_rect("rectY", record.rect_y) ||
                    !read_rect("rectWidth", record.rect_width) ||
                    !read_rect("rectHeight", record.rect_height))
                    return false;
            }
            output.push_back(record);
        }
        return true;
    };
    if (!read_area_records("areaOutdoor", false, operation.area_outdoor) ||
        operation.area_outdoor.size() != 68U ||
        !read_area_records("areaDungeon", true, operation.area_dungeon) ||
        operation.area_dungeon.size() != 25U)
        return Result<Operation>::failure(invalid("pokedex area records are invalid"));
    auto catalog_output = decode_named_file_output(outputs, "catalog");
    auto provenance_output = decode_named_file_output(outputs, "provenance");
    auto marker_output = decode_named_file_output(outputs, "marker");
    if (!catalog_output || !provenance_output || !marker_output ||
        catalog_output.value().path == provenance_output.value().path ||
        catalog_output.value().path == marker_output.value().path ||
        provenance_output.value().path == marker_output.value().path)
        return Result<Operation>::failure(invalid("pokedex data outputs are invalid"));
    operation.catalog_output = std::move(catalog_output).value();
    operation.provenance_output = std::move(provenance_output).value();
    operation.marker_output = std::move(marker_output).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_phonebook(const InputValue& sources, const InputValue& parameters,
                                   const InputValue& outputs) {
    if (!exact_fields(sources, {"source"}) || !empty_record(outputs) ||
        !exact_fields(parameters, {"recordBytes"}))
        return Result<Operation>::failure(invalid("phonebook inputs or parameters are invalid"));
    PhonebookOperation operation;
    if (!input_u32(field(parameters.as_table(), "recordBytes"), operation.record_bytes) ||
        operation.record_bytes == 0U || operation.record_bytes > 4096U)
        return Result<Operation>::failure(invalid("phonebook record size is invalid"));
    auto source = decode_raster_source(*field(sources.as_table(), "source"));
    if (!source)
        return Result<Operation>::failure(source.error());
    operation.source = std::move(source).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_overlay_words(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(outputs) ||
        !optional_fields(
            parameters,
            {"cpu", "overlayId", "address", "count", "pointerTableAddress", "pointerIndex"},
            {"cpu", "overlayId", "count"}))
        return Result<Operation>::failure(
            invalid("overlay-words inputs or parameters are invalid"));
    OverlayWordsOperation operation;
    const bool has_pointer_table = field(parameters.as_table(), "pointerTableAddress") != nullptr;
    const bool has_pointer_index = field(parameters.as_table(), "pointerIndex") != nullptr;
    const bool has_address = field(parameters.as_table(), "address") != nullptr;
    if (has_pointer_table != has_pointer_index || has_pointer_table == has_address)
        return Result<Operation>::failure(invalid("overlay-words parameters are invalid"));
    if (!input_string(field(parameters.as_table(), "cpu"), operation.cpu) ||
        (operation.cpu != "arm9" && operation.cpu != "arm7") ||
        !input_u32(field(parameters.as_table(), "overlayId"), operation.overlay_id) ||
        !input_u32(field(parameters.as_table(), "count"), operation.count) ||
        operation.count == 0U || operation.count > 4096U ||
        (has_address && !input_u32(field(parameters.as_table(), "address"), operation.address)) ||
        (has_pointer_table && (!input_u32(field(parameters.as_table(), "pointerTableAddress"),
                                          operation.pointer_table_address.emplace()) ||
                               !input_u32(field(parameters.as_table(), "pointerIndex"),
                                          operation.pointer_index.emplace()))))
        return Result<Operation>::failure(invalid("overlay-words parameters are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_field_font(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    if (!exact_fields(sources, {"font"}) ||
        !exact_fields(parameters, {"archive", "fontId", "glyphMemberId", "focusIndicatorMemberId",
                                   "paletteMemberId", "atlasGlyphsPerRow", "focusFrameWidth",
                                   "focusFrameHeight", "focusFrameCount", "colorVariantCount",
                                   "foregroundPaletteIndex", "shadowPaletteIndex",
                                   "focusPaletteSlots", "glyphs"}) ||
        !exact_fields(outputs, {"atlas", "maskAtlas", "focusIndicators"}))
        return Result<Operation>::failure(invalid("field-font profile is invalid"));
    FieldFontOperation operation{};
    const InputValue* archive = field(parameters.as_table(), "archive");
    if (!input_source_path(field(sources.as_table(), "font"), operation.archive_path) ||
        archive == nullptr || !exact_fields(*archive, {"symbol", "alias", "narcId"}) ||
        !input_string(field(archive->as_table(), "symbol"), operation.archive_symbol) ||
        !input_string(field(archive->as_table(), "alias"), operation.archive_alias) ||
        operation.archive_alias != "font" ||
        !input_u32(field(archive->as_table(), "narcId"), operation.archive_narc_id) ||
        !input_u32(field(parameters.as_table(), "fontId"), operation.font_id) ||
        !input_u32(field(parameters.as_table(), "glyphMemberId"), operation.member_id) ||
        !input_u32(field(parameters.as_table(), "focusIndicatorMemberId"),
                   operation.focus_indicator_member_id) ||
        !input_u32(field(parameters.as_table(), "paletteMemberId"), operation.palette_member_id) ||
        !input_u32(field(parameters.as_table(), "atlasGlyphsPerRow"),
                   operation.atlas_glyphs_per_row) ||
        operation.atlas_glyphs_per_row == 0U || operation.atlas_glyphs_per_row > 0x1000U ||
        !input_u32(field(parameters.as_table(), "focusFrameWidth"), operation.focus_frame_width) ||
        operation.focus_frame_width == 0U || operation.focus_frame_width > 4096U ||
        operation.focus_frame_width % 8U != 0U ||
        !input_u32(field(parameters.as_table(), "focusFrameHeight"),
                   operation.focus_frame_height) ||
        operation.focus_frame_height == 0U || operation.focus_frame_height > 4096U ||
        operation.focus_frame_height % 8U != 0U ||
        !input_u32(field(parameters.as_table(), "focusFrameCount"), operation.focus_frame_count) ||
        operation.focus_frame_count == 0U || operation.focus_frame_count > 4096U ||
        !input_u32(field(parameters.as_table(), "colorVariantCount"),
                   operation.color_variant_count) ||
        operation.color_variant_count == 0U ||
        !input_u32(field(parameters.as_table(), "foregroundPaletteIndex"),
                   operation.foreground_palette_index) ||
        !input_u32(field(parameters.as_table(), "shadowPaletteIndex"),
                   operation.shadow_palette_index))
        return Result<Operation>::failure(invalid("field-font source parameters are invalid"));
    std::vector<const InputValue*> glyphs;
    if (!input_array(field(parameters.as_table(), "glyphs"), glyphs) || glyphs.empty())
        return Result<Operation>::failure(invalid("field-font charmap is invalid"));
    for (const InputValue* value : glyphs) {
        std::uint32_t code = 0;
        std::string text;
        if (!exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "value"), text) ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<Operation>::failure(invalid("field-font charmap record is invalid"));
        operation.glyphs.push_back(
            FieldFontGlyph{static_cast<std::uint16_t>(code), std::move(text)});
    }
    std::vector<const InputValue*> focus_slots;
    if (!input_array(field(parameters.as_table(), "focusPaletteSlots"), focus_slots) ||
        focus_slots.empty())
        return Result<Operation>::failure(invalid("field-font focus palette slots are invalid"));
    std::set<std::uint32_t> seen_slots;
    for (const InputValue* value : focus_slots) {
        std::uint32_t slot = 0;
        if (!input_u32(value, slot) || slot == 0U || slot > 15U || !seen_slots.insert(slot).second)
            return Result<Operation>::failure(
                invalid("field-font focus palette slots are invalid"));
        operation.focus_palette_slots.push_back(slot);
    }
    const auto read_file = [&](std::string_view role, FileOutput& destination) {
        const InputValue* value = field(outputs.as_table(), role);
        if (value == nullptr || !exact_fields(*value, {"kind", "path"}))
            return false;
        const InputValue* kind = field(value->as_table(), "kind");
        const InputValue* path = field(value->as_table(), "path");
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
            path == nullptr || !path->is_string() || !valid_generated_file_path(path->as_string()))
            return false;
        destination.path = path->as_string();
        return true;
    };
    if (!read_file("atlas", operation.atlas) || !read_file("maskAtlas", operation.mask_atlas) ||
        !read_file("focusIndicators", operation.focus_indicators))
        return Result<Operation>::failure(invalid("field-font output bindings are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_message_bank(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    if (!exact_fields(sources, {"archive"}) ||
        !exact_fields(parameters, {"charmapVersion", "charmap"}) ||
        !exact_fields(outputs, {"bank"}))
        return Result<Operation>::failure(invalid("message-bank profile is invalid"));
    FieldMessageBankOperation operation{};
    if (!input_source_path(field(sources.as_table(), "archive"), operation.archive_path) ||
        !input_string(field(parameters.as_table(), "charmapVersion"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<Operation>::failure(
            invalid("message-bank source or charmap version is invalid"));
    const InputValue* charmap = field(parameters.as_table(), "charmap");
    std::uint32_t schema = 0;
    if (charmap == nullptr || !exact_fields(*charmap, {"schema", "glyphs", "controlNames"}) ||
        !input_u32(field(charmap->as_table(), "schema"), schema) || schema != 1U)
        return Result<Operation>::failure(invalid("message-bank charmap is invalid"));
    std::vector<const InputValue*> glyphs;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyphs) || glyphs.empty())
        return Result<Operation>::failure(invalid("message-bank glyph table is invalid"));
    for (const InputValue* value : glyphs) {
        std::uint32_t code = 0;
        std::string text;
        if (!exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "value"), text) || text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<Operation>::failure(invalid("message-bank glyph record is invalid"));
        operation.glyphs.push_back(
            FieldMessageGlyph{static_cast<std::uint16_t>(code), std::move(text)});
    }
    std::vector<const InputValue*> control_names;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_names) ||
        control_names.empty())
        return Result<Operation>::failure(invalid("message-bank control-name table is invalid"));
    for (const InputValue* value : control_names) {
        std::uint32_t code = 0;
        std::string name_value;
        if (!exact_fields(*value, {"id", "value"}) ||
            !input_u32(field(value->as_table(), "id"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "value"), name_value) || name_value.empty() ||
            (!operation.control_names.empty() && operation.control_names.back().code >= code))
            return Result<Operation>::failure(
                invalid("message-bank control-name record is invalid"));
        operation.control_names.push_back(
            FieldMessageControlName{static_cast<std::uint16_t>(code), std::move(name_value)});
    }
    const InputValue* bank_binding = field(outputs.as_table(), "bank");
    const InputValue* kind = bank_binding == nullptr || !bank_binding->is_table()
                                 ? nullptr
                                 : field(bank_binding->as_table(), "kind");
    if (kind == nullptr || !kind->is_string())
        return Result<Operation>::failure(invalid("message-bank output binding is invalid"));
    if (kind->as_string() == "file") {
        std::string path;
        if (!exact_fields(*bank_binding, {"kind", "path"}) ||
            !input_string(field(bank_binding->as_table(), "path"), path) ||
            !valid_generated_file_path(path))
            return Result<Operation>::failure(invalid("message-bank file output is invalid"));
        operation.bank_output = FileOutput{std::move(path)};
    } else if (kind->as_string() == "id") {
        std::string directory;
        std::string suffix;
        std::uint32_t min_digits = 0;
        if (!exact_fields(*bank_binding, {"kind", "directory", "suffix", "minDigits"}) ||
            !input_string(field(bank_binding->as_table(), "directory"), directory) ||
            !input_string(field(bank_binding->as_table(), "suffix"), suffix) ||
            !input_u32(field(bank_binding->as_table(), "minDigits"), min_digits) ||
            min_digits > 10U || !valid_generated_file_path(directory + "0" + suffix))
            return Result<Operation>::failure(invalid("message-bank ID output is invalid"));
        operation.bank_output = IdOutput{
            std::move(directory), std::move(suffix), static_cast<std::uint8_t>(min_digits), 0, {}};
    } else {
        return Result<Operation>::failure(invalid("message-bank output kind is unsupported"));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}
Result<Operation> decode_mon_footprint_atlas(const InputValue& sources,
                                             const InputValue& parameters,
                                             const InputValue& outputs) {
    auto output = decode_output(outputs, "image");
    if (!output || !exact_fields(sources, {"footprints"}) ||
        !exact_fields(parameters, {"cols", "memberBase"}))
        return Result<Operation>::failure(invalid("mon footprint-atlas profile is invalid"));
    MonFootprintAtlasOperation operation;
    operation.output = std::move(output).value();
    if (!input_source_path(field(sources.as_table(), "footprints"), operation.footprints_path) ||
        operation.footprints_path.empty() ||
        !input_u32(field(parameters.as_table(), "cols"), operation.cols) || operation.cols == 0U ||
        operation.cols > 4096U ||
        !input_u32(field(parameters.as_table(), "memberBase"), operation.member_base))
        return Result<Operation>::failure(invalid("mon footprint-atlas inputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<OperationSelector> validate_message_bank_selector(const InputValue& selector) {
    MessageBankSelector selected{};
    if (!exact_fields(selector, {"bankId"}) ||
        !input_u32(field(selector.as_table(), "bankId"), selected.bank_id))
        return Result<OperationSelector>::failure(invalid("message-bank selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}
Result<std::monostate> validate_pokedex_data_result(const PokedexDataOperation& pokedex_operation,
                                                    const OperationResult& result) {
    const auto* pokedex_result = std::get_if<PokedexResult>(&result);
    bool valid =
        pokedex_result != nullptr && !pokedex_result->native_language.empty() &&
        !pokedex_result->species_order.empty() && pokedex_result->species_order.size() <= 4096U &&
        pokedex_result->region_bounds.size() == 2U &&
        pokedex_result->back_y_offset.size() <= 16384U &&
        std::holds_alternative<LiteralValue::TableOwner>(pokedex_result->text_bindings.value);
    if (valid) {
        std::set<std::string> regions;
        for (const PokedexRegionBoundsResult& bounds : pokedex_result->region_bounds) {
            if ((bounds.region != "johto" && bounds.region != "kanto") ||
                !regions.insert(bounds.region).second)
                valid = false;
        }
        std::set<std::string> species_seen;
        for (const std::string& key : pokedex_result->species_order) {
            if (key.empty() || !species_seen.insert(key).second)
                valid = false;
        }
        (void)pokedex_operation;
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("pokedex result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate>
validate_mon_footprint_atlas_result(const MonFootprintAtlasOperation& atlas_operation,
                                    const OperationResult& result) {
    const auto* atlas_result = std::get_if<MonFootprintAtlasResult>(&result);
    const bool valid = atlas_result != nullptr &&
                       atlas_result->path == atlas_operation.output.path &&
                       atlas_result->width > 0U && atlas_result->width <= 65536U &&
                       atlas_result->height > 0U && atlas_result->height <= 65536U;
    if (!valid)
        return Result<std::monostate>::failure(invalid("mon footprint-atlas result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate>
validate_message_entries_result(const MessageEntriesOperation& messages_operation,
                                const OperationResult& result) {
    const auto* messages_result = std::get_if<MessageEntriesResult>(&result);
    bool valid = messages_result != nullptr;
    if (valid) {
        if (messages_operation.bank_mode) {
            valid =
                messages_result->bank_sha1.size() == 40U &&
                std::all_of(messages_result->bank_sha1.begin(), messages_result->bank_sha1.end(),
                            [](unsigned char character) {
                                return (character >= '0' && character <= '9') ||
                                       (character >= 'a' && character <= 'f');
                            }) &&
                messages_result->bank_size > 0U &&
                messages_result->bank_entry_count == messages_result->entries.size();
        } else {
            valid = messages_result->bank_sha1.empty() && messages_result->bank_size == 0U &&
                    messages_result->bank_entry_count == 0U;
        }
    }
    if (valid && !messages_operation.message_ids.empty()) {
        valid = messages_result->entries.size() == messages_operation.message_ids.size();
        if (valid) {
            for (std::size_t index = 0; index < messages_result->entries.size(); ++index) {
                if (messages_result->entries[index].id != messages_operation.message_ids[index])
                    valid = false;
            }
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("message-entries result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_field_font_result(const FieldFontOperation& font_operation,
                                                  const OperationResult& result) {
    const auto* font_result = std::get_if<FieldFontResult>(&result);
    bool valid = font_result != nullptr && font_result->font_id == font_operation.font_id &&
                 font_result->member_id == font_operation.member_id &&
                 font_result->atlas_path == font_operation.atlas.path &&
                 font_result->mask_atlas_path == font_operation.mask_atlas.path &&
                 font_result->focus_indicators_path == font_operation.focus_indicators.path &&
                 font_result->glyph_count > 0U &&
                 font_result->glyphs.size() == font_result->glyph_count + 1U &&
                 font_result->palette.size() >= 16U && font_result->atlas_base_height > 0U &&
                 font_result->atlas_height ==
                     font_result->atlas_base_height * font_operation.color_variant_count &&
                 font_result->glyphs_per_row == font_operation.atlas_glyphs_per_row;
    if (valid) {
        std::set<std::uint32_t> codes;
        for (const FieldFontGlyphResult& glyph : font_result->glyphs) {
            if (!codes.insert(glyph.code).second)
                valid = false;
        }
        std::set<std::string> texts;
        for (const FieldFontCharmapResult& entry : font_result->charmap) {
            if (entry.text.empty() || !texts.insert(entry.text).second)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("field-font result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_source_facts_result(const SourceFactsOperation& facts_operation,
                                                    const OperationResult& result) {
    const auto* facts_result = std::get_if<SourceFactsResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    bool valid = facts_result != nullptr &&
                 facts_result->facts.size() == facts_operation.selections.size() &&
                 std::all_of(facts_result->facts.begin(), facts_result->facts.end(),
                             [&](const SourceFactResult& fact) { return sha1_valid(fact.sha1); });
    if (valid) {
        for (std::size_t index = 0; index < facts_result->facts.size(); ++index) {
            if (facts_result->facts[index].role != facts_operation.selections[index].role)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("source-facts result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_overlay_words_result(const OverlayWordsOperation& overlay_operation,
                                                     const OperationResult& result) {
    const auto* overlay_result = std::get_if<OverlayWordsResult>(&result);
    if (overlay_result == nullptr || overlay_result->words.size() != overlay_operation.count)
        return Result<std::monostate>::failure(invalid("overlay words result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_phonebook_result(const OperationResult& result) {
    const auto* phonebook_result = std::get_if<PhonebookResult>(&result);
    const bool valid =
        phonebook_result != nullptr &&
        std::all_of(phonebook_result->records.begin(), phonebook_result->records.end(),
                    [](const PhonebookRecordResult& record) {
                        return record.id <= 255U && record.entry_type <= 255U &&
                               record.trainer_class <= 255U && record.trainer_id <= 65535U &&
                               record.map_id <= 65535U && record.gift <= 65535U &&
                               record.phone_script_if_local <= 65535U &&
                               record.greeting_msg_set <= 255U && record.rematch_weekday <= 255U &&
                               record.rematch_time_of_day <= 255U &&
                               record.random_call_group <= 255U &&
                               std::all_of(record.sort_weights.begin(), record.sort_weights.end(),
                                           [](std::uint32_t weight) { return weight <= 255U; });
                    });
    if (!valid)
        return Result<std::monostate>::failure(invalid("phonebook result is invalid"));
    return Result<std::monostate>::success();
}
Result<std::monostate> validate_message_bank_selected_result(const OperationSelector& selector,
                                                             const OperationResult& result) {
    if (!std::holds_alternative<MessageBankSelector>(selector) ||
        !std::holds_alternative<std::monostate>(result))
        return Result<std::monostate>::failure(
            invalid("message-bank result does not match its selector"));
    return Result<std::monostate>::success();
}
Result<std::monostate>
validate_pokedex_data_result_paths(const OperationResult&,
                                   const std::vector<std::string>& output_paths) {
    if (output_paths.size() != 3U)
        return Result<std::monostate>::failure(invalid("pokedex output paths are invalid"));
    std::set<std::string> seen;
    for (const std::string& path : output_paths) {
        if (!valid_generated_file_path(path) || !seen.insert(path).second)
            return Result<std::monostate>::failure(invalid("pokedex output paths are invalid"));
    }
    return Result<std::monostate>::success();
}
Result<std::monostate>
validate_mon_footprint_atlas_result_paths(const OperationResult& result,
                                          const std::vector<std::string>& output_paths) {
    const auto* atlas_result = std::get_if<MonFootprintAtlasResult>(&result);
    return output_paths.size() == 1U && output_paths.front() == atlas_result->path &&
                   valid_generated_file_path(atlas_result->path)
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("mon footprint-atlas output paths are invalid"));
}
Result<std::monostate>
validate_message_entries_result_paths(const OperationResult&,
                                      const std::vector<std::string>& output_paths) {
    return (output_paths.empty() ||
            (output_paths.size() == 1U && valid_generated_file_path(output_paths.front())))
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("message-entries publishes no files"));
}
Result<std::monostate>
validate_field_font_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths) {
    const auto* font_result = std::get_if<FieldFontResult>(&result);
    const std::set<std::string> expected{font_result->atlas_path, font_result->mask_atlas_path,
                                         font_result->focus_indicators_path};
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == expected && output_paths.size() == expected.size() &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("field-font output paths are invalid"));
}
Result<std::monostate>
validate_phonebook_result_paths(const OperationResult&,
                                const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("phonebook publishes no files"));
}
Result<std::monostate>
validate_overlay_words_result_paths(const OperationResult&,
                                    const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("overlay-words publishes no files"));
}
Result<std::monostate>
validate_source_facts_result_paths(const OperationResult&,
                                   const std::vector<std::string>& output_paths) {
    return output_paths.empty()
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("source-facts publishes no files"));
}

static Result<std::vector<messages::LabeledMessage>> decode_message_entries_labeled(
    const MessageEntriesOperation& entries_operation, const OperationExecutionContext& context,
    const std::vector<messages::Glyph>& glyphs, const std::vector<messages::TextControl>& controls,
    std::optional<std::vector<std::byte>>& bank_member) {
    Result<std::vector<messages::LabeledMessage>> labeled{
        Result<std::vector<messages::LabeledMessage>>::failure(
            invalid("message-entries input is unavailable"))};
    if (entries_operation.asset_ref) {
        std::vector<AssetRef> asset_refs;
        collect_asset_refs(context.operation, asset_refs);
        auto refs_valid = validate_asset_refs(asset_refs, context.depends);
        if (!refs_valid)
            return Result<std::vector<messages::LabeledMessage>>::failure(refs_valid.error());
        const auto& asset_ref = *entries_operation.asset_ref;
        auto body =
            resolve_asset_ref(context.dependency_artifacts,
                              AssetRef{{asset_ref.family, asset_ref.selector}, asset_ref.path});
        if (!body)
            return Result<std::vector<messages::LabeledMessage>>::failure(body.error());
        labeled = messages::decode_g4msg_entries(body.value()->bytes(), controls);
    } else {
        if (!entries_operation.archive)
            return Result<std::vector<messages::LabeledMessage>>::failure(
                invalid("message-entries archive source is missing"));
        const RasterSourceInput& archive_input = *entries_operation.archive;
        auto archive_bytes =
            resolve_raster_source(archive_input, context.source_owner, context.accounting);
        if (!archive_bytes)
            return Result<std::vector<messages::LabeledMessage>>::failure(archive_bytes.error());
        const auto& rom_source = archive_input.rom_source;
        const bool member_selected = rom_source && rom_source->member_id.has_value();
        if (member_selected) {
            const auto member_bytes = archive_bytes.value()->bytes();
            bank_member = std::vector<std::byte>(member_bytes.begin(), member_bytes.end());
            labeled =
                messages::decode_labeled_bank(archive_bytes.value()->bytes(), glyphs, controls);
        } else if (context.source_owner != nullptr && rom_source &&
                   rom_source->lz10_mode == Lz10Mode::none) {
            if (!entries_operation.bank_id)
                return Result<std::vector<messages::LabeledMessage>>::failure(
                    invalid("message-entries bank id is out of range"));
            auto member = narc_member_view(context.source_owner, rom_source->path,
                                           *entries_operation.bank_id);
            if (!member)
                return Result<std::vector<messages::LabeledMessage>>::failure(member.error());
            if (entries_operation.bank_mode)
                bank_member = std::vector<std::byte>(member.value().begin(), member.value().end());
            labeled = messages::decode_labeled_bank(member.value(), glyphs, controls);
        } else {
            auto members = parse_narc_members(archive_bytes.value()->bytes());
            if (!members)
                return Result<std::vector<messages::LabeledMessage>>::failure(members.error());
            if (!entries_operation.bank_id || *entries_operation.bank_id >= members.value().size())
                return Result<std::vector<messages::LabeledMessage>>::failure(
                    invalid("message-entries bank id is out of range"));
            bank_member = members.value()[*entries_operation.bank_id];
            labeled = messages::decode_labeled_bank(members.value()[*entries_operation.bank_id],
                                                    glyphs, controls);
        }
    }
    return labeled;
}

static Result<MessageEntriesResult>
build_message_entries_result(const MessageEntriesOperation& entries_operation,
                             const std::vector<messages::LabeledMessage>& labeled,
                             const std::vector<messages::Glyph>& glyphs,
                             const std::optional<std::vector<std::byte>>& bank_member) {
    MessageEntriesResult entries_result;
    // Build the glyph lookup once for the whole bank; tokenize_words is
    // then called per selected message without rebuilding it.
    std::map<std::uint16_t, std::string> glyph_map;
    if (entries_operation.bank_mode) {
        for (const messages::Glyph& glyph : glyphs)
            glyph_map[glyph.code] = glyph.text;
    }
    std::vector<std::uint32_t> selected_ids = entries_operation.message_ids;
    if (selected_ids.empty())
        for (std::size_t index = 0; index < labeled.size(); ++index)
            selected_ids.push_back(static_cast<std::uint32_t>(index));
    for (const std::uint32_t message_id : selected_ids) {
        if (message_id >= labeled.size())
            return Result<MessageEntriesResult>::failure(
                invalid("message-entries message id is out of range"));
        const messages::LabeledMessage& message = labeled[message_id];
        MessageEntryResult entry{message_id, message.text, message.words, false, {}};
        if (entries_operation.bank_mode) {
            auto tokens = messages::tokenize_words(message.units, glyph_map);
            if (!tokens)
                return Result<MessageEntriesResult>::failure(tokens.error());
            entry.has_token_records = true;
            entry.token_records = std::move(tokens).value();
        }
        entries_result.entries.push_back(std::move(entry));
    }
    if (entries_operation.bank_mode) {
        if (!bank_member)
            return Result<MessageEntriesResult>::failure(
                invalid("message-entries bank mode requires an archive bank"));
        entries_result.bank_sha1 = codec::sha1_hex(std::span<const std::byte>(*bank_member));
        entries_result.bank_size = static_cast<std::uint32_t>(bank_member->size());
        entries_result.bank_entry_count = static_cast<std::uint32_t>(labeled.size());
    }
    return Result<MessageEntriesResult>::success(std::move(entries_result));
}

Result<PreparedArtifact> execute_message_entries(const MessageEntriesOperation& entries_operation,
                                                 OperationExecutionContext context) {
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(entries_operation.glyphs.size());
    for (const FieldMessageGlyph& glyph : entries_operation.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    std::vector<messages::TextControl> controls;
    controls.reserve(entries_operation.control_names.size());
    for (const FieldMessageControlName& control : entries_operation.control_names)
        controls.push_back(messages::TextControl{control.code, control.name});
    std::optional<std::vector<std::byte>> bank_member;
    auto labeled =
        decode_message_entries_labeled(entries_operation, context, glyphs, controls, bank_member);
    if (!labeled)
        return Result<PreparedArtifact>::failure(labeled.error());
    auto entries_result =
        build_message_entries_result(entries_operation, labeled.value(), glyphs, bank_member);
    if (!entries_result)
        return Result<PreparedArtifact>::failure(entries_result.error());
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> published_paths;
    if (entries_operation.resources_output) {
        std::vector<LiteralValue> records;
        for (const MessageEntryResult& entry : entries_result.value().entries) {
            auto table = std::make_shared<LiteralValue::Table>();
            table->entries.push_back({LiteralKey{std::string("tokens")}, entry.token_records});
            records.push_back(LiteralValue{LiteralValue::TableOwner(std::move(table))});
        }
        auto payload_table = std::make_shared<LiteralValue::Table>();
        payload_table->entries.push_back(
            {LiteralKey{std::string("format")}, LiteralValue{std::string("HGSS_MSG_BANK")}});
        auto records_table = std::make_shared<LiteralValue::Table>();
        for (std::size_t index = 0; index < records.size(); ++index)
            records_table->entries.push_back(
                {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(records[index])});
        payload_table->entries.push_back(
            {LiteralKey{std::string("records")},
             LiteralValue{LiteralValue::TableOwner(std::move(records_table))}});
        auto encoded = codec::encode_lua_data(
            LiteralValue{LiteralValue::TableOwner(std::move(payload_table))});
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        auto buffer = make_buffer(encoded.value(), context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        if (!entries_operation.resource_key)
            return Result<PreparedArtifact>::failure(
                invalid("message-entries resource key is missing"));
        std::string path = entries_operation.resources_output->directory +
                           *entries_operation.resource_key +
                           entries_operation.resources_output->suffix;
        published_paths.push_back(path);
        outputs.push_back(PreparedOutput{std::move(path), std::move(blob).value()});
    }
    OperationResult result{std::move(entries_result).value()};
    auto valid_paths = validate_operation_result_paths(result, published_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}
static Result<std::monostate> apply_source_fact_file_id(const OperationExecutionContext& context,
                                                        const SourceFactSelection& selection,
                                                        std::span<const std::byte> stored,
                                                        SourceFactResult& fact) {
    if (selection.source.rom_source && !selection.source.rom_source->member_id) {
        auto file_id =
            rom::file_id_for_path(context.source_owner, selection.source.rom_source->path);
        if (!file_id)
            return Result<std::monostate>::failure(file_id.error());
        fact.file_id = file_id.value();
        const codec::Reader header(stored);
        const auto magic = header.ascii(0, 4);
        if (magic && magic.value() == "NARC") {
            const auto block_count = header.u16le(14);
            if (!block_count)
                return Result<std::monostate>::failure(
                    invalid("source-facts archive header is invalid"));
            std::size_t cursor = 16;
            for (std::uint32_t block = 0; block < block_count.value(); ++block) {
                if (cursor + 8U > stored.size())
                    return Result<std::monostate>::failure(
                        invalid("source-facts archive blocks are missing"));
                const auto block_magic = header.ascii(cursor, 4);
                const auto block_size = header.u32le(cursor + 4U);
                if (!block_magic || !block_size || block_size.value() < 8U ||
                    cursor + block_size.value() > stored.size())
                    return Result<std::monostate>::failure(
                        invalid("source-facts archive blocks are truncated"));
                if (block_magic.value() == "BTAF") {
                    const auto count = header.u16le(cursor + 8U);
                    if (!count)
                        return Result<std::monostate>::failure(
                            invalid("source-facts archive header is invalid"));
                    fact.member_count = count.value();
                }
                cursor += block_size.value();
            }
        }
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_source_facts(const SourceFactsOperation& facts_operation,
                                              OperationExecutionContext context) {
    SourceFactsResult facts_result;
    facts_result.facts.reserve(facts_operation.selections.size());
    std::uint32_t returned_value_bytes = 0U;
    for (const SourceFactSelection& selection : facts_operation.selections) {
        auto bytes =
            resolve_raster_source(selection.source, context.source_owner, context.accounting);
        if (!bytes) {
            // Only an absent member counts as optional; every other
            // failure (corrupt stream, unavailable source, allocation)
            // propagates instead of being recorded as a ROM fact.
            if (!selection.optional_values || bytes.error().code != ErrorCode::out_of_range)
                return Result<PreparedArtifact>::failure(bytes.error());
            facts_result.facts.push_back(SourceFactResult{
                selection.role, codec::sha1_hex(std::span<const std::byte>{}), 0U, std::nullopt});
            continue;
        }
        const auto stored = bytes.value()->bytes();
        SourceFactResult fact{selection.role, codec::sha1_hex(stored),
                              static_cast<std::uint32_t>(stored.size()), std::nullopt};
        if (selection.values) {
            returned_value_bytes += static_cast<std::uint32_t>(stored.size());
            if (returned_value_bytes > facts_operation.max_value_bytes)
                return Result<PreparedArtifact>::failure(
                    invalid("source-facts value bytes exceed the context.operation cap"));
            fact.values = std::vector<std::uint8_t>(
                static_cast<const std::uint8_t*>(static_cast<const void*>(stored.data())),
                static_cast<const std::uint8_t*>(static_cast<const void*>(stored.data())) +
                    stored.size());
        }
        if (auto step = apply_source_fact_file_id(context, selection, stored, fact); !step)
            return Result<PreparedArtifact>::failure(step.error());
        facts_result.facts.push_back(std::move(fact));
    }
    OperationResult result{std::move(facts_result)};
    auto valid_paths = validate_operation_result_paths(result, {});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}
Result<PreparedArtifact> execute_overlay_words(const OverlayWordsOperation& overlay_operation,
                                               OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("overlay-words requires a verified ROM"));
    auto info = rom::overlay_info(context.source_owner, overlay_operation.cpu,
                                  overlay_operation.overlay_id);
    if (!info)
        return Result<PreparedArtifact>::failure(info.error());
    auto bytes = rom::read_overlay(context.source_owner, overlay_operation.cpu,
                                   overlay_operation.overlay_id, context.accounting);
    if (!bytes)
        return Result<PreparedArtifact>::failure(bytes.error());
    const auto payload = bytes.value()->bytes();
    const std::uint32_t ram_address = info.value().record.ram_address;
    const std::uint64_t table_bytes = static_cast<std::uint64_t>(overlay_operation.count) * 2U;
    std::uint32_t address = overlay_operation.address;
    if (overlay_operation.pointer_table_address) {
        if (!overlay_operation.pointer_index)
            return Result<PreparedArtifact>::failure(
                invalid("overlay-words table lies outside its overlay"));
        if (*overlay_operation.pointer_table_address < ram_address)
            return Result<PreparedArtifact>::failure(
                invalid("overlay-words table lies outside its overlay"));
        const std::uint64_t pointer_offset =
            static_cast<std::uint64_t>(*overlay_operation.pointer_table_address - ram_address) +
            static_cast<std::uint64_t>(*overlay_operation.pointer_index) * 4U;
        if (pointer_offset + 4U > payload.size())
            return Result<PreparedArtifact>::failure(
                invalid("overlay-words table lies outside its overlay"));
        address = static_cast<std::uint32_t>(
            std::to_integer<unsigned>(payload[pointer_offset]) |
            (std::to_integer<unsigned>(payload[pointer_offset + 1U]) << 8U) |
            (std::to_integer<unsigned>(payload[pointer_offset + 2U]) << 16U) |
            (std::to_integer<unsigned>(payload[pointer_offset + 3U]) << 24U));
    }
    if (address < ram_address)
        return Result<PreparedArtifact>::failure(
            invalid("overlay-words table lies outside its overlay"));
    const std::uint64_t offset = address - ram_address;
    if (offset > payload.size() || table_bytes > payload.size() - offset)
        return Result<PreparedArtifact>::failure(
            invalid("overlay-words table lies outside its overlay"));
    const codec::Reader reader(payload);
    OverlayWordsResult overlay_result;
    overlay_result.words.reserve(overlay_operation.count);
    for (std::uint32_t index = 0; index < overlay_operation.count; ++index) {
        const auto word =
            reader.u16le(static_cast<std::size_t>(offset) + static_cast<std::size_t>(index) * 2U);
        if (!word)
            return Result<PreparedArtifact>::failure(
                invalid("overlay-words table lies outside its overlay"));
        overlay_result.words.push_back(word.value());
    }
    OperationResult result{std::move(overlay_result)};
    auto valid_paths = validate_operation_result_paths(result, {});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}
Result<PreparedArtifact> execute_phonebook(const PhonebookOperation& phonebook_operation,
                                           OperationExecutionContext context) {
    auto bytes =
        resolve_raster_source(phonebook_operation.source, context.source_owner, context.accounting);
    if (!bytes)
        return Result<PreparedArtifact>::failure(bytes.error());
    const auto payload = bytes.value()->bytes();
    if (payload.size() < 4U)
        return Result<PreparedArtifact>::failure(
            invalid("phonebook payload is shorter than its count"));
    const codec::Reader reader(payload);
    const auto count = reader.u32le(0);
    if (!count)
        return Result<PreparedArtifact>::failure(
            invalid("phonebook count does not match its payload length"));
    const std::uint64_t expected =
        4ULL + static_cast<std::uint64_t>(count.value()) * phonebook_operation.record_bytes;
    if (expected != payload.size() || phonebook_operation.record_bytes < 20U)
        return Result<PreparedArtifact>::failure(
            invalid("phonebook count does not match its payload length"));
    PhonebookResult phonebook_result;
    phonebook_result.records.reserve(count.value());
    const std::size_t stride = phonebook_operation.record_bytes;
    for (std::uint32_t index = 0; index < count.value(); ++index) {
        const std::size_t base = 4U + static_cast<std::size_t>(index) * stride;
        const auto byte_at = [&payload, base](std::size_t offset) {
            return std::to_integer<std::uint32_t>(payload[base + offset]);
        };
        const auto word_at = [&reader, base](std::size_t offset) {
            const auto value = reader.u16le(base + offset);
            return value ? value.value() : 0U;
        };
        PhonebookRecordResult record;
        record.id = byte_at(0);
        record.entry_type = byte_at(1);
        record.trainer_class = byte_at(3);
        record.trainer_id = word_at(4);
        record.map_id = word_at(6);
        record.gift = word_at(8);
        record.phone_script_if_local = word_at(10);
        record.greeting_msg_set = byte_at(12);
        record.rematch_weekday = byte_at(13);
        record.rematch_time_of_day = byte_at(14);
        record.random_call_group = byte_at(15);
        record.sort_weights = {byte_at(16), byte_at(17), byte_at(18), byte_at(19)};
        phonebook_result.records.push_back(record);
    }
    OperationResult result{std::move(phonebook_result)};
    auto valid_paths = validate_operation_result_paths(result, {});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}
Result<PreparedArtifact>
execute_mon_footprint_atlas(const MonFootprintAtlasOperation& atlas_operation,
                            OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon footprint-atlas requires a verified ROM"));
    const auto pokedex_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"pokedex-data", ""});
    if (!pokedex_dependency)
        return Result<PreparedArtifact>::failure(pokedex_dependency.error());
    const auto* pokedex = std::get_if<PokedexResult>(pokedex_dependency.value()->result.get());
    const auto catalog_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"mon-catalog", ""});
    if (!catalog_dependency)
        return Result<PreparedArtifact>::failure(catalog_dependency.error());
    const auto* catalog = std::get_if<MonCatalogResult>(catalog_dependency.value()->result.get());
    if (pokedex == nullptr || catalog == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon footprint-atlas requires its typed dex and catalog dependencies"));
    std::map<std::string, std::uint32_t> native_by_key;
    for (const auto& record : catalog->species) {
        if (!native_by_key.emplace(record.key, record.native_id).second)
            return Result<PreparedArtifact>::failure(
                invalid("mon footprint-atlas catalog repeats a species identity"));
    }
    std::vector<std::uint32_t> ordered;
    ordered.reserve(pokedex->species_order.size());
    for (const std::string& key : pokedex->species_order) {
        const auto found = native_by_key.find(key);
        if (found == native_by_key.end())
            return Result<PreparedArtifact>::failure(
                invalid("mon footprint-atlas dex order names an unknown species"));
        ordered.push_back(found->second);
    }
    auto directory = rom::inspect_narc(context.source_owner, atlas_operation.footprints_path);
    if (!directory)
        return Result<PreparedArtifact>::failure(directory.error());
    const footprint_atlas::MemberView member_at = [&context,
                                                   &atlas_operation](std::uint32_t member_id) {
        return narc_member_view(context.source_owner, atlas_operation.footprints_path, member_id);
    };
    auto image = footprint_atlas::render_atlas(
        member_at, static_cast<std::uint32_t>(directory.value()->members.size()), ordered,
        atlas_operation.cols, atlas_operation.member_base);
    if (!image)
        return Result<PreparedArtifact>::failure(image.error());
    auto encoded = raster::encode_g4im(image.value());
    if (!encoded)
        return Result<PreparedArtifact>::failure(encoded.error());
    auto buffer = make_buffer(encoded.value(), context.accounting);
    if (!buffer)
        return Result<PreparedArtifact>::failure(buffer.error());
    auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    OperationResult result{MonFootprintAtlasResult{atlas_operation.output.path, image.value().width,
                                                   image.value().height}};
    auto valid_paths = validate_operation_result_paths(result, {atlas_operation.output.path});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {PreparedOutput{atlas_operation.output.path, std::move(blob).value()}},
                         std::move(result)});
}
Result<PreparedArtifact> execute_field_font(const FieldFontOperation& font_operation,
                                            OperationExecutionContext context) {
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("field-font compilation requires a verified ROM"));
    auto archive =
        rom::read_file(context.source_owner, font_operation.archive_path, context.accounting);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    auto directory = rom::inspect_narc(context.source_owner, font_operation.archive_path);
    if (!directory)
        return Result<PreparedArtifact>::failure(directory.error());
    auto focus_member =
        rom::read_narc_member(context.source_owner, font_operation.archive_path,
                              font_operation.focus_indicator_member_id, context.accounting);
    if (!focus_member)
        return Result<PreparedArtifact>::failure(focus_member.error());
    auto palette_member =
        rom::read_narc_member(context.source_owner, font_operation.archive_path,
                              font_operation.palette_member_id, context.accounting);
    if (!palette_member)
        return Result<PreparedArtifact>::failure(palette_member.error());
    auto member = rom::read_narc_member(context.source_owner, font_operation.archive_path,
                                        font_operation.member_id, context.accounting);
    if (!member)
        return Result<PreparedArtifact>::failure(member.error());

    std::vector<fonts::GlyphMapping> glyph_mappings;
    glyph_mappings.reserve(font_operation.glyphs.size());
    for (const FieldFontGlyph& glyph : font_operation.glyphs)
        glyph_mappings.push_back({glyph.code, glyph.text});
    const fonts::FontParameters parameters{
        font_operation.atlas_glyphs_per_row, font_operation.focus_frame_width,
        font_operation.focus_frame_height,   font_operation.focus_frame_count,
        font_operation.color_variant_count,  font_operation.foreground_palette_index,
        font_operation.shadow_palette_index, font_operation.focus_palette_slots,
    };
    auto projection = fonts::compile_font(
        font_operation.font_id, member.value()->bytes(), focus_member.value()->bytes(),
        palette_member.value()->bytes(), parameters, glyph_mappings);
    if (!projection)
        return Result<PreparedArtifact>::failure(projection.error());
    const fonts::FontProjection& font = projection.value();

    FieldFontResult result;
    result.font_id = font_operation.font_id;
    result.member_id = font_operation.member_id;
    result.sha1 = codec::sha1_hex(member.value()->bytes());
    result.focus_indicator_member_sha1 = codec::sha1_hex(focus_member.value()->bytes());
    result.palette_member_sha1 = codec::sha1_hex(palette_member.value()->bytes());
    result.archive_sha1 = codec::sha1_hex(archive.value()->bytes());
    result.archive_file_id = directory.value()->file_id;
    result.archive_symbol = font_operation.archive_symbol;
    result.archive_alias = font_operation.archive_alias;
    result.archive_narc_id = font_operation.archive_narc_id;
    result.archive_path = font_operation.archive_path;
    result.line_height = font.line_height;
    result.glyph_count = font.glyph_count;
    result.fallback_code = font.fallback_code;
    result.fixed_width = font.fixed_width;
    result.fixed_height = font.fixed_height;
    result.atlas_width = font.atlas_width;
    result.atlas_height = font.atlas_height;
    result.atlas_base_height = font.atlas_base_height;
    result.glyphs_per_row = font.glyphs_per_row;
    result.atlas_path = font_operation.atlas.path;
    result.mask_atlas_path = font_operation.mask_atlas.path;
    result.focus_indicators_path = font_operation.focus_indicators.path;
    result.glyphs.reserve(font.glyphs.size());
    for (const fonts::GlyphDefinition& glyph : font.glyphs) {
        FieldFontGlyphResult entry;
        entry.code = glyph.code;
        entry.x = glyph.x;
        entry.y = glyph.y;
        entry.width = glyph.width;
        entry.height = glyph.height;
        entry.advance = glyph.advance;
        result.glyphs.push_back(entry);
    }
    result.charmap.reserve(font.charmap.size());
    for (const auto& [text, code] : font.charmap)
        result.charmap.push_back(FieldFontCharmapResult{text, code});
    result.palette.reserve(font.palette.size());
    for (const auto& color : font.palette)
        result.palette.push_back(FieldFontPaletteResult{static_cast<std::uint8_t>(color.r),
                                                        static_cast<std::uint8_t>(color.g),
                                                        static_cast<std::uint8_t>(color.b)});

    const auto encode_image = [](const fonts::RgbaImage& image) {
        raster::Image converted{image.width, image.height, {}};
        converted.pixels.reserve(image.pixels.size());
        for (const std::byte pixel : image.pixels)
            converted.pixels.push_back(std::to_integer<std::uint8_t>(pixel));
        return raster::encode_g4im(converted);
    };
    std::vector<PreparedOutput> outputs;
    const auto append_output = [&](const std::string& path,
                                   const fonts::RgbaImage& image) -> Result<std::monostate> {
        auto encoded = encode_image(image);
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        auto logical = make_buffer(encoded.value(), context.accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        return Result<std::monostate>::success();
    };
    if (auto appended = append_output(font_operation.atlas.path, font.atlas); !appended)
        return Result<PreparedArtifact>::failure(appended.error());
    if (auto appended = append_output(font_operation.mask_atlas.path, font.mask_atlas); !appended)
        return Result<PreparedArtifact>::failure(appended.error());
    if (auto appended = append_output(font_operation.focus_indicators.path, font.focus_indicators);
        !appended)
        return Result<PreparedArtifact>::failure(appended.error());

    OperationResult font_result{std::move(result)};
    auto valid_paths = validate_operation_result_paths(
        font_result, {font_operation.atlas.path, font_operation.mask_atlas.path,
                      font_operation.focus_indicators.path});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(font_result)});
}
Result<PreparedArtifact> execute_message_bank(const FieldMessageBankOperation& message_operation,
                                              OperationExecutionContext context) {
    const auto* selected = std::get_if<MessageBankSelector>(&context.selector);
    if (selected == nullptr || !context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("message-bank requires its context.selector and verified ROM"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (const auto* source_inventory = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("message-bank has ambiguous source-plan dependencies"));
            inventory = source_inventory;
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("message-bank requires the source-plan dependency result"));
    if (!std::binary_search(inventory->message_bank_ids.begin(), inventory->message_bank_ids.end(),
                            selected->bank_id))
        return Result<PreparedArtifact>::failure(
            invalid("message-bank context.selector is not source selected"));
    auto member = rom::read_narc_member(context.source_owner, message_operation.archive_path,
                                        selected->bank_id, context.accounting);
    if (!member)
        return Result<PreparedArtifact>::failure(member.error());
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(message_operation.glyphs.size());
    for (const FieldMessageGlyph& glyph : message_operation.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    auto bytes = messages::compile_bank(member.value()->bytes(), selected->bank_id, glyphs);
    if (!bytes)
        return Result<PreparedArtifact>::failure(bytes.error());
    const std::string path = std::visit(
        [selected](const auto& binding) {
            using Binding = std::decay_t<decltype(binding)>;
            if constexpr (std::is_same_v<Binding, FileOutput>) {
                return binding.path;
            } else {
                std::string id = std::to_string(selected->bank_id);
                if (id.size() < binding.min_digits)
                    id.insert(id.begin(), static_cast<std::size_t>(binding.min_digits) - id.size(),
                              '0');
                return binding.directory + id + binding.suffix;
            }
        },
        message_operation.bank_output);
    if (!valid_generated_file_path(path))
        return Result<PreparedArtifact>::failure(invalid("resolved message-bank path is invalid"));
    auto logical = make_buffer(
        std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.value().data())),
                         bytes.value().size()),
        context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<std::string> output_paths{path};
    auto paths_valid =
        validate_operation_result_paths(OperationResult{std::monostate{}}, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back(PreparedOutput{path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::monostate{}}});
}
Result<PreparedArtifact> execute_easy_chat_data(const EasyChatDataOperation& easy_operation,
                                                OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("easy-chat data requires a verified ROM"));
    const auto catalog_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"mon-catalog", ""});
    if (!catalog_dependency)
        return Result<PreparedArtifact>::failure(catalog_dependency.error());
    const auto* catalog = std::get_if<MonCatalogResult>(catalog_dependency.value()->result.get());
    if (catalog == nullptr || catalog->version_id != easy_operation.version_id)
        return Result<PreparedArtifact>::failure(
            invalid("easy-chat data requires the matching typed catalog result"));
    std::map<std::uint32_t, std::string> species_by_native_id;
    for (const auto& species : catalog->species) {
        if (!species_by_native_id.emplace(species.native_id, species.key).second)
            return Result<PreparedArtifact>::failure(
                invalid("easy-chat data catalog repeats a species identity"));
    }
    auto archive_bytes =
        rom::read_file(context.source_owner, easy_operation.messages_path, context.accounting);
    if (!archive_bytes)
        return Result<PreparedArtifact>::failure(archive_bytes.error());
    auto members = parse_narc_members(archive_bytes.value()->bytes());
    if (!members)
        return Result<PreparedArtifact>::failure(members.error());
    auto artifacts = easy_chat_data::assemble_catalog(
        easy_operation,
        std::span<const std::vector<std::byte>>(members.value().data(), members.value().size()),
        codec::sha1_hex(archive_bytes.value()->bytes()), species_by_native_id,
        context.source_owner->sha1());
    if (!artifacts)
        return Result<PreparedArtifact>::failure(artifacts.error());
    auto catalog_bytes = codec::encode_lua_data(artifacts.value().catalog);
    auto provenance_bytes = codec::encode_lua_data(artifacts.value().provenance);
    if (!catalog_bytes || !provenance_bytes)
        return Result<PreparedArtifact>::failure(!catalog_bytes ? catalog_bytes.error()
                                                                : provenance_bytes.error());
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const auto append_output =
        [&](const std::string& path,
            Result<storage::ImmutableBuffer> buffer) -> Result<std::monostate> {
        if (!buffer)
            return Result<std::monostate>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        return Result<std::monostate>::success();
    };
    auto appended = append_output(easy_operation.catalog_output.path,
                                  make_buffer(catalog_bytes.value(), context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    appended = append_output(easy_operation.provenance_output.path,
                             make_buffer(provenance_bytes.value(), context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    appended = append_output(easy_operation.marker_output.path,
                             make_buffer(artifacts.value().marker, context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    OperationResult result{std::monostate{}};
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}
struct LoadedPokedexArchives final {
    std::array<std::pair<storage::ImmutableBuffer, std::vector<std::vector<std::byte>>>, 7> loaded;
    pokedex_data::Archives archives;
    std::vector<pokedex_data::ArchiveInput> inputs;
};

static Result<LoadedPokedexArchives>
load_pokedex_archives(const PokedexDataOperation& pokedex_operation,
                      const OperationExecutionContext& context) {
    const auto read_archive = [&context](const std::string& path)
        -> Result<std::pair<storage::ImmutableBuffer, std::vector<std::vector<std::byte>>>> {
        auto bytes = rom::read_file(context.source_owner, path, context.accounting);
        if (!bytes)
            return Result<std::pair<storage::ImmutableBuffer,
                                    std::vector<std::vector<std::byte>>>>::failure(bytes.error());
        auto members = parse_narc_members(bytes.value()->bytes());
        if (!members)
            return Result<std::pair<storage::ImmutableBuffer,
                                    std::vector<std::vector<std::byte>>>>::failure(members.error());
        return Result<std::pair<storage::ImmutableBuffer, std::vector<std::vector<std::byte>>>>::
            success({std::move(bytes).value(), std::move(members).value()});
    };
    auto measures_base = read_archive(pokedex_operation.measures_base_path);
    auto measures_origin = read_archive(pokedex_operation.measures_origin_path);
    auto slider = read_archive(pokedex_operation.slider_path);
    auto habitat = read_archive(pokedex_operation.habitat_path);
    auto inverse = read_archive(pokedex_operation.johto_inverse_path);
    auto portrait_y = read_archive(pokedex_operation.portrait_y_path);
    auto portrait_y_alt = read_archive(pokedex_operation.portrait_y_alt_path);
    const auto* first_failure = !measures_base     ? &measures_base.error()
                                : !measures_origin ? &measures_origin.error()
                                : !slider          ? &slider.error()
                                : !habitat         ? &habitat.error()
                                : !inverse         ? &inverse.error()
                                : !portrait_y      ? &portrait_y.error()
                                : !portrait_y_alt  ? &portrait_y_alt.error()
                                                   : nullptr;
    if (first_failure != nullptr)
        return Result<LoadedPokedexArchives>::failure(*first_failure);
    LoadedPokedexArchives loaded;
    loaded.loaded = {std::move(measures_base).value(), std::move(measures_origin).value(),
                     std::move(slider).value(),        std::move(habitat).value(),
                     std::move(inverse).value(),       std::move(portrait_y).value(),
                     std::move(portrait_y_alt).value()};
    pokedex_data::Archives& archives = loaded.archives;
    archives = pokedex_data::Archives{loaded.loaded[0].second, loaded.loaded[1].second,
                                      loaded.loaded[2].second, loaded.loaded[3].second,
                                      loaded.loaded[4].second, loaded.loaded[5].second,
                                      loaded.loaded[6].second};
    const auto make_input =
        [](const std::string& path,
           const std::pair<storage::ImmutableBuffer, std::vector<std::vector<std::byte>>>& loaded) {
            return pokedex_data::ArchiveInput{path, codec::sha1_hex(loaded.first->bytes()),
                                              static_cast<std::uint32_t>(loaded.second.size())};
        };
    auto& inputs = loaded.inputs;
    inputs = std::vector<pokedex_data::ArchiveInput>{
        make_input(pokedex_operation.measures_base_path, loaded.loaded[0]),
        make_input(pokedex_operation.measures_origin_path, loaded.loaded[1]),
        make_input(pokedex_operation.slider_path, loaded.loaded[2]),
        make_input(pokedex_operation.habitat_path, loaded.loaded[3]),
        make_input(pokedex_operation.johto_inverse_path, loaded.loaded[4]),
        make_input(pokedex_operation.portrait_y_path, loaded.loaded[5]),
        make_input(pokedex_operation.portrait_y_alt_path, loaded.loaded[6]),
    };
    return Result<LoadedPokedexArchives>::success(std::move(loaded));
}

Result<PreparedArtifact> execute_pokedex_data(const PokedexDataOperation& pokedex_operation,
                                              OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("pokedex data requires a verified ROM"));
    const auto catalog_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"mon-catalog", ""});
    if (!catalog_dependency)
        return Result<PreparedArtifact>::failure(catalog_dependency.error());
    const auto* catalog = std::get_if<MonCatalogResult>(catalog_dependency.value()->result.get());
    if (catalog == nullptr || catalog->version_id != pokedex_operation.version_id)
        return Result<PreparedArtifact>::failure(
            invalid("pokedex data requires the matching typed catalog result"));
    std::map<std::string, pokedex_data::SpeciesFacts> species;
    for (const auto& record : catalog->species) {
        pokedex_data::SpeciesFacts facts;
        facts.native_id = record.native_id;
        facts.gender_ratio = record.gender_ratio;
        facts.form_ids = record.form_ids;
        if (!species.emplace(record.key, std::move(facts)).second)
            return Result<PreparedArtifact>::failure(
                invalid("pokedex data catalog repeats a species identity"));
    }
    auto loaded_archives = load_pokedex_archives(pokedex_operation, context);
    if (!loaded_archives)
        return Result<PreparedArtifact>::failure(loaded_archives.error());
    auto& loaded = loaded_archives.value();
    loaded.archives = pokedex_data::Archives{loaded.loaded[0].second, loaded.loaded[1].second,
                                             loaded.loaded[2].second, loaded.loaded[3].second,
                                             loaded.loaded[4].second, loaded.loaded[5].second,
                                             loaded.loaded[6].second};
    auto& archives = loaded.archives;
    auto& inputs = loaded.inputs;
    auto artifacts = pokedex_data::assemble_catalog(pokedex_operation, archives, inputs, species,
                                                    context.source_owner->sha1());
    if (!artifacts)
        return Result<PreparedArtifact>::failure(artifacts.error());
    auto catalog_bytes = codec::encode_lua_data(artifacts.value().catalog);
    auto provenance_bytes = codec::encode_lua_data(artifacts.value().provenance);
    if (!catalog_bytes || !provenance_bytes)
        return Result<PreparedArtifact>::failure(!catalog_bytes ? catalog_bytes.error()
                                                                : provenance_bytes.error());
    OperationResult result{artifacts.value().projection};
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const auto append_output =
        [&](const std::string& path,
            Result<storage::ImmutableBuffer> buffer) -> Result<std::monostate> {
        if (!buffer)
            return Result<std::monostate>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        return Result<std::monostate>::success();
    };
    auto appended = append_output(pokedex_operation.catalog_output.path,
                                  make_buffer(catalog_bytes.value(), context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    appended = append_output(pokedex_operation.provenance_output.path,
                             make_buffer(provenance_bytes.value(), context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    appended = append_output(pokedex_operation.marker_output.path,
                             make_buffer(artifacts.value().marker, context.accounting));
    if (!appended)
        return Result<PreparedArtifact>::failure(appended.error());
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

} // namespace portemon::runtime::producer::operation_detail
