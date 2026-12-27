// Checked trainer-catalog normalization for the closed hgss.trainers operation.
#include "runtime/src/producer/battle/trainers.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <map>
#include <set>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::trainers {
namespace {

using FieldList = std::vector<std::pair<std::string, LiteralValue>>;

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_boolean(bool value) { return LiteralValue{value}; }

LiteralValue literal_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(LiteralEntry{LiteralKey{static_cast<std::int64_t>(index + 1)},
                                              std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_record(FieldList fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back(LiteralEntry{LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_indexed(std::map<std::uint32_t, LiteralValue> rows) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(rows.size());
    for (auto& [key, value] : rows)
        table->entries.push_back(
            LiteralEntry{LiteralKey{static_cast<std::int64_t>(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

constexpr std::uint16_t k_message_escape = 0xffff;
constexpr std::uint32_t k_trainer_name_eos = 0x1ff;
constexpr std::uint16_t k_trainer_name_marker = 0xf100;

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

Result<std::uint16_t> read_packed_unit(const std::vector<std::uint16_t>& packed,
                                       std::size_t index) {
    if (index < packed.size())
        return Result<std::uint16_t>::success(packed[index]);
    // The Lua unpacker appends one EOS unit after the packed payload; a read
    // exactly there observes EOS, anything past it is truncated.
    if (index == packed.size())
        return Result<std::uint16_t>::success(k_message_escape);
    return Result<std::uint16_t>::failure(invalid("packed trainer name is truncated"));
}

// Unpacks one TRNAME raw payload (leading 0xF100 marker plus packed units)
// into glyph codes, mirroring FieldMessageTokenizer.trainerNameGlyphs: 9-bit
// codes packed into 15-bit units until the 0x1FF terminator.
Result<std::vector<std::uint16_t>> unpack_trainer_name(std::span<const std::uint16_t> raw) {
    if (raw.empty() || raw[0] != k_trainer_name_marker)
        return Result<std::vector<std::uint16_t>>::failure(
            invalid("trainer name carries no packed substitution"));
    std::vector<std::uint16_t> packed(raw.begin() + 1, raw.end());
    std::vector<std::uint16_t> codes;
    std::size_t bit_position = 0;
    while (true) {
        const std::size_t unit_offset = bit_position / 15U;
        const std::size_t bit_offset = bit_position % 15U;
        auto unit = read_packed_unit(packed, unit_offset);
        if (!unit)
            return Result<std::vector<std::uint16_t>>::failure(unit.error());
        const std::size_t first_bits = std::min<std::size_t>(9U, 15U - bit_offset);
        std::uint32_t value =
            (static_cast<std::uint32_t>(unit.value()) >> bit_offset) & ((1U << first_bits) - 1U);
        if (first_bits < 9U) {
            auto next = read_packed_unit(packed, unit_offset + 1U);
            if (!next)
                return Result<std::vector<std::uint16_t>>::failure(next.error());
            value |= (static_cast<std::uint32_t>(next.value()) & ((1U << (9U - first_bits)) - 1U))
                     << first_bits;
        }
        bit_position += 9U;
        if (value == k_trainer_name_eos)
            return Result<std::vector<std::uint16_t>>::success(std::move(codes));
        if (value > 0xffffU)
            return Result<std::vector<std::uint16_t>>::failure(
                invalid("packed trainer-name code is out of range"));
        codes.push_back(static_cast<std::uint16_t>(value));
    }
}

// Tokenizes one names-bank message into its display name, mirroring
// FieldMessageTokenizer.trainerNameGlyphArray: EOS ends the name, packed
// TRNAME substitutions expand to glyphs, and any other token kind fails.
// Trailing words after EOS are ignored, matching the Lua break.
Result<std::string> decode_display_name(const std::vector<std::uint16_t>& words,
                                        const std::map<std::uint16_t, std::string>& glyphs) {
    std::string name;
    std::size_t cursor = 0;
    while (cursor < words.size()) {
        const std::uint16_t word = words[cursor++];
        if (word != k_message_escape) {
            // Plain glyph codes precede any TRNAME substitution in some
            // retail names; the Lua tokenizer accepts them as glyph tokens.
            const auto found = glyphs.find(word);
            if (found == glyphs.end())
                return Result<std::string>::failure(
                    invalid("trainer name code has no charmap display text"));
            name += found->second;
            continue;
        }
        if (cursor >= words.size())
            return Result<std::string>::failure(invalid("trainer name token is truncated"));
        const std::uint16_t kind = words[cursor++];
        if (kind == 1U) {
            break;
        }
        if (kind != 6U) {
            return Result<std::string>::failure(invalid("trainer name carries a non-glyph token"));
        }
        if (cursor >= words.size())
            return Result<std::string>::failure(invalid("trainer name payload is truncated"));
        const std::uint16_t length = words[cursor++];
        if (words.size() - cursor < length)
            return Result<std::string>::failure(invalid("trainer name payload is truncated"));
        auto codes =
            unpack_trainer_name(std::span<const std::uint16_t>(words).subspan(cursor, length));
        if (!codes)
            return Result<std::string>::failure(codes.error());
        cursor += length;
        for (std::uint16_t code : codes.value()) {
            const auto found = glyphs.find(code);
            if (found == glyphs.end())
                return Result<std::string>::failure(
                    invalid("packed trainer-name code has no charmap display text"));
            name += found->second;
        }
    }
    return Result<std::string>::success(std::move(name));
}

Result<std::string> speech_selector(std::uint32_t trainer_index) {
    // Mirrors Hashing.hashLua({trainerIndex, role="battle-speech"}) exactly:
    // LuaWriter emits sorted string keys with two-space indent.
    const std::string encoded =
        "return {\n  role = \"battle-speech\",\n  trainerIndex = " + std::to_string(trainer_index) +
        ",\n}\n";
    const auto bytes = std::as_bytes(std::span(encoded));
    return Result<std::string>::success("trainer-speech:" + codec::sha1_hex(bytes));
}

struct TrainerKeyMaps final {
    std::map<std::uint32_t, std::string> species;
    std::map<std::uint32_t, std::string> items;
    std::map<std::uint32_t, std::string> moves;
    std::map<std::uint16_t, std::string> glyphs;
    std::map<std::uint16_t, std::string> control_names;
    std::vector<messages::Glyph> message_glyphs;
    std::vector<messages::TextControl> message_controls;
};

[[nodiscard]] Result<TrainerKeyMaps> build_trainer_key_maps(const TrainersOperation& operation) {
    TrainerKeyMaps maps;
    for (const MonCatalogKey& row : operation.species_keys) {
        if (row.key.empty() || !maps.species.emplace(row.native_id, row.key).second)
            return Result<TrainerKeyMaps>::failure(invalid("trainer species keys are invalid"));
    }
    for (const MonCatalogKey& row : operation.item_keys) {
        if (row.key.empty() || !maps.items.emplace(row.native_id, row.key).second)
            return Result<TrainerKeyMaps>::failure(invalid("trainer item keys are invalid"));
    }
    for (const MonCatalogKey& row : operation.move_keys) {
        if (row.key.empty() || !maps.moves.emplace(row.native_id, row.key).second)
            return Result<TrainerKeyMaps>::failure(invalid("trainer move keys are invalid"));
    }
    for (const ItemsGlyph& glyph : operation.glyphs) {
        if (glyph.text.empty() || !maps.glyphs.emplace(glyph.code, glyph.text).second)
            return Result<TrainerKeyMaps>::failure(invalid("trainer charmap glyph is invalid"));
    }
    for (const ItemsTextControl& control : operation.text_controls) {
        if (control.name.empty() || !maps.control_names.emplace(control.code, control.name).second)
            return Result<TrainerKeyMaps>::failure(invalid("trainer charmap control is invalid"));
    }
    maps.message_glyphs.reserve(operation.glyphs.size());
    for (const ItemsGlyph& glyph : operation.glyphs)
        maps.message_glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    maps.message_controls.reserve(operation.text_controls.size());
    for (const ItemsTextControl& control : operation.text_controls)
        maps.message_controls.push_back(messages::TextControl{control.code, control.name});

    return Result<TrainerKeyMaps>::success(std::move(maps));
}

[[nodiscard]] Result<std::monostate>
decode_trainer_names(const TrainersOperation& operation, const TrainerMemberLists& members,
                     const std::vector<messages::Glyph>& message_glyphs,
                     const std::vector<messages::TextControl>& message_controls,
                     const std::map<std::uint16_t, std::string>& glyphs,
                     std::vector<std::string>& names) {
    if (operation.trainer_names_bank >= members.messages.size())
        return Result<std::monostate>::failure(invalid("trainer names bank is missing"));
    const std::vector<std::byte>& names_bytes = members.messages[operation.trainer_names_bank];
    auto labeled = messages::decode_labeled_bank(
        std::span<const std::byte>(names_bytes.data(), names_bytes.size()), message_glyphs,
        message_controls);
    if (!labeled)
        return Result<std::monostate>::failure(labeled.error());
    names.reserve(labeled.value().size());
    for (const messages::LabeledMessage& message : labeled.value()) {
        auto name = decode_display_name(message.words, glyphs);
        if (!name)
            return Result<std::monostate>::failure(name.error());
        names.push_back(std::move(name).value());
    }

    return Result<std::monostate>::success();
}

using FieldMessageMap = std::map<std::uint32_t, std::map<std::uint32_t, std::uint32_t>>;

[[nodiscard]] Result<std::monostate>
decode_trainer_field_messages(const TrainersOperation& operation, const TrainerMemberLists& members,
                              FieldMessageMap& field_messages) {
    if (operation.field_message_member >= members.offsets.size() ||
        operation.field_message_member >= members.pairs.size())
        return Result<std::monostate>::failure(
            invalid("trainer field-message members are missing"));
    const std::vector<std::byte>& offsets_bytes = members.offsets[operation.field_message_member];
    const std::vector<std::byte>& pairs_bytes = members.pairs[operation.field_message_member];
    const std::span<const std::byte> offsets(offsets_bytes.data(), offsets_bytes.size());
    const std::span<const std::byte> pairs(pairs_bytes.data(), pairs_bytes.size());
    if (offsets.size() % operation.field_offset_size != 0U)
        return Result<std::monostate>::failure(
            invalid("trainer message offsets are not an aligned u16 table"));
    if (pairs.size() % operation.field_pair_size != 0U)
        return Result<std::monostate>::failure(
            invalid("trainer message pairs are not an aligned record table"));
    const std::size_t pair_count = pairs.size() / operation.field_pair_size;
    const std::size_t trainer_count = offsets.size() / operation.field_offset_size;
    for (std::uint32_t trainer_index = 0; trainer_index < trainer_count; ++trainer_index) {
        const std::size_t base =
            static_cast<std::size_t>(trainer_index) * operation.field_offset_size;
        const std::uint32_t start = read_u16(offsets, base);
        if (static_cast<std::size_t>(start) > pairs.size() ||
            static_cast<std::size_t>(start) % operation.field_pair_size != 0U)
            return Result<std::monostate>::failure(
                invalid("trainer has an out-of-range message offset"));
        std::map<std::uint32_t, std::uint32_t> kinds;
        std::size_t cursor = static_cast<std::size_t>(start) / operation.field_pair_size;
        while (cursor < pair_count) {
            const std::size_t record = cursor * operation.field_pair_size;
            const std::uint32_t record_trainer = read_u16(pairs, record);
            const std::uint32_t kind = read_u16(pairs, record + 2U);
            if (record_trainer != trainer_index)
                break;
            if (!kinds.contains(kind))
                kinds.emplace(kind, static_cast<std::uint32_t>(cursor));
            ++cursor;
        }
        if (!kinds.empty())
            field_messages.emplace(trainer_index, std::move(kinds));
    }

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::vector<LiteralValue>>
encode_trainer_party(std::span<const std::byte> party, std::uint32_t member_count,
                     std::uint32_t member_size, std::uint32_t trainer_type,
                     const TrainersLayout& layout,
                     const std::map<std::uint32_t, std::string>& species,
                     const std::map<std::uint32_t, std::string>& items,
                     const std::map<std::uint32_t, std::string>& moves) {
    std::vector<LiteralValue> party_members;
    party_members.reserve(member_count);
    for (std::uint32_t slot = 0; slot < member_count; ++slot) {
        const std::size_t base = static_cast<std::size_t>(slot) * member_size;
        const std::span<const std::byte> member = party.subspan(base, member_size);
        const std::uint32_t difficulty = std::to_integer<std::uint8_t>(member[0]);
        const std::uint32_t gender_ability = std::to_integer<std::uint8_t>(member[1]);
        const std::uint32_t level = read_u16(member, 2U);
        const std::uint32_t species_word = read_u16(member, 4U);
        const std::uint32_t species_id = species_word & layout.species_mask;
        const std::uint32_t form = species_word >> layout.form_shift;
        const auto species_key = species.find(species_id);
        if (species_key == species.end())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("trainer references an unknown species"));
        std::size_t cursor = 6;
        std::string held_item = "NONE";
        const bool has_item = trainer_type == 2U || trainer_type == 3U;
        const bool has_moves = trainer_type == 1U || trainer_type == 3U;
        if (has_item) {
            const std::uint32_t item_id = read_u16(member, cursor);
            cursor += 2;
            const auto item_key = items.find(item_id);
            if (item_key == items.end())
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("trainer references an unknown item"));
            held_item = item_key->second;
        }
        std::vector<LiteralValue> custom_moves;
        if (has_moves) {
            for (int move_slot = 0; move_slot < 4; ++move_slot) {
                const std::uint32_t move_id = read_u16(member, cursor);
                cursor += 2;
                if (move_id == 0U)
                    continue;
                const auto move_key = moves.find(move_id);
                if (move_key == moves.end())
                    return Result<std::vector<LiteralValue>>::failure(
                        invalid("trainer references an unknown move"));
                custom_moves.push_back(literal_string(move_key->second));
            }
        }
        const std::uint32_t capsule = read_u16(member, cursor);
        FieldList template_fields{
            {"species", literal_string(species_key->second)},
            {"form", literal_number(form)},
            {"level", literal_number(level)},
            {"difficulty", literal_number(difficulty)},
            {"heldItem", literal_string(held_item)},
            {"identityPolicy", literal_string("native_pid")},
            {"identityParams",
             literal_record({{"genderOverride", literal_number(gender_ability % 16U)},
                             {"abilityOverride", literal_number((gender_ability / 16U) % 16U)},
                             {"capsule", literal_number(capsule)}})}};
        // Custom-move parties carry their surviving move list; default
        // movesets stay unbuilt, so the key is omitted entirely.
        if (has_moves) {
            template_fields.insert(template_fields.begin() + 5,
                                   {"moves", literal_array(std::move(custom_moves))});
        }
        party_members.push_back(literal_record(std::move(template_fields)));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(party_members));
}

[[nodiscard]] Result<std::vector<LiteralValue>>
encode_trainer_carried_items(std::span<const std::byte> header,
                             const std::map<std::uint32_t, std::string>& items) {
    std::vector<LiteralValue> carried;
    for (std::size_t slot = 0; slot < 4; ++slot) {
        const std::uint32_t item_id = read_u16(header, 4U + slot * 2U);
        if (item_id == 0U)
            continue;
        const auto item_key = items.find(item_id);
        if (item_key == items.end())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("trainer references an unknown item"));
        carried.push_back(literal_string(item_key->second));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(carried));
}

[[nodiscard]] Result<std::optional<LiteralValue>>
encode_trainer_record(const TrainersOperation& operation, const TrainerMemberLists& members,
                      const TrainersLayout& layout, std::uint32_t trainer_index,
                      const std::map<std::uint32_t, std::string>& species,
                      const std::map<std::uint32_t, std::string>& items,
                      const std::map<std::uint32_t, std::string>& moves,
                      const std::vector<std::string>& names,
                      const std::map<std::uint32_t, std::uint32_t>& prize_rates,
                      const FieldMessageMap& field_messages) {
    const std::vector<std::byte>& header_bytes = members.headers[trainer_index];
    if (header_bytes.size() != layout.record_size)
        return Result<std::optional<LiteralValue>>::failure(
            invalid("trainer header has an unexpected size"));
    const std::span<const std::byte> header(header_bytes.data(), header_bytes.size());
    const std::uint32_t trainer_type = std::to_integer<std::uint8_t>(header[0]);
    const std::uint32_t trainer_class = std::to_integer<std::uint8_t>(header[1]);
    const std::uint32_t member_count = std::to_integer<std::uint8_t>(header[3]);
    if (trainer_type >= layout.member_sizes.size())
        return Result<std::optional<LiteralValue>>::failure(
            invalid("trainer selects an unknown party variant"));
    if (member_count == 0U) {
        // Member zero and empty parties are TRAINER_NONE sentinels.
        return Result<std::optional<LiteralValue>>::success(std::nullopt);
    }
    if (trainer_index >= members.parties.size())
        return Result<std::optional<LiteralValue>>::failure(
            invalid("trainer party member is missing"));
    const std::vector<std::byte>& party_bytes = members.parties[trainer_index];
    const std::uint32_t member_size = layout.member_sizes[trainer_type];
    const std::uint64_t expected = static_cast<std::uint64_t>(member_count) * member_size;
    const std::uint64_t aligned =
        expected +
        (layout.member_alignment - expected % layout.member_alignment) % layout.member_alignment;
    if (party_bytes.size() != expected && party_bytes.size() != aligned)
        return Result<std::optional<LiteralValue>>::failure(
            invalid("trainer party has an unexpected size"));
    const std::span<const std::byte> party(party_bytes.data(), party_bytes.size());

    auto party_result = encode_trainer_party(party, member_count, member_size, trainer_type, layout,
                                             species, items, moves);
    if (!party_result)
        return Result<std::optional<LiteralValue>>::failure(party_result.error());
    std::vector<LiteralValue> party_members = std::move(party_result).value();

    auto carried_result = encode_trainer_carried_items(header, items);
    if (!carried_result)
        return Result<std::optional<LiteralValue>>::failure(carried_result.error());
    std::vector<LiteralValue> carried = std::move(carried_result).value();

    LiteralValue name_reference;
    if (trainer_class == layout.rival_class) {
        name_reference = literal_record({{"rival", literal_boolean(true)}});
    } else {
        if (trainer_index >= names.size() || names[trainer_index].empty())
            return Result<std::optional<LiteralValue>>::failure(
                invalid("trainer has no source display name"));
        name_reference = literal_record({{"name", literal_string(names[trainer_index])}});
    }

    const auto prize = prize_rates.find(trainer_class);
    if (prize == prize_rates.end())
        return Result<std::optional<LiteralValue>>::failure(
            invalid("trainer names a class outside the pinned payout table"));
    std::string johto = operation.encounter_music.default_johto;
    std::string kanto = operation.encounter_music.default_kanto;
    for (const TrainersEncounterMusicEntry& entry : operation.encounter_music.entries) {
        if (entry.trainer_class == trainer_class) {
            johto = entry.johto;
            kanto = entry.kanto;
            break;
        }
    }

    const std::uint32_t ai_flags = read_u32(header, 12U);
    const bool double_battle = read_u32(header, 16U) != 0U;
    std::vector<LiteralValue> passes;
    for (std::uint32_t bit = 0; bit < 32U; ++bit) {
        if (((ai_flags >> bit) & 1U) != 0U && bit != layout.ai_doubles_bit)
            passes.push_back(literal_string("ai_pass_" + std::to_string(bit)));
    }
    auto selector = speech_selector(trainer_index);
    if (!selector)
        return Result<std::optional<LiteralValue>>::failure(selector.error());
    FieldList record{{"trainerClass", literal_number(trainer_class)},
                     {"nameReference", std::move(name_reference)},
                     {"party", literal_array(std::move(party_members))},
                     {"aiPasses", literal_array(std::move(passes))},
                     {"doubleBattle", literal_boolean(double_battle)},
                     {"items", literal_array(std::move(carried))},
                     {"prizeMoney", literal_record({{"trainerClass", literal_number(trainer_class)},
                                                    {"classRate", literal_number(prize->second)}})},
                     {"messageSelectors", literal_record({{"intro", literal_number(0U)},
                                                          {"lose", literal_number(1U)},
                                                          {"after", literal_number(2U)}})},
                     {"speechSelector", literal_string(std::move(selector).value())},
                     {"encounterMusic", literal_record({{"johto", literal_string(johto)},
                                                        {"kanto", literal_string(kanto)}})}};
    const auto field = field_messages.find(trainer_index);
    if (field != field_messages.end()) {
        std::map<std::uint32_t, LiteralValue> kinds;
        for (const auto& [kind, message_index] : field->second)
            kinds.emplace(kind, literal_number(message_index));
        record.push_back({"fieldMessages", literal_indexed(std::move(kinds))});
    }
    return Result<std::optional<LiteralValue>>::success(literal_record(std::move(record)));
}

[[nodiscard]] Result<std::monostate>
encode_trainer_movement_rows(const TrainersOperation& operation, FieldList& movement_rows) {
    if (operation.movement_types.size() != 57U)
        return Result<std::monostate>::failure(invalid("trainer movement table must cover 0..56"));
    std::set<std::string> seen_movement;
    for (std::uint32_t raw = 0; raw < 57U; ++raw) {
        const std::string& semantic = operation.movement_types[raw];
        if (semantic.empty() || !seen_movement.insert(semantic).second)
            return Result<std::monostate>::failure(
                invalid("trainer movement profiles are invalid"));
        movement_rows.emplace_back(semantic, literal_number(raw));
    }

    return Result<std::monostate>::success();
}

} // namespace

Result<LiteralValue> assemble_catalog(const TrainersOperation& operation,
                                      const TrainerMemberLists& members) {
    auto maps_result = build_trainer_key_maps(operation);
    if (!maps_result)
        return Result<LiteralValue>::failure(maps_result.error());
    TrainerKeyMaps maps = std::move(maps_result).value();
    std::vector<std::string> names;
    if (auto checked = decode_trainer_names(operation, members, maps.message_glyphs,
                                            maps.message_controls, maps.glyphs, names);
        !checked)
        return Result<LiteralValue>::failure(checked.error());
    FieldMessageMap field_messages;
    if (auto checked = decode_trainer_field_messages(operation, members, field_messages); !checked)
        return Result<LiteralValue>::failure(checked.error());
    const TrainersLayout& layout = operation.layout;
    std::map<std::uint32_t, std::uint32_t> prize_rates;
    for (const TrainersPrizeRate& row : operation.prize_rates)
        prize_rates.emplace(row.trainer_class, row.rate);
    std::map<std::uint32_t, LiteralValue> trainers;
    for (std::uint32_t trainer_index = 0; trainer_index < members.headers.size(); ++trainer_index) {
        auto encoded =
            encode_trainer_record(operation, members, layout, trainer_index, maps.species,
                                  maps.items, maps.moves, names, prize_rates, field_messages);
        if (!encoded)
            return Result<LiteralValue>::failure(encoded.error());
        if (auto record = std::move(encoded).value(); record)
            trainers.emplace(trainer_index, std::move(*record));
    }
    FieldList movement_rows;
    if (auto checked = encode_trainer_movement_rows(operation, movement_rows); !checked)
        return Result<LiteralValue>::failure(checked.error());
    return Result<LiteralValue>::success(
        literal_record({{"schema", literal_string(std::string(schema_ids::trainer_catalog_schema))},
                        {"version", literal_record({{"id", literal_string(operation.version_id)}})},
                        {"trainers", literal_indexed(std::move(trainers))},
                        {"nativeMovementByType", literal_record(std::move(movement_rows))},
                        {"fieldMessageBank", literal_number(operation.field_message_bank)}}));
}

} // namespace portemon::runtime::producer::trainers
