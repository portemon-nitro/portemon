// Checked encounter-table normalization for the closed hgss.encounters operation.
// Mirrors romdump/src/digest/encounters/EncounterCatalogCompiler.lua: fixed
// 0xC4-byte encounter members become per-map semantic tables (ordered rate
// windows, per-method slots with native interval weights, and version game
// replacements) joined with the pinned roamer route graph, all selected
// through Lua-owned config. Emitted LiteralValue shapes must stay
// deep-equal to the Lua oracle; the current BattleDataSchema reader is the
// contract owner.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::encounters {

struct EncounterMemberLists final {
    std::span<const std::vector<std::byte>> encounters;
    std::span<const std::byte> bug_contest_encounters;
    std::span<const std::byte> bug_contest_trainers;
    std::span<const std::vector<std::byte>> safari;
    std::span<const std::vector<std::byte>> pokeathlon;
};

[[nodiscard]] Result<LiteralValue> assemble_catalog(const EncountersOperation& operation,
                                                    const EncounterMemberLists& members);

} // namespace portemon::runtime::producer::encounters
