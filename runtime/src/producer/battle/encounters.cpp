// Checked encounter-table normalization for the closed hgss.encounters operation.
#include "runtime/src/producer/battle/encounters.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <map>
#include <utility>

namespace portemon::runtime::producer::encounters {
namespace {

using FieldList = std::vector<std::pair<std::string, LiteralValue>>;

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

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

Result<std::string> resolve_species(std::uint32_t member_id, std::uint32_t species_id,
                                    const std::map<std::uint32_t, std::string>& species) {
    const auto found = species.find(species_id);
    if (found == species.end() || species_id == 0U)
        return Result<std::string>::failure(invalid(
            "encounter member " + std::to_string(member_id) + " carries an unknown species"));
    return Result<std::string>::success(found->second);
}

Result<std::string> resolve_slot_species(std::uint32_t member_id, std::uint32_t species_id,
                                         const std::map<std::uint32_t, std::string>& species) {
    // A zero slot species marks an inert slot: it projects to the NONE
    // sentinel with its slot order preserved.
    const auto none = species.find(0U);
    if (species_id == 0U) {
        if (none == species.end())
            return Result<std::string>::failure(
                invalid("encounter species catalog carries no NONE sentinel"));
        return Result<std::string>::success(none->second);
    }
    return resolve_species(member_id, species_id, species);
}

struct DecodedSlot final {
    std::string species;
    std::uint32_t min_level = 0;
    std::uint32_t max_level = 0;
    std::uint32_t weight = 0;
};

Result<std::vector<DecodedSlot>>
decode_land_array(std::uint32_t member_id, const codec::Reader& reader, std::uint32_t offset,
                  const std::vector<std::uint32_t>& weights,
                  const std::map<std::uint32_t, std::string>& species, std::uint32_t slots,
                  std::uint32_t levels_offset) {
    auto levels_bytes = reader.bytes(levels_offset, slots);
    if (!levels_bytes)
        return Result<std::vector<DecodedSlot>>::failure(levels_bytes.error());
    std::vector<DecodedSlot> result;
    result.reserve(slots);
    for (std::uint32_t slot = 0; slot < slots; ++slot) {
        auto species_id = reader.u16le(offset + slot * 2U);
        if (!species_id)
            return Result<std::vector<DecodedSlot>>::failure(species_id.error());
        auto key = resolve_slot_species(member_id, species_id.value(), species);
        if (!key)
            return Result<std::vector<DecodedSlot>>::failure(key.error());
        const std::uint32_t level = std::to_integer<std::uint8_t>(levels_bytes.value()[slot]);
        DecodedSlot decoded;
        decoded.species = std::move(key).value();
        decoded.min_level = level;
        decoded.max_level = level;
        decoded.weight = weights[slot];
        result.push_back(std::move(decoded));
    }
    return Result<std::vector<DecodedSlot>>::success(std::move(result));
}

Result<std::vector<DecodedSlot>>
decode_water_array(std::uint32_t member_id, const codec::Reader& reader, std::uint32_t offset,
                   std::uint32_t count, const std::vector<std::uint32_t>& weights,
                   const std::map<std::uint32_t, std::string>& species) {
    std::vector<DecodedSlot> result;
    result.reserve(count);
    for (std::uint32_t slot = 0; slot < count; ++slot) {
        const std::uint32_t base = offset + slot * 4U;
        auto min_level = reader.u8(base);
        auto max_level = reader.u8(base + 1U);
        auto species_id = reader.u16le(base + 2U);
        if (!min_level || !max_level || !species_id)
            return Result<std::vector<DecodedSlot>>::failure(!min_level   ? min_level.error()
                                                             : !max_level ? max_level.error()
                                                                          : species_id.error());
        if (min_level.value() > max_level.value())
            return Result<std::vector<DecodedSlot>>::failure(
                invalid("encounter member carries an inverted level window"));
        auto key = resolve_slot_species(member_id, species_id.value(), species);
        if (!key)
            return Result<std::vector<DecodedSlot>>::failure(key.error());
        DecodedSlot decoded;
        decoded.species = std::move(key).value();
        decoded.min_level = min_level.value();
        decoded.max_level = max_level.value();
        decoded.weight = weights[slot];
        result.push_back(std::move(decoded));
    }
    return Result<std::vector<DecodedSlot>>::success(std::move(result));
}

LiteralValue encode_slots(const std::vector<DecodedSlot>& slots) {
    std::vector<LiteralValue> entries;
    entries.reserve(slots.size());
    for (const DecodedSlot& slot : slots)
        entries.push_back(literal_record({{"species", literal_string(slot.species)},
                                          {"form", literal_number(0U)},
                                          {"minLevel", literal_number(slot.min_level)},
                                          {"maxLevel", literal_number(slot.max_level)},
                                          {"weight", literal_number(slot.weight)}}));
    return literal_array(std::move(entries));
}

Result<LiteralValue> encode_replacement(std::uint32_t member_id, std::uint32_t species_id,
                                        std::uint32_t slot, std::string_view game,
                                        const std::map<std::uint32_t, std::string>& species) {
    // A zero replacement field is the native NONE sentinel: the map carries
    // no replacement there. It projects to the NONE key, never to a species.
    if (species_id == 0U) {
        const auto none = species.find(0U);
        if (none == species.end())
            return Result<LiteralValue>::failure(
                invalid("encounter species catalog carries no NONE sentinel"));
        return Result<LiteralValue>::success(
            literal_record({{"species", literal_string(none->second)},
                            {"slot", literal_number(slot)},
                            {"game", literal_string(std::string(game))}}));
    }
    auto key = resolve_species(member_id, species_id, species);
    if (!key)
        return Result<LiteralValue>::failure(key.error());
    return Result<LiteralValue>::success(
        literal_record({{"species", literal_string(std::move(key).value())},
                        {"slot", literal_number(slot)},
                        {"game", literal_string(std::string(game))}}));
}

Result<LiteralValue> decode_member(const EncountersOperation& operation, std::uint32_t member_id,
                                   std::span<const std::byte> bytes,
                                   const std::map<std::uint32_t, std::string>& species) {
    const EncounterLayout& layout = operation.layout;
    if (bytes.size() != layout.member_size)
        return Result<LiteralValue>::failure(invalid("encounter member has an unexpected size"));
    const codec::Reader reader(bytes);
    const EncounterLayoutOffsets& offsets = layout.offsets;
    const auto read_u8 = [&reader](std::uint32_t offset) -> Result<std::uint32_t> {
        auto value = reader.u8(offset);
        if (!value)
            return Result<std::uint32_t>::failure(value.error());
        return Result<std::uint32_t>::success(value.value());
    };
    const auto read_u16 = [&reader](std::uint32_t offset) -> Result<std::uint32_t> {
        auto value = reader.u16le(offset);
        if (!value)
            return Result<std::uint32_t>::failure(value.error());
        return Result<std::uint32_t>::success(value.value());
    };
    auto morning =
        decode_land_array(member_id, reader, offsets.morning, operation.slot_weights.land, species,
                          layout.land_slots, offsets.land_levels);
    if (!morning)
        return Result<LiteralValue>::failure(morning.error());
    auto day = decode_land_array(member_id, reader, offsets.day, operation.slot_weights.land,
                                 species, layout.land_slots, offsets.land_levels);
    if (!day)
        return Result<LiteralValue>::failure(day.error());
    auto night = decode_land_array(member_id, reader, offsets.night, operation.slot_weights.land,
                                   species, layout.land_slots, offsets.land_levels);
    if (!night)
        return Result<LiteralValue>::failure(night.error());
    auto surf = decode_water_array(member_id, reader, offsets.surf, layout.surf_slots,
                                   operation.slot_weights.surf, species);
    if (!surf)
        return Result<LiteralValue>::failure(surf.error());
    auto rock = decode_water_array(member_id, reader, offsets.rock, layout.rock_slots,
                                   operation.slot_weights.rock, species);
    if (!rock)
        return Result<LiteralValue>::failure(rock.error());
    auto old_rod = decode_water_array(member_id, reader, offsets.old_rod, layout.rod_slots,
                                      operation.slot_weights.rod, species);
    if (!old_rod)
        return Result<LiteralValue>::failure(old_rod.error());
    auto good_rod = decode_water_array(member_id, reader, offsets.good_rod, layout.rod_slots,
                                       operation.slot_weights.rod, species);
    if (!good_rod)
        return Result<LiteralValue>::failure(good_rod.error());
    auto super_rod = decode_water_array(member_id, reader, offsets.super_rod, layout.rod_slots,
                                        operation.slot_weights.rod, species);
    if (!super_rod)
        return Result<LiteralValue>::failure(super_rod.error());

    const std::string game = operation.version_id;
    const auto radio_hoenn_first = read_u16(offsets.radio_hoenn);
    const auto radio_hoenn_second = read_u16(offsets.radio_hoenn + 2U);
    const auto radio_sinnoh_first = read_u16(offsets.radio_sinnoh);
    const auto radio_sinnoh_second = read_u16(offsets.radio_sinnoh + 2U);
    const auto land_swarm = read_u16(offsets.land_swarm);
    const auto surf_swarm = read_u16(offsets.surf_swarm);
    const auto night_fish = read_u16(offsets.night_fish);
    const auto fish_swarm = read_u16(offsets.fish_swarm);
    const auto walk_rate = read_u8(offsets.walk_rate);
    const auto surf_rate = read_u8(offsets.surf_rate);
    const auto rock_rate = read_u8(offsets.rock_rate);
    const auto old_rate = read_u8(offsets.old_rate);
    const auto good_rate = read_u8(offsets.good_rate);
    const auto super_rate = read_u8(offsets.super_rate);
    if (!radio_hoenn_first || !radio_hoenn_second || !radio_sinnoh_first || !radio_sinnoh_second ||
        !land_swarm || !surf_swarm || !night_fish || !fish_swarm || !walk_rate || !surf_rate ||
        !rock_rate || !old_rate || !good_rate || !super_rate)
        return Result<LiteralValue>::failure(invalid("encounter member header is truncated"));

    const EncounterReplacementSlots& replacements = operation.replacement_slots;
    auto with_slots = [](Result<LiteralValue> record,
                         std::vector<LiteralValue> slots) -> Result<LiteralValue> {
        if (!record)
            return record;
        // Slot lists ride beside the replacement record, matching the Lua
        // projection exactly.
        auto table = std::get<LiteralValue::TableOwner>(std::move(record).value().value);
        auto mutable_table = std::make_shared<LiteralValue::Table>(*table);
        mutable_table->entries.push_back(
            LiteralEntry{LiteralKey{std::string("slots")}, literal_array(std::move(slots))});
        return Result<LiteralValue>::success(
            LiteralValue{LiteralValue::TableOwner(std::move(mutable_table))});
    };
    auto with_rods = [](Result<LiteralValue> record, FieldList rods) -> Result<LiteralValue> {
        if (!record)
            return record;
        auto table = std::get<LiteralValue::TableOwner>(std::move(record).value().value);
        auto mutable_table = std::make_shared<LiteralValue::Table>(*table);
        mutable_table->entries.push_back(
            LiteralEntry{LiteralKey{std::string("rods")}, literal_record(std::move(rods))});
        return Result<LiteralValue>::success(
            LiteralValue{LiteralValue::TableOwner(std::move(mutable_table))});
    };
    const auto slot_list = [](std::span<const std::uint32_t> slots) {
        std::vector<LiteralValue> entries;
        entries.reserve(slots.size());
        for (std::uint32_t slot : slots)
            entries.push_back(literal_number(slot));
        return entries;
    };
    auto radio_hoenn = encode_replacement(member_id, radio_hoenn_first.value(),
                                          replacements.radio_first[0], game, species);
    radio_hoenn = with_slots(std::move(radio_hoenn), slot_list(replacements.radio_first));
    auto radio_hoenn_alt = encode_replacement(member_id, radio_hoenn_second.value(),
                                              replacements.radio_second[0], game, species);
    radio_hoenn_alt = with_slots(std::move(radio_hoenn_alt), slot_list(replacements.radio_second));
    auto radio_sinnoh = encode_replacement(member_id, radio_sinnoh_first.value(),
                                           replacements.radio_first[0], game, species);
    radio_sinnoh = with_slots(std::move(radio_sinnoh), slot_list(replacements.radio_first));
    auto radio_sinnoh_alt = encode_replacement(member_id, radio_sinnoh_second.value(),
                                               replacements.radio_second[0], game, species);
    radio_sinnoh_alt =
        with_slots(std::move(radio_sinnoh_alt), slot_list(replacements.radio_second));
    auto land_swarm_record = encode_replacement(member_id, land_swarm.value(),
                                                replacements.land_swarm[0], game, species);
    land_swarm_record =
        with_slots(std::move(land_swarm_record), slot_list(replacements.land_swarm));
    auto surf_swarm_record = encode_replacement(member_id, surf_swarm.value(),
                                                replacements.surf_swarm[0], game, species);
    auto night_fish_record = encode_replacement(member_id, night_fish.value(), 3U, game, species);
    night_fish_record =
        with_rods(std::move(night_fish_record),
                  {{"good_rod", literal_number(replacements.night_fish_good_rod)},
                   {"super_rod", literal_number(replacements.night_fish_super_rod)}});
    auto fish_swarm_record = encode_replacement(member_id, fish_swarm.value(), 2U, game, species);
    fish_swarm_record =
        with_rods(std::move(fish_swarm_record),
                  {{"old_rod", literal_array(slot_list(replacements.fish_swarm_old_rod))},
                   {"good_rod", literal_array(slot_list(replacements.fish_swarm_good_rod))},
                   {"super_rod", literal_array(slot_list(replacements.fish_swarm_super_rod))}});
    if (!radio_hoenn || !radio_hoenn_alt || !radio_sinnoh || !radio_sinnoh_alt ||
        !land_swarm_record || !surf_swarm_record || !night_fish_record || !fish_swarm_record)
        return Result<LiteralValue>::failure(invalid("encounter replacement is invalid"));

    return Result<LiteralValue>::success(literal_record(
        {{"rates", literal_record({{"walking", literal_number(walk_rate.value())},
                                   {"surfing", literal_number(surf_rate.value())},
                                   {"rockSmash", literal_number(rock_rate.value())},
                                   {"oldRod", literal_number(old_rate.value())},
                                   {"goodRod", literal_number(good_rate.value())},
                                   {"superRod", literal_number(super_rate.value())}})},
         {"land", literal_record({{"morning", encode_slots(morning.value())},
                                  {"day", encode_slots(day.value())},
                                  {"night", encode_slots(night.value())}})},
         {"surf", encode_slots(surf.value())},
         {"rockSmash", encode_slots(rock.value())},
         {"oldRod", encode_slots(old_rod.value())},
         {"goodRod", encode_slots(good_rod.value())},
         {"superRod", encode_slots(super_rod.value())},
         {"replacements",
          literal_record({{"landSwarm", std::move(land_swarm_record).value()},
                          {"surfSwarm", std::move(surf_swarm_record).value()},
                          {"nightFish", std::move(night_fish_record).value()},
                          {"fishSwarm", std::move(fish_swarm_record).value()},
                          {"radioHoenn", std::move(radio_hoenn).value()},
                          {"radioHoennAlt", std::move(radio_hoenn_alt).value()},
                          {"radioSinnoh", std::move(radio_sinnoh).value()},
                          {"radioSinnohAlt", std::move(radio_sinnoh_alt).value()}})},
         {"special",
          literal_record({{"safari", literal_record({{"context", literal_string("safari")},
                                                     {"version", literal_string(game)}})},
                          {"bugContest", literal_record({{"context", literal_string("bug_contest")},
                                                         {"version", literal_string(game)}})},
                          {"unown", literal_record({{"context", literal_string("unown")},
                                                    {"version", literal_string(game)}})},
                          {"roaming", literal_record({{"context", literal_string("roaming")},
                                                      {"version", literal_string(game)}})}})}}));
}

LiteralValue literal_boolean(bool value) { return LiteralValue{value}; }

LiteralValue literal_keyed(std::vector<std::pair<std::int64_t, LiteralValue>> entries) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(entries.size());
    for (auto& [key, value] : entries)
        table->entries.push_back(LiteralEntry{LiteralKey{key}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

// Bug-contest datasets: four ten-slot encounter sets and ten opponent
// candidate lists of eight-byte source records, projected to semantic
// species keys exactly as the retired Lua compiler did.
Result<LiteralValue> decode_bug_contest(std::span<const std::byte> encounter_bytes,
                                        std::span<const std::byte> trainer_bytes,
                                        const std::map<std::uint32_t, std::string>& species) {
    if (encounter_bytes.size() != 320U || trainer_bytes.size() != 640U)
        return Result<LiteralValue>::failure(invalid("bug contest source size is invalid"));
    const codec::Reader encounters(encounter_bytes);
    const codec::Reader trainers(trainer_bytes);
    std::vector<std::pair<std::int64_t, LiteralValue>> sets;
    for (std::uint32_t set = 0; set < 4U; ++set) {
        std::vector<LiteralValue> slots;
        for (std::uint32_t position = 0; position < 10U; ++position) {
            const std::uint32_t offset = (set * 10U + position) * 8U;
            auto species_id = encounters.u16le(offset);
            auto min_level = encounters.u8(offset + 2U);
            auto max_level = encounters.u8(offset + 3U);
            auto rate = encounters.u8(offset + 4U);
            auto score = encounters.u8(offset + 5U);
            if (!species_id || !min_level || !max_level || !rate || !score)
                return Result<LiteralValue>::failure(invalid("bug contest encounter is invalid"));
            if (max_level.value() < 1U)
                return Result<LiteralValue>::failure(
                    invalid("bug contest encounter set " + std::to_string(set) + " slot " +
                            std::to_string(position) + " carries a zero maximum level"));
            if (min_level.value() > max_level.value())
                return Result<LiteralValue>::failure(
                    invalid("bug contest encounter set " + std::to_string(set) + " slot " +
                            std::to_string(position) + " carries an inverted level window"));
            auto key = resolve_species(0U, species_id.value(), species);
            if (!key)
                return Result<LiteralValue>::failure(key.error());
            slots.push_back(literal_record({{"species", literal_string(std::move(key).value())},
                                            {"lvlmin", literal_number(min_level.value())},
                                            {"lvlmax", literal_number(max_level.value())},
                                            {"rate", literal_number(rate.value())},
                                            {"score", literal_number(score.value())}}));
        }
        sets.push_back({static_cast<std::int64_t>(set), literal_array(std::move(slots))});
    }
    std::vector<std::pair<std::int64_t, LiteralValue>> opponents;
    for (std::uint32_t opponent = 0; opponent < 10U; ++opponent) {
        std::vector<LiteralValue> records;
        for (std::uint32_t position = 0; position < 8U; ++position) {
            const std::uint32_t offset = (opponent * 8U + position) * 8U;
            auto national = trainers.u8(offset);
            auto day = trainers.u8(offset + 1U);
            auto species_id = trainers.u16le(offset + 2U);
            auto score = trainers.u16le(offset + 4U);
            auto randmod = trainers.u16le(offset + 6U);
            if (!national || !day || !species_id || !score || !randmod)
                return Result<LiteralValue>::failure(invalid("bug contest opponent is invalid"));
            if (randmod.value() < 1U || score.value() < randmod.value())
                return Result<LiteralValue>::failure(
                    invalid("bug contest opponent " + std::to_string(opponent) + " slot " +
                            std::to_string(position) + " carries a score below its draw modulus"));
            auto key = resolve_species(0U, species_id.value(), species);
            if (!key)
                return Result<LiteralValue>::failure(key.error());
            records.push_back(literal_record({{"national", literal_boolean(national.value() != 0U)},
                                              {"day", literal_number(day.value())},
                                              {"species", literal_string(std::move(key).value())},
                                              {"score", literal_number(score.value())},
                                              {"randmod", literal_number(randmod.value())}}));
        }
        opponents.push_back(
            {static_cast<std::int64_t>(opponent), literal_array(std::move(records))});
    }
    return Result<LiteralValue>::success(
        literal_record({{"context", literal_string("bug_contest")},
                        {"sets", literal_keyed(std::move(sets))},
                        {"opponents", literal_keyed(std::move(opponents))}}));
}

Result<LiteralValue> decode_safari_slot(const codec::Reader& reader, std::uint32_t offset,
                                        const std::map<std::uint32_t, std::string>& species,
                                        const std::vector<LiteralValue>* requirement = nullptr) {
    auto species_id = reader.u16le(offset);
    auto level = reader.u16le(offset + 2U);
    if (!species_id || !level)
        return Result<LiteralValue>::failure(invalid("safari slot is invalid"));
    auto key = resolve_species(0U, species_id.value(), species);
    if (!key)
        return Result<LiteralValue>::failure(key.error());
    FieldList fields{{"species", literal_string(std::move(key).value())},
                     {"level", literal_number(level.value())},
                     {"minLevel", literal_number(level.value())},
                     {"maxLevel", literal_number(level.value())}};
    if (requirement != nullptr)
        fields.push_back({"requires", literal_array(*requirement)});
    return Result<LiteralValue>::success(literal_record(std::move(fields)));
}

// Solo Safari datasets: per-area base/bonus slot tables by encounter
// type and time band plus per-bonus object conditions, and the static
// placed-object facts supplied as operation parameters.
Result<LiteralValue> decode_safari(std::span<const std::vector<std::byte>> members,
                                   const std::vector<EncounterSafariObject>& objects,
                                   const std::map<std::uint32_t, std::string>& species) {
    if (members.size() < 12U)
        return Result<LiteralValue>::failure(invalid("safari archive carries too few areas"));
    constexpr std::array<std::string_view, 5> type_names{"land", "surf", "oldRod", "goodRod",
                                                         "superRod"};
    constexpr std::array<std::string_view, 3> band_names{"morning", "day", "night"};
    std::vector<std::pair<std::int64_t, LiteralValue>> areas;
    for (std::uint32_t area_type = 0; area_type < 12U; ++area_type) {
        const std::vector<std::byte>& bytes = members[area_type];
        if (bytes.size() < 8U)
            return Result<LiteralValue>::failure(invalid("safari area source is invalid"));
        const codec::Reader reader(bytes);
        std::array<std::uint32_t, 5> bonus_counts{};
        std::uint32_t expected = 8U;
        for (std::uint32_t type = 0; type < 5U; ++type) {
            auto count = reader.u8(type);
            if (!count)
                return Result<LiteralValue>::failure(invalid("safari area header is invalid"));
            bonus_counts[type] = count.value();
            expected += 3U * 10U * 4U + 3U * count.value() * 4U + count.value() * 4U;
        }
        if (bytes.size() != expected)
            return Result<LiteralValue>::failure(
                invalid("safari area size disagrees with its counts"));
        std::uint32_t offset = 8U;
        FieldList base_fields;
        FieldList bonus_fields;
        for (std::uint32_t type = 0; type < 5U; ++type) {
            const std::uint32_t count = bonus_counts[type];
            FieldList base_bands;
            for (std::uint32_t band = 0; band < 3U; ++band) {
                std::vector<LiteralValue> slots;
                for (std::uint32_t position = 0; position < 10U; ++position) {
                    auto slot =
                        decode_safari_slot(reader, offset + (band * 10U + position) * 4U, species);
                    if (!slot)
                        return Result<LiteralValue>::failure(slot.error());
                    slots.push_back(std::move(slot).value());
                }
                base_bands.push_back(
                    {std::string(band_names[band]), literal_array(std::move(slots))});
            }
            offset += 3U * 10U * 4U;
            std::array<std::uint32_t, 3> bonus_offsets{};
            for (std::uint32_t band = 0; band < 3U; ++band)
                bonus_offsets[band] = offset + band * count * 4U;
            std::vector<std::vector<LiteralValue>> conditions(count);
            for (std::uint32_t bonus = 0; bonus < count; ++bonus) {
                const std::uint32_t condition_offset = offset + 3U * count * 4U + bonus * 4U;
                auto first_type = reader.u8(condition_offset);
                auto first_level = reader.u8(condition_offset + 1U);
                auto second_type = reader.u8(condition_offset + 2U);
                auto second_level = reader.u8(condition_offset + 3U);
                if (!first_type || !first_level || !second_type || !second_level)
                    return Result<LiteralValue>::failure(
                        invalid("safari bonus condition is invalid"));
                std::vector<LiteralValue> requirement{
                    literal_record({{"objectType", literal_number(first_type.value())},
                                    {"level", literal_number(first_level.value())}})};
                if (second_type.value() != 0U)
                    requirement.push_back(
                        literal_record({{"objectType", literal_number(second_type.value())},
                                        {"level", literal_number(second_level.value())}}));
                conditions[bonus] = std::move(requirement);
            }
            FieldList bonus_bands;
            for (std::uint32_t band = 0; band < 3U; ++band) {
                std::vector<LiteralValue> entries;
                for (std::uint32_t bonus = 0; bonus < count; ++bonus) {
                    auto slot = decode_safari_slot(reader, bonus_offsets[band] + bonus * 4U,
                                                   species, &conditions[bonus]);
                    if (!slot)
                        return Result<LiteralValue>::failure(slot.error());
                    entries.push_back(std::move(slot).value());
                }
                bonus_bands.push_back(
                    {std::string(band_names[band]), literal_array(std::move(entries))});
            }
            offset += 3U * count * 4U + count * 4U;
            base_fields.push_back(
                {std::string(type_names[type]), literal_record(std::move(base_bands))});
            bonus_fields.push_back(
                {std::string(type_names[type]), literal_record(std::move(bonus_bands))});
        }
        areas.push_back({static_cast<std::int64_t>(area_type),
                         literal_record({{"base", literal_record(std::move(base_fields))},
                                         {"bonus", literal_record(std::move(bonus_fields))}})});
    }
    std::vector<std::pair<std::int64_t, LiteralValue>> object_entries;
    for (std::size_t index = 0; index < objects.size(); ++index) {
        const EncounterSafariObject& object = objects[index];
        FieldList fields{{"width", literal_number(object.width)},
                         {"height", literal_number(object.height)},
                         {"objectType", literal_number(object.object_type)},
                         {"placementRequiresSurf", literal_boolean(object.placement_requires_surf)},
                         {"modelKey", literal_string(object.model_key)},
                         {"femaleModelKey", object.female_model_key
                                                ? literal_string(*object.female_model_key)
                                                : LiteralValue{}}};
        if (!object.female_model_key)
            fields.pop_back();
        object_entries.push_back(
            {static_cast<std::int64_t>(index), literal_record(std::move(fields))});
    }
    return Result<LiteralValue>::success(
        literal_record({{"context", literal_string("safari")},
                        {"areas", literal_keyed(std::move(areas))},
                        {"objects", literal_keyed(std::move(object_entries))}}));
}

// Solo Pokeathlon opposing teams: one hundred members of three species
// halfwords plus trainer name and message references.
Result<LiteralValue> decode_pokeathlon(std::span<const std::vector<std::byte>> members,
                                       const std::map<std::uint32_t, std::string>& species) {
    if (members.size() != 100U)
        return Result<LiteralValue>::failure(
            invalid("pokeathlon archive must hold one hundred teams"));
    std::vector<std::pair<std::int64_t, LiteralValue>> teams;
    for (std::uint32_t member = 0; member < 100U; ++member) {
        const std::vector<std::byte>& bytes = members[member];
        if (bytes.size() != 8U)
            return Result<LiteralValue>::failure(invalid("pokeathlon team member size is invalid"));
        const codec::Reader reader(bytes);
        std::vector<LiteralValue> species_keys;
        for (std::uint32_t seat = 0; seat < 3U; ++seat) {
            auto species_id = reader.u16le(seat * 2U);
            if (!species_id)
                return Result<LiteralValue>::failure(invalid("pokeathlon team member is invalid"));
            auto key = resolve_species(0U, species_id.value(), species);
            if (!key)
                return Result<LiteralValue>::failure(key.error());
            species_keys.push_back(literal_string(std::move(key).value()));
        }
        auto name_id = reader.u8(6U);
        auto msg_id = reader.u8(7U);
        if (!name_id || !msg_id)
            return Result<LiteralValue>::failure(invalid("pokeathlon team member is invalid"));
        teams.push_back({static_cast<std::int64_t>(member),
                         literal_record({{"species", literal_array(std::move(species_keys))},
                                         {"form", literal_number(0U)},
                                         {"nameId", literal_number(name_id.value())},
                                         {"msgId", literal_number(msg_id.value())}})});
    }
    return Result<LiteralValue>::success(
        literal_record({{"teams", literal_keyed(std::move(teams))}}));
}

} // namespace

Result<LiteralValue> assemble_catalog(const EncountersOperation& operation,
                                      const EncounterMemberLists& members) {
    std::map<std::uint32_t, std::string> species;
    for (const MonCatalogKey& row : operation.species_keys) {
        const auto [found, inserted] = species.emplace(row.native_id, row.key);
        if (!inserted || found->second != row.key)
            return Result<LiteralValue>::failure(invalid("encounter species catalog is invalid"));
    }
    std::vector<LiteralValue> tables;
    tables.reserve(members.encounters.size());
    for (std::size_t member_id = 0; member_id < members.encounters.size(); ++member_id) {
        const std::vector<std::byte>& bytes = members.encounters[member_id];
        auto decoded =
            decode_member(operation, static_cast<std::uint32_t>(member_id),
                          std::span<const std::byte>(bytes.data(), bytes.size()), species);
        if (!decoded)
            return Result<LiteralValue>::failure(decoded.error());
        tables.push_back(std::move(decoded).value());
    }
    // Tables carry numeric member identities, matching the Lua projection
    // of the NARC member order.
    auto tables_table = std::make_shared<LiteralValue::Table>();
    tables_table->entries.reserve(tables.size());
    for (std::size_t member_id = 0; member_id < tables.size(); ++member_id)
        tables_table->entries.push_back(LiteralEntry{
            LiteralKey{static_cast<std::int64_t>(member_id)}, std::move(tables[member_id])});
    LiteralValue tables_value{LiteralValue::TableOwner(std::move(tables_table))};
    std::vector<LiteralValue> route_values;
    route_values.reserve(operation.roamers.routes.size());
    for (const std::string& route : operation.roamers.routes)
        route_values.push_back(literal_string(route));
    std::vector<LiteralValue> adjacency_values;
    adjacency_values.reserve(operation.roamers.adjacency.size());
    for (const std::vector<std::uint32_t>& neighbours : operation.roamers.adjacency) {
        std::vector<LiteralValue> entries;
        entries.reserve(neighbours.size());
        for (std::uint32_t neighbour : neighbours)
            entries.push_back(literal_number(neighbour));
        adjacency_values.push_back(literal_array(std::move(entries)));
    }
    std::vector<LiteralValue> slot_values;
    slot_values.reserve(operation.roamers.slots.size());
    for (const EncounterRoamerSlot& slot : operation.roamers.slots)
        slot_values.push_back(literal_record({{"slot", literal_number(slot.slot)},
                                              {"key", literal_string(slot.key)},
                                              {"species", literal_string(slot.species)},
                                              {"level", literal_number(slot.level)},
                                              {"regionMin", literal_number(slot.region_min)},
                                              {"regionCount", literal_number(slot.region_count)}}));
    auto bug_contest =
        decode_bug_contest(members.bug_contest_encounters, members.bug_contest_trainers, species);
    if (!bug_contest)
        return Result<LiteralValue>::failure(bug_contest.error());
    auto safari = decode_safari(members.safari, operation.safari_objects, species);
    if (!safari)
        return Result<LiteralValue>::failure(safari.error());
    auto pokeathlon = decode_pokeathlon(members.pokeathlon, species);
    if (!pokeathlon)
        return Result<LiteralValue>::failure(pokeathlon.error());
    return Result<LiteralValue>::success(literal_record(
        {{"schema", literal_string(std::string(schema_ids::encounter_catalog_schema))},
         {"version", literal_record({{"id", literal_string(operation.version_id)}})},
         {"tables", std::move(tables_value)},
         {"roamers", literal_record({{"slots", literal_array(std::move(slot_values))},
                                     {"routes", literal_array(std::move(route_values))},
                                     {"adjacency", literal_array(std::move(adjacency_values))}})},
         {"bugContest", std::move(bug_contest).value()},
         {"safari", std::move(safari).value()},
         {"pokeathlonTeams", std::move(pokeathlon).value()}}));
}

} // namespace portemon::runtime::producer::encounters
