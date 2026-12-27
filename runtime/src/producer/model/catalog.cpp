// Checked source projections for the native mon catalog compiler.
#include "runtime/src/producer/model/catalog.hpp"

#include "runtime/src/codec/reader.hpp"

#include <string>
#include <utility>

namespace portemon::runtime::producer::model {
namespace {

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

} // namespace

Result<PersonalRecord> decode_personal(std::span<const std::byte> member) {
    if (member.size() != 0x2cU)
        return Result<PersonalRecord>::failure(
            invalid("personal source record must contain 44 bytes"));

    const codec::Reader reader(member);
    PersonalRecord record;
    for (std::size_t index = 0; index < record.base_stats.size(); ++index) {
        const auto value = reader.u8(index);
        if (!value)
            return Result<PersonalRecord>::failure(value.error());
        record.base_stats[index] = value.value();
    }
    const auto type1 = reader.u8(6U);
    const auto type2 = reader.u8(7U);
    const auto catch_rate = reader.u8(8U);
    const auto base_experience = reader.u8(9U);
    const auto ev_word = reader.u16le(10U);
    if (!type1 || !type2 || !catch_rate || !base_experience || !ev_word)
        return Result<PersonalRecord>::failure(invalid("personal source record is truncated"));
    if (type1.value() >= 18U || type2.value() >= 18U)
        return Result<PersonalRecord>::failure(
            invalid("personal source record has an unknown type"));
    if (ev_word.value() >= 4096U)
        return Result<PersonalRecord>::failure(
            invalid("personal source record has reserved EV bits set"));
    record.types = {type1.value(), type2.value()};
    record.catch_rate = catch_rate.value();
    record.base_experience = base_experience.value();
    for (std::size_t index = 0; index < record.ev_yield.size(); ++index)
        record.ev_yield[index] = static_cast<std::uint8_t>((ev_word.value() >> (index * 2U)) & 3U);

    const auto held1 = reader.u16le(12U);
    const auto held2 = reader.u16le(14U);
    const auto gender = reader.u8(16U);
    const auto cycles = reader.u8(17U);
    const auto friendship = reader.u8(18U);
    const auto growth = reader.u8(19U);
    const auto egg1 = reader.u8(20U);
    const auto egg2 = reader.u8(21U);
    const auto ability1 = reader.u8(22U);
    const auto ability2 = reader.u8(23U);
    const auto marsh = reader.u8(24U);
    const auto color_flip = reader.u8(25U);
    const auto reserved = reader.u16le(26U);
    if (!held1 || !held2 || !gender || !cycles || !friendship || !growth || !egg1 || !egg2 ||
        !ability1 || !ability2 || !marsh || !color_flip || !reserved)
        return Result<PersonalRecord>::failure(invalid("personal source record is truncated"));
    if (growth.value() > 7U || egg1.value() > 15U || egg2.value() > 15U ||
        ability1.value() > 123U || ability2.value() > 123U)
        return Result<PersonalRecord>::failure(
            invalid("personal source record has an unknown enum value"));
    if (reserved.value() != 0U)
        return Result<PersonalRecord>::failure(
            invalid("personal source record has nonzero reserved bytes"));
    record.held_items = {held1.value(), held2.value()};
    record.gender_ratio = gender.value();
    record.egg_cycles = cycles.value();
    record.base_friendship = friendship.value();
    record.growth_curve = growth.value();
    record.egg_groups = {egg1.value(), egg2.value()};
    record.abilities = {ability1.value(), ability2.value()};
    record.marsh_rate = marsh.value();
    record.color = static_cast<std::uint8_t>(color_flip.value() & 0x7fU);
    record.flip = color_flip.value() >= 0x80U;

    for (std::size_t word = 0; word < 4U; ++word) {
        const auto value = reader.u32le(28U + word * 4U);
        if (!value)
            return Result<PersonalRecord>::failure(value.error());
        for (std::size_t bit = 0; bit < 32U; ++bit) {
            const std::size_t machine = word * 32U + bit;
            const bool learned = ((value.value() >> bit) & 1U) != 0U;
            if (machine > 99U && learned)
                return Result<PersonalRecord>::failure(
                    invalid("personal source record has reserved tmhm bits set"));
            if (machine <= 99U && learned)
                record.tmhm.push_back(static_cast<std::uint16_t>(machine));
        }
    }
    return Result<PersonalRecord>::success(std::move(record));
}

Result<GrowthCurve> decode_growth(std::span<const std::byte> member) {
    if (member.size() != 404U)
        return Result<GrowthCurve>::failure(invalid("growth source record must contain 404 bytes"));

    const codec::Reader reader(member);
    GrowthCurve curve{};
    for (std::size_t level = 1U; level <= curve.size(); ++level) {
        const auto value = reader.u32le(level * 4U);
        if (!value)
            return Result<GrowthCurve>::failure(value.error());
        curve[level - 1U] = value.value();
    }
    return Result<GrowthCurve>::success(curve);
}

Result<std::vector<LearnsetEntry>> decode_learnset(std::span<const std::byte> member) {
    if (member.empty() || member.size() % 2U != 0U)
        return Result<std::vector<LearnsetEntry>>::failure(
            invalid("learnset source record must contain complete 16-bit entries"));

    const codec::Reader reader(member);
    std::vector<LearnsetEntry> entries;
    bool terminated = false;
    for (std::size_t offset = 0U; offset < member.size(); offset += 2U) {
        const auto packed = reader.u16le(offset);
        if (!packed)
            return Result<std::vector<LearnsetEntry>>::failure(packed.error());
        if (packed.value() == 0xffffU) {
            terminated = true;
            break;
        }
        const auto move = static_cast<std::uint16_t>(packed.value() & 0x01ffU);
        if (move == 0U || move > 467U)
            return Result<std::vector<LearnsetEntry>>::failure(
                invalid("learnset references an unknown move"));
        entries.push_back(LearnsetEntry{
            static_cast<std::uint8_t>(packed.value() >> 9U),
            move,
        });
    }
    if (!terminated)
        return Result<std::vector<LearnsetEntry>>::failure(
            invalid("learnset has no 0xffff terminator"));
    return Result<std::vector<LearnsetEntry>>::success(std::move(entries));
}

Result<MoveRecord> decode_move(std::span<const std::byte> member) {
    if (member.size() != 16U)
        return Result<MoveRecord>::failure(invalid("move source record must contain 16 bytes"));

    const codec::Reader reader(member);
    const auto effect = reader.u16le(0U);
    const auto category = reader.u8(2U);
    const auto power = reader.u8(3U);
    const auto type = reader.u8(4U);
    const auto accuracy = reader.u8(5U);
    const auto base_pp = reader.u8(6U);
    const auto effect_chance = reader.u8(7U);
    const auto range = reader.u16le(8U);
    const auto priority = reader.u8(10U);
    const auto flags = reader.u8(11U);
    const auto unknown_c = reader.u8(12U);
    const auto contest_type = reader.u8(13U);
    const auto reserved = reader.u16le(14U);
    if (!effect || !category || !power || !type || !accuracy || !base_pp || !effect_chance ||
        !range || !priority || !flags || !unknown_c || !contest_type || !reserved)
        return Result<MoveRecord>::failure(invalid("move source record is truncated"));
    if (category.value() > 2U || type.value() >= 18U || reserved.value() != 0U)
        return Result<MoveRecord>::failure(
            invalid("move source record has an unknown value or nonzero padding"));

    const auto signed_priority = priority.value() < 128U
                                     ? static_cast<std::int16_t>(priority.value())
                                     : static_cast<std::int16_t>(priority.value()) - 256;
    return Result<MoveRecord>::success(MoveRecord{
        effect.value(),
        category.value(),
        power.value(),
        type.value(),
        accuracy.value(),
        base_pp.value(),
        effect_chance.value(),
        range.value(),
        static_cast<std::int8_t>(signed_priority),
        flags.value(),
        unknown_c.value(),
        contest_type.value(),
    });
}

Result<PerformanceRecord> decode_performance(std::span<const std::byte> member) {
    if (member.size() != 20U)
        return Result<PerformanceRecord>::failure(
            invalid("performance source record must contain 20 bytes"));

    const codec::Reader reader(member);
    PerformanceRecord record;
    for (std::size_t index = 0U; index < record.stats.size(); ++index) {
        const auto base = reader.u8(index);
        const auto min = reader.u8(9U + index * 2U);
        const auto max = reader.u8(10U + index * 2U);
        if (!base || !min || !max)
            return Result<PerformanceRecord>::failure(
                invalid("performance source record is truncated"));
        if (base.value() > 7U || min.value() > 7U || max.value() > 7U ||
            min.value() > base.value() || base.value() > max.value())
            return Result<PerformanceRecord>::failure(
                invalid("performance source record has invalid bounds"));
        record.stats[index] = PerformanceStat{base.value(), min.value(), max.value()};
    }
    return Result<PerformanceRecord>::success(record);
}

Result<std::vector<EvolutionSlot>> decode_evolution(std::span<const std::byte> member) {
    if (member.size() != 44U)
        return Result<std::vector<EvolutionSlot>>::failure(
            invalid("evolution source record must contain 44 bytes"));

    const codec::Reader reader(member);
    std::vector<EvolutionSlot> slots;
    for (std::size_t index = 0U; index < 7U; ++index) {
        const auto offset = index * 6U;
        const auto method = reader.u16le(offset);
        const auto param = reader.u16le(offset + 2U);
        const auto target = reader.u16le(offset + 4U);
        if (!method || !param || !target)
            return Result<std::vector<EvolutionSlot>>::failure(
                invalid("evolution source record is truncated"));
        if (method.value() == 0U)
            continue;
        if (method.value() > 26U)
            return Result<std::vector<EvolutionSlot>>::failure(
                invalid("evolution source record has an unknown method"));
        slots.push_back(EvolutionSlot{method.value(), param.value(), target.value()});
    }
    const auto reserved = reader.u16le(42U);
    if (!reserved || reserved.value() != 0U)
        return Result<std::vector<EvolutionSlot>>::failure(
            invalid("evolution source record has nonzero padding"));
    return Result<std::vector<EvolutionSlot>>::success(std::move(slots));
}

Result<std::vector<std::uint32_t>> decode_weight_table(std::span<const std::byte> member) {
    if (member.size() != static_cast<std::size_t>(494U) * 4U)
        return Result<std::vector<std::uint32_t>>::failure(
            invalid("weight source table must contain 1976 bytes"));

    const codec::Reader reader(member);
    std::vector<std::uint32_t> weights;
    weights.reserve(494U);
    for (std::size_t species = 0U; species < 494U; ++species) {
        const auto weight = reader.u32le(species * 4U);
        if (!weight)
            return Result<std::vector<std::uint32_t>>::failure(weight.error());
        if ((weight.value() & 0x80000000U) != 0U)
            return Result<std::vector<std::uint32_t>>::failure(
                invalid("weight source table contains a negative value"));
        weights.push_back(weight.value());
    }
    return Result<std::vector<std::uint32_t>>::success(std::move(weights));
}

} // namespace portemon::runtime::producer::model
