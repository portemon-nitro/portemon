// Battle-scene operation inputs and result.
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

struct BattleSceneBackground final {
    std::string key;
    std::uint32_t id = 0;
    std::uint32_t base_char_member = 0;
    // Base palette members by time variant (day, evening, night order).
    std::vector<std::uint32_t> base_palette_members;
    std::uint32_t lower_base_palette_member = 0;
    friend bool operator==(const BattleSceneBackground&, const BattleSceneBackground&) = default;
};

struct BattleSceneTerrain final {
    std::string key;
    std::uint32_t type0 = 0;
    std::uint32_t type1 = 0;
    std::uint32_t day = 0;
    std::uint32_t evening = 0;
    std::uint32_t night = 0;
    std::uint32_t player_char = 0;
    std::uint32_t foe_char = 0;
    friend bool operator==(const BattleSceneTerrain&, const BattleSceneTerrain&) = default;
};

struct BattleSceneRoles final {
    std::uint32_t lower_palette = 0;
    std::uint32_t lower_obj_palette = 0;
    std::uint32_t cursor_palette = 0;
    std::uint32_t hud_palette = 0;
    std::uint32_t safari_hud_palette = 0;
    std::uint32_t backdrop_screen = 0;
    std::uint32_t terrain_cells0 = 0;
    std::uint32_t terrain_anim0 = 0;
    std::uint32_t terrain_cells1 = 0;
    std::uint32_t terrain_anim1 = 0;
    friend bool operator==(const BattleSceneRoles&, const BattleSceneRoles&) = default;
};

struct BattleSceneEncounterSet final {
    std::uint32_t member = 0;
    std::uint32_t emitter_count = 0;
    friend bool operator==(const BattleSceneEncounterSet&,
                           const BattleSceneEncounterSet&) = default;
};

struct BattleSceneEncounter final {
    std::string terrain;
    std::vector<BattleSceneEncounterSet> sets;
    friend bool operator==(const BattleSceneEncounter&, const BattleSceneEncounter&) = default;
};

// hgss.battle_scene: compile one persistent battle scene (background/
// terrain/time) from its three archives under the {sceneKey} selector.
// Member selection tables arrive as frozen Lua parameters; bake, palette
// splicing, screen/sprite rasterization, palette-source assembly, and
// encounter-particle staging are native mechanics. The leaf publishes
// every staged payload file except the record and marker, which the
// selector-scoped emit.bundle root writes from the result projection.
struct BattleSceneOperation final {
    RasterSourceInput lower;
    RasterSourceInput scene;
    RasterSourceInput particles;
    std::string lower_archive;
    std::string scene_archive;
    std::string particle_archive;
    std::string scene_schema;
    std::vector<BattleSceneBackground> backgrounds;
    std::uint32_t outdoor_backgrounds = 0;
    std::vector<std::string> times;
    std::vector<BattleSceneTerrain> terrains;
    BattleSceneRoles roles;
    std::uint32_t terrain_palette_base = 0;
    std::uint32_t hud_palette_base = 0;
    std::uint32_t hud_auxiliary_palette_base = 0;
    std::uint32_t safari_hud_palette_base = 0;
    std::vector<BattleSceneEncounter> encounter_particles;
    std::vector<std::uint32_t> encounter_start_ticks;
    SelectorIdOutput images;
    SelectorIdOutput source_indices;
    SelectorIdOutput characters;
    SelectorIdOutput maps;
    SelectorIdOutput palettes;
    SelectorIdOutput native_palettes;
    SelectorIdOutput provenance;
};

struct BattleSceneSelector final {
    std::string scene_key;
    friend bool operator==(const BattleSceneSelector&, const BattleSceneSelector&) = default;
};

struct BattleSceneResult final {
    std::string scene_key;
    // The staged scene record (without pixels), exactly the oracle
    // stageScene record shape.
    LiteralValue record;
    // Marker inputs and payload hashes the root finalizer hashes with the
    // oracle sceneMarker formula: {buildMetadata, paletteSourcePayload,
    // map, palette, imageSha1, introImageSha1, terrainSpritePixels{player,
    // foe}, terrainSpriteSourceIndexPixels{player, foe}, charactersSha1,
    // baseCharactersSha1, particleImageHashes}.
    LiteralValue marker;
    // Published payload paths, sorted.
    std::vector<std::string> paths;
    friend bool operator==(const BattleSceneResult&, const BattleSceneResult&) = default;
};

} // namespace portemon::runtime::producer
