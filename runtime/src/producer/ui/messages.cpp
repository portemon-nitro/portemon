// Native MAT message decoding, token normalization, and G4MSG encoding.
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <limits>
#include <map>
#include <optional>
#include <string_view>

namespace portemon::runtime::producer::messages {
namespace {

constexpr std::uint32_t k_max_messages = 4096;
constexpr std::uint32_t k_decrypt1_seed = 765;
constexpr std::uint32_t k_decrypt2_seed = 596947;
constexpr std::uint32_t k_decrypt2_step = 18749;
constexpr std::uint16_t k_escape = 0xffff;

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

std::uint16_t read_u16(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(bytes[offset])) |
           static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(bytes[offset + 1]) << 8U);
}

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) {
    std::uint32_t value = 0;
    for (std::size_t index = 0; index < 4; ++index)
        value |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + index]))
                 << (index * 8U);
    return value;
}

void write_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
}

void write_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

struct Message final {
    std::vector<std::uint16_t> words;
    std::vector<std::uint16_t> glyph_codes;
    std::vector<std::uint16_t> units;
};

bool read_packed_name_character(const std::vector<std::uint16_t>& units, std::size_t start,
                                std::size_t bit_position, std::uint16_t& value) {
    const std::size_t unit_offset = bit_position / 15U;
    const std::size_t bit_offset = bit_position % 15U;
    if (start + unit_offset >= units.size())
        return false;
    const std::uint16_t unit = units[start + unit_offset];
    const std::size_t first_bits = std::min<std::size_t>(9U, 15U - bit_offset);
    value = static_cast<std::uint16_t>((unit >> bit_offset) & ((1U << first_bits) - 1U));
    if (first_bits < 9U) {
        if (start + unit_offset + 1U >= units.size())
            return false;
        value = static_cast<std::uint16_t>(
            value |
            ((units[start + unit_offset + 1U] & ((1U << (9U - first_bits)) - 1U)) << first_bits));
    }
    return true;
}

struct MessageEntry final {
    std::uint32_t offset;
    std::uint32_t length;
};

Result<std::vector<MessageEntry>> decode_message_entries(std::span<const std::byte> member,
                                                         std::uint32_t count, std::uint32_t key,
                                                         std::size_t table_end) {
    std::vector<MessageEntry> entries;
    entries.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        const std::size_t base = 4U + static_cast<std::size_t>(index) * 8U;
        const std::uint32_t seed16 = static_cast<std::uint32_t>(
            (static_cast<std::uint64_t>(key) * k_decrypt1_seed * (index + 1U)) & 0xffffU);
        const std::uint32_t seed32 = seed16 | (seed16 << 16U);
        const std::uint32_t offset = read_u32(member, base) ^ seed32;
        const std::uint32_t length = read_u32(member, base + 4U) ^ seed32;
        const std::uint64_t end =
            static_cast<std::uint64_t>(offset) + static_cast<std::uint64_t>(length) * 2ULL;
        if (offset % 2U != 0U || length == 0U || offset < table_end || end > member.size())
            return Result<std::vector<MessageEntry>>::failure(
                invalid("MAT message entry is outside its member"));
        for (const MessageEntry& previous : entries) {
            const std::uint64_t previous_end = static_cast<std::uint64_t>(previous.offset) +
                                               static_cast<std::uint64_t>(previous.length) * 2ULL;
            if (!(end <= previous.offset || previous_end <= offset))
                return Result<std::vector<MessageEntry>>::failure(
                    invalid("MAT message entries overlap"));
        }
        entries.push_back(MessageEntry{offset, length});
    }
    return Result<std::vector<MessageEntry>>::success(std::move(entries));
}

Result<Message> tokenize_message_units(const std::vector<std::uint16_t>& units,
                                       const std::map<std::uint16_t, std::string>& glyphs) {
    Message message;
    message.units = units;
    for (std::size_t cursor = 0; cursor < units.size();) {
        const std::uint16_t code = units[cursor];
        if (code == k_escape) {
            message.words.push_back(k_escape);
            message.words.push_back(1U);
            ++cursor;
        } else if (code == 0xe000U || code == 0x25bcU || code == 0x25bdU) {
            message.words.push_back(k_escape);
            message.words.push_back(code == 0xe000U ? 2U : code == 0x25bcU ? 3U : 4U);
            ++cursor;
        } else if (code == 0xfffeU) {
            if (units.size() - cursor < 3U)
                return Result<Message>::failure(invalid("extended message control is truncated"));
            const std::uint16_t control = units[cursor + 1U];
            const std::uint16_t argument_count = units[cursor + 2U];
            if (units.size() - cursor < 3U + argument_count)
                return Result<Message>::failure(
                    invalid("extended message arguments are truncated"));
            message.words.insert(message.words.end(), {k_escape, 5U, control, argument_count});
            message.words.insert(
                message.words.end(), units.begin() + static_cast<std::ptrdiff_t>(cursor + 3U),
                units.begin() + static_cast<std::ptrdiff_t>(cursor + 3U + argument_count));
            cursor += 3U + argument_count;
            if ((control == 0x0207U || control == 0x0208U) && cursor < units.size() &&
                units[cursor] == 0xe000U)
                ++cursor;
        } else if (code == 0xf100U) {
            const std::size_t packed_start = cursor + 1U;
            std::size_t bit_position = 0;
            std::size_t packed_end = packed_start;
            bool terminated = false;
            while (!terminated) {
                std::uint16_t character = 0;
                if (!read_packed_name_character(units, packed_start, bit_position, character))
                    return Result<Message>::failure(invalid("packed trainer name is truncated"));
                packed_end = packed_start + bit_position / 15U;
                bit_position += 9U;
                terminated = character == 0x01ffU;
            }
            std::size_t raw_end = packed_end;
            if (raw_end < units.size() && units[raw_end] == k_escape)
                --raw_end;
            if (raw_end < cursor)
                return Result<Message>::failure(invalid("packed trainer name has no data"));
            message.words.insert(message.words.end(),
                                 {k_escape, 6U, static_cast<std::uint16_t>(raw_end - cursor + 1U)});
            message.words.insert(message.words.end(),
                                 units.begin() + static_cast<std::ptrdiff_t>(cursor),
                                 units.begin() + static_cast<std::ptrdiff_t>(raw_end + 1U));
            cursor = raw_end + 1U;
        } else if (code < 0xe000U) {
            if (!glyphs.contains(code))
                return Result<Message>::failure(
                    invalid("message glyph is absent from the supplied charmap"));
            message.words.push_back(code);
            message.glyph_codes.push_back(code);
            ++cursor;
        } else {
            message.words.insert(message.words.end(), {k_escape, 7U, code});
            ++cursor;
        }
    }
    return Result<Message>::success(std::move(message));
}

Result<std::vector<Message>>
decode_and_tokenize(std::span<const std::byte> member,
                    const std::map<std::uint16_t, std::string>& glyphs) {
    if (member.size() < 4U)
        return Result<std::vector<Message>>::failure(
            invalid("MAT message member header is truncated"));
    const std::uint32_t count = read_u16(member, 0U);
    const std::uint32_t key = read_u16(member, 2U);
    if (count > k_max_messages)
        return Result<std::vector<Message>>::failure(
            invalid("MAT message count exceeds its limit"));
    const std::uint64_t table_end64 = 4ULL + static_cast<std::uint64_t>(count) * 8ULL;
    if (table_end64 > member.size())
        return Result<std::vector<Message>>::failure(
            invalid("MAT message table exceeds its member"));
    const std::size_t table_end = static_cast<std::size_t>(table_end64);

    auto entries_result = decode_message_entries(member, count, key, table_end);
    if (!entries_result)
        return Result<std::vector<Message>>::failure(entries_result.error());
    const std::vector<MessageEntry>& entries = entries_result.value();
    std::vector<Message> messages;
    messages.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        const MessageEntry& entry = entries[index];
        std::vector<std::uint16_t> units;
        units.reserve(entry.length);
        std::uint32_t seed = static_cast<std::uint32_t>(
            (static_cast<std::uint64_t>(k_decrypt2_seed) * (index + 1U)) & 0xffffU);
        for (std::uint32_t word = 0; word < entry.length; ++word) {
            units.push_back(
                static_cast<std::uint16_t>(read_u16(member, entry.offset + word * 2U) ^ seed));
            seed = (seed + k_decrypt2_step) & 0xffffU;
        }
        if (units.back() != k_escape)
            return Result<std::vector<Message>>::failure(
                invalid("MAT message has no EOS terminator"));

        auto tokenized = tokenize_message_units(units, glyphs);
        if (!tokenized)
            return Result<std::vector<Message>>::failure(tokenized.error());
        Message message = std::move(tokenized).value();
        messages.push_back(std::move(message));
    }
    return Result<std::vector<Message>>::success(std::move(messages));
}

std::string control_marker(std::uint16_t control, std::span<const std::uint16_t> arguments,
                           const std::map<std::uint16_t, std::string>& names) {
    const std::uint16_t family = static_cast<std::uint16_t>(control & 0xff00U);
    const bool strvar =
        family == 0x0100U || family == 0x0300U || family == 0x0400U || family == 0x3400U;
    const std::uint16_t lookup = strvar ? family : control;
    const auto name = names.find(lookup);
    std::string result = "{";
    if (name != names.end()) {
        result += name->second;
    } else {
        static constexpr char hex[] = "0123456789ABCDEF";
        result += "CTRL 0x";
        for (int shift = 12; shift >= 0; shift -= 4)
            result.push_back(hex[(control >> static_cast<unsigned>(shift)) & 0xfU]);
    }
    bool has_value = false;
    const auto append_value = [&result, &has_value](std::uint16_t value) {
        result += has_value ? ", " : " ";
        result += std::to_string(value);
        has_value = true;
    };
    if (strvar)
        append_value(static_cast<std::uint16_t>(control & 0xffU));
    for (const std::uint16_t argument : arguments)
        append_value(argument);
    result.push_back('}');
    return result;
}

Result<std::string> render_text(const Message& message,
                                const std::map<std::uint16_t, std::string>& glyphs,
                                const std::map<std::uint16_t, std::string>& names) {
    std::string text;
    for (std::size_t cursor = 0U; cursor < message.words.size();) {
        const std::uint16_t word = message.words[cursor++];
        if (word != k_escape) {
            const auto glyph = glyphs.find(word);
            if (glyph == glyphs.end())
                return Result<std::string>::failure(
                    invalid("message glyph is absent from the supplied charmap"));
            text += glyph->second;
            continue;
        }
        if (cursor >= message.words.size())
            return Result<std::string>::failure(invalid("normalized message token is truncated"));
        const std::uint16_t kind = message.words[cursor++];
        if (kind == 1U)
            break;
        if (kind == 2U) {
            text.push_back('\n');
        } else if (kind == 3U) {
            text.push_back('\r');
        } else if (kind == 4U) {
            text.push_back('\f');
        } else if (kind == 5U) {
            if (message.words.size() - cursor < 2U)
                return Result<std::string>::failure(
                    invalid("normalized control token is truncated"));
            const std::uint16_t control = message.words[cursor++];
            const std::uint16_t argument_count = message.words[cursor++];
            if (message.words.size() - cursor < argument_count)
                return Result<std::string>::failure(
                    invalid("normalized control arguments are truncated"));
            text += control_marker(
                control,
                std::span<const std::uint16_t>(message.words).subspan(cursor, argument_count),
                names);
            cursor += argument_count;
        } else if (kind == 6U) {
            if (cursor >= message.words.size())
                return Result<std::string>::failure(
                    invalid("normalized trainer-name token is truncated"));
            const std::uint16_t length = message.words[cursor++];
            if (message.words.size() - cursor < length)
                return Result<std::string>::failure(
                    invalid("normalized trainer-name payload is truncated"));
            text += "{TRNAME}";
            cursor += length;
        } else if (kind == 7U) {
            if (cursor >= message.words.size())
                return Result<std::string>::failure(
                    invalid("normalized unsupported-control token is truncated"));
            text += control_marker(message.words[cursor++], {}, names);
        } else {
            return Result<std::string>::failure(
                invalid("normalized message token kind is unknown"));
        }
    }
    return Result<std::string>::success(std::move(text));
}

[[nodiscard]] LiteralValue token_number(double value) {
    if (value == 0.0)
        value = 0.0;
    return LiteralValue{value};
}

[[nodiscard]] LiteralValue token_text(std::string value) { return LiteralValue{std::move(value)}; }

[[nodiscard]] LiteralValue token_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

[[nodiscard]] LiteralValue token_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

// Message token vocabulary. Mirrors FieldMessageText control kinds/names.
[[nodiscard]] bool is_strvar_family(std::uint16_t control) {
    const std::uint16_t family = static_cast<std::uint16_t>(control & 0xff00U);
    return family == 0x0100U || family == 0x0300U || family == 0x0400U || family == 0x3400U;
}

[[nodiscard]] std::string control_kind(std::uint16_t control) {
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

[[nodiscard]] std::optional<std::string> control_name(std::uint16_t control) {
    if (is_strvar_family(control)) {
        const std::uint16_t family = static_cast<std::uint16_t>(control & 0xff00U);
        if (family == 0x0100U)
            return std::string{"STRVAR_1"};
        if (family == 0x0300U)
            return std::string{"STRVAR_3"};
        if (family == 0x0400U)
            return std::string{"STRVAR_4"};
        return std::string{"STRVAR_34"};
    }
    switch (control) {
    case 0x0200U:
        return std::string{"YESNO"};
    case 0x0201U:
        return std::string{"PAUSE"};
    case 0x0202U:
        return std::string{"WAIT"};
    case 0x0203U:
        return std::string{"CURSOR_X"};
    case 0x0204U:
        return std::string{"CURSOR_Y"};
    case 0x0205U:
        return std::string{"ALN_CENTER"};
    case 0x0206U:
        return std::string{"ALN_RIGHT"};
    case 0x0207U:
        return std::string{"UNK_207"};
    case 0x0208U:
        return std::string{"UNK_208"};
    case 0xff00U:
        return std::string{"COLOR"};
    case 0xff01U:
        return std::string{"SIZE"};
    case 0xff02U:
        return std::string{"UNK_FF02"};
    default:
        return std::nullopt;
    }
}

Result<std::size_t> packed_name_token_end(const std::vector<std::uint16_t>& units,
                                          std::size_t index) {
    std::size_t packed_start = index + 1U;
    std::size_t bit_position = 0;
    std::size_t packed_end = packed_start;
    bool terminated = false;
    while (!terminated) {
        const std::size_t unit_offset = bit_position / 15U;
        const std::size_t bit_offset = bit_position % 15U;
        if (packed_start + unit_offset >= units.size())
            return Result<std::size_t>::failure(
                invalid("battle presentation trainer name is truncated"));
        const std::uint16_t unit = units[packed_start + unit_offset];
        const std::size_t first_bits = std::min<std::size_t>(9U, 15U - bit_offset);
        std::uint16_t value =
            static_cast<std::uint16_t>((unit >> bit_offset) & ((1U << first_bits) - 1U));
        if (first_bits < 9U) {
            if (packed_start + unit_offset + 1U >= units.size())
                return Result<std::size_t>::failure(
                    invalid("battle presentation trainer name is truncated"));
            const std::uint16_t next_unit = units[packed_start + unit_offset + 1U];
            value = static_cast<std::uint16_t>(
                value | ((next_unit & ((1U << (9U - first_bits)) - 1U)) << first_bits));
        }
        packed_end = packed_start + unit_offset;
        bit_position += 9U;
        terminated = (value == 0x01ffU);
    }
    std::size_t token_end = packed_end + 1U;
    if (units[packed_end] == 0xffffU && token_end > 0U)
        --token_end;
    return Result<std::size_t>::success(token_end);
}

// Lossless message tokenizer. Mirrors FieldMessageTokenizer.tokenize over
// decrypted code units with the frozen charmap.
[[nodiscard]] Result<LiteralValue>
tokenize_words_internal(const std::vector<std::uint16_t>& units,
                        const std::map<std::uint16_t, std::string>& glyphs) {
    const auto fail = [](std::string_view message) {
        return Result<LiteralValue>::failure(invalid(std::string(message)));
    };
    const auto raw_of = [](const std::vector<std::uint16_t>& words) {
        std::vector<LiteralValue> raw;
        raw.reserve(words.size());
        for (std::uint16_t word : words)
            raw.push_back(token_number(word));
        return token_array(std::move(raw));
    };
    std::vector<LiteralValue> tokens;
    std::size_t index = 0;
    while (index < units.size()) {
        const std::uint16_t code = units[index];
        if (code == 0xffffU) {
            tokens.push_back(token_record({{"kind", token_text("eos")}, {"raw", raw_of({code})}}));
            ++index;
        } else if (code == 0xfffeU) {
            if (index + 3U > units.size())
                return fail("battle presentation extended control is truncated");
            const std::uint16_t control = units[index + 1U];
            const std::uint16_t argument_count = units[index + 2U];
            if (index + 3U + argument_count > units.size())
                return fail("battle presentation control arguments are truncated");
            const auto at = static_cast<std::ptrdiff_t>(index);
            const auto count = static_cast<std::ptrdiff_t>(argument_count);
            std::vector<std::uint16_t> args(units.begin() + at + 3, units.begin() + at + 3 + count);
            std::vector<std::uint16_t> control_raw(units.begin() + at,
                                                   units.begin() + at + 3 + count);
            std::vector<LiteralValue> arg_values;
            arg_values.reserve(args.size());
            for (std::uint16_t arg : args)
                arg_values.push_back(token_number(arg));
            std::vector<std::pair<std::string, LiteralValue>> fields{
                {"kind", token_text(control_kind(control))}, {"control", token_number(control)}};
            if (const auto name = control_name(control))
                fields.emplace_back("name", token_text(*name));
            fields.emplace_back("args", token_array(std::move(arg_values)));
            fields.emplace_back("raw", raw_of(control_raw));
            tokens.push_back(token_record(std::move(fields)));
            index += 3U + argument_count;
            if ((control == 0x0207U || control == 0x0208U) && index < units.size() &&
                units[index] == 0xe000U)
                ++index;
        } else if (code == 0xe000U) {
            tokens.push_back(
                token_record({{"kind", token_text("line_break")}, {"raw", raw_of({code})}}));
            ++index;
        } else if (code == 0x25bcU) {
            tokens.push_back(
                token_record({{"kind", token_text("prompt_break")}, {"raw", raw_of({code})}}));
            ++index;
        } else if (code == 0x25bdU) {
            tokens.push_back(
                token_record({{"kind", token_text("page_break")}, {"raw", raw_of({code})}}));
            ++index;
        } else if (code == 0xf100U) {
            auto token_end_result = packed_name_token_end(units, index);
            if (!token_end_result)
                return fail(token_end_result.error().context);
            const std::size_t token_end = token_end_result.value();
            tokens.push_back(token_record(
                {{"kind", token_text("substitution")},
                 {"control", token_number(0xf100U)},
                 {"name", token_text("TRNAME")},
                 {"args", token_array({})},
                 {"raw", raw_of(std::vector<std::uint16_t>(
                             units.begin() + static_cast<std::ptrdiff_t>(index),
                             units.begin() + static_cast<std::ptrdiff_t>(token_end)))}}));
            index = token_end;
        } else if (code < 0xe000U) {
            const auto found = glyphs.find(code);
            if (found == glyphs.end())
                return fail("battle presentation glyph is absent from the charmap");
            tokens.push_back(token_record({{"kind", token_text("glyph")},
                                           {"code", token_number(code)},
                                           {"text", token_text(found->second)},
                                           {"raw", raw_of({code})}}));
            ++index;
        } else {
            tokens.push_back(token_record({{"kind", token_text("unsupported_control")},
                                           {"control", token_number(code)},
                                           {"args", token_array({})},
                                           {"raw", raw_of({code})}}));
            ++index;
        }
    }
    return Result<LiteralValue>::success(token_array(std::move(tokens)));
}

} // namespace

Result<std::vector<std::string>> decode_text_bank(std::span<const std::byte> member,
                                                  const std::vector<Glyph>& charmap,
                                                  const std::vector<TextControl>& controls) {
    std::map<std::uint16_t, std::string> glyphs;
    for (const Glyph& glyph : charmap) {
        if (glyph.code >= 0xe000U || glyph.text.empty())
            return Result<std::vector<std::string>>::failure(
                invalid("supplied charmap glyph is invalid"));
        const auto [found, inserted] = glyphs.emplace(glyph.code, glyph.text);
        if (!inserted && found->second != glyph.text)
            return Result<std::vector<std::string>>::failure(
                invalid("supplied charmap duplicates a code"));
    }
    std::map<std::uint16_t, std::string> names;
    for (const TextControl& control : controls) {
        if (control.name.empty())
            return Result<std::vector<std::string>>::failure(
                invalid("supplied control name is empty"));
        const auto [found, inserted] = names.emplace(control.code, control.name);
        if (!inserted && found->second != control.name)
            return Result<std::vector<std::string>>::failure(
                invalid("supplied control name is duplicated"));
    }
    auto decoded = decode_and_tokenize(member, glyphs);
    if (!decoded)
        return Result<std::vector<std::string>>::failure(decoded.error());

    std::vector<std::string> texts;
    texts.reserve(decoded.value().size());
    for (const Message& message : decoded.value()) {
        auto text = render_text(message, glyphs, names);
        if (!text)
            return Result<std::vector<std::string>>::failure(text.error());
        texts.push_back(std::move(text).value());
    }
    return Result<std::vector<std::string>>::success(std::move(texts));
}

Result<std::vector<LabeledMessage>> decode_labeled_bank(std::span<const std::byte> member,
                                                        const std::vector<Glyph>& charmap,
                                                        const std::vector<TextControl>& controls) {
    std::map<std::uint16_t, std::string> glyphs;
    for (const Glyph& glyph : charmap) {
        if (glyph.code >= 0xe000U || glyph.text.empty())
            return Result<std::vector<LabeledMessage>>::failure(
                invalid("supplied charmap glyph is invalid"));
        const auto [found, inserted] = glyphs.emplace(glyph.code, glyph.text);
        if (!inserted && found->second != glyph.text)
            return Result<std::vector<LabeledMessage>>::failure(
                invalid("supplied charmap duplicates a code"));
    }
    std::map<std::uint16_t, std::string> names;
    for (const TextControl& control : controls) {
        if (control.name.empty())
            return Result<std::vector<LabeledMessage>>::failure(
                invalid("supplied control name is empty"));
        const auto [found, inserted] = names.emplace(control.code, control.name);
        if (!inserted && found->second != control.name)
            return Result<std::vector<LabeledMessage>>::failure(
                invalid("supplied control name is duplicated"));
    }
    auto decoded = decode_and_tokenize(member, glyphs);
    if (!decoded)
        return Result<std::vector<LabeledMessage>>::failure(decoded.error());
    std::vector<LabeledMessage> labeled;
    labeled.reserve(decoded.value().size());
    for (const Message& message : decoded.value()) {
        auto text = render_text(message, glyphs, names);
        if (!text)
            return Result<std::vector<LabeledMessage>>::failure(text.error());
        labeled.push_back(LabeledMessage{std::move(text).value(), message.words, message.units});
    }
    return Result<std::vector<LabeledMessage>>::success(std::move(labeled));
}

Result<std::vector<LabeledMessage>> decode_g4msg_entries(std::span<const std::byte> bytes,
                                                         const std::vector<TextControl>& controls) {
    const auto fail = [](const char* message) {
        return Result<std::vector<LabeledMessage>>::failure(invalid(message));
    };
    if (bytes.size() < 40U || bytes[0] != std::byte{'G'} || bytes[1] != std::byte{'4'} ||
        bytes[2] != std::byte{'M'} || bytes[3] != std::byte{'S'} || read_u16(bytes, 4U) != 1U)
        return fail("G4MSG header is malformed");
    const std::uint32_t count = read_u32(bytes, 12U);
    const std::uint32_t glyph_count = read_u32(bytes, 16U);
    const std::uint32_t offsets_offset = read_u32(bytes, 20U);
    const std::uint32_t glyph_table_offset = read_u32(bytes, 24U);
    const std::uint32_t glyph_text_offset = read_u32(bytes, 28U);
    const std::uint32_t stream_offset = read_u32(bytes, 32U);
    const std::uint32_t total_size = read_u32(bytes, 36U);
    if (count > k_max_messages || total_size != bytes.size() || offsets_offset > bytes.size() ||
        static_cast<std::uint64_t>(count) + 1U > (bytes.size() - offsets_offset) / 4U ||
        glyph_table_offset > bytes.size() ||
        static_cast<std::uint64_t>(glyph_count) > (bytes.size() - glyph_table_offset) / 8U ||
        glyph_text_offset > bytes.size() || stream_offset > bytes.size())
        return fail("G4MSG layout is invalid");
    std::map<std::uint16_t, std::string> glyphs;
    for (std::uint32_t index = 0; index < glyph_count; ++index) {
        const std::size_t entry = glyph_table_offset + static_cast<std::size_t>(index) * 8U;
        const std::uint16_t code = read_u16(bytes, entry);
        const std::uint16_t length = read_u16(bytes, entry + 2U);
        const std::uint32_t text_offset = read_u32(bytes, entry + 4U);
        if (length == 0U ||
            glyph_text_offset + static_cast<std::uint64_t>(text_offset) + length > bytes.size() ||
            !glyphs
                 .emplace(code, std::string(static_cast<const char*>(static_cast<const void*>(
                                                bytes.data() + glyph_text_offset + text_offset)),
                                            length))
                 .second)
            return fail("G4MSG glyph table is invalid");
    }
    std::map<std::uint16_t, std::string> names;
    for (const TextControl& control : controls) {
        if (control.name.empty())
            return fail("supplied control name is empty");
        const auto [found, inserted] = names.emplace(control.code, control.name);
        if (!inserted && found->second != control.name)
            return fail("supplied control name is duplicated");
    }
    std::vector<std::uint32_t> offsets;
    offsets.reserve(static_cast<std::size_t>(count) + 1U);
    for (std::uint32_t index = 0; index <= count; ++index)
        offsets.push_back(read_u32(bytes, offsets_offset + static_cast<std::size_t>(index) * 4U));
    std::vector<LabeledMessage> labeled;
    labeled.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        const std::uint32_t begin = offsets[index];
        const std::uint32_t end = offsets[index + 1U];
        const std::uint64_t stream_end =
            static_cast<std::uint64_t>(stream_offset) + static_cast<std::uint64_t>(end) * 2U;
        if (end < begin || stream_end > bytes.size())
            return fail("G4MSG word stream is invalid");
        Message message;
        message.words.reserve(end - begin);
        for (std::uint32_t word = begin; word < end; ++word)
            message.words.push_back(
                read_u16(bytes, stream_offset + static_cast<std::size_t>(word) * 2U));
        auto text = render_text(message, glyphs, names);
        if (!text)
            return Result<std::vector<LabeledMessage>>::failure(text.error());
        labeled.push_back(LabeledMessage{std::move(text).value(), std::move(message.words), {}});
    }
    return Result<std::vector<LabeledMessage>>::success(std::move(labeled));
}

Result<std::vector<std::byte>> compile_bank(std::span<const std::byte> member,
                                            std::uint32_t bank_id,
                                            const std::vector<Glyph>& charmap) {
    std::map<std::uint16_t, std::string> glyphs;
    for (const Glyph& glyph : charmap) {
        if (glyph.code >= 0xe000U || glyph.text.empty())
            return Result<std::vector<std::byte>>::failure(
                invalid("supplied charmap glyph is invalid"));
        const auto [found, inserted] = glyphs.emplace(glyph.code, glyph.text);
        if (!inserted && found->second != glyph.text)
            return Result<std::vector<std::byte>>::failure(
                invalid("supplied charmap duplicates a code"));
    }
    auto decoded = decode_and_tokenize(member, glyphs);
    if (!decoded)
        return Result<std::vector<std::byte>>::failure(decoded.error());

    std::uint64_t word_count = 0;
    std::vector<std::uint32_t> offsets{0U};
    std::map<std::uint16_t, std::string> used_glyphs;
    for (const Message& message : decoded.value()) {
        word_count += message.words.size();
        if (word_count > std::numeric_limits<std::uint32_t>::max())
            return Result<std::vector<std::byte>>::failure(
                invalid("G4MSG word stream exceeds u32"));
        offsets.push_back(static_cast<std::uint32_t>(word_count));
        for (std::uint16_t code : message.glyph_codes)
            used_glyphs.emplace(code, glyphs.at(code));
    }
    const std::uint64_t message_count = decoded.value().size();
    const std::uint64_t glyph_count = used_glyphs.size();
    const std::uint64_t glyph_table_offset = 40ULL + 4ULL * (message_count + 1ULL);
    const std::uint64_t glyph_text_offset = glyph_table_offset + 8ULL * glyph_count;
    std::uint64_t text_bytes = 0;
    for (const auto& [_, text] : used_glyphs) {
        if (text.size() > 65535U)
            return Result<std::vector<std::byte>>::failure(invalid("G4MSG glyph text exceeds u16"));
        text_bytes += text.size();
    }
    const std::uint64_t stream_offset = (glyph_text_offset + text_bytes + 1ULL) & ~1ULL;
    const std::uint64_t total_size = stream_offset + 2ULL * word_count;
    if (total_size > std::numeric_limits<std::uint32_t>::max())
        return Result<std::vector<std::byte>>::failure(invalid("G4MSG output exceeds u32 size"));

    std::vector<std::byte> output(static_cast<std::size_t>(total_size));
    output[0] = std::byte{'G'};
    output[1] = std::byte{'4'};
    output[2] = std::byte{'M'};
    output[3] = std::byte{'S'};
    write_u16(output, 4U, 1U);
    write_u16(output, 6U, 40U);
    write_u32(output, 8U, bank_id);
    write_u32(output, 12U, static_cast<std::uint32_t>(message_count));
    write_u32(output, 16U, static_cast<std::uint32_t>(glyph_count));
    write_u32(output, 20U, 40U);
    write_u32(output, 24U, static_cast<std::uint32_t>(glyph_table_offset));
    write_u32(output, 28U, static_cast<std::uint32_t>(glyph_text_offset));
    write_u32(output, 32U, static_cast<std::uint32_t>(stream_offset));
    write_u32(output, 36U, static_cast<std::uint32_t>(total_size));
    for (std::size_t index = 0; index < offsets.size(); ++index)
        write_u32(output, 40U + index * 4U, offsets[index]);

    std::size_t text_offset = 0;
    std::size_t glyph_position = 0;
    for (const auto& [code, text] : used_glyphs) {
        const std::size_t entry =
            static_cast<std::size_t>(glyph_table_offset) + glyph_position * 8U;
        write_u16(output, entry, code);
        write_u16(output, entry + 2U, static_cast<std::uint16_t>(text.size()));
        write_u32(output, entry + 4U, static_cast<std::uint32_t>(text_offset));
        std::copy(text.begin(), text.end(),
                  static_cast<char*>(
                      static_cast<void*>(output.data() + glyph_text_offset + text_offset)));
        text_offset += text.size();
        ++glyph_position;
    }
    std::size_t stream_position = static_cast<std::size_t>(stream_offset);
    for (const Message& message : decoded.value()) {
        for (std::uint16_t word : message.words) {
            write_u16(output, stream_position, word);
            stream_position += 2U;
        }
    }
    return Result<std::vector<std::byte>>::success(std::move(output));
}

Result<LiteralValue> tokenize_words(const std::vector<std::uint16_t>& words,
                                    const std::map<std::uint16_t, std::string>& glyphs) {
    return tokenize_words_internal(words, glyphs);
}

} // namespace portemon::runtime::producer::messages
