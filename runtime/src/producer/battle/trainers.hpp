// Checked trainer-catalog normalization for the closed hgss.trainers operation.
// Mirrors romdump/src/digest/battle/TrainerCatalogCompiler.lua: fixed 20-byte
// TRDATA headers plus the four TRTYPE party-member shapes selected by the
// moves/item bits become ordered semantic templates (species/form/level,
// held items, custom moves, identity overrides) joined with the pinned prize
// rates, encounter-music selection, the 57-entry movement inverse, tokenized
// TRNAME display names, and the field-message offset/pair scan, all selected
// through Lua-owned config. Emitted LiteralValue shapes must stay deep-equal
// to the Lua oracle; the current BattleDataSchema reader is the contract owner.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::trainers {

struct TrainerMemberLists final {
    std::span<const std::vector<std::byte>> headers;
    std::span<const std::vector<std::byte>> parties;
    std::span<const std::vector<std::byte>> offsets;
    std::span<const std::vector<std::byte>> pairs;
    std::span<const std::vector<std::byte>> messages;
};

[[nodiscard]] Result<LiteralValue> assemble_catalog(const TrainersOperation& operation,
                                                    const TrainerMemberLists& members);

} // namespace portemon::runtime::producer::trainers
