// Easy Chat data catalog assembly: see easy_chat_data.hpp for the
// contract. Token records reconstruct from the normalized message
// word streams produced by producer/ui/messages (escape kinds
// 1=eos, 2/3/4=line/prompt/page break, 5=extended control,
// 6=packed trainer name, 7=unsupported single code), mirroring the
// FieldMessageTokenizer record shapes including raw unit lists.
#include "runtime/src/producer/ui/easy_chat_data.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <memory>
#include <optional>
#include <utility>

namespace portemon::runtime::producer::easy_chat_data {
namespace {

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

bool is_strvar_family(std::uint16_t control) {
    const std::uint16_t family = static_cast<std::uint16_t>(control & 0xff00U);
    return family == 0x0100U || family == 0x0300U || family == 0x0400U || family == 0x3400U;
}

// FieldMessageText.controlKind classification.
std::string control_kind(std::uint16_t control) {
    if (is_strvar_family(control))
        return "substitution";
    if (control == 0xff00U || control == 0xff01U || control == 0xff02U)
        return "style";
    if (control == 0x0201U)
        return "pause";
    if (control == 0x0202U)
        return "printer_callback";
    if (control == 0x0207U)
        return "clear_continuation";
    if (control == 0x0208U)
        return "scroll_continuation";
    if (control == 0x0200U)
        return "focus_indicator";
    return "unsupported_control";
}

struct Tokenizer final {
    std::map<std::uint16_t, std::string> glyph_text;
    std::map<std::uint16_t, std::string> control_names;

    [[nodiscard]] std::optional<std::string> control_name(std::uint16_t control) const {
        const std::uint16_t key =
            is_strvar_family(control) ? static_cast<std::uint16_t>(control & 0xff00U) : control;
        const auto found = control_names.find(key);
        if (found == control_names.end())
            return std::nullopt;
        return found->second;
    }

    Result<std::monostate> tokenize_extended_control(const std::vector<std::uint16_t>& words,
                                                     std::size_t& cursor,
                                                     std::vector<LiteralValue>& tokens) const {
        const auto next = [&]() -> Result<std::uint16_t> {
            if (cursor >= words.size())
                return Result<std::uint16_t>::failure(
                    invalid("easy-chat message token is truncated"));
            return Result<std::uint16_t>::success(words[cursor++]);
        };
        auto control = next();
        auto argc = next();
        if (!control)
            return Result<std::monostate>::failure(control.error());
        if (!argc)
            return Result<std::monostate>::failure(argc.error());
        std::vector<LiteralValue> args;
        std::vector<LiteralValue> raw{literal_number(0xfffeU), literal_number(control.value()),
                                      literal_number(argc.value())};
        for (std::uint32_t index = 0; index < argc.value(); ++index) {
            auto argument = next();
            if (!argument)
                return Result<std::monostate>::failure(argument.error());
            args.push_back(literal_number(argument.value()));
            raw.push_back(literal_number(argument.value()));
        }
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"kind", literal_string(control_kind(control.value()))},
            {"control", literal_number(control.value())}};
        if (const auto name = control_name(control.value()))
            fields.emplace_back("name", literal_string(*name));
        fields.emplace_back("args", literal_array(std::move(args)));
        fields.emplace_back("raw", literal_array(std::move(raw)));
        tokens.push_back(literal_record(std::move(fields)));
        return Result<std::monostate>::success();
    }

    Result<std::monostate> tokenize_substitution(const std::vector<std::uint16_t>& words,
                                                 std::size_t& cursor,
                                                 std::vector<LiteralValue>& tokens) const {
        const auto next = [&]() -> Result<std::uint16_t> {
            if (cursor >= words.size())
                return Result<std::uint16_t>::failure(
                    invalid("easy-chat message token is truncated"));
            return Result<std::uint16_t>::success(words[cursor++]);
        };
        auto length = next();
        if (!length)
            return Result<std::monostate>::failure(length.error());
        std::vector<LiteralValue> raw;
        for (std::uint32_t index = 0; index < length.value(); ++index) {
            auto unit = next();
            if (!unit)
                return Result<std::monostate>::failure(unit.error());
            raw.push_back(literal_number(unit.value()));
        }
        tokens.push_back(literal_record({
            {"kind", literal_string("substitution")},
            {"control", literal_number(0xf100U)},
            {"name", literal_string("TRNAME")},
            {"args", literal_array({})},
            {"raw", literal_array(std::move(raw))},
        }));
        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::vector<LiteralValue>>
    tokenize(const std::vector<std::uint16_t>& words) const {
        std::vector<LiteralValue> tokens;
        std::size_t cursor = 0;
        const auto next = [&]() -> Result<std::uint16_t> {
            if (cursor >= words.size())
                return Result<std::uint16_t>::failure(
                    invalid("easy-chat message token is truncated"));
            return Result<std::uint16_t>::success(words[cursor++]);
        };
        while (cursor < words.size()) {
            const std::uint16_t word = words[cursor++];
            if (word != 0xffffU) {
                const auto text = glyph_text.find(word);
                if (text == glyph_text.end())
                    return Result<std::vector<LiteralValue>>::failure(
                        invalid("easy-chat message glyph is absent from the charmap"));
                tokens.push_back(literal_record({
                    {"kind", literal_string("glyph")},
                    {"code", literal_number(word)},
                    {"text", literal_string(text->second)},
                    {"raw", literal_array({literal_number(word)})},
                }));
                continue;
            }
            auto kind = next();
            if (!kind)
                return Result<std::vector<LiteralValue>>::failure(kind.error());
            if (kind.value() == 1U) {
                tokens.push_back(literal_record({
                    {"kind", literal_string("eos")},
                    {"raw", literal_array({literal_number(0xffffU)})},
                }));
            } else if (kind.value() == 2U || kind.value() == 3U || kind.value() == 4U) {
                const char* name = kind.value() == 2U   ? "line_break"
                                   : kind.value() == 3U ? "prompt_break"
                                                        : "page_break";
                const std::uint32_t code = kind.value() == 2U   ? 0xe000U
                                           : kind.value() == 3U ? 0x25bcU
                                                                : 0x25bdU;
                tokens.push_back(literal_record({
                    {"kind", literal_string(name)},
                    {"raw", literal_array({literal_number(code)})},
                }));
            } else if (kind.value() == 5U) {
                if (auto tokenized = tokenize_extended_control(words, cursor, tokens); !tokenized)
                    return Result<std::vector<LiteralValue>>::failure(tokenized.error());
            } else if (kind.value() == 6U) {
                if (auto tokenized = tokenize_substitution(words, cursor, tokens); !tokenized)
                    return Result<std::vector<LiteralValue>>::failure(tokenized.error());
            } else if (kind.value() == 7U) {
                auto code = next();
                if (!code)
                    return Result<std::vector<LiteralValue>>::failure(code.error());
                tokens.push_back(literal_record({
                    {"kind", literal_string("unsupported_control")},
                    {"control", literal_number(code.value())},
                    {"args", literal_array({})},
                    {"raw", literal_array({literal_number(code.value())})},
                }));
            } else {
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("easy-chat message token kind is unknown"));
            }
        }
        return Result<std::vector<LiteralValue>>::success(std::move(tokens));
    }
};

std::uint32_t substitution_slots(const std::vector<LiteralValue>& tokens) {
    std::uint32_t slots = 0;
    for (const auto& token : tokens) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&token.value);
        if (table == nullptr || !*table)
            continue;
        for (const auto& entry : (*table)->entries) {
            const auto* key = std::get_if<std::string>(&entry.key.value);
            if (key != nullptr && *key == "kind") {
                const auto* kind = std::get_if<std::string>(&entry.value.value);
                if (kind != nullptr && *kind == "substitution")
                    ++slots;
            }
        }
    }
    return slots;
}

struct CatalogAssembler final {
    const EasyChatDataOperation& operation;
    std::span<const std::vector<std::byte>> members;
    const std::map<std::uint32_t, std::string>& species_by_native_id;
    Tokenizer tokenizer;
    std::vector<messages::Glyph> glyphs;
    std::vector<messages::TextControl> controls;
    std::vector<LiteralValue> dependencies;
    std::map<std::uint32_t, std::vector<messages::LabeledMessage>> decoded_banks;

    CatalogAssembler(const EasyChatDataOperation& operation_arg,
                     std::span<const std::vector<std::byte>> members_arg,
                     std::string_view archive_sha1,
                     const std::map<std::uint32_t, std::string>& species_arg)
        : operation(operation_arg), members(members_arg), species_by_native_id(species_arg) {
        glyphs.reserve(operation.glyphs.size());
        for (const auto& glyph : operation.glyphs) {
            tokenizer.glyph_text[glyph.code] = glyph.text;
            glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
        }
        controls.reserve(operation.control_names.size());
        for (const auto& control : operation.control_names) {
            tokenizer.control_names[control.code] = control.name;
            controls.push_back(messages::TextControl{control.code, control.name});
        }

        dependencies.push_back(
            literal_string(operation.cache_format + ":" + operation.catalog_schema));
        dependencies.push_back(literal_record({
            {"role", literal_string("message-archive")},
            {"sha1", literal_string(std::string(archive_sha1))},
        }));
    }

    Result<std::vector<LiteralValue>> decode_bank(std::uint32_t bank_id,
                                                  std::optional<std::uint32_t> expected_count) {
        const auto cached = decoded_banks.find(bank_id);
        if (cached != decoded_banks.end()) {
            if (expected_count && cached->second.size() != *expected_count)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("easy-chat source bank has an unexpected message count"));
            std::vector<LiteralValue> out;
            for (const auto& message : cached->second) {
                auto tokens = tokenizer.tokenize(message.words);
                if (!tokens)
                    return Result<std::vector<LiteralValue>>::failure(tokens.error());
                out.push_back(literal_array(std::move(tokens).value()));
            }
            return Result<std::vector<LiteralValue>>::success(std::move(out));
        }
        if (bank_id >= members.size())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("easy-chat message bank is absent from its archive"));
        const auto& member = members[bank_id];
        dependencies.push_back(literal_record({
            {"role", literal_string("message-bank-" + std::to_string(bank_id))},
            {"sha1", literal_string(codec::sha1_hex(member))},
        }));
        auto decoded = messages::decode_labeled_bank(member, glyphs, controls);
        if (!decoded)
            return Result<std::vector<LiteralValue>>::failure(decoded.error());
        if (expected_count && decoded.value().size() != *expected_count)
            return Result<std::vector<LiteralValue>>::failure(
                invalid("easy-chat source bank has an unexpected message count"));
        std::vector<LiteralValue> out;
        for (const auto& message : decoded.value()) {
            auto tokens = tokenizer.tokenize(message.words);
            if (!tokens)
                return Result<std::vector<LiteralValue>>::failure(tokens.error());
            out.push_back(literal_array(std::move(tokens).value()));
        }
        decoded_banks.emplace(bank_id, std::move(decoded).value());
        return Result<std::vector<LiteralValue>>::success(std::move(out));
    }

    Result<LiteralValue> eligibility(std::uint32_t word_id) {
        if (word_id <= operation.seen_max_word_id) {
            const auto found = species_by_native_id.find(word_id);
            if (found == species_by_native_id.end())
                return Result<LiteralValue>::failure(
                    invalid("unknown native species identity " + std::to_string(word_id)));
            return Result<LiteralValue>::success(literal_record({
                {"kind", literal_string("seen")},
                {"speciesKey", literal_string(found->second)},
            }));
        }
        if (word_id <= operation.game_clear_max_word_id)
            return Result<LiteralValue>::success(
                literal_record({{"kind", literal_string("gameClear")}}));
        if (word_id >= operation.greeting_base &&
            word_id < operation.greeting_base + operation.greeting_count)
            return Result<LiteralValue>::success(literal_record({
                {"kind", literal_string("greeting")},
                {"bit", literal_number(word_id - operation.greeting_base)},
            }));
        if (word_id >= operation.trendy_base &&
            word_id < operation.trendy_base + operation.trendy_count)
            return Result<LiteralValue>::success(literal_record({
                {"kind", literal_string("trendy")},
                {"bit", literal_number(word_id - operation.trendy_base)},
            }));
        return Result<LiteralValue>::success(literal_record({{"kind", literal_string("always")}}));
    }

    Result<std::vector<LiteralValue>> build_words() {
        std::vector<LiteralValue> words;
        std::uint32_t next_word_id = 0;
        for (const auto& bank : operation.word_banks) {
            if (bank.first_word_id != next_word_id)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("easy-chat word banks do not form a dense dictionary"));
            auto messages = decode_bank(bank.message_bank, bank.word_count);
            if (!messages)
                return Result<std::vector<LiteralValue>>::failure(messages.error());
            for (std::uint32_t offset = 0; offset < bank.word_count; ++offset) {
                const std::uint32_t word_id = bank.first_word_id + offset;
                auto kind = eligibility(word_id);
                if (!kind)
                    return Result<std::vector<LiteralValue>>::failure(kind.error());
                words.push_back(literal_record({
                    {"id", literal_number(word_id)},
                    {"tokens", messages.value()[offset]},
                    {"eligibility", std::move(kind).value()},
                }));
            }
            next_word_id += bank.word_count;
        }
        if (words.empty())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("easy-chat word dictionary is empty"));
        return Result<std::vector<LiteralValue>>::success(std::move(words));
    }

    Result<std::vector<LiteralValue>> build_templates() {
        std::vector<LiteralValue> templates;
        for (std::size_t logical = 0; logical < operation.template_banks.size(); ++logical) {
            auto messages =
                decode_bank(operation.template_banks[logical], operation.template_messages);
            if (!messages)
                return Result<std::vector<LiteralValue>>::failure(messages.error());
            for (std::uint32_t number = 0; number < operation.template_messages; ++number) {
                const auto& token_table = messages.value()[number];
                const auto* owner = std::get_if<LiteralValue::TableOwner>(&token_table.value);
                std::vector<LiteralValue> token_values;
                if (owner != nullptr && *owner) {
                    for (const auto& entry : (*owner)->entries)
                        token_values.push_back(entry.value);
                }
                const std::uint32_t slots = substitution_slots(token_values);
                if (slots > 2U)
                    return Result<std::vector<LiteralValue>>::failure(
                        invalid("easy-chat template carries more than two slots"));
                templates.push_back(literal_record({
                    {"bank", literal_number(static_cast<std::uint32_t>(logical))},
                    {"number", literal_number(number)},
                    {"wordCount", literal_number(slots)},
                    {"tokens", token_table},
                }));
            }
        }
        return Result<std::vector<LiteralValue>>::success(std::move(templates));
    }

    Result<std::monostate> decode_interface_banks() {
        for (const std::uint32_t bank_id : operation.interface_banks) {
            auto decoded = decode_bank(bank_id, std::nullopt);
            if (!decoded)
                return Result<std::monostate>::failure(decoded.error());
        }
        return Result<std::monostate>::success();
    }

    Result<LiteralValue> message_tokens(const EasyChatMessageSelection& selection) {
        auto messages = decode_bank(selection.bank_id, std::nullopt);
        if (!messages)
            return Result<LiteralValue>::failure(messages.error());
        if (selection.message_id >= messages.value().size())
            return Result<LiteralValue>::failure(invalid("easy-chat message is missing"));
        return Result<LiteralValue>::success(messages.value()[selection.message_id]);
    }

    Result<std::vector<LiteralValue>> build_groups() {
        std::vector<LiteralValue> groups;
        for (std::size_t index = 0; index < operation.groups.size(); ++index) {
            auto labels = message_tokens(EasyChatMessageSelection{
                operation.group_label_bank, static_cast<std::uint32_t>(index)});
            if (!labels)
                return Result<std::vector<LiteralValue>>::failure(labels.error());
            std::vector<LiteralValue> word_ids;
            for (const std::uint32_t word_id : operation.groups[index].word_ids)
                word_ids.push_back(literal_number(word_id));
            groups.push_back(literal_record({
                {"key", literal_string(operation.groups[index].key)},
                {"labelTokens", std::move(labels).value()},
                {"wordIds", literal_array(std::move(word_ids))},
            }));
        }
        return Result<std::vector<LiteralValue>>::success(std::move(groups));
    }

    Result<std::vector<LiteralValue>> build_initials() {
        std::vector<LiteralValue> initials;
        for (std::size_t index = 0; index < operation.initials.size(); ++index) {
            if (index >= operation.grid_cells.size())
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("easy-chat initial list has no grid letter"));
            const auto& cell = operation.grid_cells[index];
            const auto glyph =
                tokenizer.glyph_text.find(static_cast<std::uint16_t>(cell.char_code));
            if (glyph == tokenizer.glyph_text.end())
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("easy-chat initial grid letter has no charmap glyph"));
            std::vector<LiteralValue> candidates;
            for (const auto& candidate : operation.initials[index].candidates) {
                if (candidate.word_id) {
                    candidates.push_back(literal_number(*candidate.word_id));
                } else {
                    std::vector<LiteralValue> alternatives;
                    alternatives.reserve(candidate.alternatives.size());
                    for (const std::uint32_t word_id : candidate.alternatives)
                        alternatives.push_back(literal_number(word_id));
                    candidates.push_back(literal_array(std::move(alternatives)));
                }
            }
            initials.push_back(literal_record({
                {"key", literal_string(operation.initials[index].key)},
                {"labelTokens", literal_array({literal_record({
                                    {"kind", literal_string("glyph")},
                                    {"code", literal_number(cell.char_code)},
                                    {"text", literal_string(glyph->second)},
                                    {"raw", literal_array({literal_number(cell.char_code)})},
                                })})},
                {"candidates", literal_array(std::move(candidates))},
            }));
        }
        return Result<std::vector<LiteralValue>>::success(std::move(initials));
    }

    Result<LiteralValue> build_interface() {
        auto category_empty = message_tokens(operation.category_empty);
        auto tab0 =
            operation.tabs.size() > 0
                ? message_tokens(operation.tabs[0])
                : Result<LiteralValue>::failure(invalid("easy-chat interface tabs are incomplete"));
        auto tab1 =
            operation.tabs.size() > 1
                ? message_tokens(operation.tabs[1])
                : Result<LiteralValue>::failure(invalid("easy-chat interface tabs are incomplete"));
        auto button0 = operation.buttons.size() > 0
                           ? message_tokens(operation.buttons[0])
                           : Result<LiteralValue>::failure(
                                 invalid("easy-chat interface buttons are incomplete"));
        auto button1 = operation.buttons.size() > 1
                           ? message_tokens(operation.buttons[1])
                           : Result<LiteralValue>::failure(
                                 invalid("easy-chat interface buttons are incomplete"));
        auto button2 = operation.buttons.size() > 2
                           ? message_tokens(operation.buttons[2])
                           : Result<LiteralValue>::failure(
                                 invalid("easy-chat interface buttons are incomplete"));
        auto prompt_answer = message_tokens(operation.prompt_answer);
        auto prompt_incomplete = message_tokens(operation.prompt_incomplete);
        auto prompt_quit = message_tokens(operation.prompt_quit);
        auto ordinary = message_tokens(operation.ordinary);
        for (const Result<LiteralValue>* result :
             {&category_empty, &tab0, &tab1, &button0, &button1, &button2, &prompt_answer,
              &prompt_incomplete, &prompt_quit, &ordinary}) {
            if (!*result)
                return Result<LiteralValue>::failure(result->error());
        }
        return Result<LiteralValue>::success(literal_record({
            {"categoryEmpty", std::move(category_empty).value()},
            {"tabs", literal_array({std::move(tab0).value(), std::move(tab1).value()})},
            {"buttons", literal_array({std::move(button0).value(), std::move(button1).value(),
                                       std::move(button2).value()})},
            {"prompts", literal_record({
                            {"answer", std::move(prompt_answer).value()},
                            {"incomplete", std::move(prompt_incomplete).value()},
                            {"quit", std::move(prompt_quit).value()},
                        })},
            {"ordinary", std::move(ordinary).value()},
        }));
    }

    struct SimpleSections final {
        std::vector<LiteralValue> primo_words;
        std::vector<LiteralValue> grid_cells;
        std::vector<LiteralValue> avatar_choices;
        std::vector<LiteralValue> avatar_rows;
    };

    SimpleSections build_simple_sections() {
        std::vector<LiteralValue> primo_words;
        primo_words.reserve(operation.primo_words.size());
        for (const std::uint32_t word_id : operation.primo_words)
            primo_words.push_back(literal_number(word_id));
        std::vector<LiteralValue> grid_cells;
        grid_cells.reserve(operation.grid_cells.size());
        for (const auto& cell : operation.grid_cells) {
            grid_cells.push_back(literal_record({
                {"char", literal_number(cell.char_code)},
                {"x", literal_number(cell.x)},
                {"y", literal_number(cell.y)},
                {"up", literal_number(cell.up)},
                {"down", literal_number(cell.down)},
                {"left", literal_number(cell.left)},
                {"right", literal_number(cell.right)},
                {"belowBack", literal_number(cell.below_back)},
                {"aboveBack", literal_number(cell.above_back)},
            }));
        }
        std::vector<LiteralValue> avatar_choices;
        for (const auto& choice : operation.avatar_choices) {
            std::vector<LiteralValue> row;
            row.reserve(choice.size());
            for (const std::uint32_t value : choice)
                row.push_back(literal_number(value));
            avatar_choices.push_back(literal_array(std::move(row)));
        }
        std::vector<LiteralValue> avatar_rows;
        avatar_rows.reserve(operation.avatar_rows.size());
        for (const auto& [sprite_id, class_id] : operation.avatar_rows) {
            avatar_rows.push_back(literal_record({
                {"spriteId", literal_number(sprite_id)},
                {"classId", literal_number(class_id)},
            }));
        }
        return SimpleSections{std::move(primo_words), std::move(grid_cells),
                              std::move(avatar_choices), std::move(avatar_rows)};
    }

    Result<Artifacts> finish(std::vector<LiteralValue> words, std::vector<LiteralValue> templates,
                             std::vector<LiteralValue> groups, std::vector<LiteralValue> initials,
                             LiteralValue interface_value, SimpleSections simple,
                             std::string_view rom_sha1) {
        LiteralValue catalog = literal_record({
            {"schema", literal_string(operation.catalog_schema)},
            {"versionId", literal_string(operation.version_id)},
            {"words", literal_array(std::move(words))},
            {"templates", literal_array(std::move(templates))},
            {"groups", literal_array(std::move(groups))},
            {"initials", literal_array(std::move(initials))},
            {"interface", std::move(interface_value)},
            {"primoWords", literal_array(std::move(simple.primo_words))},
            {"unionAvatars", literal_record({
                                 {"choices", literal_array(std::move(simple.avatar_choices))},
                                 {"rows", literal_array(std::move(simple.avatar_rows))},
                             })},
            {"gridCells", literal_array(std::move(simple.grid_cells))},
        });

        LiteralValue provenance = literal_record({
            {"schema", literal_string(operation.catalog_schema)},
            {"cacheFormat", literal_string(operation.cache_format)},
            {"family", literal_string("easy-chat-data")},
            {"versionId", literal_string(operation.version_id)},
            {"versionRomSha1", literal_string(std::string(rom_sha1))},
            {"source", operation.provenance_source},
            {"dependencies", literal_array(std::move(dependencies))},
        });
        auto encoded = codec::encode_lua_data(provenance);
        if (!encoded)
            return Result<Artifacts>::failure(encoded.error());
        const std::string dependency_hash =
            codec::sha1_hex(std::as_bytes(std::span(encoded.value())));
        auto provenance_table = std::make_shared<LiteralValue::Table>();
        {
            const auto* owner = std::get_if<LiteralValue::TableOwner>(&provenance.value);
            provenance_table->entries = (*owner)->entries;
        }
        provenance_table->entries.push_back(
            {LiteralKey{std::string("dependencyHash")}, literal_string(dependency_hash)});
        LiteralValue provenance_final{LiteralValue::TableOwner(std::move(provenance_table))};
        return Result<Artifacts>::success(Artifacts{
            std::move(catalog),
            std::move(provenance_final),
            operation.cache_format + ":" + std::string(rom_sha1) + ":" + dependency_hash,
        });
    }
};

} // namespace

Result<Artifacts> assemble_catalog(const EasyChatDataOperation& operation,
                                   std::span<const std::vector<std::byte>> members,
                                   std::string_view archive_sha1,
                                   const std::map<std::uint32_t, std::string>& species_by_native_id,
                                   std::string_view rom_sha1) {
    CatalogAssembler assembler(operation, members, archive_sha1, species_by_native_id);
    auto words = assembler.build_words();
    if (!words)
        return Result<Artifacts>::failure(words.error());
    auto templates = assembler.build_templates();
    if (!templates)
        return Result<Artifacts>::failure(templates.error());
    if (auto step = assembler.decode_interface_banks(); !step)
        return Result<Artifacts>::failure(step.error());
    auto groups = assembler.build_groups();
    if (!groups)
        return Result<Artifacts>::failure(groups.error());
    auto initials = assembler.build_initials();
    if (!initials)
        return Result<Artifacts>::failure(initials.error());
    auto interface_value = assembler.build_interface();
    if (!interface_value)
        return Result<Artifacts>::failure(interface_value.error());
    auto simple = assembler.build_simple_sections();
    return assembler.finish(std::move(words).value(), std::move(templates).value(),
                            std::move(groups).value(), std::move(initials).value(),
                            std::move(interface_value).value(), std::move(simple), rom_sha1);
}

} // namespace portemon::runtime::producer::easy_chat_data
