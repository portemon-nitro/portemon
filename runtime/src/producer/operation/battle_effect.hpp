// Battle-effect operation inputs and result.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation/emit.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace portemon::runtime::producer {

struct BattleEffectArchivePath final {
    std::string symbol;
    std::string path;
    friend bool operator==(const BattleEffectArchivePath&,
                           const BattleEffectArchivePath&) = default;
};

// hgss.battle_effect: compile one battle effect (move or battle
// animation root) from the verified ROM under the {effectKey} selector.
// The closed animation-program lowering and source-input staging are
// native mechanics over the animation source tables passed from Lua
// (the single copy, in romdump/src/config/BattleAnimationSources.lua
// and BattlePresentationSources.lua); archive selection likewise
// arrives as frozen Lua parameters. The leaf publishes every staged
// resource payload; the selector-scoped emit.bundle root writes the
// record and marker from the result projection. No audio-bank edge
// exists anywhere in this shape: sounds stay semantic symbols.
struct BattleEffectOperation final {
    std::vector<BattleEffectArchivePath> archive_paths;
    std::string version_id;
    std::string effect_schema;
    // Decoded effectSources parameter: the Lua-owned animation source
    // tables keyed as in the embedded dump they replaced (BAS.*, BPS.*,
    // MON.moveKeys, SNDSEQ.byId, UP.*).
    LiteralValue effect_sources;
    SelectorIdOutput resources;
    friend bool operator==(const BattleEffectOperation&, const BattleEffectOperation&) = default;
};

struct BattleEffectSelector final {
    std::string effect_key;
    friend bool operator==(const BattleEffectSelector&, const BattleEffectSelector&) = default;
};

struct BattleEffectResult final {
    std::string effect_key;
    // The staged effect record (schema/key/catalogIdentity/program/
    // dependencies/resources/requiredContext/displayPolicy), exactly
    // the oracle stageEffect record shape.
    LiteralValue record;
    // Resource payloads by staged path (content-addressed), as literal
    // tables mirroring the oracle resource payloads.
    LiteralValue payloads;
    // Published payload paths, sorted.
    std::vector<std::string> paths;
    friend bool operator==(const BattleEffectResult&, const BattleEffectResult&) = default;
};

} // namespace portemon::runtime::producer
