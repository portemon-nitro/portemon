// Battle operation decoding and lowering.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/battle/effect_detail.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <numbers>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {

namespace {

InputValue battle_decode_num(double value) {
    auto result = InputValue::number(value);
    PORTEMON_CHECK(result);
    return std::move(result).value();
}
InputValue battle_decode_arr(std::vector<InputValue> values) {
    std::vector<InputKey> keys;
    keys.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
    return table(std::move(keys), std::move(values));
}
InputValue battle_decode_byte_source() {
    return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                  InputValue::string("x"));
}
std::vector<InputValue> battle_decode_times_values() {
    std::vector<InputValue> values;
    values.push_back(InputValue::string("day"));
    values.push_back(InputValue::string("evening"));
    values.push_back(InputValue::string("night"));
    return values;
}
std::vector<InputValue> battle_decode_start_ticks() {
    std::vector<InputValue> values;
    values.push_back(battle_decode_num(0));
    return values;
}
InputValue battle_decode_key_binding(const std::string& directory, const std::string& suffix) {
    return record({std::string("kind"), std::string("directory"), std::string("suffix")},
                  InputValue::string("key"), InputValue::string(directory),
                  InputValue::string(suffix));
}

InputValue battle_effect_archive_paths(std::vector<std::pair<std::string, std::string>> rows) {
    std::vector<InputValue> values;
    values.reserve(rows.size());
    for (auto& [symbol, path] : rows)
        values.push_back(record({std::string("symbol"), std::string("path")},
                                InputValue::string(symbol), InputValue::string(path)));
    return battle_decode_arr(std::move(values));
}

InputValue battle_effect_sources() {
    std::vector<InputKey> keys;
    std::vector<InputValue> values;
    for (const char* name : {"BAS.ANIMATION_NARCS",
                             "BAS.BACKGROUND_MEMBER_ROWS",
                             "BAS.BACKGROUND_PALETTE_CYCLE_MEMBERS",
                             "BAS.BATTLER_PICTURE_TARGETS",
                             "BAS.CONFIGURED_SPRITE_TASK_COUNT",
                             "BAS.DISPATCH_ENTRIES",
                             "BAS.DISPATCH_EXTENT_BYTES",
                             "BAS.EFFECT_SOUND_BANKS",
                             "BAS.EMITTER_AXIS_BASE",
                             "BAS.EMITTER_AXIS_MODE1",
                             "BAS.EMITTER_AXIS_MODE10",
                             "BAS.EMITTER_AXIS_MODE12",
                             "BAS.EMITTER_AXIS_MODE14",
                             "BAS.EMITTER_AXIS_MODE16",
                             "BAS.EMITTER_AXIS_MODE18",
                             "BAS.EMITTER_AXIS_MODE20",
                             "BAS.EMITTER_AXIS_MODE8",
                             "BAS.EMITTER_AXIS_POSITIONS",
                             "BAS.EMITTER_AXIS_ROWS",
                             "BAS.EMITTER_CAMERA_ANGLES",
                             "BAS.EMITTER_OFFSET_X",
                             "BAS.EMITTER_OFFSET_Y",
                             "BAS.EMITTER_PLACEMENTS",
                             "BAS.EMITTER_POSITIONS_MODE30",
                             "BAS.EMITTER_POSITIONS_MODE31",
                             "BAS.EMITTER_POSITIONS_MODE32",
                             "BAS.HANDLER_LABELS",
                             "BAS.LOWER_NARC",
                             "BAS.MOVE_NARC",
                             "BAS.OBJECT_WINDOW_BG_ROWS",
                             "BAS.PARTICLE_RESOURCES",
                             "BAS.PARTICLE_SOURCE_INPUTS",
                             "BAS.SCENE_NARC",
                             "BAS.SIDE_MASK_BRANCHES",
                             "BAS.SOURCE_INPUTS",
                             "BAS.SPRITE_EFFECT_MODES",
                             "BAS.SUPPORTING_OVERLAYS",
                             "BAS.TRANSITION_NARC",
                             "BPS.FEEDBACK_DISPLAY_POLICY",
                             "BPS.MAIN_OBJ_PALETTE_BASE",
                             "BPS.MANAGED_SPRITE_SLOT_BY_ROLE",
                             "BPS.MANAGED_SPRITE_TEMPLATE_SLOTS",
                             "MON.moveKeys",
                             "SNDSEQ.byId",
                             "UP.BATTLER_PARTICLE_CANDIDATES",
                             "UP.BATTLER_POSITION_BY_INDEX",
                             "UP.BATTLER_POSITION_INDEX",
                             "UP.CONFIGURED_SPRITE_PARAMETERS",
                             "UP.CONFIGURED_SPRITE_TASKS",
                             "UP.NON_MOVE_ANIMATION_ROOTS",
                             "UP.PARTICLE_ACTION_PROFILES"}) {
        keys.emplace_back(std::string(name));
        if (std::string_view(name).ends_with("_NARC"))
            values.push_back(InputValue::string("NARC_x"));
        else if (std::string_view(name).find("COUNT") != std::string_view::npos ||
                 std::string_view(name).find("ENTRIES") != std::string_view::npos ||
                 std::string_view(name).find("EXTENT") != std::string_view::npos)
            values.push_back(battle_decode_num(0));
        else
            values.push_back(table({}, {}));
    }
    return table(std::move(keys), std::move(values));
}
InputValue battle_effect_parameters(InputValue archive_paths, const std::string& version_id) {
    return record({std::string("archivePaths"), std::string("versionId"),
                   std::string("effectSchema"), std::string("effectSources")},
                  std::move(archive_paths), InputValue::string(version_id),
                  InputValue::string("test-effect-schema"), battle_effect_sources());
}
InputValue battle_effect_outputs(const std::string& directory) {
    return field("resources", battle_decode_key_binding(directory, ".lua"));
}
InputValue battle_effect_valid_paths() {
    return battle_effect_archive_paths({{"NARC_a_0_0_7", "a/0/0/7"}, {"NARC_a_0_1_0", "a/0/1/0"}});
}

void battle_effect_decode_and_selector_tests() {
    auto effect_decoded = producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        battle_effect_parameters(battle_effect_valid_paths(), "heartgold"),
        battle_effect_outputs("data/generated/battle/resources/"));
    PORTEMON_CHECK(effect_decoded);
    if (effect_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::BattleEffectOperation>(effect_decoded.value()));
    // Unsorted archive paths reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        battle_effect_parameters(
            battle_effect_archive_paths({{"NARC_a_0_1_0", "a/0/1/0"}, {"NARC_a_0_0_7", "a/0/0/7"}}),
            "heartgold"),
        battle_effect_outputs("data/generated/battle/resources/")));
    // Duplicate archive symbols reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        battle_effect_parameters(
            battle_effect_archive_paths({{"NARC_a_0_0_7", "a/0/0/7"}, {"NARC_a_0_0_7", "a/0/0/7"}}),
            "heartgold"),
        battle_effect_outputs("data/generated/battle/resources/")));
    // Empty archive paths, unknown version, wrong output directory, and a
    // nonempty source set all reject.
    PORTEMON_CHECK(
        !producer::decode_operation("hgss.battle_effect", table({}, {}),
                                    battle_effect_parameters(battle_decode_arr({}), "heartgold"),
                                    battle_effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        battle_effect_parameters(battle_effect_valid_paths(), "soulsilver2"),
        battle_effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        battle_effect_parameters(battle_effect_valid_paths(), "heartgold"),
        battle_effect_outputs("data/generated/battle/elsewhere/")));
    // Missing effect source tables reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        record({std::string("archivePaths"), std::string("versionId"), std::string("effectSchema"),
                std::string("effectSources")},
               battle_effect_valid_paths(), InputValue::string("heartgold"),
               InputValue::string("test-effect-schema"), table({}, {})),
        battle_effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", field("lower", battle_decode_byte_source()),
        battle_effect_parameters(battle_effect_valid_paths(), "heartgold"),
        battle_effect_outputs("data/generated/battle/resources/")));
    // Selector validation: flat keys only.
    if (effect_decoded) {
        const producer::Operation& effect_op = effect_decoded.value();
        PORTEMON_CHECK(producer::validate_selector(
            effect_op, field("effectKey", InputValue::string("POUND"))));
        PORTEMON_CHECK(
            !producer::validate_selector(effect_op, field("effectKey", InputValue::string("a/b"))));
        PORTEMON_CHECK(
            !producer::validate_selector(effect_op, field("effectKey", InputValue::string(""))));
        PORTEMON_CHECK(!producer::validate_selector(
            effect_op, field("sceneKey", InputValue::string("POUND"))));
    }
}

InputValue battle_scene_sources() {
    return record({std::string("lower"), std::string("scene"), std::string("particles")},
                  battle_decode_byte_source(), battle_decode_byte_source(),
                  battle_decode_byte_source());
}
InputValue battle_scene_outputs(const std::string& images_suffix) {
    return record(
        {std::string("images"), std::string("sourceIndices"), std::string("characters"),
         std::string("maps"), std::string("palettes"), std::string("nativePalettes")},
        battle_decode_key_binding("assets/generated/battle/scenes/", images_suffix),
        battle_decode_key_binding("assets/generated/battle/scenes/", "-source-index.rgba8"),
        battle_decode_key_binding("data/generated/battle/scenes/", ".bg3.chars"),
        battle_decode_key_binding("data/generated/battle/scenes/", ".bg3.map.lua"),
        battle_decode_key_binding("data/generated/battle/scenes/", ".bg3.palette.lua"),
        battle_decode_key_binding("data/generated/battle/scenes/", ".native-palettes.lua"));
}
InputValue battle_scene_parameters(bool valid_rows) {
    std::vector<InputValue> palette_members;
    palette_members.push_back(battle_decode_num(176));
    palette_members.push_back(battle_decode_num(177));
    if (valid_rows)
        palette_members.push_back(battle_decode_num(178));
    std::vector<InputValue> backgrounds;
    backgrounds.push_back(
        record({std::string("key"), std::string("id"), std::string("baseCharMember"),
                std::string("basePaletteMembers"), std::string("lowerBasePaletteMember")},
               InputValue::string("general"), battle_decode_num(0), battle_decode_num(3),
               battle_decode_arr(std::move(palette_members)), battle_decode_num(247)));
    std::vector<InputValue> terrains;
    terrains.push_back(record({std::string("key"), std::string("type0"), std::string("type1"),
                               std::string("day"), std::string("evening"), std::string("night"),
                               std::string("playerChar"), std::string("foeChar")},
                              InputValue::string("grass"), battle_decode_num(127),
                              battle_decode_num(130), battle_decode_num(1), battle_decode_num(2),
                              battle_decode_num(3), battle_decode_num(127),
                              battle_decode_num(130)));
    std::vector<InputValue> encounter_sets;
    encounter_sets.push_back(record({std::string("member"), std::string("emitterCount")},
                                    battle_decode_num(5), battle_decode_num(5)));
    std::vector<InputValue> encounter;
    encounter.push_back(record({std::string("terrain"), std::string("sets")},
                               InputValue::string("grass"),
                               battle_decode_arr(std::move(encounter_sets))));
    return record(
        {std::string("lowerArchive"), std::string("sceneArchive"), std::string("particleArchive"),
         std::string("sceneSchema"), std::string("backgrounds"), std::string("outdoorBackgrounds"),
         std::string("times"), std::string("terrains"), std::string("roles"),
         std::string("terrainPaletteBase"), std::string("hudPaletteBase"),
         std::string("hudAuxiliaryPaletteBase"), std::string("safariHudPaletteBase"),
         std::string("encounterParticles"), std::string("encounterStartTicks")},
        InputValue::string("NARC_a_0_0_7"), InputValue::string("NARC_a_0_0_8"),
        InputValue::string("NARC_a_0_2_9"), InputValue::string("test-scene-schema"),
        battle_decode_arr(std::move(backgrounds)), battle_decode_num(6),
        battle_decode_arr(battle_decode_times_values()), battle_decode_arr(std::move(terrains)),
        record({std::string("lowerPalette"), std::string("lowerObjPalette"),
                std::string("cursorPalette"), std::string("hudPalette"),
                std::string("safariHudPalette"), std::string("backdropScreen"),
                std::string("terrainCells0"), std::string("terrainAnim0"),
                std::string("terrainCells1"), std::string("terrainAnim1")},
               battle_decode_num(246), battle_decode_num(72), battle_decode_num(80),
               battle_decode_num(71), battle_decode_num(81), battle_decode_num(2),
               battle_decode_num(128), battle_decode_num(129), battle_decode_num(131),
               battle_decode_num(132)),
        battle_decode_num(32), battle_decode_num(0), battle_decode_num(16), battle_decode_num(48),
        battle_decode_arr(std::move(encounter)), battle_decode_arr(battle_decode_start_ticks()));
}

void battle_scene_decode_and_selector_tests() {
    auto scene_decoded =
        producer::decode_operation("hgss.battle_scene", battle_scene_sources(),
                                   battle_scene_parameters(true), battle_scene_outputs(".g4im"));
    PORTEMON_CHECK(scene_decoded);
    if (scene_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::BattleSceneOperation>(scene_decoded.value()));
    // A two-member palette variant list rejects.
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_scene", battle_scene_sources(),
                                               battle_scene_parameters(false),
                                               battle_scene_outputs(".g4im")));
    // A wrong image suffix rejects.
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_scene", battle_scene_sources(),
                                               battle_scene_parameters(true),
                                               battle_scene_outputs(".png")));
    if (scene_decoded) {
        const producer::Operation& scene_op = scene_decoded.value();
        PORTEMON_CHECK(producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass/day"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass/day/extra"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("/grass/day"))));
    }
}

// Backdrop, sliding-backdrop and object-window stripe characters stay raw tile planes; every
// other character slot is an uploaded texture.
void battle_effect_tile_plane_slot_tests() {
    namespace fx = producer::operation_detail::effect_detail;
    PORTEMON_CHECK(fx::is_tile_plane_slot("battle-background", "character"));
    PORTEMON_CHECK(!fx::is_tile_plane_slot("battle-background", "palette"));
    PORTEMON_CHECK(fx::is_tile_plane_slot("battle-animation-callback", "stripeGraphic0Char"));
    PORTEMON_CHECK(fx::is_tile_plane_slot("battle-animation-callback", "stripeGraphic9Char"));
    PORTEMON_CHECK(!fx::is_tile_plane_slot("battle-animation-callback", "stripeGraphic0Palette"));
    PORTEMON_CHECK(!fx::is_tile_plane_slot("battle-animation-callback", "stripeGraphicXChar"));
    PORTEMON_CHECK(fx::is_tile_plane_slot("battle-animation-callback", "character"));
    PORTEMON_CHECK(!fx::is_tile_plane_slot("battle-animation-callback", "palette"));
    PORTEMON_CHECK(!fx::is_tile_plane_slot("battle-particle", "stripeGraphic0Char"));
}

void battle_scene_effect_decode_and_selector_tests() {
    battle_effect_decode_and_selector_tests();
    battle_scene_decode_and_selector_tests();
}

// Synthetic lowering marker tests: opcodes retail streams may not use
// still lower to the semantic shapes the asset schema accepts.

void battle_lowering_synthetic_tests() {
    namespace fx = producer::operation_detail::effect_detail;
    using producer::operation_detail::literal_array;
    using producer::operation_detail::literal_number;
    using producer::operation_detail::literal_record;
    using producer::operation_detail::literal_string;
    using Lit = fx::Literal;
    const auto rec = [](std::vector<std::pair<std::string, Lit>> fields) {
        return literal_record(std::move(fields));
    };
    const auto str = [](const std::string& value) { return literal_string(value); };
    std::vector<Lit> labels;
    labels.reserve(88U);
    for (std::uint32_t opcode = 0; opcode < 88U; ++opcode)
        labels.push_back(str("handler-" + std::to_string(opcode)));
    const Lit sources = rec({{"BAS.HANDLER_LABELS", literal_array(std::move(labels))},
                             {"BAS.SOURCE_INPUTS", literal_record({})},
                             {"SNDSEQ.byId", literal_record({})}});
    const auto stream_of = [](const std::vector<std::uint32_t>& words) {
        std::vector<std::byte> bytes;
        for (const std::uint32_t word : words)
            for (std::uint32_t shift = 0; shift < 32U; shift += 8U)
                bytes.push_back(static_cast<std::byte>((word >> shift) & 0xffU));
        return bytes;
    };
    const fx::SourceResolver resolver =
        [&rec, &str](const std::string& role,
                     const std::vector<std::uint32_t>& operands) -> fx::Resolution {
        fx::Resolution resolved;
        resolved.resolved = true;
        if (role == "battler-particle-resource-ex") {
            PORTEMON_CHECK(operands.size() == 3U);
            resolved.value =
                rec({{"resourceKeys", rec({{"particle", str("battle/particle/ex-resource")}})}});
        } else if (role == "battle-background-palette-cycle") {
            PORTEMON_CHECK(operands.size() == 1U);
            const auto cycle_colors = [&rec](std::int64_t red) {
                std::vector<Lit> colors;
                for (std::uint32_t slot = 0; slot < 16U; ++slot)
                    colors.push_back(rec({{"r", literal_number(red)},
                                          {"g", literal_number(0)},
                                          {"b", literal_number(0)}}));
                return literal_array(std::move(colors));
            };
            resolved.value = rec({{"paletteCycle", literal_array({
                                                       rec({{"offset", literal_number(4)},
                                                            {"duration", literal_number(50)},
                                                            {"colors", cycle_colors(40)}}),
                                                       rec({{"offset", literal_number(0)},
                                                            {"duration", literal_number(15)},
                                                            {"colors", cycle_colors(80)}}),
                                                   })}});
        } else if (role == "battle-background") {
            resolved.value =
                rec({{"runtimeSelection", str("battle-background-screen-selection")},
                     {"resourceKeys", rec({{"character", str("character")},
                                           {"palette", str("palette")},
                                           {"screenDefault", str("screen-default")},
                                           {"screenAlternate", str("screen-alternate")}})}});
        } else {
            resolved.resolved = false;
            resolved.reason = "unexpected role in synthetic test";
        }
        return resolved;
    };
    const auto field_of = [](const Lit& instruction, const char* name) {
        return fx::lit_string(fx::lit_get(instruction, name));
    };
    // Opcode 1 falls through to its next word even when an earlier
    // weather branch target points inside the preceding wait instruction.
    {
        auto program = fx::lower_stream(
            sources, "synthetic", stream_of({70U, 6U, 10U, 9U, 8U, 7U, 2U, 0U, 9U, 1U, 0U, 7U, 4U}),
            resolver);
        PORTEMON_CHECK(program);
        if (program) {
            const auto& instructions = program.value().instructions;
            std::size_t waiting = instructions.size();
            for (std::size_t index = 0; index < instructions.size(); ++index) {
                if (field_of(instructions[index], "op") ==
                    std::optional<std::string>("wait-interpreter-counter"))
                    waiting = index;
            }
            PORTEMON_CHECK(waiting != instructions.size());
            if (waiting != instructions.size())
                PORTEMON_CHECK(waiting + 1U < instructions.size() &&
                               field_of(instructions[waiting + 1U], "op") ==
                                   std::optional<std::string>("interpreter-wait"));
        }
    }
    // Opcode 23 lowers to set-effect-pan carrying one signed pan value.
    {
        auto program = fx::lower_stream(sources, "synthetic", stream_of({23U, 0x80U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("set-effect-pan"));
            const Lit* values = fx::lit_get(instruction, "values");
            PORTEMON_CHECK(values != nullptr && fx::lit_int(fx::lit_idx(*values, 1)) ==
                                                    std::optional<std::int64_t>(-128));
        }
    }
    // Opcode 52 loads a particle system like opcode 51: system index,
    // one skipped word, then the member word resolved through the ex role.
    {
        auto program =
            fx::lower_stream(sources, "synthetic", stream_of({52U, 3U, 999U, 17U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("create-battler-effect"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "systemIndex")) ==
                           std::optional<std::int64_t>(3));
            PORTEMON_CHECK(field_of(instruction, "resource") ==
                           std::optional<std::string>("battle/particle/ex-resource"));
        }
    }
    // Opcode 34 starts a visual task with three staged background sets.
    {
        auto program =
            fx::lower_stream(sources, "synthetic", stream_of({34U, 1U, 2U, 3U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("start-visual-task"));
            PORTEMON_CHECK(field_of(instruction, "taskKind") ==
                           std::optional<std::string>("battle-background-resource-load"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFunc")) ==
                           std::optional<std::int64_t>(0));
            const Lit* sets = fx::lit_get(instruction, "backgroundResourceSets");
            PORTEMON_CHECK(sets != nullptr);
            if (sets != nullptr) {
                for (const char* side : {"player", "enemy", "contest"}) {
                    const Lit* set = fx::lit_get(*sets, side);
                    PORTEMON_CHECK(set != nullptr);
                    if (set != nullptr)
                        PORTEMON_CHECK(field_of(*set, "character") ==
                                       std::optional<std::string>("character"));
                }
            }
        }
    }
    // Opcodes 16/18 emit the switch func (restore adds three) with
    // the flag word, and opcode 86 lowers to the same switch record
    // with its fade-wait adjustment instead of a visual update.
    {
        auto faded = fx::lower_stream(sources, "synthetic",
                                      stream_of({16U, 26U, 1U | (128U << 16U)}), resolver);
        PORTEMON_CHECK(faded);
        if (faded && faded.value().instructions.size() == 1U) {
            const Lit& instruction = faded.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "taskKind") ==
                           std::optional<std::string>("battle-background-resource-load"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFunc")) ==
                           std::optional<std::int64_t>(1));
            const Lit* values = fx::lit_get(instruction, "values");
            PORTEMON_CHECK(
                values != nullptr &&
                fx::lit_int(fx::lit_idx(*values, 1)) == std::optional<std::int64_t>(26) &&
                fx::lit_int(fx::lit_idx(*values, 2)) == std::optional<std::int64_t>(128));
            const Lit* cycle = fx::lit_get(instruction, "paletteCycle");
            PORTEMON_CHECK(cycle != nullptr && fx::lit_array_size(*cycle) == 2U);
            if (cycle != nullptr) {
                const Lit* first = fx::lit_idx(*cycle, 1);
                PORTEMON_CHECK(first != nullptr &&
                               fx::lit_int(fx::lit_get(*first, "offset")) ==
                                   std::optional<std::int64_t>(4) &&
                               fx::lit_int(fx::lit_get(*first, "duration")) ==
                                   std::optional<std::int64_t>(50));
                const Lit* colors = fx::lit_get(*first, "colors");
                PORTEMON_CHECK(colors != nullptr && fx::lit_array_size(*colors) == 16U);
            }
        }
        auto restored = fx::lower_stream(sources, "synthetic", stream_of({18U, 9U, 1U}), resolver);
        PORTEMON_CHECK(restored);
        if (restored && restored.value().instructions.size() == 1U) {
            const Lit& instruction = restored.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "taskKind") ==
                           std::optional<std::string>("battle-presentation-resource-cleanup"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFunc")) ==
                           std::optional<std::int64_t>(4));
            PORTEMON_CHECK(fx::lit_get(instruction, "paletteCycle") == nullptr);
        }
        auto zap = fx::lower_stream(sources, "synthetic", stream_of({86U, 26U, 1U, 1U}), resolver);
        PORTEMON_CHECK(zap);
        if (zap && zap.value().instructions.size() == 1U) {
            const Lit& instruction = zap.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("start-visual-task"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFunc")) ==
                           std::optional<std::int64_t>(1));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFadeWait")) ==
                           std::optional<std::int64_t>(0));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "restoreFadeWait")) ==
                           std::optional<std::int64_t>(0));
            PORTEMON_CHECK(fx::lit_get(instruction, "paletteCycle") == nullptr);
        }
        auto superpower =
            fx::lower_stream(sources, "synthetic", stream_of({86U, 3U, 0x800001U, 3U}), resolver);
        PORTEMON_CHECK(superpower);
        if (superpower && superpower.value().instructions.size() == 1U) {
            const Lit& instruction = superpower.value().instructions.front();
            const Lit* values = fx::lit_get(instruction, "values");
            PORTEMON_CHECK(values != nullptr &&
                           fx::lit_int(fx::lit_idx(*values, 1)) == std::optional<std::int64_t>(3) &&
                           fx::lit_int(fx::lit_idx(*values, 2)) ==
                               std::optional<std::int64_t>(128));
            PORTEMON_CHECK(fx::lit_get(instruction, "paletteCycle") != nullptr);
        }
        auto waits = fx::lower_stream(sources, "synthetic",
                                      stream_of({86U, 26U, 1U, 1U | (200U << 16U)}), resolver);
        PORTEMON_CHECK(waits);
        if (waits && waits.value().instructions.size() == 1U) {
            const Lit& instruction = waits.value().instructions.front();
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "switchFadeWait")) ==
                           std::optional<std::int64_t>(-56));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "restoreFadeWait")) ==
                           std::optional<std::int64_t>(0));
        }
    }
    // Callback selector 65 without its offset/duration operands fails
    // instead of building a path from zero-filled words.
    {
        auto plan = fx::resolve_callback_plan(sources, {65U, 2U, 0U, 0U});
        PORTEMON_CHECK(!plan.resolved);
        auto complete =
            fx::resolve_callback_plan(sources, {65U, 9U, 0U, 0U, 0U, 0U, 0U, 0U, 0U, 0U, 0U});
        PORTEMON_CHECK(complete.resolved);
    }
}

void battle_catalog_resources_multi_tests() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto archive_source = []() {
        return record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string("data/a/1/0/9.narc"));
    };
    const auto selection = [&](const std::string& key, const std::string& kind, double member,
                               std::optional<double> depth = std::nullopt) {
        if (depth)
            return record({std::string("key"), std::string("kind"), std::string("memberId"),
                           std::string("normalizeDepth")},
                          InputValue::string(key), InputValue::string(kind), num(member),
                          num(*depth));
        return record({std::string("key"), std::string("kind"), std::string("memberId")},
                      InputValue::string(key), InputValue::string(kind), num(member));
    };
    const auto selections_value = [&](std::vector<InputValue> selections) {
        std::vector<InputKey> keys;
        keys.reserve(selections.size());
        for (std::size_t index = 0; index < selections.size(); ++index)
            keys.emplace_back(static_cast<std::int64_t>(index + 1U));
        return table(std::move(keys), std::move(selections));
    };
    const auto decode_multi = [&](std::vector<InputValue> selections) {
        return producer::decode_operation(
            "nitro.g2d.catalog_resource", field("archive", archive_source()),
            field("selections", selections_value(std::move(selections))), table({}, {}));
    };
    const auto selections_of = [&](auto&&... items) {
        std::vector<InputValue> selections;
        (selections.push_back(std::move(items)), ...);
        return selections;
    };
    // Valid multi-selection: two members, one normalized cell.
    {
        auto decoded = decode_multi(selections_of(selection("a/palette", "palette", 3),
                                                  selection("a/cell", "cell", 7, 3.0)));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation =
                std::get_if<producer::G2dCatalogResourceOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 2U &&
                           operation->selections[1].key == "a/cell" &&
                           operation->selections[1].normalize_depth == 3U);
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
            // Without a ROM source owner the archive read must fail closed.
            auto artifact = producer::execute_operation(decoded.value(),
                                                        producer::JobRef{"fixture.catalog", ""}, {},
                                                        nullptr, {}, nullptr, {}, {}, "");
            PORTEMON_CHECK(!artifact);
        }
    }
    // Rejects: duplicate keys, unknown kind, bad depth, depth on palette,
    // empty selections, single-mode source under multi params.
    PORTEMON_CHECK(
        !decode_multi(selections_of(selection("dup", "palette", 1), selection("dup", "map", 2))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "sprite", 1))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "cell", 1, 5.0))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "palette", 1, 3.0))));
    PORTEMON_CHECK(!decode_multi({}));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.catalog_resource", field("resource", archive_source()),
        field("selections", selections_value(selections_of(selection("x", "palette", 1)))),
        table({}, {})));
    // The single-resource form (resource source + kind parameter) is gone.
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.catalog_resource", field("resource", archive_source()),
        field("kind", InputValue::string("palette")), table({}, {})));
}

void battle_spl_embed_decode_tests() {
    const auto byte_source = []() {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string("x"));
    };
    const auto numv = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    auto textures_output = field(
        "textures", record({std::string("kind"), std::string("directory"), std::string("suffix"),
                            std::string("minDigits")},
                           InputValue::string("id"), InputValue::string("assets/generated/x-"),
                           InputValue::string(".g4im"), numv(0)));
    const auto decode_spl = [&](InputValue parameters, InputValue outputs) {
        return producer::decode_operation("nitro.spl.particles", field("source", byte_source()),
                                          parameters, outputs);
    };
    // Embedded form: empty outputs, no shape, profile validates.
    {
        auto decoded = decode_spl(field("embedPixels", InputValue::boolean(true)), table({}, {}));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::SplParticlesOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->embed_pixels);
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        }
    }
    // Rejects: embed with shape, embed with texture outputs, plain form
    // without texture outputs, non-boolean embedPixels.
    PORTEMON_CHECK(!decode_spl(record({std::string("embedPixels"), std::string("shape")},
                                      InputValue::boolean(true), InputValue::string("plain")),
                               table({}, {})));
    PORTEMON_CHECK(
        !decode_spl(field("embedPixels", InputValue::boolean(true)), std::move(textures_output)));
    PORTEMON_CHECK(!decode_spl(table({}, {}), table({}, {})));
    PORTEMON_CHECK(!decode_spl(field("embedPixels", InputValue::string("yes")), table({}, {})));
}

template <typename Execute>
void battle_screen_renders_direct_tests(const storage::ImmutableBuffer& palette,
                                        const storage::ImmutableBuffer& character,
                                        const storage::ImmutableBuffer& screen,
                                        const Execute& execute) {
    // Direct multi-render exec: plain, edited, deduped duplicate, and a
    // source-index render publish through the key bindings.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = true;
        operation.renders_output = producer::SelectorIdOutput{"assets/generated/battle/", ".g4im"};
        operation.source_indices_output =
            producer::SelectorIdOutput{"assets/generated/battle/", ".source-index.rgba8"};
        operation.dedupe_renders = true;
        producer::G2dScreenRender plain;
        plain.key = "plain";
        producer::G2dScreenRender edited;
        edited.key = "edited";
        edited.edits.push_back(producer::G2dScreenEdit{1U, 2U, std::nullopt, std::nullopt,
                                                       std::nullopt, std::nullopt});
        producer::G2dScreenRender duplicate;
        duplicate.key = "duplicate";
        producer::G2dScreenRender indexed;
        indexed.key = "indexed";
        indexed.source_index_palette_base = 0U;
        operation.renders = {plain, edited, duplicate, indexed};
        auto artifact = execute(producer::Operation{operation});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dScreenRendersResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->renders.size() == 4U);
            if (result != nullptr && result->renders.size() == 4U) {
                PORTEMON_CHECK(result->renders[0].path == "assets/generated/battle/plain.g4im" &&
                               result->renders[1].path == "assets/generated/battle/edited.g4im" &&
                               result->renders[2].path == "assets/generated/battle/plain.g4im" &&
                               result->renders[3].source_index_path ==
                                   "assets/generated/battle/indexed.source-index.rgba8" &&
                               result->renders[0].width == 16U && result->renders[0].height == 16U);
                // plain + edited images + the indexed sidecar; the
                // deduped duplicate and the pixel-identical indexed
                // render (sharing the plain path) publish no image.
                PORTEMON_CHECK(result->renders[3].path == "assets/generated/battle/plain.g4im" &&
                               artifact.value().outputs.size() == 3U);
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    }
}

template <typename Execute>
void battle_screen_renders_overlay_scan_tests(const storage::ImmutableBuffer& palette,
                                              const storage::ImmutableBuffer& character,
                                              const storage::ImmutableBuffer& screen,
                                              const Execute& execute) {
    // Overlay-scan bank palette without a ROM source fails closed.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = true;
        operation.renders_output = producer::SelectorIdOutput{"assets/generated/battle/", ".g4im"};
        operation.overlay_palette_scan = producer::G2dOverlayPaletteScan{"arm9", 6U, 18U};
        producer::G2dScreenRender banked;
        banked.key = "banked";
        banked.bank_palette = producer::G2dScreenBankPalette{3U, 0U};
        operation.renders = {banked};
        PORTEMON_CHECK(!execute(producer::Operation{operation}));
    }
}

void battle_screen_renders_decode_rejects_tests(const storage::ImmutableBuffer& palette,
                                                const storage::ImmutableBuffer& character,
                                                const storage::ImmutableBuffer& screen) {
    // Decode rejects: renders without the key output, duplicate keys,
    // bank palette without a scan, source index without its output.
    {
        const auto byte_source = [](const storage::ImmutableBuffer& content) {
            return record(
                {std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                InputValue::string(std::string(
                    static_cast<const char*>(static_cast<const void*>(content->bytes().data())),
                    content->bytes().size())));
        };
        const auto sources =
            record({std::string("character"), std::string("palette"), std::string("screen")},
                   byte_source(character), byte_source(palette), byte_source(screen));
        const auto render_record = [&](const char* key) {
            return record({std::string("key")}, InputValue::string(key));
        };
        const auto renders_params = [&](std::vector<InputValue> values) {
            std::vector<InputKey> keys;
            keys.reserve(values.size());
            for (std::size_t index = 0; index < values.size(); ++index)
                keys.emplace_back(static_cast<std::int64_t>(index + 1U));
            auto renders_table = table(std::move(keys), std::move(values));
            return record(
                {std::string("transparentZero"), std::string("backdrop"), std::string("renders")},
                InputValue::boolean(true), InputValue::boolean(true), std::move(renders_table));
        };
        const auto renders_output =
            field("renders",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"), InputValue::string("assets/generated/battle/"),
                         InputValue::string(".g4im")));
        std::vector<InputValue> one;
        one.push_back(render_record("one"));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", sources,
                                                   renders_params(std::move(one)), table({}, {})));
        std::vector<InputValue> dup;
        dup.push_back(render_record("same"));
        dup.push_back(render_record("same"));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", sources,
                                                   renders_params(std::move(dup)), renders_output));
        // Valid shape decodes and profiles.
        std::vector<InputValue> good;
        good.push_back(render_record("one"));
        auto decoded = producer::decode_operation("nitro.g2d.screen", sources,
                                                  renders_params(std::move(good)), renders_output);
        PORTEMON_CHECK(decoded);
        if (decoded)
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
    }
}

void battle_screen_renders_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    std::string words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        words += u16le(word);
    }
    const auto palette = bytes(container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto screen = bytes(container("RCSN", "SCRN",
                                        u16le(16U) + u16le(16U) + u32le(0U) + u32le(8U) +
                                            u16le(0U) + u16le(1U) + u16le(0U) + u16le(0U)));
    const auto execute = [](const producer::Operation& operation) {
        return producer::execute_operation(operation, producer::JobRef{"fixture.renders", ""}, {},
                                           nullptr, {}, nullptr, {}, {}, "");
    };
    battle_screen_renders_direct_tests(palette, character, screen, execute);
    battle_screen_renders_overlay_scan_tests(palette, character, screen, execute);
    battle_screen_renders_decode_rejects_tests(palette, character, screen);
}

template <typename Execute, typename RawOutput>
void battle_screen_source_index_sidecar_tests(const storage::ImmutableBuffer& palette,
                                              const storage::ImmutableBuffer& character,
                                              const storage::ImmutableBuffer& screen,
                                              const Execute& execute, const RawOutput& raw_output) {
    // Screen source-index sidecar: absolute entry in red, coverage kept.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/battle/screen.g4im"};
        operation.source_index_palette_base = 0U;
        operation.source_index_output =
            producer::FileOutput{"assets/generated/battle/screen.source-index.rgba8"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-index");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            if (result != nullptr)
                PORTEMON_CHECK(result->source_index_path ==
                                   "assets/generated/battle/screen.source-index.rgba8" &&
                               result->mask_path.empty());
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            if (artifact.value().outputs.size() == 2U) {
                const std::string raw = raw_output(artifact.value(), 1U);
                PORTEMON_CHECK(raw.size() == std::size_t{16U} * 16U * 4U);
                if (raw.size() == std::size_t{16U} * 16U * 4U) {
                    const auto byte = [&raw](std::size_t offset) {
                        return static_cast<unsigned char>(raw[offset]);
                    };
                    // Tile 0 (value 1) at pixel (0,0); tile 1 (value 2) at (8,0); bank 0.
                    PORTEMON_CHECK(byte(0U) == 1U && byte(1U) == 0U && byte(3U) == 255U);
                    PORTEMON_CHECK(byte(std::size_t{8U} * 4U) == 2U &&
                                   byte(std::size_t{8U} * 4U + 3U) == 255U);
                }
            }
        }
        // Without the sidecar params the image bytes are unchanged.
        producer::G2dScreen plain = operation;
        plain.source_index_palette_base.reset();
        plain.source_index_output.reset();
        auto plain_artifact = execute(producer::Operation{plain}, "fixture.screen-index");
        PORTEMON_CHECK(plain_artifact && plain_artifact.value().outputs.size() == 1U);
        if (artifact && plain_artifact)
            PORTEMON_CHECK(raw_output(artifact.value(), 0U) ==
                           raw_output(plain_artifact.value(), 0U));
    }
}

template <typename Execute, typename ReadRgba, typename PixelAt>
void battle_screen_mask_sidecar_tests(const storage::ImmutableBuffer& palette,
                                      const storage::ImmutableBuffer& character,
                                      const storage::ImmutableBuffer& screen,
                                      const Execute& execute, const ReadRgba& read_rgba,
                                      const PixelAt& pixel_at) {
    // Screen mask sidecar (pulse): entry 2 white, everything else clear.
    {
        producer::G2dScreen operation;
        operation.layout = producer::g2d::ScreenLayout::linear;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/battle/mask.g4im"};
        operation.mask_entry = 2U;
        operation.mask_output = producer::FileOutput{"assets/generated/battle/mask-mask.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-mask");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr &&
                           result->mask_path == "assets/generated/battle/mask-mask.g4im" &&
                           artifact.value().outputs.size() == 2U);
            if (artifact.value().outputs.size() == 2U) {
                const auto pixels = read_rgba(artifact.value().outputs[1].blob, 16U, 16U);
                PORTEMON_CHECK(pixels.size() == std::size_t{16U} * 16U * 4U);
                if (pixels.size() == std::size_t{16U} * 16U * 4U) {
                    PORTEMON_CHECK(pixel_at(pixels, 16U, 8U, 0U) ==
                                   (std::array<std::uint8_t, 4>{255, 255, 255, 255}));
                    PORTEMON_CHECK(pixel_at(pixels, 16U, 0U, 0U) ==
                                   (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
                }
            }
        }
    }
}

template <typename Execute, typename MakePalette, typename RawOutput>
void battle_tiles_source_index_tests(const storage::ImmutableBuffer& palette,
                                     const storage::ImmutableBuffer& palette_unused_changed,
                                     const storage::ImmutableBuffer& character,
                                     const Execute& execute, const MakePalette& make_palette,
                                     const RawOutput& raw_output) {
    // Tiles source-index + pixelsSha1 dedupe enabler.
    {
        producer::G2dTilesOperation operation;
        operation.character = producer::RasterSourceInput{character, std::nullopt};
        operation.palette = producer::RasterSourceInput{palette, std::nullopt};
        operation.width_tiles = 2U;
        operation.height_tiles = 1U;
        operation.entries = {producer::G2dTileEntry{1U, 0U, 0U, 0U, false, false, {}},
                             producer::G2dTileEntry{0U, 1U, 0U, 0U, false, false, {}}};
        operation.output = {"assets/generated/battle/tiles.g4im"};
        operation.source_index_palette_base = 0U;
        operation.source_index_output =
            producer::FileOutput{"assets/generated/battle/tiles.source-index.rgba8"};
        operation.project_pixels_sha1 = true;
        auto artifact = execute(producer::Operation{operation}, "fixture.tiles-index");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && !result->pixels_sha1.empty() &&
                           result->source_index_path ==
                               "assets/generated/battle/tiles.source-index.rgba8" &&
                           artifact.value().outputs.size() == 2U);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            if (artifact.value().outputs.size() == 2U) {
                const std::string raw = raw_output(artifact.value(), 1U);
                PORTEMON_CHECK(raw.size() == std::size_t{16U} * 8U * 4U);
                if (raw.size() == std::size_t{16U} * 8U * 4U) {
                    const auto byte = [&raw](std::size_t offset) {
                        return static_cast<unsigned char>(raw[offset]);
                    };
                    PORTEMON_CHECK(byte(0U) == 2U && byte(3U) == 255U);
                    PORTEMON_CHECK(byte(std::size_t{8U} * 4U) == 1U &&
                                   byte(std::size_t{8U} * 4U + 3U) == 255U);
                }
            }
            // Same pixels under an unused-color change keep the sha1;
            // a used-color change moves it.
            producer::G2dTilesOperation unused = operation;
            unused.palette = producer::RasterSourceInput{palette_unused_changed, std::nullopt};
            unused.source_index_output.reset();
            unused.source_index_palette_base.reset();
            auto unused_artifact = execute(producer::Operation{unused}, "fixture.tiles-index");
            PORTEMON_CHECK(unused_artifact);
            producer::G2dTilesOperation used = unused;
            used.palette = producer::RasterSourceInput{make_palette(true), std::nullopt};
            auto used_artifact = execute(producer::Operation{used}, "fixture.tiles-index");
            PORTEMON_CHECK(used_artifact);
            if (unused_artifact && used_artifact && result != nullptr) {
                const auto* unused_result =
                    std::get_if<producer::G2dTilesResult>(&unused_artifact.value().result);
                const auto* used_result =
                    std::get_if<producer::G2dTilesResult>(&used_artifact.value().result);
                PORTEMON_CHECK(unused_result != nullptr && used_result != nullptr &&
                               unused_result->pixels_sha1 == result->pixels_sha1 &&
                               used_result->pixels_sha1 != result->pixels_sha1 &&
                               unused_result->source_index_path.empty());
            }
        }
    }
}

void battle_screen_tiles_decode_rejects_tests(const storage::ImmutableBuffer& palette,
                                              const storage::ImmutableBuffer& character,
                                              const storage::ImmutableBuffer& screen) {
    // Decode rejects: unpaired sidecars, bounds, combos, bad bool.
    {
        const auto num = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto byte_source = [](const storage::ImmutableBuffer& content) {
            return record(
                {std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                InputValue::string(std::string(
                    static_cast<const char*>(static_cast<const void*>(content->bytes().data())),
                    content->bytes().size())));
        };
        const auto file_binding = [](const std::string& path) {
            return record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                          InputValue::string(path));
        };
        const auto screen_sources = [&]() {
            return record({std::string("character"), std::string("palette"), std::string("screen")},
                          byte_source(character), byte_source(palette), byte_source(screen));
        };
        const auto screen_params = [](std::vector<std::pair<std::string, InputValue>> extras) {
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            keys.push_back(InputKey{std::string("transparentZero")});
            values.push_back(InputValue::boolean(true));
            keys.push_back(InputKey{std::string("backdrop")});
            values.push_back(InputValue::boolean(false));
            return table(std::move(keys), std::move(values));
        };
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(0)));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("maskEntry", num(256));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image"), std::string("mask")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x-mask.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(0)));
            extras.emplace_back("maskEntry", num(2));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image"), std::string("sourceIndex"), std::string("mask")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x.source-index.rgba8"),
                       file_binding("assets/generated/battle/x-mask.g4im"))));
        }
        const auto tiles_sources = [&]() {
            return record({std::string("character"), std::string("palette")},
                          byte_source(character), byte_source(palette));
        };
        const auto tiles_entries = [&]() {
            std::vector<InputValue> entries;
            entries.push_back(
                record({std::string("sourceIndex"), std::string("destX"), std::string("destY")},
                       num(0), num(0), num(0)));
            return table({InputKey{1}}, std::move(entries));
        };
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("widthTiles", num(1));
            extras.emplace_back("heightTiles", num(1));
            extras.emplace_back("entries", tiles_entries());
            extras.emplace_back("pixelsSha1", InputValue::string("yes"));
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.tiles", tiles_sources(), table(std::move(keys), std::move(values)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("widthTiles", num(1));
            extras.emplace_back("heightTiles", num(1));
            extras.emplace_back("entries", tiles_entries());
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(256)));
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.tiles", tiles_sources(), table(std::move(keys), std::move(values)),
                record({std::string("image"), std::string("sourceIndex")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x.source-index.rgba8"))));
        }
    }
}

void battle_screen_tiles_sidecar_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto make_palette = [&](std::uint16_t index2_red) {
        std::string words;
        for (std::uint32_t index = 0; index < 32U; ++index) {
            std::uint16_t word = 0;
            if (index == 1U)
                word = 0x001fU;
            else if (index == 2U)
                word = static_cast<std::uint16_t>(index2_red ? 0x001fU : 0x03e0U);
            else if (index == 17U)
                word = 0x7c00U;
            words += u16le(word);
        }
        return bytes(
            container("NCLR", "PLTT",
                      std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    };
    const auto palette = make_palette(false);
    const auto palette_unused_changed = [&]() {
        std::string words;
        for (std::uint32_t index = 0; index < 32U; ++index) {
            std::uint16_t word = 0;
            if (index == 1U)
                word = 0x001fU;
            else if (index == 2U)
                word = 0x03e0U;
            else if (index == 17U)
                word = 0x03ffU;
            words += u16le(word);
        }
        return bytes(
            container("NCLR", "PLTT",
                      std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    }();
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto screen = bytes(container("RCSN", "SCRN",
                                        u16le(16U) + u16le(16U) + u32le(0U) + u32le(8U) +
                                            u16le(0U) + u16le(1U) + u16le(0U) + u16le(0U)));
    const auto execute = [](const producer::Operation& operation, const std::string& family) {
        return producer::execute_operation(operation, producer::JobRef{family, ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto raw_output = [](const producer::PreparedArtifact& artifact, std::size_t index) {
        auto body = artifact.outputs[index].blob.materialize();
        PORTEMON_CHECK(body);
        return body ? std::string(static_cast<const char*>(
                                      static_cast<const void*>(body.value()->bytes().data())),
                                  body.value()->bytes().size())
                    : std::string{};
    };
    const auto read_rgba = [](const storage::StoredBlob& blob, std::uint32_t width_pixels,
                              std::uint32_t height_pixels) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const std::size_t mode = byte_at(6U);
        const std::size_t colors =
            byte_at(16U) | (byte_at(17U) << 8U) | (byte_at(18U) << 16U) | (byte_at(19U) << 24U);
        pixels.assign(static_cast<std::size_t>(width_pixels) * height_pixels * 4U, 0U);
        for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(width_pixels) * height_pixels;
             ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto pixel_at = [](const std::vector<std::uint8_t>& pixels, std::size_t width,
                             std::size_t x, std::size_t y) {
        const std::size_t at = (y * width + x) * 4U;
        return std::array<std::uint8_t, 4>{pixels[at], pixels[at + 1U], pixels[at + 2U],
                                           pixels[at + 3U]};
    };
    battle_screen_source_index_sidecar_tests(palette, character, screen, execute, raw_output);
    battle_screen_mask_sidecar_tests(palette, character, screen, execute, read_rgba, pixel_at);
    battle_tiles_source_index_tests(palette, palette_unused_changed, character, execute,
                                    make_palette, raw_output);
    battle_screen_tiles_decode_rejects_tests(palette, character, screen);
}

void battle_provenance_facts_decode_tests() {
    const auto decode_facts = [](std::size_t count) {
        std::vector<InputKey> keys;
        std::vector<InputValue> items;
        for (std::size_t index = 0; index < count; ++index) {
            keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            items.push_back(record({std::string("role"), std::string("source")},
                                   InputValue::string("fact-" + std::to_string(index)),
                                   record({std::string("kind"), std::string("data")},
                                          InputValue::string("bytes"), InputValue::string("x"))));
        }
        return producer::decode_operation(
            "hgss.source_facts", table({}, {}),
            record({std::string("facts")}, table(std::move(keys), std::move(items))),
            table({}, {}));
    };
    auto accepted = decode_facts(40U);
    PORTEMON_CHECK(accepted &&
                   std::holds_alternative<producer::SourceFactsOperation>(accepted.value()));
    if (accepted) {
        const auto* operation = std::get_if<producer::SourceFactsOperation>(&accepted.value());
        PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 40U);
    }
    PORTEMON_CHECK(!decode_facts(129U));
    // Scoped trainer-tables kind: cap bound rises to 65536 only under the
    // kind; the standard bound and unknown kinds still reject.
    const auto numv = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto decode_kind = [&](std::optional<std::string> kind, double cap, bool with_cap) {
        const auto make_facts = []() {
            auto items = record({std::string("role"), std::string("source"), std::string("values")},
                                InputValue::string("pairs"),
                                record({std::string("kind"), std::string("data")},
                                       InputValue::string("bytes"), InputValue::string("x")),
                                InputValue::boolean(true));
            std::vector<InputKey> keys;
            keys.emplace_back(std::int64_t{1});
            std::vector<InputValue> values;
            values.push_back(std::move(items));
            return table(std::move(keys), std::move(values));
        };
        if (kind && with_cap)
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record(
                    {std::string("facts"), std::string("valueKind"), std::string("maxValueBytes")},
                    make_facts(), InputValue::string(*kind), numv(cap)),
                table({}, {}));
        if (kind)
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record({std::string("facts"), std::string("valueKind")}, make_facts(),
                       InputValue::string(*kind)),
                table({}, {}));
        return producer::decode_operation(
            "hgss.source_facts", table({}, {}),
            record({std::string("facts"), std::string("maxValueBytes")}, make_facts(), numv(cap)),
            table({}, {}));
    };
    {
        auto trainer = decode_kind(std::string("trainer-tables"), 65536.0, true);
        PORTEMON_CHECK(trainer);
        if (trainer) {
            const auto* operation = std::get_if<producer::SourceFactsOperation>(&trainer.value());
            PORTEMON_CHECK(operation != nullptr && operation->trainer_table_values &&
                           operation->max_value_bytes == 65536U);
            PORTEMON_CHECK(producer::validate_profile(profile_with(trainer.value())));
        }
    }
    // Optional values: accepted only alongside values=true.
    {
        const auto decode_optional = [&](bool with_values, bool optional) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("height"));
            fields.push_back(record({std::string("kind"), std::string("data")},
                                    InputValue::string("bytes"), InputValue::string("x")));
            if (with_values)
                fields.push_back(InputValue::boolean(true));
            if (optional)
                fields.push_back(InputValue::boolean(true));
            std::vector<InputKey> item_keys;
            item_keys.emplace_back(std::string("role"));
            item_keys.emplace_back(std::string("source"));
            if (with_values)
                item_keys.emplace_back(std::string("values"));
            if (optional)
                item_keys.emplace_back(std::string("optionalValues"));
            auto item = table(std::move(item_keys), std::move(fields));
            std::vector<InputKey> keys;
            keys.emplace_back(std::int64_t{1});
            std::vector<InputValue> values;
            values.push_back(std::move(item));
            auto facts = table(std::move(keys), std::move(values));
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record({std::string("facts"), std::string("maxValueBytes")}, std::move(facts),
                       numv(4096)),
                table({}, {}));
        };
        auto optional_accepted = decode_optional(true, true);
        PORTEMON_CHECK(optional_accepted);
        if (optional_accepted) {
            const auto* operation =
                std::get_if<producer::SourceFactsOperation>(&optional_accepted.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 1U &&
                           operation->selections[0].optional_values);
            PORTEMON_CHECK(producer::validate_profile(profile_with(optional_accepted.value())));
        }
        PORTEMON_CHECK(!decode_optional(false, true));
        PORTEMON_CHECK(decode_optional(true, false));
    }
    PORTEMON_CHECK(!decode_kind(std::string("trainer-tables"), 65537.0, true));
    PORTEMON_CHECK(!decode_kind(std::string("trainer-tables"), 0.0, false));
    PORTEMON_CHECK(!decode_kind(std::string("other"), 4096.0, true));
    PORTEMON_CHECK(!decode_kind(std::nullopt, 4097.0, true));
    PORTEMON_CHECK(decode_kind(std::nullopt, 4096.0, true));
}

void battle_tiles_shadow_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    // Plain (unscanned) surface: first word is zero by construction.
    std::string plain(32U, '\0');
    for (std::size_t index = 2U; index < plain.size(); ++index)
        plain[index] = static_cast<char>((index * 7U + 3U) & 0xffU);
    // Encode: choose the first encoded word as the LCG seed, then XOR
    // each following plain word with the running seed.
    std::string encoded(32U, '\0');
    std::uint32_t seed = 0x1234U;
    encoded[0] = static_cast<char>(seed & 0xffU);
    encoded[1] = static_cast<char>(seed >> 8U);
    for (std::size_t index = 2U; index < plain.size(); index += 2U) {
        seed = seed * 1103515245U + 24691U;
        const std::uint32_t plain_word =
            static_cast<std::uint8_t>(plain[index]) |
            (static_cast<std::uint32_t>(static_cast<std::uint8_t>(plain[index + 1U])) << 8U);
        const std::uint32_t cipher = plain_word ^ (seed & 0xffffU);
        encoded[index] = static_cast<char>(cipher & 0xffU);
        encoded[index + 1U] = static_cast<char>(cipher >> 8U);
    }
    const std::string character =
        container("RGCN", "CHAR",
                  u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) +
                      u32le(32U) + u32le(0x18U) + encoded);
    std::string words;
    for (std::uint32_t index = 0; index < 16U; ++index) {
        const std::uint16_t word =
            index == 0U ? 0U : static_cast<std::uint16_t>((index * 0x421U) & 0x7fffU);
        words += u16le(word);
    }
    const std::string palette = container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(16U) + u32le(0U) + u32le(12U) + words);
    const auto byte_source = [](const std::string& content) {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string(content));
    };
    const auto region = [&](double x, double y, double w, double h) {
        return record(
            {std::string("x"), std::string("y"), std::string("width"), std::string("height")},
            num(x), num(y), num(w), num(h));
    };
    const auto decode_shadow = [&](std::vector<InputValue> regions) {
        std::vector<InputKey> region_keys;
        region_keys.reserve(regions.size());
        for (std::size_t index = 0; index < regions.size(); ++index)
            region_keys.emplace_back(static_cast<std::int64_t>(index + 1U));
        auto regions_table = table(std::move(region_keys), std::move(regions));
        auto shadow = record({std::string("textureWidth"), std::string("textureHeight"),
                              std::string("textureRowBytes"), std::string("sourceRowBytes"),
                              std::string("sourceRows"), std::string("copiedRowBytes"),
                              std::string("textureOriginByteOffset"), std::string("regions")},
                             num(16), num(4), num(8), num(16), num(2), num(8), num(8),
                             std::move(regions_table));
        return producer::decode_operation(
            "nitro.g2d.tiles",
            record({std::string("character"), std::string("palette")}, byte_source(character),
                   byte_source(palette)),
            field("shadowUnscan", std::move(shadow)),
            field("image",
                  record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                         InputValue::string("assets/generated/shadow.g4im"))));
    };
    std::vector<InputValue> good_regions;
    good_regions.push_back(region(2, 1, 4, 1));
    good_regions.push_back(region(6, 1, 4, 1));
    auto decoded = decode_shadow(std::move(good_regions));
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        auto artifact =
            producer::execute_operation(decoded.value(), producer::JobRef{"fixture.shadow", ""}, {},
                                        nullptr, {}, nullptr, {}, {}, "");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 4U && result->height == 2U &&
                           artifact.value().outputs.size() == 1U);
            auto body = artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                auto image = producer::raster::decode_g4im(body.value()->bytes());
                PORTEMON_CHECK(image && image.value().width == 4U && image.value().height == 2U);
                if (image) {
                    // Texture row 1 holds plain source row 0 bytes 0..7;
                    // regions read x=2..5 then x=6..9 of that row.
                    const auto expected_index = [&plain](std::uint32_t pixel_x) {
                        const std::uint8_t packed = static_cast<std::uint8_t>(plain[pixel_x / 2U]);
                        return pixel_x % 2U == 0U ? packed & 0x0fU : packed >> 4U;
                    };
                    bool pixels_ok = true;
                    for (std::uint32_t x = 0; x < 8U; ++x) {
                        const std::uint32_t index = expected_index(2U + x);
                        const std::size_t offset = static_cast<std::size_t>(x) * 4U;
                        pixels_ok = pixels_ok &&
                                    image.value().pixels[offset + 3U] == (index == 0U ? 0U : 255U);
                    }
                    PORTEMON_CHECK(pixels_ok);
                }
            }
        }
    }
    // Rejects: region escapes the texture, non-uniform region widths,
    // shadow combined with a canvas.
    {
        std::vector<InputValue> regions;
        regions.push_back(region(14, 1, 4, 1));
        PORTEMON_CHECK(!decode_shadow(std::move(regions)));
    }
    {
        std::vector<InputValue> regions;
        regions.push_back(region(2, 1, 4, 1));
        regions.push_back(region(6, 1, 2, 1));
        PORTEMON_CHECK(!decode_shadow(std::move(regions)));
    }
}

template <typename Execute, typename MakeCharacter>
void battle_tiles_append_rejects_tests(const producer::G2dTilesOperation& operation,
                                       const Execute& execute,
                                       const MakeCharacter& make_character) {
    {
        producer::G2dTilesOperation past_end = operation;
        past_end.entries[0].source_index = 99U;
        PORTEMON_CHECK(!execute(producer::Operation{past_end}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_limit = operation;
        misaligned_limit.appends[1].byte_limit = 33U;
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_limit}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation over_limit = operation;
        over_limit.appends[0].byte_limit = 64U;
        PORTEMON_CHECK(!execute(producer::Operation{over_limit}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation depth_mismatch = operation;
        depth_mismatch.appends[1].source =
            producer::RasterSourceInput{make_character(4U, std::string(64U, '\x11')), std::nullopt};
        PORTEMON_CHECK(!execute(producer::Operation{depth_mismatch}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_fill = operation;
        misaligned_fill.append_fill = producer::G2dTilesFill{0x22U, 16U};
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_fill}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_raw = operation;
        misaligned_raw.appends[0].source =
            producer::RasterSourceInput{bytes(std::string(16U, '\x22')), std::nullopt};
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_raw}, "fixture.tiles-append"));
    }
}

void battle_tiles_append_decode_rejects_tests(const storage::ImmutableBuffer& palette,
                                              const storage::ImmutableBuffer& main_character) {
    // Decode rejects for the append parameter shapes.
    {
        const auto num = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto byte_source = [](const std::string& content) {
            return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                          InputValue::string(content));
        };
        const auto file_binding = [](const std::string& path) {
            return record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                          InputValue::string(path));
        };
        const auto number_array = [&](std::vector<double> values) {
            std::vector<InputKey> keys;
            std::vector<InputValue> items;
            for (std::size_t index = 0; index < values.size(); ++index) {
                keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
                items.push_back(num(values[index]));
            }
            return table(std::move(keys), std::move(items));
        };
        const auto decode_with_append = [&](InputValue appends, std::optional<InputValue> fill) {
            std::vector<InputValue> entries;
            entries.push_back(
                record({std::string("sourceIndex"), std::string("destX"), std::string("destY")},
                       num(0), num(0), num(0)));
            std::vector<InputKey> keys;
            keys.push_back(InputKey{std::string("widthTiles")});
            keys.push_back(InputKey{std::string("heightTiles")});
            keys.push_back(InputKey{std::string("entries")});
            keys.push_back(InputKey{std::string("appendTiles")});
            std::vector<InputValue> values;
            values.push_back(num(1));
            values.push_back(num(1));
            values.push_back(table({InputKey{std::int64_t{1}}}, std::move(entries)));
            values.push_back(std::move(appends));
            if (fill) {
                keys.push_back(InputKey{std::string("appendFillTile")});
                values.push_back(std::move(*fill));
            }
            const auto sources = record(
                {std::string("character"), std::string("palette")},
                byte_source(std::string(static_cast<const char*>(static_cast<const void*>(
                                            main_character->bytes().data())),
                                        main_character->bytes().size())),
                byte_source(std::string(
                    static_cast<const char*>(static_cast<const void*>(palette->bytes().data())),
                    palette->bytes().size())));
            return producer::decode_operation(
                "nitro.g2d.tiles", sources, table(std::move(keys), std::move(values)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im")));
        };
        const auto append_entry = [&](const std::string& form, std::optional<InputValue> nibble_map,
                                      std::optional<InputValue> byte_limit) {
            std::vector<InputKey> keys;
            keys.push_back(InputKey{std::string("source")});
            keys.push_back(InputKey{std::string("form")});
            std::vector<InputValue> values;
            values.push_back(byte_source(std::string(32U, '\x22')));
            values.push_back(InputValue::string(form));
            if (nibble_map) {
                keys.push_back(InputKey{std::string("nibbleMap")});
                values.push_back(std::move(*nibble_map));
            }
            if (byte_limit) {
                keys.push_back(InputKey{std::string("byteLimit")});
                values.push_back(std::move(*byte_limit));
            }
            return table(std::move(keys), std::move(values));
        };
        const auto one_append = [&](InputValue entry) {
            std::vector<InputValue> items;
            items.push_back(std::move(entry));
            return table({InputKey{std::int64_t{1}}}, std::move(items));
        };
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("bogus", std::nullopt, std::nullopt)), std::nullopt));
        std::vector<double> short_map(15U, 0.0);
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", number_array(short_map), std::nullopt)),
            std::nullopt));
        std::vector<double> wide_map(16U, 0.0);
        wide_map[3] = 16.0;
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", number_array(wide_map), std::nullopt)),
            std::nullopt));
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, num(0))), std::nullopt));
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, std::nullopt)),
            record({std::string("byte"), std::string("bytes")}, num(0), num(0))));
        auto accepted = decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, num(32))),
            record({std::string("byte"), std::string("bytes")}, num(34), num(32)));
        PORTEMON_CHECK(accepted &&
                       std::holds_alternative<producer::G2dTilesOperation>(accepted.value()));
        if (accepted) {
            const auto* decoded_op = std::get_if<producer::G2dTilesOperation>(&accepted.value());
            PORTEMON_CHECK(decoded_op != nullptr && decoded_op->appends.size() == 1U &&
                           decoded_op->append_fill.has_value());
        }
    }
}

void battle_tiles_append_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto make_character = [&](std::uint32_t depth, const std::string& tiles) {
        return bytes(container("RGCN", "CHAR",
                               u16le(8U) + u16le(96U) + u32le(depth) + u16le(0U) + u16le(0U) +
                                   u32le(0U) + u32le(static_cast<std::uint32_t>(tiles.size())) +
                                   u32le(0x18U) + tiles));
    };
    std::string words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        else if (index == 3U)
            word = 0x7c00U;
        words += u16le(word);
    }
    const auto palette = bytes(container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    const auto main_character =
        make_character(3U, std::string(32U, '\x11') + std::string(32U, '\x22'));
    const auto appended_character =
        make_character(3U, std::string(32U, '\x11') + std::string(32U, '\x22'));
    const auto execute = [](const producer::Operation& operation, const std::string& family) {
        return producer::execute_operation(operation, producer::JobRef{family, ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto read_rgba = [](const storage::StoredBlob& blob, std::uint32_t width_pixels,
                              std::uint32_t height_pixels) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const std::size_t mode = byte_at(6U);
        const std::size_t colors =
            byte_at(16U) | (byte_at(17U) << 8U) | (byte_at(18U) << 16U) | (byte_at(19U) << 24U);
        pixels.assign(static_cast<std::size_t>(width_pixels) * height_pixels * 4U, 0U);
        for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(width_pixels) * height_pixels;
             ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto dominant = [](const std::vector<std::uint8_t>& pixels, std::uint32_t x) {
        const std::size_t at = static_cast<std::size_t>(x) * 4U;
        if (pixels.size() <= at + 3U)
            return 3;
        if (pixels[at] > 200U && pixels[at + 1U] < 80U)
            return 0;
        if (pixels[at + 1U] > 200U && pixels[at] < 80U)
            return 1;
        if (pixels[at + 2U] > 200U && pixels[at] < 80U)
            return 2;
        return 3;
    };
    producer::G2dTilesOperation operation;
    operation.character = producer::RasterSourceInput{main_character, std::nullopt};
    operation.palette = producer::RasterSourceInput{palette, std::nullopt};
    operation.width_tiles = 5U;
    operation.height_tiles = 1U;
    operation.entries = {producer::G2dTileEntry{0U, 0U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{2U, 1U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{3U, 2U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{4U, 3U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{1U, 4U, 0U, 0U, false, false, {}}};
    operation.output = {"assets/generated/battle/hud.g4im"};
    producer::G2dTilesAppend raw_append;
    raw_append.source = producer::RasterSourceInput{bytes(std::string(32U, '\x22')), std::nullopt};
    producer::G2dTilesAppend character_append;
    character_append.source = producer::RasterSourceInput{appended_character, std::nullopt};
    character_append.character_form = true;
    for (std::uint32_t value = 0; value < 16U; ++value)
        character_append.nibble_map.push_back(value == 1U ? 3U : value);
    character_append.byte_limit = 32U;
    operation.appends = {raw_append, character_append};
    operation.append_fill = producer::G2dTilesFill{0x22U, 32U};
    auto artifact = execute(producer::Operation{operation}, "fixture.tiles-append");
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
        PORTEMON_CHECK(result != nullptr && result->width == 40U && result->height == 8U &&
                       result->pixels_sha1.empty() && result->source_index_path.empty());
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        const auto pixels = read_rgba(artifact.value().outputs[0].blob, 40U, 8U);
        PORTEMON_CHECK(pixels.size() == std::size_t{40U} * 8U * 4U);
        PORTEMON_CHECK(dominant(pixels, 0U) == 0);
        PORTEMON_CHECK(dominant(pixels, 8U) == 1);
        PORTEMON_CHECK(dominant(pixels, 16U) == 2);
        PORTEMON_CHECK(dominant(pixels, 24U) == 1);
        PORTEMON_CHECK(dominant(pixels, 32U) == 1);
    }
    battle_tiles_append_rejects_tests(operation, execute, make_character);
    battle_tiles_append_decode_rejects_tests(palette, main_character);
}

template <typename DecodeEntries, typename ExecuteOp>
void battle_message_bank_mode_tests_exec(const std::vector<std::byte>& bank,
                                         const DecodeEntries& decode_entries,
                                         const ExecuteOp& execute_op) {
    // Bank mode: every entry plus bank facts over the member bytes.
    {
        auto decoded = decode_entries(true, {});
        PORTEMON_CHECK(decoded &&
                       std::holds_alternative<producer::MessageEntriesOperation>(decoded.value()));
        PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        auto artifact = execute_op(std::move(decoded).value());
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->entries.size() == 2U && result->entries[0].text == "A" &&
                               result->entries[1].text == "B" && result->bank_size == bank.size() &&
                               result->bank_entry_count == 2U &&
                               result->bank_sha1 ==
                                   codec::sha1_hex(std::as_bytes(std::span(bank))));
            }
        }
    }
}

template <typename ByteSource, typename Charmap, typename ExecuteOp, typename Num>
void battle_message_bank_payload_tests(const std::string& narc, const ByteSource& byte_source,
                                       const Charmap& charmap, const ExecuteOp& execute_op,
                                       const Num& num) {
    // Bank payload publishing: the tokenized bank payload writes at
    // the keyed resources path beside the words result.
    {
        auto decoded = producer::decode_operation(
            "hgss.message_entries", field("archive", byte_source(narc)),
            record({std::string("bankId"), std::string("bankMode"), std::string("resourceKey"),
                    std::string("charmapVersion"), std::string("charmap")},
                   num(0), InputValue::boolean(true), InputValue::string("bank/test"),
                   InputValue::string("test-v1"), charmap()),
            field("resources",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"),
                         InputValue::string("data/generated/battle/resources/"),
                         InputValue::string(".lua"))));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
            auto artifact = execute_op(std::move(decoded).value());
            PORTEMON_CHECK(artifact);
            if (artifact) {
                PORTEMON_CHECK(artifact.value().outputs.size() == 1U &&
                               artifact.value().outputs[0].path ==
                                   "data/generated/battle/resources/bank/test.lua");
                auto body = artifact.value().outputs[0].blob.materialize();
                PORTEMON_CHECK(body);
                if (body) {
                    const std::string text(static_cast<const char*>(static_cast<const void*>(
                                               body.value()->bytes().data())),
                                           body.value()->bytes().size());
                    PORTEMON_CHECK(text.find("HGSS_MSG_BANK") != std::string::npos &&
                                   text.find("glyph") != std::string::npos);
                }
            }
        }
        // Publishing without a resource key (or key without publishing)
        // rejects at decode.
        PORTEMON_CHECK(!producer::decode_operation(
            "hgss.message_entries", field("archive", byte_source(narc)),
            record({std::string("bankId"), std::string("bankMode"), std::string("charmapVersion"),
                    std::string("charmap")},
                   num(0), InputValue::boolean(true), InputValue::string("test-v1"), charmap()),
            field("resources",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"),
                         InputValue::string("data/generated/battle/resources/"),
                         InputValue::string(".lua")))));
    }
}

template <typename DecodeEntries, typename ExecuteOp>
void battle_message_selected_mode_tests(const DecodeEntries& decode_entries,
                                        const ExecuteOp& execute_op) {
    // Selected mode: bank facts stay empty (existing consumers unchanged).
    {
        auto decoded = decode_entries(false, {1U});
        PORTEMON_CHECK(decoded);
        auto artifact = execute_op(std::move(decoded).value());
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 1U &&
                           result->entries[0].id == 1U && result->entries[0].text == "B" &&
                           result->bank_sha1.empty() && result->bank_size == 0U &&
                           result->bank_entry_count == 0U);
        }
    }
}

template <typename ByteSource, typename Charmap, typename DecodeEntries, typename Num>
void battle_message_bank_rejects_tests(const std::string& narc, const ByteSource& byte_source,
                                       const Charmap& charmap, const DecodeEntries& decode_entries,
                                       const Num& num) {
    // Rejects: bankMode with messageIds, bankMode false.
    PORTEMON_CHECK(!decode_entries(true, {0U}));
    {
        std::vector<std::pair<std::string, InputValue>> fields;
        fields.emplace_back("bankId", num(0));
        fields.emplace_back("bankMode", InputValue::boolean(false));
        fields.emplace_back("charmapVersion", InputValue::string("test-v1"));
        fields.emplace_back("charmap", charmap());
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        for (auto& [key, value] : fields) {
            keys.push_back(InputKey{std::move(key)});
            values.push_back(std::move(value));
        }
        PORTEMON_CHECK(
            !producer::decode_operation("hgss.message_entries", field("archive", byte_source(narc)),
                                        table(std::move(keys), std::move(values)), table({}, {})));
    }
}

void battle_message_bank_mode_tests() {
    // Two-message MAT bank (key 0: table seeds are zero) in a one-member
    // NARC; message streams use the rolling decrypt seed arithmetic.
    std::vector<std::byte> bank(28U);
    const auto put_u16 = [&bank](std::size_t offset, std::uint16_t value) {
        bank[offset] = static_cast<std::byte>(value & 0xffU);
        bank[offset + 1] = static_cast<std::byte>(value >> 8U);
    };
    const auto put_u32 = [&bank](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4U; ++index)
            bank[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    put_u16(0U, 2U);
    put_u16(2U, 0U);
    put_u32(4U, 20U);
    put_u32(8U, 2U);
    put_u32(12U, 24U);
    put_u32(16U, 2U);
    const auto put_message = [&](std::size_t offset, std::uint32_t words_index,
                                 std::uint16_t first) {
        std::uint32_t seed = (596947U * (words_index + 1U)) & 0xffffU;
        put_u16(offset, static_cast<std::uint16_t>(first ^ static_cast<std::uint16_t>(seed)));
        seed = (seed + 18749U) & 0xffffU;
        put_u16(offset + 2U,
                static_cast<std::uint16_t>(0xffffU ^ static_cast<std::uint16_t>(seed)));
    };
    put_message(20U, 0U, 0x0041U);
    put_message(24U, 1U, 0x0042U);
    const std::string bank_text(static_cast<const char*>(static_cast<const void*>(bank.data())),
                                bank.size());
    std::string narc = "NARC";
    const auto n16 = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto n32 = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const std::uint32_t btaf_size = 20U;
    const std::uint32_t gmif_offset = 16U + btaf_size;
    narc += n16(0xfffeU) + n16(0x0100U) +
            n32(gmif_offset + 8U + static_cast<std::uint32_t>(bank_text.size())) + n16(16U) +
            n16(2U) + "BTAF" + n32(btaf_size) + n16(1U) + n16(0U) + n32(0U) +
            n32(static_cast<std::uint32_t>(bank_text.size())) + "GMIF" +
            n32(8U + static_cast<std::uint32_t>(bank_text.size())) + bank_text;
    const auto num = [](double value) {
        auto decoded = InputValue::number(value);
        PORTEMON_CHECK(decoded);
        return std::move(decoded).value();
    };
    const auto byte_source = [](const std::string& content) {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string(content));
    };
    const auto charmap = [&]() {
        std::vector<InputValue> glyph_values;
        glyph_values.push_back(
            record({std::string("id"), std::string("value")}, num(65), InputValue::string("A")));
        glyph_values.push_back(
            record({std::string("id"), std::string("value")}, num(66), InputValue::string("B")));
        std::vector<InputValue> control_values;
        control_values.push_back(record({std::string("id"), std::string("value")}, num(256),
                                        InputValue::string("CTRL")));
        return record({std::string("schema"), std::string("glyphs"), std::string("controlNames")},
                      num(1), table({InputKey{1}, InputKey{2}}, std::move(glyph_values)),
                      table({InputKey{1}}, std::move(control_values)));
    };
    const auto decode_entries = [&](bool bank_mode, const std::vector<std::uint32_t>& ids) {
        std::vector<std::pair<std::string, InputValue>> fields;
        fields.emplace_back("bankId", num(0));
        if (bank_mode)
            fields.emplace_back("bankMode", InputValue::boolean(true));
        if (!ids.empty()) {
            std::vector<InputValue> id_values;
            id_values.reserve(ids.size());
            for (const std::uint32_t id : ids)
                id_values.push_back(num(id));
            std::vector<InputKey> id_keys;
            id_keys.reserve(id_values.size());
            for (std::size_t index = 0; index < id_values.size(); ++index)
                id_keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            fields.emplace_back("messageIds", table(std::move(id_keys), std::move(id_values)));
        }
        fields.emplace_back("charmapVersion", InputValue::string("test-v1"));
        fields.emplace_back("charmap", charmap());
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        for (auto& [key, value] : fields) {
            keys.push_back(InputKey{std::move(key)});
            values.push_back(std::move(value));
        }
        return producer::decode_operation("hgss.message_entries",
                                          field("archive", byte_source(narc)),
                                          table(std::move(keys), std::move(values)), table({}, {}));
    };
    const auto execute_op = [](const producer::Operation& operation) {
        return producer::execute_operation(operation, producer::JobRef{"fixture.bank", ""}, {},
                                           nullptr, {}, nullptr, {}, {}, "");
    };
    battle_message_bank_mode_tests_exec(bank, decode_entries, execute_op);
    battle_message_bank_payload_tests(narc, byte_source, charmap, execute_op, num);
    battle_message_selected_mode_tests(decode_entries, execute_op);
    battle_message_bank_rejects_tests(narc, byte_source, charmap, decode_entries, num);
}

} // namespace

void producer_operation_battle_tests() {
    battle_scene_effect_decode_and_selector_tests();
    battle_lowering_synthetic_tests();
    battle_catalog_resources_multi_tests();
    battle_spl_embed_decode_tests();
    battle_effect_tile_plane_slot_tests();
    battle_screen_renders_tests();
    battle_screen_tiles_sidecar_tests();
    battle_provenance_facts_decode_tests();
    battle_tiles_shadow_tests();
    battle_tiles_append_tests();
    battle_message_bank_mode_tests();
}

} // namespace portemon::runtime::tests
