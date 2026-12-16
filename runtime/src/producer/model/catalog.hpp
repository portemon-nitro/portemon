// Source record projections used by the native mon catalog compiler.
#pragma once

#include "runtime/src/error.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::producer::model {

struct PersonalRecord final {
    std::array<std::uint8_t, 6> base_stats{};
    std::array<std::uint8_t, 2> types{};
    std::uint8_t catch_rate = 0;
    std::uint8_t base_experience = 0;
    std::array<std::uint8_t, 6> ev_yield{};
    std::array<std::uint16_t, 2> held_items{};
    std::uint8_t gender_ratio = 0;
    std::uint8_t egg_cycles = 0;
    std::uint8_t base_friendship = 0;
    std::uint8_t growth_curve = 0;
    std::array<std::uint8_t, 2> egg_groups{};
    std::array<std::uint8_t, 2> abilities{};
    std::uint8_t marsh_rate = 0;
    std::uint8_t color = 0;
    bool flip = false;
    std::vector<std::uint16_t> tmhm;
};

using GrowthCurve = std::array<std::uint32_t, 100>;

struct LearnsetEntry final {
    std::uint8_t level = 0;
    std::uint16_t move = 0;
};

struct MoveRecord final {
    std::uint16_t effect = 0;
    std::uint8_t category = 0;
    std::uint8_t power = 0;
    std::uint8_t type = 0;
    std::uint8_t accuracy = 0;
    std::uint8_t base_pp = 0;
    std::uint8_t effect_chance = 0;
    std::uint16_t range = 0;
    std::int8_t priority = 0;
    std::uint8_t flags = 0;
    std::uint8_t unknown_c = 0;
    std::uint8_t contest_type = 0;
};

struct PerformanceStat final {
    std::uint8_t base = 0;
    std::uint8_t min = 0;
    std::uint8_t max = 0;
};

struct PerformanceRecord final {
    // Retail source order: power, stamina, jump, skill, speed.
    std::array<PerformanceStat, 5> stats{};
};

struct EvolutionSlot final {
    std::uint16_t method = 0;
    std::uint16_t param = 0;
    std::uint16_t target = 0;
};

[[nodiscard]] Result<PersonalRecord> decode_personal(std::span<const std::byte> member);
[[nodiscard]] Result<GrowthCurve> decode_growth(std::span<const std::byte> member);
[[nodiscard]] Result<std::vector<LearnsetEntry>> decode_learnset(std::span<const std::byte> member);
[[nodiscard]] Result<MoveRecord> decode_move(std::span<const std::byte> member);
[[nodiscard]] Result<PerformanceRecord> decode_performance(std::span<const std::byte> member);
[[nodiscard]] Result<std::vector<EvolutionSlot>>
decode_evolution(std::span<const std::byte> member);
[[nodiscard]] Result<std::vector<std::uint32_t>>
decode_weight_table(std::span<const std::byte> member);

} // namespace portemon::runtime::producer::model
