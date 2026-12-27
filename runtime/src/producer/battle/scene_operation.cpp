// Battle-scene operation arms: decode/validate/exec for one persistent
// scene compile. Mirrors BattlePresentationCompiler.compileScene plus
// stageScene (minus record/marker, which the emit.bundle root owns):
// base-character terrain bake, combined-palette screen rasterization,
// terrain sprite + source-index renders, palette-source assembly, and
// encounter-particle staging.
#include "runtime/src/producer/battle/scene_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/particle.hpp"
#include "runtime/src/producer/ui/raster.hpp"

#include <algorithm>
#include <set>

namespace portemon::runtime::producer::operation_detail {
namespace {

using Literal = LiteralValue;

[[nodiscard]] Literal scene_color_literal(const nitro::g2d::RgbColor& color) {
    return literal_record({{"r", literal_number(color.r)},
                           {"g", literal_number(color.g)},
                           {"b", literal_number(color.b)}});
}

[[nodiscard]] Literal scene_palette_records(const nitro::g2d::NclrPalette& palette) {
    std::vector<Literal> colors;
    colors.reserve(palette.colors.size());
    for (const nitro::g2d::RgbColor& color : palette.colors)
        colors.push_back(scene_color_literal(color));
    return literal_array(std::move(colors));
}

struct SceneMember final {
    std::vector<std::byte> plain;
};

// One scene archive: a whole-file ROM source is read through member
// views over the verified cartridge bytes; a literal byte source (or
// any other source kind) keeps the resolved-buffer parse.
struct SceneArchive final {
    std::optional<std::string> rom_path;
    std::vector<std::vector<std::byte>> literal_members;
};

[[nodiscard]] Result<SceneArchive>
open_scene_archive(const RasterSourceInput& input, const rom::SourceOwner& source_owner,
                   const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (input.rom_source && !input.rom_source->member_id &&
        input.rom_source->lz10_mode == Lz10Mode::none)
        return Result<SceneArchive>::success(SceneArchive{input.rom_source->path, {}});
    auto bytes = resolve_raster_source(input, source_owner, accounting);
    if (!bytes)
        return Result<SceneArchive>::failure(invalid("battle scene archive source is unavailable"));
    auto members = parse_narc_members(bytes.value()->bytes());
    if (!members)
        return Result<SceneArchive>::failure(invalid("battle scene archive is malformed"));
    return Result<SceneArchive>::success(SceneArchive{std::nullopt, std::move(members).value()});
}

// One archive member, LZ10-unwrapped exactly like the oracle member read
// (a 0x10 lead byte selects decompression).
[[nodiscard]] Result<SceneMember>
scene_member(const SceneArchive& archive, const rom::SourceOwner& source_owner,
             std::uint32_t member_id, const std::shared_ptr<storage::ByteAccounting>& accounting,
             const char* label) {
    std::span<const std::byte> stored;
    if (archive.rom_path) {
        auto view = narc_member_view(source_owner, *archive.rom_path, member_id);
        if (!view || view.value().empty())
            return Result<SceneMember>::failure(invalid(label));
        stored = view.value();
    } else {
        if (member_id >= archive.literal_members.size() ||
            archive.literal_members[member_id].empty())
            return Result<SceneMember>::failure(invalid(label));
        stored = archive.literal_members[member_id];
    }
    const std::string_view stored_text(
        static_cast<const char*>(static_cast<const void*>(stored.data())), stored.size());
    auto buffered = make_buffer(stored_text, accounting);
    if (!buffered)
        return Result<SceneMember>::failure(buffered.error());
    auto plain =
        decompress_g2d_source(std::move(buffered).value(), Lz10Mode::auto_detect, accounting);
    if (!plain)
        return Result<SceneMember>::failure(plain.error());
    const std::span<const std::byte> bytes = plain.value()->bytes();
    return Result<SceneMember>::success(
        SceneMember{std::vector<std::byte>(bytes.begin(), bytes.end())});
}

[[nodiscard]] std::string scene_stem(const std::string& scene_key) {
    std::string stem = scene_key;
    std::replace(stem.begin(), stem.end(), '/', '-');
    return stem;
}

[[nodiscard]] bool scene_key_parts(const std::string& key, std::string& background,
                                   std::string& terrain, std::string& time) {
    const std::size_t first = key.find('/');
    if (first == std::string::npos)
        return false;
    const std::size_t second = key.find('/', first + 1U);
    if (second == std::string::npos || key.find('/', second + 1U) != std::string::npos)
        return false;
    background = key.substr(0, first);
    terrain = key.substr(first + 1U, second - first - 1U);
    time = key.substr(second + 1U);
    return !background.empty() && !terrain.empty() && !time.empty();
}

// Terrain bake over the unpacked 8bpp base tiles, mirroring the oracle
// bakeType1/bakeType0 nibble writes (non-zero nibbles write nibble+0x70).
[[nodiscard]] Result<std::monostate> bake_type1(std::vector<std::uint8_t>& dest,
                                                const std::vector<std::byte>& cells) {
    const auto cell_byte = [&cells](std::size_t position) -> Result<std::uint8_t> {
        if (position >= cells.size())
            return Result<std::uint8_t>::failure(invalid("battle scene type-1 cells end early"));
        return Result<std::uint8_t>::success(std::to_integer<std::uint8_t>(cells[position]));
    };
    for (std::uint32_t bg_y = 20U; bg_y <= 27U; ++bg_y) {
        for (std::uint32_t bg_x = 16U; bg_x <= 31U; ++bg_x) {
            const std::uint32_t obj_x = bg_x - 16U;
            const std::uint32_t obj_y = bg_y - 20U;
            const std::size_t base = obj_x >= 8U ? 0x700U : 0U;
            for (std::uint32_t i = 0U; i < 64U; ++i) {
                auto byte = cell_byte(base + static_cast<std::size_t>(obj_y) * 0x100U +
                                      static_cast<std::size_t>(obj_x) * 0x20U + i / 2U);
                if (!byte)
                    return Result<std::monostate>::failure(byte.error());
                std::uint32_t nibble = i % 2U == 1U ? byte.value() / 16U : byte.value() % 16U;
                if (nibble != 0U)
                    dest[bg_y * 0x800U + bg_x * 0x40U + i] =
                        static_cast<std::uint8_t>(nibble + 0x70U);
            }
        }
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> bake_type0(std::vector<std::uint8_t>& dest,
                                                const std::vector<std::byte>& cells) {
    const auto cell_byte = [&cells](std::size_t position) -> Result<std::uint8_t> {
        if (position >= cells.size())
            return Result<std::uint8_t>::failure(invalid("battle scene type-0 cells end early"));
        return Result<std::uint8_t>::success(std::to_integer<std::uint8_t>(cells[position]));
    };
    for (std::uint32_t k = 0U; k < 0x800U; ++k) {
        auto byte = cell_byte(k / 2U);
        if (!byte)
            return Result<std::monostate>::failure(byte.error());
        const std::uint32_t nibble = k % 2U == 1U ? byte.value() / 16U : byte.value() % 16U;
        if (nibble != 0U)
            dest[0x9800U + k] = static_cast<std::uint8_t>(nibble + 0x70U);
    }
    for (std::uint32_t bg_y = 28U; bg_y <= 31U; ++bg_y) {
        for (std::uint32_t bg_x = 0U; bg_x <= 23U; ++bg_x) {
            const std::uint32_t obj_x = bg_x;
            const std::uint32_t obj_y = bg_y - 28U;
            const std::size_t base = 0x400U + (obj_x / 8U) * 0x400U;
            for (std::uint32_t i = 0U; i < 64U; ++i) {
                auto byte = cell_byte(base + static_cast<std::size_t>(obj_x % 8U) * 0x20U +
                                      static_cast<std::size_t>(obj_y) * 0x100U + i / 2U);
                if (!byte)
                    return Result<std::monostate>::failure(byte.error());
                const std::uint32_t nibble = i % 2U == 1U ? byte.value() / 16U : byte.value() % 16U;
                if (nibble != 0U)
                    dest[bg_y * 0x800U + bg_x * 0x40U + i] =
                        static_cast<std::uint8_t>(nibble + 0x70U);
            }
        }
    }
    return Result<std::monostate>::success();
}

// Minimal RGCN container around baked 8bpp tiles so the shared screen
// renderer consumes the baked set through its ordinary character decode.
[[nodiscard]] std::vector<std::byte> synthesized_ncgr(const std::vector<std::uint8_t>& tiles) {
    std::vector<std::byte> bytes;
    const auto append_text = [&bytes](const char* text) {
        for (const char* p = text; *p != '\0'; ++p)
            bytes.push_back(static_cast<std::byte>(*p));
    };
    const auto append_u16 = [&bytes](std::uint16_t value) {
        bytes.push_back(static_cast<std::byte>(value & 0xffU));
        bytes.push_back(static_cast<std::byte>((value >> 8U) & 0xffU));
    };
    const auto append_u32 = [&bytes](std::uint32_t value) {
        for (std::uint32_t shift = 0U; shift < 32U; shift += 8U)
            bytes.push_back(static_cast<std::byte>((value >> shift) & 0xffU));
    };
    const std::uint32_t tile_bytes = static_cast<std::uint32_t>(tiles.size());
    const std::uint32_t block_size = 8U + 24U + tile_bytes;
    const std::uint32_t file_size = 16U + block_size;
    append_text("RGCN");
    append_u16(0xfeffU);
    append_u16(0x0100U);
    append_u32(file_size);
    append_u16(16U);
    append_u16(1U);
    append_text("RAHC");
    append_u32(block_size);
    append_u16(8U);
    append_u16(0x20U);
    append_u32(4U);
    append_u16(0U);
    append_u16(0U);
    append_u32(0U);
    append_u32(tile_bytes);
    append_u32(0x18U);
    for (const std::uint8_t byte : tiles)
        bytes.push_back(static_cast<std::byte>(byte));
    return bytes;
}

[[nodiscard]] bool read_key_binding(const InputValue& outputs, std::string_view role,
                                    std::string_view directory, std::string_view suffix,
                                    SelectorIdOutput& output) {
    const InputValue* descriptor = field(outputs.as_table(), role);
    if (descriptor == nullptr || !exact_fields(*descriptor, {"kind", "directory", "suffix"}))
        return false;
    const InputValue* kind = field(descriptor->as_table(), "kind");
    const InputValue* path = field(descriptor->as_table(), "directory");
    const InputValue* extension = field(descriptor->as_table(), "suffix");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" || path == nullptr ||
        !path->is_string() || path->as_string() != directory || extension == nullptr ||
        !extension->is_string() || extension->as_string() != suffix ||
        !valid_generated_file_path(std::string(directory) + "key" + std::string(suffix)))
        return false;
    output = SelectorIdOutput{path->as_string(), extension->as_string()};
    return true;
}

struct PreparedFile final {
    std::string path;
    storage::ImmutableBuffer bytes;
};

} // namespace

Result<Operation> decode_battle_scene(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    if (!exact_fields(sources, {"lower", "scene", "particles"}) ||
        !exact_fields(parameters,
                      {"lowerArchive", "sceneArchive", "particleArchive", "sceneSchema",
                       "backgrounds", "outdoorBackgrounds", "times", "terrains", "roles",
                       "terrainPaletteBase", "hudPaletteBase", "hudAuxiliaryPaletteBase",
                       "safariHudPaletteBase", "encounterParticles", "encounterStartTicks"}) ||
        !exact_fields(outputs, {"images", "sourceIndices", "characters", "maps", "palettes",
                                "nativePalettes", "provenance"}))
        return Result<Operation>::failure(invalid("battle scene inputs are invalid"));
    BattleSceneOperation operation;
    auto lower = decode_raster_source(*field(sources.as_table(), "lower"));
    auto scene = decode_raster_source(*field(sources.as_table(), "scene"));
    auto particles = decode_raster_source(*field(sources.as_table(), "particles"));
    if (!lower || !scene || !particles)
        return Result<Operation>::failure(invalid("battle scene sources are invalid"));
    operation.lower = std::move(lower).value();
    operation.scene = std::move(scene).value();
    operation.particles = std::move(particles).value();
    const InputValue::Table& params = parameters.as_table();
    if (!input_string(field(params, "lowerArchive"), operation.lower_archive) ||
        !input_string(field(params, "sceneArchive"), operation.scene_archive) ||
        !input_string(field(params, "particleArchive"), operation.particle_archive) ||
        !input_string(field(params, "sceneSchema"), operation.scene_schema) ||
        operation.scene_schema.empty() ||
        !input_u32(field(params, "outdoorBackgrounds"), operation.outdoor_backgrounds) ||
        !input_string_array(field(params, "times"), operation.times) ||
        operation.times.size() != 3U ||
        !input_u32(field(params, "terrainPaletteBase"), operation.terrain_palette_base) ||
        !input_u32(field(params, "hudPaletteBase"), operation.hud_palette_base) ||
        !input_u32(field(params, "hudAuxiliaryPaletteBase"),
                   operation.hud_auxiliary_palette_base) ||
        !input_u32(field(params, "safariHudPaletteBase"), operation.safari_hud_palette_base))
        return Result<Operation>::failure(invalid("battle scene parameters are invalid"));
    std::vector<const InputValue*> rows;
    if (!input_array(field(params, "backgrounds"), rows) || rows.empty() || rows.size() > 64U)
        return Result<Operation>::failure(invalid("battle scene backgrounds are invalid"));
    std::set<std::string> seen_keys;
    for (const InputValue* row : rows) {
        BattleSceneBackground background;
        std::vector<std::uint32_t> members;
        if (row == nullptr ||
            !exact_fields(*row, {"key", "id", "baseCharMember", "basePaletteMembers",
                                 "lowerBasePaletteMember"}) ||
            !input_string(field(row->as_table(), "key"), background.key) ||
            background.key.empty() || !seen_keys.insert(background.key).second ||
            !input_u32(field(row->as_table(), "id"), background.id) ||
            !input_u32(field(row->as_table(), "baseCharMember"), background.base_char_member) ||
            !input_u32_array(field(row->as_table(), "basePaletteMembers"), members) ||
            members.size() != 3U ||
            !input_u32(field(row->as_table(), "lowerBasePaletteMember"),
                       background.lower_base_palette_member))
            return Result<Operation>::failure(invalid("battle scene background row is invalid"));
        background.base_palette_members = std::move(members);
        operation.backgrounds.push_back(std::move(background));
    }
    rows.clear();
    if (!input_array(field(params, "terrains"), rows) || rows.empty() || rows.size() > 64U)
        return Result<Operation>::failure(invalid("battle scene terrains are invalid"));
    seen_keys.clear();
    for (const InputValue* row : rows) {
        BattleSceneTerrain terrain;
        if (row == nullptr ||
            !exact_fields(*row, {"key", "type0", "type1", "day", "evening", "night", "playerChar",
                                 "foeChar"}) ||
            !input_string(field(row->as_table(), "key"), terrain.key) || terrain.key.empty() ||
            !seen_keys.insert(terrain.key).second ||
            !input_u32(field(row->as_table(), "type0"), terrain.type0) ||
            !input_u32(field(row->as_table(), "type1"), terrain.type1) ||
            !input_u32(field(row->as_table(), "day"), terrain.day) ||
            !input_u32(field(row->as_table(), "evening"), terrain.evening) ||
            !input_u32(field(row->as_table(), "night"), terrain.night) ||
            !input_u32(field(row->as_table(), "playerChar"), terrain.player_char) ||
            !input_u32(field(row->as_table(), "foeChar"), terrain.foe_char))
            return Result<Operation>::failure(invalid("battle scene terrain row is invalid"));
        operation.terrains.push_back(std::move(terrain));
    }
    const InputValue* roles = field(params, "roles");
    if (roles == nullptr || !roles->is_table() ||
        !exact_fields(*roles, {"lowerPalette", "lowerObjPalette", "cursorPalette", "hudPalette",
                               "safariHudPalette", "backdropScreen", "terrainCells0",
                               "terrainAnim0", "terrainCells1", "terrainAnim1"}) ||
        !input_u32(field(roles->as_table(), "lowerPalette"), operation.roles.lower_palette) ||
        !input_u32(field(roles->as_table(), "lowerObjPalette"),
                   operation.roles.lower_obj_palette) ||
        !input_u32(field(roles->as_table(), "cursorPalette"), operation.roles.cursor_palette) ||
        !input_u32(field(roles->as_table(), "hudPalette"), operation.roles.hud_palette) ||
        !input_u32(field(roles->as_table(), "safariHudPalette"),
                   operation.roles.safari_hud_palette) ||
        !input_u32(field(roles->as_table(), "backdropScreen"), operation.roles.backdrop_screen) ||
        !input_u32(field(roles->as_table(), "terrainCells0"), operation.roles.terrain_cells0) ||
        !input_u32(field(roles->as_table(), "terrainAnim0"), operation.roles.terrain_anim0) ||
        !input_u32(field(roles->as_table(), "terrainCells1"), operation.roles.terrain_cells1) ||
        !input_u32(field(roles->as_table(), "terrainAnim1"), operation.roles.terrain_anim1))
        return Result<Operation>::failure(invalid("battle scene roles are invalid"));
    rows.clear();
    if (!input_array(field(params, "encounterParticles"), rows) || rows.empty() ||
        rows.size() > 64U ||
        !input_u32_array(field(params, "encounterStartTicks"), operation.encounter_start_ticks) ||
        operation.encounter_start_ticks.empty() || operation.encounter_start_ticks.size() > 16U)
        return Result<Operation>::failure(invalid("battle scene encounter particles are invalid"));
    for (const InputValue* row : rows) {
        BattleSceneEncounter encounter;
        std::vector<const InputValue*> set_rows;
        if (row == nullptr || !exact_fields(*row, {"terrain", "sets"}) ||
            !input_string(field(row->as_table(), "terrain"), encounter.terrain) ||
            encounter.terrain.empty() || !input_array(field(row->as_table(), "sets"), set_rows) ||
            set_rows.empty() || set_rows.size() > 16U)
            return Result<Operation>::failure(invalid("battle scene encounter row is invalid"));
        for (const InputValue* set_row : set_rows) {
            BattleSceneEncounterSet set;
            if (set_row == nullptr || !exact_fields(*set_row, {"member", "emitterCount"}) ||
                !input_u32(field(set_row->as_table(), "member"), set.member) ||
                !input_u32(field(set_row->as_table(), "emitterCount"), set.emitter_count) ||
                set.emitter_count == 0U)
                return Result<Operation>::failure(invalid("battle scene encounter set is invalid"));
            encounter.sets.push_back(set);
        }
        operation.encounter_particles.push_back(std::move(encounter));
    }
    if (!read_key_binding(outputs, "images", "assets/generated/battle/scenes/", ".g4im",
                          operation.images) ||
        !read_key_binding(outputs, "sourceIndices", "assets/generated/battle/scenes/",
                          "-source-index.rgba8", operation.source_indices) ||
        !read_key_binding(outputs, "characters", "data/generated/battle/scenes/", ".bg3.chars",
                          operation.characters) ||
        !read_key_binding(outputs, "maps", "data/generated/battle/scenes/", ".bg3.map.lua",
                          operation.maps) ||
        !read_key_binding(outputs, "palettes", "data/generated/battle/scenes/", ".bg3.palette.lua",
                          operation.palettes) ||
        !read_key_binding(outputs, "nativePalettes", "data/generated/battle/scenes/",
                          ".native-palettes.lua", operation.native_palettes) ||
        !read_key_binding(outputs, "provenance", "data/generated/battle/provenance/scenes/", ".lua",
                          operation.provenance))
        return Result<Operation>::failure(invalid("battle scene outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_battle_scene_result(const BattleSceneOperation& /*scene_operation*/,
                                                    const OperationResult& result) {
    const auto* scene_result = std::get_if<BattleSceneResult>(&result);
    const auto is_table = [](const LiteralValue& value) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        return table != nullptr && *table != nullptr;
    };
    if (scene_result == nullptr || scene_result->scene_key.empty() ||
        !is_table(scene_result->record) || !is_table(scene_result->marker))
        return Result<std::monostate>::failure(invalid("battle scene result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_battle_scene_result(const BattleSceneOperation& scene_operation,
                                                    const OperationSelector& selector,
                                                    const OperationResult& result) {
    const auto* selected = std::get_if<BattleSceneSelector>(&selector);
    const auto* scene_result = std::get_if<BattleSceneResult>(&result);
    if (selected == nullptr || scene_result == nullptr ||
        scene_result->scene_key != selected->scene_key)
        return Result<std::monostate>::failure(invalid("battle scene result selector mismatch"));
    return validate_battle_scene_result(scene_operation, result);
}

Result<std::monostate>
validate_battle_scene_result_paths(const BattleSceneResult& result,
                                   const std::vector<std::string>& output_paths) {
    const std::set<std::string> expected(result.paths.begin(), result.paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    if (expected.size() != result.paths.size() || actual != expected)
        return Result<std::monostate>::failure(invalid("battle scene output paths are invalid"));
    return Result<std::monostate>::success();
}

Result<OperationSelector> validate_battle_scene_selector(const InputValue& selector) {
    BattleSceneSelector selected;
    std::string background;
    std::string terrain;
    std::string time;
    if (!exact_fields(selector, {"sceneKey"}) ||
        !input_string(field(selector.as_table(), "sceneKey"), selected.scene_key) ||
        selected.scene_key.empty() || selected.scene_key.size() > 128U ||
        !scene_key_parts(selected.scene_key, background, terrain, time))
        return Result<OperationSelector>::failure(invalid("battle scene selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

namespace {

struct SceneSelection final {
    std::string background_key;
    std::string terrain_key;
    std::string time_key;
    std::string scene_key;
    const BattleSceneBackground* background = nullptr;
    const BattleSceneTerrain* terrain = nullptr;
    const BattleSceneEncounter* encounter = nullptr;
    std::uint32_t time_index = 0;
    bool outdoor = false;
    std::uint32_t variant = 0;
    std::uint32_t terrain_member = 0;
    std::string palette_selection;
    std::string stem;
};

struct SceneMembers final {
    SceneMember base_characters;
    SceneMember base_palette;
    SceneMember sub_bg;
    SceneMember sub_bg_base;
    SceneMember screen;
    SceneMember terrain_palette;
    SceneMember lower_obj;
    SceneMember cursor;
    SceneMember hud;
    SceneMember safari_hud;
    SceneMember type0;
    SceneMember type1;
};

struct SceneDecoded final {
    nitro::g2d::NcgrCharacter base_characters;
    nitro::g2d::NclrPalette base_palette;
    nitro::g2d::NclrPalette sub_bg_palette;
    nitro::g2d::NclrPalette sub_bg_base;
    nitro::g2d::NclrPalette terrain_palette;
    nitro::g2d::NclrPalette lower_obj_palette;
    nitro::g2d::NclrPalette cursor_palette;
    nitro::g2d::NclrPalette hud_palette;
    nitro::g2d::NclrPalette safari_hud_palette;
    nitro::g2d::NcgrCharacter type0;
    nitro::g2d::NcgrCharacter type1;
    nitro::g2d::NscrScreen screen;
};

struct SceneImages final {
    storage::ImmutableBuffer intro_image;
    storage::ImmutableBuffer scene_image;
    std::vector<nitro::g2d::RgbColor> combined;
};

struct TerrainSprite final {
    std::string side;
    std::string image_path;
    std::string index_path;
    std::string safari_index_path;
    Literal record;
    storage::ImmutableBuffer image;
    std::string pixels;
    std::string index_pixels;
    std::string safari_index_pixels;
};

struct EncounterStaging final {
    std::vector<Literal> encounter_records;
    std::vector<Literal> provenance_sets;
    std::vector<std::pair<std::string, std::string>> particle_files;
    Literal particle_hashes;
};

struct ScenePayloads final {
    Literal map_payload;
    Literal palette_payload;
    Literal build_metadata;
    Literal record;
};

[[nodiscard]] Error scene_shape_error(const char* label, std::uint32_t member_id,
                                      std::size_t actual, std::size_t expected, const char* unit) {
    return Error{ErrorCode::invalid_input, std::string(label) + " (member " +
                                               std::to_string(member_id) + ") carries " +
                                               std::to_string(actual) + " " + unit + ", expected " +
                                               std::to_string(expected)};
}

[[nodiscard]] Result<SceneMember> scene_member_at(const OperationExecutionContext& context,
                                                  const SceneArchive& archive,
                                                  std::uint32_t member_id, const char* label) {
    return scene_member(archive, context.source_owner, member_id, context.accounting, label);
}

[[nodiscard]] Result<nitro::g2d::NclrPalette> load_palette(const SceneMember& member,
                                                           const char* label,
                                                           std::uint32_t member_id,
                                                           std::size_t expected_colors) {
    auto decoded = nitro::g2d::decode_nclr(member.plain);
    if (!decoded)
        return Result<nitro::g2d::NclrPalette>::failure(decoded.error());
    if (decoded.value().colors.size() != expected_colors)
        return Result<nitro::g2d::NclrPalette>::failure(scene_shape_error(
            label, member_id, decoded.value().colors.size(), expected_colors, "colors"));
    return Result<nitro::g2d::NclrPalette>::success(std::move(decoded).value());
}

[[nodiscard]] Result<SceneSelection> resolve_scene_selection(const BattleSceneOperation& operation,
                                                             const std::string& scene_key) {
    std::string background_key;
    std::string terrain_key;
    std::string time_key;
    if (!scene_key_parts(scene_key, background_key, terrain_key, time_key))
        return Result<SceneSelection>::failure(invalid("battle scene selector is invalid"));
    const BattleSceneBackground* background = nullptr;
    for (const BattleSceneBackground& row : operation.backgrounds)
        if (row.key == background_key)
            background = &row;
    const BattleSceneTerrain* terrain = nullptr;
    for (const BattleSceneTerrain& row : operation.terrains)
        if (row.key == terrain_key)
            terrain = &row;
    std::uint32_t time_index = 0;
    bool time_found = false;
    for (std::size_t index = 0; index < operation.times.size(); ++index) {
        if (operation.times[index] == time_key) {
            time_index = static_cast<std::uint32_t>(index);
            time_found = true;
        }
    }
    const BattleSceneEncounter* encounter = nullptr;
    for (const BattleSceneEncounter& row : operation.encounter_particles)
        if (row.terrain == terrain_key)
            encounter = &row;
    if (background == nullptr || terrain == nullptr || !time_found || encounter == nullptr ||
        encounter->sets.size() != operation.encounter_start_ticks.size())
        return Result<SceneSelection>::failure(invalid("battle scene key is unknown"));
    const bool outdoor = background->id < operation.outdoor_backgrounds;
    const std::uint32_t variant = outdoor ? time_index : 0U;
    if (variant >= background->base_palette_members.size())
        return Result<SceneSelection>::failure(invalid("battle scene palette variant is invalid"));
    const std::uint32_t terrain_member = outdoor ? (time_index == 0U   ? terrain->day
                                                    : time_index == 1U ? terrain->evening
                                                                       : terrain->night)
                                                 : terrain->day;
    const std::string palette_selection = outdoor ? time_key : "fixed-day";
    const std::string stem = scene_stem(scene_key);
    return Result<SceneSelection>::success(SceneSelection{
        background_key, terrain_key, time_key, scene_key, background, terrain, encounter,
        time_index, outdoor, variant, terrain_member, palette_selection, stem});
}

[[nodiscard]] Result<std::array<SceneArchive, 3>>
open_scene_archives(const BattleSceneOperation& operation,
                    const OperationExecutionContext& context) {
    auto lower_archive =
        open_scene_archive(operation.lower, context.source_owner, context.accounting);
    auto scene_archive =
        open_scene_archive(operation.scene, context.source_owner, context.accounting);
    auto particle_archive =
        open_scene_archive(operation.particles, context.source_owner, context.accounting);
    if (!lower_archive || !scene_archive || !particle_archive)
        return Result<std::array<SceneArchive, 3>>::failure(!lower_archive ? lower_archive.error()
                                                            : !scene_archive
                                                                ? scene_archive.error()
                                                                : particle_archive.error());
    return Result<std::array<SceneArchive, 3>>::success({std::move(lower_archive).value(),
                                                         std::move(scene_archive).value(),
                                                         std::move(particle_archive).value()});
}

[[nodiscard]] Result<SceneMembers> load_scene_members(const OperationExecutionContext& context,
                                                      const BattleSceneOperation& operation,
                                                      const SceneSelection& selection,
                                                      const SceneArchive& lower_archive,
                                                      const SceneArchive& scene_archive) {
    auto base_characters_member =
        scene_member_at(context, lower_archive, selection.background->base_char_member,
                        "battle scene base characters are missing");
    auto base_palette_member = scene_member_at(
        context, lower_archive, selection.background->base_palette_members[selection.variant],
        "battle scene base palette is missing");
    auto sub_bg_member = scene_member_at(context, lower_archive, operation.roles.lower_palette,
                                         "battle scene lower palette is missing");
    auto sub_bg_base_member =
        scene_member_at(context, lower_archive, selection.background->lower_base_palette_member,
                        "battle scene lower base bank is missing");
    auto screen_member = scene_member_at(context, lower_archive, operation.roles.backdrop_screen,
                                         "battle scene backdrop screen is missing");
    auto terrain_palette_member = scene_member_at(context, scene_archive, selection.terrain_member,
                                                  "battle scene terrain palette is missing");
    auto lower_obj_member =
        scene_member_at(context, scene_archive, operation.roles.lower_obj_palette,
                        "battle scene lower OBJ palette is missing");
    auto cursor_member = scene_member_at(context, scene_archive, operation.roles.cursor_palette,
                                         "battle scene cursor palette is missing");
    auto hud_member = scene_member_at(context, scene_archive, operation.roles.hud_palette,
                                      "battle scene HUD palette is missing");
    auto safari_hud_member =
        scene_member_at(context, scene_archive, operation.roles.safari_hud_palette,
                        "battle scene safari HUD palette is missing");
    auto type0_member = scene_member_at(context, scene_archive, selection.terrain->type0,
                                        "battle scene type-0 cells are missing");
    auto type1_member = scene_member_at(context, scene_archive, selection.terrain->type1,
                                        "battle scene type-1 cells are missing");
    if (!base_characters_member)
        return Result<SceneMembers>::failure(base_characters_member.error());
    if (!base_palette_member)
        return Result<SceneMembers>::failure(base_palette_member.error());
    if (!sub_bg_member)
        return Result<SceneMembers>::failure(sub_bg_member.error());
    if (!sub_bg_base_member)
        return Result<SceneMembers>::failure(sub_bg_base_member.error());
    if (!screen_member)
        return Result<SceneMembers>::failure(screen_member.error());
    if (!terrain_palette_member)
        return Result<SceneMembers>::failure(terrain_palette_member.error());
    if (!lower_obj_member)
        return Result<SceneMembers>::failure(lower_obj_member.error());
    if (!cursor_member)
        return Result<SceneMembers>::failure(cursor_member.error());
    if (!hud_member)
        return Result<SceneMembers>::failure(hud_member.error());
    if (!safari_hud_member)
        return Result<SceneMembers>::failure(safari_hud_member.error());
    if (!type0_member)
        return Result<SceneMembers>::failure(type0_member.error());
    if (!type1_member)
        return Result<SceneMembers>::failure(type1_member.error());
    return Result<SceneMembers>::success(SceneMembers{
        std::move(base_characters_member).value(), std::move(base_palette_member).value(),
        std::move(sub_bg_member).value(), std::move(sub_bg_base_member).value(),
        std::move(screen_member).value(), std::move(terrain_palette_member).value(),
        std::move(lower_obj_member).value(), std::move(cursor_member).value(),
        std::move(hud_member).value(), std::move(safari_hud_member).value(),
        std::move(type0_member).value(), std::move(type1_member).value()});
}

[[nodiscard]] Result<SceneDecoded> decode_scene_members(const BattleSceneOperation& operation,
                                                        const SceneSelection& selection,
                                                        const SceneMembers& members) {
    auto base_characters = nitro::g2d::decode_ncgr(members.base_characters.plain);
    if (!base_characters)
        return Result<SceneDecoded>::failure(base_characters.error());
    if (base_characters.value().depth != 4U || base_characters.value().tiles.size() != 65536U)
        return Result<SceneDecoded>::failure(scene_shape_error(
            "battle scene base characters", selection.background->base_char_member,
            base_characters.value().tiles.size(), 65536U, "tile bytes"));
    auto type0 = nitro::g2d::decode_ncgr(members.type0.plain);
    if (!type0)
        return Result<SceneDecoded>::failure(type0.error());
    if (type0.value().depth != 3U || type0.value().tiles.size() != 4096U)
        return Result<SceneDecoded>::failure(
            scene_shape_error("battle scene type-0 cells", selection.terrain->type0,
                              type0.value().tiles.size(), 4096U, "tile bytes"));
    auto type1 = nitro::g2d::decode_ncgr(members.type1.plain);
    if (!type1)
        return Result<SceneDecoded>::failure(type1.error());
    if (type1.value().depth != 3U || type1.value().tiles.size() != 4096U)
        return Result<SceneDecoded>::failure(
            scene_shape_error("battle scene type-1 cells", selection.terrain->type1,
                              type1.value().tiles.size(), 4096U, "tile bytes"));
    auto base_palette =
        load_palette(members.base_palette, "battle scene base palette",
                     selection.background->base_palette_members[selection.variant], 256U);
    if (!base_palette)
        return Result<SceneDecoded>::failure(base_palette.error());
    auto sub_bg_palette = load_palette(members.sub_bg, "battle scene lower palette",
                                       operation.roles.lower_palette, 256U);
    if (!sub_bg_palette)
        return Result<SceneDecoded>::failure(sub_bg_palette.error());
    auto sub_bg_base = nitro::g2d::decode_nclr(members.sub_bg_base.plain);
    if (!sub_bg_base)
        return Result<SceneDecoded>::failure(sub_bg_base.error());
    // A lower base bank carries 16 or 32 colours; only the first 16 load.
    if (sub_bg_base.value().colors.size() < 16U)
        return Result<SceneDecoded>::failure(scene_shape_error(
            "battle scene lower base bank", selection.background->lower_base_palette_member,
            sub_bg_base.value().colors.size(), 16U, "colors"));
    auto terrain_palette = load_palette(members.terrain_palette, "battle scene terrain palette",
                                        selection.terrain_member, 16U);
    if (!terrain_palette)
        return Result<SceneDecoded>::failure(terrain_palette.error());
    auto lower_obj_palette = load_palette(members.lower_obj, "battle scene lower OBJ palette",
                                          operation.roles.lower_obj_palette, 112U);
    if (!lower_obj_palette)
        return Result<SceneDecoded>::failure(lower_obj_palette.error());
    auto cursor_palette = load_palette(members.cursor, "battle scene cursor palette",
                                       operation.roles.cursor_palette, 16U);
    if (!cursor_palette)
        return Result<SceneDecoded>::failure(cursor_palette.error());
    auto hud_palette =
        load_palette(members.hud, "battle scene HUD palette", operation.roles.hud_palette, 16U);
    if (!hud_palette)
        return Result<SceneDecoded>::failure(hud_palette.error());
    auto safari_hud_palette = load_palette(members.safari_hud, "battle scene safari HUD palette",
                                           operation.roles.safari_hud_palette, 16U);
    if (!safari_hud_palette)
        return Result<SceneDecoded>::failure(safari_hud_palette.error());
    auto screen = nitro::g2d::decode_nscr(members.screen.plain);
    if (!screen)
        return Result<SceneDecoded>::failure(screen.error());
    if (screen.value().width != 512U || screen.value().height != 256U)
        return Result<SceneDecoded>::failure(scene_shape_error(
            "battle scene backdrop screen", operation.roles.backdrop_screen,
            static_cast<std::size_t>(screen.value().width) * screen.value().height,
            static_cast<std::size_t>(512U) * 256U, "pixels"));
    return Result<SceneDecoded>::success(
        SceneDecoded{std::move(base_characters).value(), std::move(base_palette).value(),
                     std::move(sub_bg_palette).value(), std::move(sub_bg_base).value(),
                     std::move(terrain_palette).value(), std::move(lower_obj_palette).value(),
                     std::move(cursor_palette).value(), std::move(hud_palette).value(),
                     std::move(safari_hud_palette).value(), std::move(type0).value(),
                     std::move(type1).value(), std::move(screen).value()});
}

[[nodiscard]] Result<std::vector<std::uint8_t>> bake_scene_tiles(const SceneDecoded& decoded) {
    std::vector<std::uint8_t> dest(decoded.base_characters.tiles.size());
    for (std::size_t index = 0; index < dest.size(); ++index)
        dest[index] = std::to_integer<std::uint8_t>(decoded.base_characters.tiles[index]);
    const std::vector<std::byte> type0_tiles(decoded.type0.tiles.begin(),
                                             decoded.type0.tiles.end());
    const std::vector<std::byte> type1_tiles(decoded.type1.tiles.begin(),
                                             decoded.type1.tiles.end());
    auto baked1 = bake_type1(dest, type1_tiles);
    auto baked0 =
        baked1 ? bake_type0(dest, type0_tiles) : Result<std::monostate>::failure(baked1.error());
    if (!baked0)
        return Result<std::vector<std::uint8_t>>::failure(baked0.error());
    return Result<std::vector<std::uint8_t>>::success(std::move(dest));
}

[[nodiscard]] Result<SceneImages> render_scene_images(const OperationExecutionContext& context,
                                                      const SceneMembers& members,
                                                      const SceneDecoded& decoded,
                                                      const std::vector<std::uint8_t>& dest) {
    std::vector<nitro::g2d::RgbColor> combined = decoded.base_palette.colors;
    for (std::size_t index = 0; index < decoded.terrain_palette.colors.size(); ++index)
        combined[0x70U + index] = decoded.terrain_palette.colors[index];
    std::vector<g2d::PaletteEntryOverride> splice;
    for (std::size_t index = 0; index < decoded.terrain_palette.colors.size(); ++index) {
        const nitro::g2d::RgbColor& color = decoded.terrain_palette.colors[index];
        splice.push_back(
            g2d::PaletteEntryOverride{static_cast<std::uint32_t>(0x70U + index),
                                      g2d::PaletteColor{static_cast<std::uint8_t>(color.r),
                                                        static_cast<std::uint8_t>(color.g),
                                                        static_cast<std::uint8_t>(color.b), 255U}});
    }
    const g2d::PaletteRemap combined_remap{{}, {}, splice, {}, 0U, 0U, {}};
    auto intro_image = g2d::render_screen(members.base_characters.plain, members.base_palette.plain,
                                          members.screen.plain, false, false, context.accounting,
                                          false, std::nullopt, combined_remap);
    const std::vector<std::byte> baked_ncgr = synthesized_ncgr(dest);
    auto scene_image =
        g2d::render_screen(baked_ncgr, members.base_palette.plain, members.screen.plain, false,
                           false, context.accounting, false, std::nullopt, combined_remap);
    if (!intro_image)
        return Result<SceneImages>::failure(intro_image.error());
    if (!scene_image)
        return Result<SceneImages>::failure(scene_image.error());
    return Result<SceneImages>::success(SceneImages{
        std::move(intro_image).value(), std::move(scene_image).value(), std::move(combined)});
}

[[nodiscard]] Result<TerrainSprite>
build_terrain_sprite(const OperationExecutionContext& context,
                     const BattleSceneOperation& operation, const SceneSelection& selection,
                     const SceneArchive& scene_archive, const SceneMembers& members,
                     const SceneDecoded& decoded, const std::string& stem, bool player_side) {
    auto char_member =
        scene_member_at(context, scene_archive,
                        player_side ? selection.terrain->player_char : selection.terrain->foe_char,
                        "battle scene terrain sprite characters are missing");
    auto cell_member = scene_member_at(context, scene_archive,
                                       player_side ? operation.roles.terrain_cells0
                                                   : operation.roles.terrain_cells1,
                                       "battle scene terrain cells are missing");
    auto anim_member =
        scene_member_at(context, scene_archive,
                        player_side ? operation.roles.terrain_anim0 : operation.roles.terrain_anim1,
                        "battle scene terrain animation is missing");
    if (!char_member || !cell_member || !anim_member)
        return Result<TerrainSprite>::failure(
            invalid("battle scene terrain sprite source is missing"));
    auto cell_bank = g2d::decode_cell_bank(cell_member.value().plain);
    auto anim_bank = g2d::decode_animation_bank(anim_member.value().plain);
    if (!cell_bank || !anim_bank || anim_bank.value().empty())
        return Result<TerrainSprite>::failure(
            invalid("battle scene terrain sprite bank is malformed"));
    auto color_frame = g2d::render_animation_frame(
        char_member.value().plain, members.terrain_palette.plain, cell_bank.value(),
        anim_bank.value().front(), 0U, context.accounting);
    if (!color_frame)
        return Result<TerrainSprite>::failure(color_frame.error());
    std::vector<g2d::PaletteEntryOverride> identity;
    identity.reserve(decoded.terrain_palette.colors.size());
    for (std::size_t index = 0; index < decoded.terrain_palette.colors.size(); ++index)
        identity.push_back(g2d::PaletteEntryOverride{
            static_cast<std::uint32_t>(index),
            g2d::PaletteColor{static_cast<std::uint8_t>(operation.terrain_palette_base + index), 0U,
                              0U, 255U}});
    const g2d::PaletteRemap identity_remap{{}, {}, identity, {}, 0U, 0U, {}};
    auto identity_frame =
        g2d::render_animation_frame(char_member.value().plain, members.terrain_palette.plain,
                                    cell_bank.value(), anim_bank.value().front(), 0U,
                                    context.accounting, std::nullopt, std::nullopt, identity_remap);
    if (!identity_frame)
        return Result<TerrainSprite>::failure(identity_frame.error());
    auto color_decoded = raster::decode_g4im(color_frame.value().sprite.image->bytes());
    auto identity_decoded = raster::decode_g4im(identity_frame.value().sprite.image->bytes());
    if (!color_decoded || !identity_decoded ||
        identity_decoded.value().width != color_decoded.value().width ||
        identity_decoded.value().height != color_decoded.value().height)
        return Result<TerrainSprite>::failure(
            invalid("battle scene terrain sprite shape is invalid"));
    std::string index_pixels;
    index_pixels.resize(identity_decoded.value().pixels.size());
    for (std::size_t offset = 0; offset < identity_decoded.value().pixels.size(); offset += 4U) {
        const std::uint8_t red = identity_decoded.value().pixels[offset];
        const std::uint8_t green = identity_decoded.value().pixels[offset + 1U];
        const std::uint8_t blue = identity_decoded.value().pixels[offset + 2U];
        const std::uint8_t alpha = identity_decoded.value().pixels[offset + 3U];
        if (green != 0U || blue != 0U)
            return Result<TerrainSprite>::failure(
                invalid("battle scene identity raster is invalid"));
        const std::uint8_t source_index = alpha == 0U ? 0U : red;
        index_pixels[offset] = static_cast<char>(source_index);
        index_pixels[offset + 1U] = 0;
        index_pixels[offset + 2U] = 0;
        index_pixels[offset + 3U] = static_cast<char>(alpha);
    }
    const std::string side = player_side ? "player" : "foe";
    TerrainSprite sprite;
    sprite.side = side;
    sprite.image_path = operation.images.directory;
    sprite.image_path += stem;
    sprite.image_path += "-terrain-";
    sprite.image_path += side;
    sprite.image_path += operation.images.suffix;
    sprite.index_path = operation.source_indices.directory;
    sprite.index_path += stem;
    sprite.index_path += "-terrain-";
    sprite.index_path += side;
    sprite.index_path += operation.source_indices.suffix;
    sprite.image = color_frame.value().sprite.image;
    sprite.index_pixels = std::move(index_pixels);
    {
        // A safari launch loads the member81 bank before the
        // terrain palette, so the terrain indices start one bank
        // later there; stage that physical variant beside the
        // ordinary map (oracle sourceIndexPixelsAtBase).
        const std::uint32_t safari_slot = operation.safari_hud_palette_base + 16U;
        const std::int64_t delta = static_cast<std::int64_t>(safari_slot) -
                                   static_cast<std::int64_t>(operation.terrain_palette_base);
        std::string safari_pixels = sprite.index_pixels;
        for (std::size_t offset = 0; offset + 3U < safari_pixels.size(); offset += 4U) {
            if (static_cast<std::uint8_t>(safari_pixels[offset + 3U]) == 255U) {
                const std::int64_t shifted =
                    static_cast<std::uint8_t>(safari_pixels[offset]) + delta;
                if (shifted < 0 || shifted > 223)
                    return Result<TerrainSprite>::failure(
                        invalid("battle scene safari source-index variant does not fit"));
                safari_pixels[offset] = static_cast<char>(shifted);
            }
        }
        sprite.safari_index_pixels = std::move(safari_pixels);
        sprite.safari_index_path = sprite.index_path;
        constexpr std::string_view suffix = ".rgba8";
        if (!sprite.safari_index_path.ends_with(suffix))
            return Result<TerrainSprite>::failure(
                invalid("battle scene terrain source-index path is invalid"));
        sprite.safari_index_path.resize(sprite.safari_index_path.size() - suffix.size());
        sprite.safari_index_path += "-slot-" + std::to_string(safari_slot) + ".rgba8";
    }
    sprite.record = literal_record(
        {{"image", literal_string(sprite.image_path)},
         {"width", literal_number(color_decoded.value().width)},
         {"height", literal_number(color_decoded.value().height)},
         {"origin", literal_record({{"x", literal_number(static_cast<std::int64_t>(
                                              color_frame.value().sprite.offset_x))},
                                    {"y", literal_number(static_cast<std::int64_t>(
                                              color_frame.value().sprite.offset_y))}})},
         {"sourceIndices",
          literal_record(
              {{"path", literal_string(sprite.index_path)},
               {"format", literal_string("source-index-rgba8")},
               {"plane", literal_string("mainObj")},
               {"width", literal_number(color_decoded.value().width)},
               {"height", literal_number(color_decoded.value().height)},
               {"variants",
                literal_record({{"slot:" + std::to_string(operation.safari_hud_palette_base + 16U),
                                 literal_record({{"path", literal_string(sprite.safari_index_path)},
                                                 {"firstSlot",
                                                  literal_number(operation.safari_hud_palette_base +
                                                                 16U)}})}})}})}});
    return Result<TerrainSprite>::success(std::move(sprite));
}

[[nodiscard]] Result<EncounterStaging>
stage_encounter_particles(const OperationExecutionContext& context,
                          const BattleSceneOperation& operation, const SceneSelection& selection,
                          const SceneArchive& particle_archive, const std::string& stem) {
    std::vector<Literal> encounter_records;
    std::vector<Literal> provenance_sets;
    std::vector<std::pair<std::string, std::string>> particle_files;
    Literal particle_hashes = literal_record({});
    std::vector<std::pair<std::string, std::string>> particle_hash_rows;
    for (std::size_t set_index = 0; set_index < selection.encounter->sets.size(); ++set_index) {
        const BattleSceneEncounterSet& set = selection.encounter->sets[set_index];
        auto particle_member = scene_member_at(context, particle_archive, set.member,
                                               "battle scene encounter particle member is missing");
        if (!particle_member)
            return Result<EncounterStaging>::failure(particle_member.error());
        auto compiled =
            particle::compile(particle_member.value().plain, set.emitter_count,
                              [&operation, &stem, set_index](std::uint32_t texture_id) {
                                  return operation.images.directory + stem + "-particles-" +
                                         std::to_string(set_index + 1U) + "-" +
                                         std::to_string(texture_id) + operation.images.suffix;
                              });
        if (!compiled)
            return Result<EncounterStaging>::failure(compiled.error());
        encounter_records.push_back(literal_record(
            {{"startTick", literal_number(operation.encounter_start_ticks[set_index])},
             {"emitters", compiled.value().emitters},
             {"textures", compiled.value().textures}}));
        provenance_sets.push_back(literal_record(
            {{"member", literal_number(set.member)},
             {"particleMemberHash", literal_string(codec::sha1_hex(std::span<const std::byte>(
                                        particle_member.value().plain)))}}));
        for (const auto& [path, bytes] : compiled.value().files) {
            particle_hash_rows.emplace_back(path, codec::sha1_hex(std::as_bytes(std::span(bytes))));
            particle_files.emplace_back(path, bytes);
        }
    }
    std::sort(particle_hash_rows.begin(), particle_hash_rows.end());
    {
        std::vector<std::pair<std::string, Literal>> rows;
        rows.reserve(particle_hash_rows.size());
        for (const auto& [path, hash] : particle_hash_rows)
            rows.emplace_back(path, literal_string(hash));
        particle_hashes = literal_record(std::move(rows));
    }
    return Result<EncounterStaging>::success(
        EncounterStaging{std::move(encounter_records), std::move(provenance_sets),
                         std::move(particle_files), std::move(particle_hashes)});
}

[[nodiscard]] Literal
build_palette_source_payload(const BattleSceneOperation& operation, const SceneDecoded& decoded,
                             const std::vector<nitro::g2d::RgbColor>& combined) {
    std::vector<nitro::g2d::RgbColor> sub_bg_colors = decoded.sub_bg_palette.colors;
    std::vector<std::uint16_t> sub_bg_words = decoded.sub_bg_palette.color_words;
    for (std::size_t index = 0; index < 16U; ++index) {
        sub_bg_colors[index] = decoded.sub_bg_base.colors[index];
        sub_bg_words[index] = decoded.sub_bg_base.color_words[index];
    }
    const auto words_literal = [](const std::vector<std::uint16_t>& words) {
        std::vector<Literal> values;
        values.reserve(words.size());
        for (const std::uint16_t word : words)
            values.push_back(literal_number(static_cast<std::uint32_t>(word)));
        return literal_array(std::move(values));
    };
    const std::uint32_t lower_obj_base = 3U * 16U;
    const std::uint32_t cursor_base = lower_obj_base + 112U;
    std::vector<std::pair<std::uint32_t, Literal>> sub_obj_rows;
    sub_obj_rows.reserve(decoded.lower_obj_palette.color_words.size());
    for (std::size_t index = 0; index < decoded.lower_obj_palette.color_words.size(); ++index)
        sub_obj_rows.emplace_back(lower_obj_base + static_cast<std::uint32_t>(index) + 1U,
                                  literal_number(static_cast<std::uint32_t>(
                                      decoded.lower_obj_palette.color_words[index])));
    for (std::size_t index = 0; index < decoded.cursor_palette.color_words.size(); ++index)
        sub_obj_rows.emplace_back(
            cursor_base + static_cast<std::uint32_t>(index) + 1U,
            literal_number(static_cast<std::uint32_t>(decoded.cursor_palette.color_words[index])));
    const Literal sub_obj_opaque = literal_numeric_map(std::move(sub_obj_rows));
    std::vector<Literal> combined_records;
    combined_records.reserve(combined.size());
    for (const nitro::g2d::RgbColor& color : combined)
        combined_records.push_back(scene_color_literal(color));
    std::vector<Literal> combined_words;
    combined_words.reserve(decoded.base_palette.color_words.size());
    for (const std::uint16_t word : decoded.base_palette.color_words)
        combined_words.push_back(literal_number(static_cast<std::uint32_t>(word)));
    for (std::size_t index = 0; index < decoded.terrain_palette.color_words.size(); ++index)
        combined_words[0x70U + index] =
            literal_number(static_cast<std::uint32_t>(decoded.terrain_palette.color_words[index]));
    return literal_record({
        {"mainBg", literal_array(std::move(combined_words))},
        {"mainObjSources",
         literal_record({
             {"hud", literal_record({{"firstSlot", literal_number(operation.hud_palette_base)},
                                     {"words", words_literal(decoded.hud_palette.color_words)}})},
             {"hudAuxiliary",
              literal_record({{"firstSlot", literal_number(operation.hud_auxiliary_palette_base)},
                              {"words", words_literal(decoded.hud_palette.color_words)}})},
             {"safariHud",
              literal_record(
                  {{"firstSlot", literal_number(operation.safari_hud_palette_base)},
                   {"words", words_literal(std::vector<std::uint16_t>(
                                 decoded.safari_hud_palette.color_words.begin(),
                                 decoded.safari_hud_palette.color_words.begin() + 16U))}})},
             {"terrain",
              literal_record({{"firstSlot", literal_number(operation.terrain_palette_base)},
                              {"words", words_literal(decoded.terrain_palette.color_words)}})},
         })},
        {"subBgOpaque", words_literal(sub_bg_words)},
        {"subObjOpaque", sub_obj_opaque},
        {"initialDisplayed",
         literal_record({{"subBg", words_literal(sub_bg_words)}, {"subObj", sub_obj_opaque}})},
        {"terrainObj", scene_palette_records(decoded.terrain_palette)},
    });
}

[[nodiscard]] ScenePayloads
build_scene_payloads(const BattleSceneOperation& operation, const SceneSelection& selection,
                     const SceneDecoded& decoded, const std::vector<nitro::g2d::RgbColor>& combined,
                     const std::vector<TerrainSprite>& sprites,
                     std::vector<Literal> encounter_records, std::vector<Literal> provenance_sets) {
    std::vector<Literal> screen_entries;
    screen_entries.reserve(decoded.screen.entries.size());
    for (const nitro::g2d::NscrEntry& entry : decoded.screen.entries)
        screen_entries.push_back(literal_record({{"tile", literal_number(entry.tile)},
                                                 {"flipH", literal_boolean(entry.flip_h)},
                                                 {"flipV", literal_boolean(entry.flip_v)},
                                                 {"palette", literal_number(entry.palette)}}));
    const Literal map_payload =
        literal_record({{"width", literal_number(decoded.screen.width)},
                        {"height", literal_number(decoded.screen.height)},
                        {"entries", literal_array(std::move(screen_entries))}});
    std::vector<Literal> combined_records;
    combined_records.reserve(combined.size());
    for (const nitro::g2d::RgbColor& color : combined)
        combined_records.push_back(scene_color_literal(color));
    const Literal palette_payload =
        literal_record({{"colors", literal_array(std::move(combined_records))}});
    const Literal build_metadata = literal_record({
        {"background", literal_record({{"archiveSymbol", literal_string(operation.lower_archive)},
                                       {"id", literal_number(selection.background->id)},
                                       {"charactersMember",
                                        literal_number(selection.background->base_char_member)}})},
        {"terrain",
         literal_record({{"archiveSymbol", literal_string(operation.scene_archive)},
                         {"paletteMember", literal_number(selection.terrain_member)},
                         {"type0Member", literal_number(selection.terrain->type0)},
                         {"type1Member", literal_number(selection.terrain->type1)},
                         {"playerCharacterMember", literal_number(selection.terrain->player_char)},
                         {"foeCharacterMember", literal_number(selection.terrain->foe_char)},
                         {"playerCellMember", literal_number(operation.roles.terrain_cells0)},
                         {"playerAnimationMember", literal_number(operation.roles.terrain_anim0)},
                         {"foeCellMember", literal_number(operation.roles.terrain_cells1)},
                         {"foeAnimationMember", literal_number(operation.roles.terrain_anim1)}})},
        {"palette",
         literal_record(
             {{"archiveSymbol", literal_string(operation.lower_archive)},
              {"member",
               literal_number(selection.background->base_palette_members[selection.variant])},
              {"variant", literal_number(selection.variant)},
              {"selection", literal_string(selection.palette_selection)}})},
        {"screen", literal_record({{"archiveSymbol", literal_string(operation.lower_archive)},
                                   {"member", literal_number(operation.roles.backdrop_screen)}})},
        {"encounterParticles",
         literal_record({{"archiveSymbol", literal_string(operation.particle_archive)},
                         {"sets", literal_array(std::move(provenance_sets))}})},
    });
    const Literal layer = literal_record({
        {"key", literal_string("background")},
        {"backing", literal_record({{"width", literal_number(512U)},
                                    {"height", literal_number(256U)},
                                    {"mapWidth", literal_number(64U)},
                                    {"mapHeight", literal_number(32U)}})},
        {"viewport", literal_record({{"x", literal_number(0U)},
                                     {"y", literal_number(0U)},
                                     {"width", literal_number(256U)},
                                     {"height", literal_number(192U)}})},
        {"scroll", literal_record({{"x", literal_number(0U)}, {"y", literal_number(0U)}})},
        {"characters",
         literal_record(
             {{"key", literal_string("battle-scene/" + selection.stem + "/background/characters")},
              {"path", literal_string(operation.characters.directory + selection.stem +
                                      operation.characters.suffix)},
              {"format", literal_string("indexed8")}})},
        {"baseCharacters",
         literal_record(
             {{"key", literal_string("battle-scene/" + selection.stem + "/intro/characters")},
              {"path", literal_string(operation.characters.directory + selection.stem + "-intro" +
                                      operation.characters.suffix)},
              {"format", literal_string("indexed8")}})},
        {"map", literal_record(
                    {{"key", literal_string("battle-scene/" + selection.stem + "/background/map")},
                     {"path", literal_string(operation.maps.directory + selection.stem +
                                             operation.maps.suffix)},
                     {"format", literal_string("tilemap")}})},
        {"palette",
         literal_record(
             {{"key", literal_string("battle-scene/" + selection.stem + "/background/palette")},
              {"path", literal_string(operation.palettes.directory + selection.stem +
                                      operation.palettes.suffix)},
              {"format", literal_string("rgb888")}})},
    });
    const auto sprite_record = [&sprites](const std::string& side) -> Literal {
        for (const TerrainSprite& sprite : sprites)
            if (sprite.side == side)
                return sprite.record;
        return literal_record({});
    };
    const std::string scene_image_path =
        operation.images.directory + selection.stem + operation.images.suffix;
    const std::string intro_image_path =
        operation.images.directory + selection.stem + "-intro" + operation.images.suffix;
    const Literal record = literal_record({
        {"schema", literal_string(operation.scene_schema)},
        {"key", literal_string(selection.scene_key)},
        {"background", literal_string(selection.background_key)},
        {"terrain", literal_string(selection.terrain_key)},
        {"time", literal_string(selection.time_key)},
        {"canvasWidth", literal_number(512U)},
        {"canvasHeight", literal_number(256U)},
        {"viewport", literal_record({{"x", literal_number(0U)},
                                     {"y", literal_number(0U)},
                                     {"width", literal_number(256U)},
                                     {"height", literal_number(192U)}})},
        {"layers", literal_array({layer})},
        {"imagePath", literal_string(scene_image_path)},
        {"introLayer", literal_record({{"image", literal_string(intro_image_path)},
                                       {"width", literal_number(512U)},
                                       {"height", literal_number(256U)}})},
        {"terrainSprites",
         literal_record({{"player", sprite_record("player")}, {"foe", sprite_record("foe")}})},
        {"paletteSource",
         literal_record(
             {{"key", literal_string("battle-scene/" + selection.stem + "/native-palettes")},
              {"path", literal_string(operation.native_palettes.directory + selection.stem +
                                      operation.native_palettes.suffix)},
              {"format", literal_string("native-encounter-palettes-v1")}})},
        {"encounterParticles", literal_array(std::move(encounter_records))},
    });
    return ScenePayloads{map_payload, palette_payload, build_metadata, record};
}

[[nodiscard]] Result<PreparedArtifact>
assemble_scene_artifact(OperationExecutionContext context, const BattleSceneOperation& operation,
                        const SceneSelection& selection, const SceneImages& images,
                        const std::vector<TerrainSprite>& sprites, const EncounterStaging& staging,
                        const ScenePayloads& payloads, const Literal& palette_source_payload,
                        const std::vector<std::uint8_t>& dest,
                        const nitro::g2d::NcgrCharacter& base_characters) {
    const std::string scene_image_path =
        operation.images.directory + selection.stem + operation.images.suffix;
    const std::string intro_image_path =
        operation.images.directory + selection.stem + "-intro" + operation.images.suffix;
    const auto buffer_from_span =
        [&context](std::span<const std::byte> bytes) -> Result<storage::ImmutableBuffer> {
        return make_buffer(
            std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                             bytes.size()),
            context.accounting);
    };
    const auto buffer_from_string =
        [&context](const std::string& text) -> Result<storage::ImmutableBuffer> {
        return make_buffer(text, context.accounting);
    };
    const auto lua_buffer = [&context](const Literal& value) -> Result<storage::ImmutableBuffer> {
        auto encoded = codec::encode_lua_data(value);
        if (!encoded)
            return Result<storage::ImmutableBuffer>::failure(encoded.error());
        return make_buffer(encoded.value(), context.accounting);
    };
    std::vector<PreparedFile> files;
    const auto add_file = [&files](std::string path, storage::ImmutableBuffer bytes) {
        files.push_back(PreparedFile{std::move(path), std::move(bytes)});
    };
    auto characters_buffer = buffer_from_span(std::span<const std::byte>(
        static_cast<const std::byte*>(static_cast<const void*>(dest.data())), dest.size()));
    auto base_characters_buffer = [&]() -> Result<storage::ImmutableBuffer> {
        const std::span<const std::byte> tiles = base_characters.tiles;
        return buffer_from_span(tiles);
    }();
    auto map_buffer = lua_buffer(payloads.map_payload);
    auto palette_buffer = lua_buffer(payloads.palette_payload);
    auto native_palettes_buffer = lua_buffer(palette_source_payload);
    auto provenance_buffer = lua_buffer(payloads.build_metadata);
    if (!characters_buffer || !base_characters_buffer || !map_buffer || !palette_buffer ||
        !native_palettes_buffer || !provenance_buffer)
        return Result<PreparedArtifact>::failure(invalid("battle scene payload buffer failed"));
    add_file(scene_image_path, images.scene_image);
    add_file(intro_image_path, images.intro_image);
    add_file(operation.characters.directory + selection.stem + operation.characters.suffix,
             std::move(characters_buffer).value());
    add_file(operation.characters.directory + selection.stem + "-intro" +
                 operation.characters.suffix,
             std::move(base_characters_buffer).value());
    add_file(operation.maps.directory + selection.stem + operation.maps.suffix,
             std::move(map_buffer).value());
    add_file(operation.palettes.directory + selection.stem + operation.palettes.suffix,
             std::move(palette_buffer).value());
    add_file(operation.native_palettes.directory + selection.stem +
                 operation.native_palettes.suffix,
             std::move(native_palettes_buffer).value());
    add_file(operation.provenance.directory + selection.stem + operation.provenance.suffix,
             std::move(provenance_buffer).value());
    for (const TerrainSprite& sprite : sprites) {
        add_file(sprite.image_path, sprite.image);
        auto index_buffer = buffer_from_string(sprite.index_pixels);
        if (!index_buffer)
            return Result<PreparedArtifact>::failure(index_buffer.error());
        add_file(sprite.index_path, std::move(index_buffer).value());
        auto safari_index_buffer = buffer_from_string(sprite.safari_index_pixels);
        if (!safari_index_buffer)
            return Result<PreparedArtifact>::failure(safari_index_buffer.error());
        add_file(sprite.safari_index_path, std::move(safari_index_buffer).value());
    }
    for (const auto& [path, bytes] : staging.particle_files) {
        auto file_buffer = buffer_from_string(bytes);
        if (!file_buffer)
            return Result<PreparedArtifact>::failure(file_buffer.error());
        add_file(path, std::move(file_buffer).value());
    }
    std::sort(files.begin(), files.end(), [](const PreparedFile& left, const PreparedFile& right) {
        return left.path < right.path;
    });
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> paths;
    for (PreparedFile& file : files) {
        auto blob = storage::StoredBlob::pack(std::move(file.bytes), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        paths.push_back(file.path);
        outputs.push_back(PreparedOutput{file.path, std::move(blob).value()});
    }
    const auto pixels_sha1_of = [](const storage::ImmutableBuffer& buffer) -> Result<std::string> {
        auto decoded = raster::decode_g4im(buffer->bytes());
        if (!decoded)
            return Result<std::string>::failure(decoded.error());
        return Result<std::string>::success(
            codec::sha1_hex(std::as_bytes(std::span(decoded.value().pixels))));
    };
    auto image_sha1 = pixels_sha1_of(images.scene_image);
    auto intro_sha1 = pixels_sha1_of(images.intro_image);
    auto player_sha1 = pixels_sha1_of(sprites[0].image);
    auto foe_sha1 = pixels_sha1_of(sprites[1].image);
    if (!image_sha1 || !intro_sha1 || !player_sha1 || !foe_sha1)
        return Result<PreparedArtifact>::failure(
            invalid("battle scene marker image decode failed"));
    const Literal marker = literal_record({
        {"buildMetadata", payloads.build_metadata},
        {"paletteSourcePayload", palette_source_payload},
        {"map", payloads.map_payload},
        {"palette", payloads.palette_payload},
        {"imageSha1", literal_string(image_sha1.value())},
        {"introImageSha1", literal_string(intro_sha1.value())},
        {"terrainSpritePixels", literal_record({{"player", literal_string(player_sha1.value())},
                                                {"foe", literal_string(foe_sha1.value())}})},
        {"terrainSpriteSourceIndexPixels",
         literal_record({{"player", literal_string(codec::sha1_hex(
                                        std::as_bytes(std::span(sprites[0].index_pixels))))},
                         {"foe", literal_string(codec::sha1_hex(
                                     std::as_bytes(std::span(sprites[1].index_pixels))))}})},
        {"terrainSpriteSourceIndexSafariPixels",
         literal_record({{"player", literal_string(codec::sha1_hex(
                                        std::as_bytes(std::span(sprites[0].safari_index_pixels))))},
                         {"foe", literal_string(codec::sha1_hex(
                                     std::as_bytes(std::span(sprites[1].safari_index_pixels))))}})},
        {"charactersSha1",
         literal_string(codec::sha1_hex(std::span<const std::byte>(
             static_cast<const std::byte*>(static_cast<const void*>(dest.data())), dest.size())))},
        {"baseCharactersSha1", literal_string(codec::sha1_hex(base_characters.tiles))},
        {"particleImageHashes", staging.particle_hashes},
    });
    BattleSceneResult result;
    result.scene_key = selection.scene_key;
    result.record = payloads.record;
    result.marker = marker;
    result.paths = paths;
    OperationResult operation_result{result};
    auto valid_result = validate_battle_scene_result(operation, context.selector, operation_result);
    if (!valid_result)
        return Result<PreparedArtifact>::failure(valid_result.error());
    auto valid_paths = validate_battle_scene_result_paths(result, paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

} // namespace

Result<PreparedArtifact> execute_battle_scene(const BattleSceneOperation& operation,
                                              OperationExecutionContext context) {
    const auto* selected = std::get_if<BattleSceneSelector>(&context.selector);
    if (selected == nullptr)
        return Result<PreparedArtifact>::failure(invalid("battle scene selector is required"));
    auto selection_result = resolve_scene_selection(operation, selected->scene_key);
    if (!selection_result)
        return Result<PreparedArtifact>::failure(selection_result.error());
    SceneSelection selection = std::move(selection_result).value();
    auto archives_result = open_scene_archives(operation, context);
    if (!archives_result)
        return Result<PreparedArtifact>::failure(archives_result.error());
    std::array<SceneArchive, 3> archives = std::move(archives_result).value();
    auto members_result =
        load_scene_members(context, operation, selection, archives[0], archives[1]);
    if (!members_result)
        return Result<PreparedArtifact>::failure(members_result.error());
    SceneMembers members = std::move(members_result).value();
    auto decoded_result = decode_scene_members(operation, selection, members);
    if (!decoded_result)
        return Result<PreparedArtifact>::failure(decoded_result.error());
    SceneDecoded decoded = std::move(decoded_result).value();
    auto dest_result = bake_scene_tiles(decoded);
    if (!dest_result)
        return Result<PreparedArtifact>::failure(dest_result.error());
    std::vector<std::uint8_t> dest = std::move(dest_result).value();
    auto images_result = render_scene_images(context, members, decoded, dest);
    if (!images_result)
        return Result<PreparedArtifact>::failure(images_result.error());
    SceneImages images = std::move(images_result).value();
    std::vector<TerrainSprite> sprites;
    for (const bool player_side : {true, false}) {
        auto sprite_result = build_terrain_sprite(context, operation, selection, archives[1],
                                                  members, decoded, selection.stem, player_side);
        if (!sprite_result)
            return Result<PreparedArtifact>::failure(sprite_result.error());
        sprites.push_back(std::move(sprite_result).value());
    }
    auto staging_result =
        stage_encounter_particles(context, operation, selection, archives[2], selection.stem);
    if (!staging_result)
        return Result<PreparedArtifact>::failure(staging_result.error());
    EncounterStaging staging = std::move(staging_result).value();
    Literal palette_source_payload =
        build_palette_source_payload(operation, decoded, images.combined);
    ScenePayloads payloads =
        build_scene_payloads(operation, selection, decoded, images.combined, sprites,
                             staging.encounter_records, staging.provenance_sets);
    return assemble_scene_artifact(std::move(context), operation, selection, images, sprites,
                                   staging, payloads, palette_source_payload, dest,
                                   decoded.base_characters);
}

} // namespace portemon::runtime::producer::operation_detail
