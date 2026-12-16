// Checked move battle-fact normalization for the closed hgss.battle_data operation.
// Mirrors romdump/src/digest/battle/BattleDataCompiler.lua: fixed 16-byte
// MoveTbl members become semantic move facts (execution behavior reference,
// named range target and boolean source flags) joined with the pinned
// move-name/description text banks, all selected through Lua-owned config.
// Emitted LiteralValue shapes must stay deep-equal to the Lua oracle; the
// current BattleDataSchema reader is the contract owner.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::battle {

struct BattleDataMemberLists final {
    std::span<const std::vector<std::byte>> moves;
    std::span<const std::vector<std::byte>> messages;
};

[[nodiscard]] Result<LiteralValue> assemble_catalog(const BattleDataOperation& operation,
                                                    const BattleDataMemberLists& members);

} // namespace portemon::runtime::producer::battle
