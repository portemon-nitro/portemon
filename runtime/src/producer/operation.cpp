// Closed operation decoding, validation and generic emission.
#include "runtime/src/producer/battle/battle_operation.hpp"
#include "runtime/src/producer/battle/catalog_operation.hpp"
#include "runtime/src/producer/battle/data.hpp"
#include "runtime/src/producer/battle/effect_operation.hpp"
#include "runtime/src/producer/battle/encounters.hpp"
#include "runtime/src/producer/battle/scene_operation.hpp"
#include "runtime/src/producer/battle/trainers.hpp"
#include "runtime/src/producer/field/cameras.hpp"
#include "runtime/src/producer/field/data.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/field_operation.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/follower_model_textures.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/g2d_operation.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/producer/ui/raster_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/nitro/spl.hpp"
#include "runtime/src/producer/audio/audio_operation.hpp"
#include "runtime/src/producer/audio/sbnk.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/items/catalog.hpp"
#include "runtime/src/producer/items/items_operation.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/building.hpp"
#include "runtime/src/producer/model/catalog.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/model/model_operation.hpp"
#include "runtime/src/producer/mons/care.hpp"
#include "runtime/src/producer/mons/mons_operation.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/particle.hpp"
#include "runtime/src/producer/script/script_operation.hpp"
#include "runtime/src/producer/ui/ui_data_operation.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <map>
#include <numbers>
#include <numeric>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <tuple>
#include <type_traits>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {
using namespace operation_detail;

// Decompresses one resolved G2D source per its reference lz10 mode:
// identity for none and for auto-detected raw bytes (lead byte other
// than 0x10/0x11); LZ10/LZ11 decoding for strict mode and for
// auto-detected envelope-led bytes. Malformed streams fail.
Result<storage::ImmutableBuffer>
decompress_g2d_source(storage::ImmutableBuffer bytes, Lz10Mode mode,
                      const std::shared_ptr<storage::ByteAccounting>& accounting) {
    // Auto-detection only selects LZ10/LZ11 when the stream carries a
    // plausible envelope (at least five bytes with a nonzero declared
    // length), so raw members that merely start with 0x10/0x11 stay raw.
    const bool plausible_lz10 = bytes->bytes().size() >= 5 &&
                                bytes->bytes().front() == std::byte{0x10} &&
                                (std::to_integer<unsigned>(bytes->bytes()[1]) |
                                 (std::to_integer<unsigned>(bytes->bytes()[2]) << 8U) |
                                 (std::to_integer<unsigned>(bytes->bytes()[3]) << 16U)) != 0U;
    // LZ11 members share the u24 declared-length envelope layout.
    const bool plausible_lz11 = bytes->bytes().size() >= 5 &&
                                bytes->bytes().front() == std::byte{0x11} &&
                                (std::to_integer<unsigned>(bytes->bytes()[1]) |
                                 (std::to_integer<unsigned>(bytes->bytes()[2]) << 8U) |
                                 (std::to_integer<unsigned>(bytes->bytes()[3]) << 16U)) != 0U;
    if (mode == Lz10Mode::auto_detect && plausible_lz11) {
        auto decoded11 = codec::decode_lz11(bytes->bytes());
        if (!decoded11)
            return Result<storage::ImmutableBuffer>::failure(decoded11.error());
        auto created11 = storage::BufferBuilder::create(decoded11.value().size(), accounting,
                                                        storage::ByteCategory::active_logical);
        if (!created11)
            return Result<storage::ImmutableBuffer>::failure(created11.error());
        auto builder11 = std::move(created11).value();
        auto appended11 = builder11.append(std::span(decoded11.value()));
        if (!appended11)
            return Result<storage::ImmutableBuffer>::failure(appended11.error());
        return std::move(builder11).seal();
    }
    const bool attempt =
        mode == Lz10Mode::strict || (mode == Lz10Mode::auto_detect && plausible_lz10);
    if (!attempt)
        return Result<storage::ImmutableBuffer>::success(std::move(bytes));
    auto decoded = codec::decode_lz10(bytes->bytes());
    if (!decoded)
        return Result<storage::ImmutableBuffer>::failure(decoded.error());
    auto created = storage::BufferBuilder::create(decoded.value().size(), accounting,
                                                  storage::ByteCategory::active_logical);
    if (!created)
        return Result<storage::ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    auto appended = builder.append(std::span(decoded.value()));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

namespace {

Result<Operation> decode_emit_bytes(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    auto output = decode_output(outputs, "file");
    if (!output)
        return Result<Operation>::failure(output.error());
    if (!exact_fields(sources, {"bytes"}) || !empty_record(parameters)) {
        return Result<Operation>::failure(invalid("emit.bytes sources or parameters are invalid"));
    }
    const InputValue* bytes = field(sources.as_table(), "bytes");
    if (bytes == nullptr || !bytes->is_bytes() || !bytes->as_bytes()) {
        return Result<Operation>::failure(invalid("emit.bytes requires an immutable byte owner"));
    }
    return Result<Operation>::success(
        Operation{EmitBytes{bytes->as_bytes(), std::move(output).value()}});
}

Result<Operation> decode_emit_lua_data(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    auto output = decode_output(outputs, "file");
    if (!output)
        return Result<Operation>::failure(output.error());
    if (!empty_record(sources) || !exact_fields(parameters, {"value"})) {
        return Result<Operation>::failure(
            invalid("emit.lua_data sources or parameters are invalid"));
    }
    const InputValue* value = field(parameters.as_table(), "value");
    if (value == nullptr)
        return Result<Operation>::failure(invalid("emit.lua_data value is missing"));
    auto literal = decode_plain_literal(*value);
    if (!literal)
        return Result<Operation>::failure(literal.error());
    return Result<Operation>::success(
        Operation{EmitLuaData{std::move(literal).value(), std::move(output).value()}});
}

Result<Operation> decode_emit_bundle(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(parameters) || !outputs.is_table() ||
        outputs.as_table().keys.empty()) {
        return Result<Operation>::failure(
            invalid("emit.bundle sources, parameters or outputs are invalid"));
    }
    std::vector<BundleOutput> bundle_outputs;
    std::set<std::pair<std::string, std::string>> paths;
    const auto& output_table = outputs.as_table();
    for (std::size_t index = 0; index < output_table.keys.size(); ++index) {
        const auto* role = std::get_if<std::string>(&output_table.keys[index]);
        if (role == nullptr || role->empty())
            return Result<Operation>::failure(invalid("emit.bundle output role is invalid"));
        const InputValue* binding = field(outputs.as_table(), *role);
        std::string binding_kind;
        if (binding != nullptr && exact_fields(*binding, {"kind", "directory", "suffix"}) &&
            input_string(field(binding->as_table(), "kind"), binding_kind) &&
            binding_kind == "id") {
            SelectorIdOutput id_output;
            if (!input_string(field(binding->as_table(), "directory"), id_output.directory) ||
                !input_string(field(binding->as_table(), "suffix"), id_output.suffix) ||
                !(id_output.directory.starts_with("assets/generated/") ||
                  id_output.directory.starts_with("data/generated/")) ||
                !id_output.directory.ends_with('/') || id_output.suffix.empty() ||
                id_output.suffix.front() != '.' || id_output.suffix.find('/') != std::string::npos)
                return Result<Operation>::failure(
                    invalid("emit.bundle id output binding is invalid"));
            if (!paths.insert({id_output.directory, id_output.suffix}).second)
                return Result<Operation>::failure(
                    invalid("emit.bundle output paths must be unique"));
            bundle_outputs.push_back({*role, "", id_output});
            continue;
        }
        auto file_output = decode_named_file_output(outputs, *role);
        if (!file_output)
            return Result<Operation>::failure(file_output.error());
        if (!paths.insert({file_output.value().path, ""}).second)
            return Result<Operation>::failure(invalid("emit.bundle output paths must be unique"));
        bundle_outputs.push_back({*role, file_output.value().path, std::nullopt});
    }
    std::sort(
        bundle_outputs.begin(), bundle_outputs.end(),
        [](const BundleOutput& left, const BundleOutput& right) { return left.role < right.role; });
    return Result<Operation>::success(Operation{EmitBundle{std::move(bundle_outputs)}});
}

Result<Operation> decode_spl_particles(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!exact_fields(sources, {"source"}) ||
        !optional_fields(parameters, {"emitterCount", "shape", "embedPixels"}, {}))
        return Result<Operation>::failure(invalid("SPL particle inputs are invalid"));
    SplParticlesOperation operation;
    const InputValue* embed_value = field(parameters.as_table(), "embedPixels");
    if (embed_value != nullptr) {
        if (!embed_value->is_boolean())
            return Result<Operation>::failure(invalid("SPL particle inputs are invalid"));
        operation.embed_pixels = embed_value->as_boolean();
    }
    if (operation.embed_pixels && field(parameters.as_table(), "shape") != nullptr)
        return Result<Operation>::failure(invalid("SPL particle inputs are invalid"));
    if (operation.embed_pixels) {
        if (!empty_record(outputs))
            return Result<Operation>::failure(invalid("SPL particle inputs are invalid"));
    } else {
        if (!exact_fields(outputs, {"textures"}))
            return Result<Operation>::failure(invalid("SPL particle inputs are invalid"));
        const InputValue* binding = field(outputs.as_table(), "textures");
        if (binding == nullptr ||
            !optional_fields(*binding, {"kind", "directory", "suffix", "minDigits", "idBase"},
                             {"kind", "directory", "suffix", "minDigits"}))
            return Result<Operation>::failure(invalid("SPL particle texture binding is invalid"));
        const auto& binding_table = binding->as_table();
        const InputValue* kind = field(binding_table, "kind");
        std::uint32_t min_digits = 0;
        std::uint32_t id_base = 0;
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
            !input_string(field(binding_table, "directory"), operation.textures.directory) ||
            !input_string(field(binding_table, "suffix"), operation.textures.suffix) ||
            !input_u32(field(binding_table, "minDigits"), min_digits) || min_digits > 10U)
            return Result<Operation>::failure(invalid("SPL particle texture binding is invalid"));
        if (const InputValue* base_value = field(binding_table, "idBase")) {
            if (!input_u32(base_value, id_base) || id_base > 4096U)
                return Result<Operation>::failure(
                    invalid("SPL particle texture binding is invalid"));
        }
        operation.textures.min_digits = static_cast<std::uint8_t>(min_digits);
        operation.textures.id_base = id_base;
        if (!valid_generated_file_path(operation.textures.directory + std::to_string(id_base) +
                                       operation.textures.suffix))
            return Result<Operation>::failure(invalid("SPL particle texture binding is invalid"));
    }
    if (const InputValue* count_value = field(parameters.as_table(), "emitterCount")) {
        std::uint32_t emitter_count = 0;
        if (!input_u32(count_value, emitter_count) || emitter_count == 0U || emitter_count > 4096U)
            return Result<Operation>::failure(invalid("SPL particle emitter count is invalid"));
        operation.emitter_count = emitter_count;
    }
    if (const InputValue* shape_value = field(parameters.as_table(), "shape")) {
        if (!shape_value->is_string() ||
            (shape_value->as_string() != "staged" && shape_value->as_string() != "plain"))
            return Result<Operation>::failure(invalid("SPL particle shape is invalid"));
        operation.staged_shape = shape_value->as_string() == "staged";
    }
    auto source = decode_raster_source(*field(sources.as_table(), "source"));
    if (!source)
        return Result<Operation>::failure(source.error());
    operation.source = std::move(source).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}
using OperationDecoder = Result<Operation> (*)(const InputValue&, const InputValue&,
                                               const InputValue&);
struct NamedOperationDecoder final {
    std::string_view name;
    OperationDecoder decode;
};
// Every operation whose decoder is a plain forwarding call. The four
// inline decoders above (emit.*, SPL particles) keep their own arms
// in decode_operation below.
constexpr std::array<NamedOperationDecoder, 60> k_named_operation_decoders{{
    {"raster.compose", &decode_raster_compose},
    {"raster.metrics", &decode_raster_metrics},
    {"raster.pack", &decode_raster_pack},
    {"nitro.g2d.screen", &decode_g2d_screen},
    {"nitro.g2d.tile_grid", &decode_g2d_tile_grid},
    {"nitro.g2d.cell", &decode_g2d_cell},
    {"nitro.g2d.cell_bank", &decode_g2d_cell_bank},
    {"nitro.g2d.archive_scan", &decode_g2d_archive_scan},
    {"nitro.g2d.tiles", &decode_g2d_tiles},
    {"nitro.g2d.animation", &decode_g2d_animation},
    {"nitro.g2d.column_frames", &decode_g2d_column_frames},
    {"nitro.g2d.palette", &decode_g2d_palette},
    {"hgss.message_entries", &decode_message_entries},
    {"hgss.source_facts", &decode_source_facts},
    {"nitro.g2d.picture_tracks", &decode_g2d_picture_tracks},
    {"hgss.follower_model_textures", &decode_follower_model_textures},
    {"hgss.easy_chat_data", &decode_easy_chat_data},
    {"hgss.pokedex_data", &decode_pokedex_data},
    {"hgss.phonebook", &decode_phonebook},
    {"hgss.overlay_words", &decode_overlay_words},
    {"nitro.g2d.resdat_validate", &decode_g2d_resdat_validate},
    {"raster.indexed_highlights", &decode_raster_indexed_highlights},
    {"nitro.g2d.animation_metadata", &decode_g2d_animation_metadata},
    {"nitro.g2d.resdat_frames", &decode_g2d_resdat_frames},
    {"nitro.g3d.model", &decode_g3d_model},
    {"nitro.g3d.pattern_model", &decode_pattern_model},
    {"hgss.building_model", &decode_building_model},
    {"hgss.source_plan", &decode_source_plan},
    {"hgss.field_cell_index", &decode_field_cell_index},
    {"hgss.world_catalog", &decode_world_catalog},
    {"hgss.map", &decode_map},
    {"hgss.map_data", &decode_map_data},
    {"hgss.field_camera", &decode_field_camera},
    {"hgss.field_emotes", &decode_field_emotes},
    {"hgss.field_cell", &decode_field_cell},
    {"hgss.field_font", &decode_field_font},
    {"hgss.message_bank", &decode_message_bank},
    {"hgss.audio_bank", &decode_audio_bank},
    {"hgss.audio_catalog", &decode_audio_catalog},
    {"hgss.mon_catalog", &decode_mon_catalog},
    {"hgss.mon_layout", &decode_mon_layout},
    {"hgss.mon_icon_visual", &decode_mon_icon_visual},
    {"hgss.mon_portrait_visual", &decode_mon_portrait_visual},
    {"hgss.mon_indexed_portrait", &decode_mon_indexed_portrait},
    {"hgss.mon_footprint_atlas", &decode_mon_footprint_atlas},
    {"hgss.mon_page_pack", &decode_mon_page_pack},
    {"hgss.items", &decode_items},
    {"hgss.pokemon_care", &decode_pokemon_care},
    {"hgss.follower_interactions", &decode_follower_interactions},
    {"hgss.field_actor_visuals", &decode_field_actor_visuals},
    {"hgss.startup_loader_visuals", &decode_field_actor_loader_visuals},
    {"hgss.encounters", &decode_encounters},
    {"hgss.battle_data", &decode_battle_data},
    {"hgss.trainers", &decode_trainers},
    {"hgss.battle_effect", &decode_battle_effect},
    {"hgss.battle_scene", &decode_battle_scene},
    {"nitro.g2d.catalog_resource", &decode_g2d_catalog_resource},
    {"hgss.audio_summary", &decode_audio_summary},
    {"hgss.script_member", &decode_script_member},
    {"hgss.script_summary", &decode_script_summary},
}};

} // namespace

Result<Operation> decode_operation(const std::string& name, const InputValue& sources,
                                   const InputValue& parameters, const InputValue& outputs) {
    if (name == "emit.bytes")
        return decode_emit_bytes(sources, parameters, outputs);
    if (name == "emit.lua_data")
        return decode_emit_lua_data(sources, parameters, outputs);
    if (name == "emit.bundle")
        return decode_emit_bundle(sources, parameters, outputs);
    if (name == "nitro.spl.particles")
        return decode_spl_particles(sources, parameters, outputs);
    for (const NamedOperationDecoder& decoder : k_named_operation_decoders) {
        if (name == decoder.name)
            return decoder.decode(sources, parameters, outputs);
    }
    return Result<Operation>::failure(invalid("operation name is unknown"));
}

Result<DecodedOperation> decode_operation_with_digest(const std::string& name,
                                                      const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs) {
    auto operation = decode_operation(name, sources, parameters, outputs);
    if (!operation)
        return Result<DecodedOperation>::failure(operation.error());
    return Result<DecodedOperation>::success(DecodedOperation{
        std::move(operation).value(), operation_input_digest(name, sources, parameters, outputs)});
}

// Escape one selector component into the stem alphabet: alphanumerics,
// '.' and '_' pass through; '-' becomes "--d" and any other byte becomes
// "--x" followed by two lowercase hex digits. A lone '-' therefore only
// ever separates components, so the encoding decodes unambiguously and
// distinct canonical selectors never share a stem.
static void escape_bundle_component(std::string& out, const std::string& value) {
    constexpr char hex[] = "0123456789abcdef";
    for (const char raw : value) {
        const auto character = static_cast<unsigned char>(raw);
        if ((character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z') ||
            (character >= '0' && character <= '9') || character == '.' || character == '_') {
            out += static_cast<char>(character);
        } else if (character == '-') {
            out += "--d";
        } else {
            out += "--x";
            out += hex[character >> 4U];
            out += hex[character & 0xFU];
        }
    }
}

// Derive the output stem for a generic finalizer selector record: one
// typed, escaped component per field in canonical key order, joined by
// lone '-' separators. Field names, type identity, and value bytes all
// survive distinctly (number 7 and string "7" differ by tag), so the
// stem is an injective, confined binding of the canonical selector.
// The recipe owns which fields its selector carries; the native owner
// only encodes and confines them.
static Result<std::string> generic_bundle_stem(const InputValue& selector) {
    if (!selector.is_table())
        return Result<std::string>::failure(invalid("bundle selector must be a record"));
    const auto& table = selector.as_table();
    if (table.keys.size() > 8U)
        return Result<std::string>::failure(invalid("bundle selector has too many fields"));
    std::vector<std::size_t> order(table.keys.size());
    for (std::size_t index = 0; index < order.size(); ++index)
        order[index] = index;
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key == nullptr || key->empty() || key->size() > 32U)
            return Result<std::string>::failure(invalid("bundle selector field name is invalid"));
    }
    std::sort(order.begin(), order.end(), [&table](std::size_t left, std::size_t right) {
        return std::get<std::string>(table.keys[left]) < std::get<std::string>(table.keys[right]);
    });
    std::string stem;
    for (const std::size_t index : order) {
        const auto& key = std::get<std::string>(table.keys[index]);
        const InputValue& value = table.values[index];
        std::string part;
        if (value.is_string()) {
            part = value.as_string();
            if (part.empty() || part.size() > 128U)
                return Result<std::string>::failure(invalid("bundle selector value is invalid"));
            part.insert(part.begin(), 's');
        } else if (value.is_number()) {
            const double number = value.as_number();
            if (!std::isfinite(number) || std::trunc(number) != number ||
                number < -9007199254740991.0 || number > 9007199254740991.0)
                return Result<std::string>::failure(invalid("bundle selector value is invalid"));
            part = "n" + std::to_string(static_cast<std::int64_t>(number));
        } else if (value.is_boolean()) {
            part = value.as_boolean() ? "btrue" : "bfalse";
        } else {
            return Result<std::string>::failure(invalid("bundle selector values must be scalar"));
        }
        std::string component;
        component += part.front();
        escape_bundle_component(component, key);
        component += '-';
        escape_bundle_component(component, part.substr(1));
        if (!stem.empty())
            stem += '-';
        stem += component;
    }
    const bool confined = !stem.empty() && stem.size() <= 160U && stem.front() != '.' &&
                          stem.find("..") == std::string::npos &&
                          std::all_of(stem.begin(), stem.end(), [](char character) {
                              return (character >= 'A' && character <= 'Z') ||
                                     (character >= 'a' && character <= 'z') ||
                                     (character >= '0' && character <= '9') || character == '.' ||
                                     character == '_' || character == '-';
                          });
    if (!confined)
        return Result<std::string>::failure(invalid("bundle selector stem is not confined"));
    return Result<std::string>::success(std::move(stem));
}

Result<std::string> bundle_id_stem(const OperationSelector& selector) {
    if (const auto* page = std::get_if<MonIconPageSelector>(&selector))
        return Result<std::string>::success(std::to_string(page->page_id));
    if (const auto* picture = std::get_if<BattleTrainerPictureSelector>(&selector))
        return Result<std::string>::success(std::string(picture->front ? "front-" : "back-") +
                                            picture->class_key);
    if (const auto* ball = std::get_if<BattleBallSelector>(&selector))
        return Result<std::string>::success(ball->item_key);
    if (const auto* effect = std::get_if<BattleEffectSelector>(&selector))
        return Result<std::string>::success(effect->effect_key);
    if (const auto* scene = std::get_if<BattleSceneSelector>(&selector)) {
        // The Lua scene contract folds '/' to '-' (sceneStem in
        // BattlePresentationCache); scene key components are plain
        // names, so the fold cannot collide.
        std::string stem = scene->scene_key;
        for (char& character : stem)
            if (character == '/')
                character = '-';
        return Result<std::string>::success(std::move(stem));
    }
    if (const auto* opening = std::get_if<OpeningSceneSelector>(&selector))
        return Result<std::string>::success(std::to_string(opening->scene_number));
    if (const auto* generic = std::get_if<BundleSelector>(&selector)) {
        if (generic->stem.empty())
            return Result<std::string>::failure(
                invalid("emit.bundle id output requires a selector-bearing job"));
        return Result<std::string>::success(generic->stem);
    }
    return Result<std::string>::failure(
        invalid("emit.bundle id output requires a selector-bearing job"));
}

Result<OperationSelector> validate_selector(const Operation& operation,
                                            const InputValue& selector) {
    if (std::holds_alternative<ScriptMemberOperation>(operation)) {
        return validate_script_member_selector(selector);
    }
    if (std::holds_alternative<FieldCellOperation>(operation)) {
        return validate_field_cell_selector(selector);
    }
    if (std::holds_alternative<MapOperation>(operation)) {
        return validate_map_selector(operation, selector);
    }
    if (std::holds_alternative<MapDataOperation>(operation)) {
        return validate_map_data_selector(operation, selector);
    }
    if (std::holds_alternative<FieldMessageBankOperation>(operation)) {
        return validate_message_bank_selector(selector);
    }
    if (std::holds_alternative<AudioBankOperation>(operation)) {
        return validate_audio_bank_selector(selector);
    }
    if (std::holds_alternative<MonIconVisualOperation>(operation)) {
        return validate_mon_icon_visual_selector(selector);
    }
    if (std::holds_alternative<MonPortraitVisualOperation>(operation) ||
        std::holds_alternative<MonIndexedPortraitOperation>(operation)) {
        return validate_mon_portrait_visual_selector(selector);
    }
    if (std::holds_alternative<MonPagePackOperation>(operation) ||
        (std::holds_alternative<EmitBundle>(operation) && exact_fields(selector, {"pageId"}))) {
        return validate_mon_page_selector(selector);
    }
    if (std::holds_alternative<BattleEffectOperation>(operation) ||
        (std::holds_alternative<EmitBundle>(operation) && exact_fields(selector, {"effectKey"}))) {
        return validate_battle_effect_selector(selector);
    }
    if (std::holds_alternative<BattleSceneOperation>(operation) ||
        (std::holds_alternative<EmitBundle>(operation) && exact_fields(selector, {"sceneKey"}))) {
        return validate_battle_scene_selector(selector);
    }
    if (std::holds_alternative<EmitBundle>(operation) &&
        exact_fields(selector, {"side", "classKey"})) {
        BattleTrainerPictureSelector selected{};
        std::string side;
        if (!exact_fields(selector, {"side", "classKey"}) ||
            !input_string(field(selector.as_table(), "side"), side) ||
            (side != "front" && side != "back") ||
            !input_string(field(selector.as_table(), "classKey"), selected.class_key) ||
            selected.class_key.empty() || selected.class_key.size() > 64U ||
            selected.class_key.front() < 'A' || selected.class_key.front() > 'Z' ||
            !std::all_of(selected.class_key.begin(), selected.class_key.end(), [](char character) {
                return (character >= 'A' && character <= 'Z') ||
                       (character >= '0' && character <= '9') || character == '_';
            }))
            return Result<OperationSelector>::failure(
                invalid("trainer picture selector is invalid"));
        selected.front = (side == "front");
        return Result<OperationSelector>::success(OperationSelector{selected});
    }
    if (std::holds_alternative<EmitBundle>(operation) && exact_fields(selector, {"itemKey"})) {
        BattleBallSelector selected{};
        if (!exact_fields(selector, {"itemKey"}) ||
            !input_string(field(selector.as_table(), "itemKey"), selected.item_key) ||
            selected.item_key.empty() || selected.item_key.size() > 64U ||
            selected.item_key.front() < 'A' || selected.item_key.front() > 'Z' ||
            !std::all_of(selected.item_key.begin(), selected.item_key.end(), [](char character) {
                return (character >= 'A' && character <= 'Z') ||
                       (character >= '0' && character <= '9') || character == '_';
            }))
            return Result<OperationSelector>::failure(invalid("ball selector is invalid"));
        return Result<OperationSelector>::success(OperationSelector{selected});
    }
    if (std::holds_alternative<EmitBundle>(operation) && exact_fields(selector, {"sceneNumber"})) {
        OpeningSceneSelector selected{};
        if (!input_u32(field(selector.as_table(), "sceneNumber"), selected.scene_number) ||
            selected.scene_number < 1U || selected.scene_number > 5U)
            return Result<OperationSelector>::failure(invalid("opening scene selector is invalid"));
        return Result<OperationSelector>::success(OperationSelector{selected});
    }
    if (std::holds_alternative<EmitBundle>(operation)) {
        // Generic finalizer selector: an id-bound bundle accepts any
        // finite scalar record without a native per-application case,
        // deriving its output stem generically. File-only bundles keep
        // the empty-selector contract (typed shapes above excepted).
        const auto& bundle = std::get<EmitBundle>(operation);
        const bool needs_stem =
            std::any_of(bundle.outputs.begin(), bundle.outputs.end(),
                        [](const BundleOutput& output) { return output.id_binding.has_value(); });
        if (needs_stem) {
            auto stem = generic_bundle_stem(selector);
            if (!stem)
                return Result<OperationSelector>::failure(stem.error());
            return Result<OperationSelector>::success(
                OperationSelector{BundleSelector{std::move(stem).value()}});
        }
    }
    if (!empty_record(selector)) {
        return Result<OperationSelector>::failure(invalid("emission selector must be empty"));
    }
    return Result<OperationSelector>::success(OperationSelector{});
}

namespace {

Result<std::monostate> validate_bundle_definition_result(const OperationResult& result) {
    const auto* bundle_result = std::get_if<BundleDefinitionResult>(&result);
    if (bundle_result == nullptr || !is_lower_hex(bundle_result->definition_digest, 64U))
        return Result<std::monostate>::failure(invalid("bundle definition result is required"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_spl_particles_result(const OperationResult& result) {
    const auto* spl_result = std::get_if<SplParticlesResult>(&result);
    bool valid =
        spl_result != nullptr &&
        (spl_result->texture_sha1s.empty() ||
         spl_result->texture_sha1s.size() == spl_result->texture_paths.size()) &&
        std::all_of(spl_result->texture_paths.begin(), spl_result->texture_paths.end(),
                    [](const std::string& path) { return valid_generated_file_path(path); });
    if (!valid)
        return Result<std::monostate>::failure(invalid("spl particles result is invalid"));
    return Result<std::monostate>::success();
}

std::optional<Result<std::monostate>>
validate_operation_result_primary(const Operation& operation, const OperationResult& result) {
    if (std::holds_alternative<SourcePlan>(operation)) {
        return validate_source_plan_result(result);
    }
    if (std::holds_alternative<FieldCellOperation>(operation))
        return Result<std::monostate>::failure(invalid("field-cell selector is required"));
    if (std::holds_alternative<AudioCatalogOperation>(operation)) {
        return validate_audio_catalog_result(std::get<AudioCatalogOperation>(operation), result);
    }
    if (std::holds_alternative<MonIconVisualOperation>(operation)) {
        return validate_mon_icon_visual_result(std::get<MonIconVisualOperation>(operation), result);
    }
    if (std::holds_alternative<MonPortraitVisualOperation>(operation)) {
        return validate_mon_portrait_visual_result(std::get<MonPortraitVisualOperation>(operation),
                                                   result);
    }
    if (std::holds_alternative<MonPagePackOperation>(operation)) {
        return validate_mon_page_pack_result(std::get<MonPagePackOperation>(operation), result);
    }
    if (std::holds_alternative<AudioSummaryOperation>(operation)) {
        return validate_audio_summary_result(std::get<AudioSummaryOperation>(operation), result);
    }
    if (std::holds_alternative<ScriptMemberOperation>(operation))
        return Result<std::monostate>::failure(invalid("script-member selector is required"));
    if (std::holds_alternative<ScriptSummaryOperation>(operation)) {
        return validate_script_summary_result(result);
    }
    if (std::holds_alternative<EmitBundle>(operation)) {
        return validate_bundle_definition_result(result);
    }
    if (std::holds_alternative<PokemonCareOperation>(operation)) {
        return validate_pokemon_care_result(std::get<PokemonCareOperation>(operation), result);
    }
    if (std::holds_alternative<BattleEffectOperation>(operation)) {
        return validate_battle_effect_result(std::get<BattleEffectOperation>(operation), result);
    }
    if (std::holds_alternative<BattleSceneOperation>(operation)) {
        return validate_battle_scene_result(std::get<BattleSceneOperation>(operation), result);
    }
    if (std::holds_alternative<G2dCatalogResourceOperation>(operation)) {
        return validate_g2d_catalog_resource_result(
            std::get<G2dCatalogResourceOperation>(operation), result);
    }
    if (std::holds_alternative<FollowerInteractionsOperation>(operation)) {
        return validate_follower_interactions_result(
            std::get<FollowerInteractionsOperation>(operation), result);
    }
    if (std::holds_alternative<FieldActorVisualsOperation>(operation)) {
        return validate_field_actor_visuals_result(std::get<FieldActorVisualsOperation>(operation),
                                                   result);
    }
    if (std::holds_alternative<FieldActorLoaderVisualsOperation>(operation)) {
        return validate_field_actor_loader_visuals_result(
            std::get<FieldActorLoaderVisualsOperation>(operation), result);
    }
    return std::nullopt;
}

} // namespace

Result<std::monostate> validate_operation_result(const Operation& operation,
                                                 const OperationResult& result) {
    if (auto primary = validate_operation_result_primary(operation, result); primary)
        return *primary;
    if (const auto* pokedex_operation = std::get_if<PokedexDataOperation>(&operation)) {
        return validate_pokedex_data_result(*pokedex_operation, result);
    }
    if (const auto* atlas_operation = std::get_if<MonFootprintAtlasOperation>(&operation)) {
        return validate_mon_footprint_atlas_result(*atlas_operation, result);
    }
    if (std::holds_alternative<MonIndexedPortraitOperation>(operation)) {
        return validate_mon_indexed_portrait_result(
            std::get<MonIndexedPortraitOperation>(operation), result);
    }
    if (const auto* compose_operation = std::get_if<RasterComposeOperation>(&operation)) {
        return validate_raster_compose_result(*compose_operation, result);
    }
    if (const auto* metrics_operation = std::get_if<RasterMetricsOperation>(&operation)) {
        return validate_raster_metrics_result(*metrics_operation, result);
    }
    if (const auto* pack_operation = std::get_if<RasterPackOperation>(&operation)) {
        return validate_raster_pack_result(*pack_operation, result);
    }
    if (const auto* screen_operation = std::get_if<G2dScreen>(&operation)) {
        return validate_g2d_screen_result(*screen_operation, result);
    }
    if (const auto* cell_operation = std::get_if<G2dCellOperation>(&operation)) {
        return validate_g2d_cell_result(*cell_operation, result);
    }
    if (const auto* scan_operation = std::get_if<G2dArchiveScanOperation>(&operation)) {
        return validate_g2d_archive_scan_result(*scan_operation, result);
    }
    if (const auto* bank_operation = std::get_if<G2dCellBankOperation>(&operation)) {
        return validate_g2d_cell_bank_result(*bank_operation, result);
    }
    if (const auto* tiles_operation = std::get_if<G2dTilesOperation>(&operation)) {
        return validate_g2d_tiles_result(*tiles_operation, result);
    }
    if (const auto* animation_operation = std::get_if<G2dAnimationOperation>(&operation)) {
        return validate_g2d_animation_result(*animation_operation, result);
    }
    if (const auto* column_operation = std::get_if<G2dColumnFramesOperation>(&operation)) {
        return validate_g2d_column_frames_result(*column_operation, result);
    }
    if (const auto* palette_operation = std::get_if<G2dPaletteOperation>(&operation)) {
        return validate_g2d_palette_result(*palette_operation, result);
    }
    if (const auto* messages_operation = std::get_if<MessageEntriesOperation>(&operation)) {
        return validate_message_entries_result(*messages_operation, result);
    }
    if (const auto* font_operation = std::get_if<FieldFontOperation>(&operation)) {
        return validate_field_font_result(*font_operation, result);
    }
    if (const auto* facts_operation = std::get_if<SourceFactsOperation>(&operation)) {
        return validate_source_facts_result(*facts_operation, result);
    }
    if (std::holds_alternative<G2dAnimationMetadataOperation>(operation)) {
        return validate_g2d_animation_metadata_result(result);
    }
    if (const auto* resdat_operation = std::get_if<ResdatValidateOperation>(&operation)) {
        return validate_g2d_resdat_validate_result(*resdat_operation, result);
    }
    if (std::holds_alternative<PhonebookOperation>(operation)) {
        return validate_phonebook_result(result);
    }
    if (std::holds_alternative<SplParticlesOperation>(operation)) {
        return validate_spl_particles_result(result);
    }
    if (const auto* overlay_operation = std::get_if<OverlayWordsOperation>(&operation)) {
        return validate_overlay_words_result(*overlay_operation, result);
    }
    if (std::holds_alternative<RasterIndexedHighlightsOperation>(operation)) {
        return validate_raster_indexed_highlights_result(result);
    }
    if (const auto* model_operation = std::get_if<G3dModelOperation>(&operation)) {
        return validate_g3d_model_result(*model_operation, result);
    }
    if (const auto* pattern_operation = std::get_if<PatternModelOperation>(&operation)) {
        return validate_pattern_model_result(*pattern_operation, result);
    }
    if (const auto* building_operation = std::get_if<BuildingModelOperation>(&operation)) {
        return validate_building_model_result(*building_operation, result);
    }
    if (std::holds_alternative<PictureTracksOperation>(operation)) {
        return validate_g2d_picture_tracks_result(operation, result);
    }
    if (const auto* follower_operation = std::get_if<FollowerModelTexturesOperation>(&operation)) {
        return validate_follower_model_textures_result(*follower_operation, result);
    }
    if (const auto* resdat_operation = std::get_if<G2dResdatFramesOperation>(&operation)) {
        return validate_g2d_resdat_frames_result(*resdat_operation, result);
    }
    if (std::holds_alternative<MonCatalogOperation>(operation)) {
        return validate_mon_catalog_result(std::get<MonCatalogOperation>(operation), result);
    }
    if (std::holds_alternative<MonLayoutOperation>(operation)) {
        return validate_mon_layout_result(std::get<MonLayoutOperation>(operation), result);
    }
    if (!std::holds_alternative<std::monostate>(result))
        return Result<std::monostate>::failure(invalid("emission result must be null"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_operation_result(const Operation& operation,
                                                 const OperationSelector& selector,
                                                 const OperationResult& result) {
    if (std::holds_alternative<FieldCellOperation>(operation)) {
        return validate_field_cell_selected_result(selector, result);
    }
    if (std::holds_alternative<MapDataOperation>(operation)) {
        return validate_map_data_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<AudioBankOperation>(operation)) {
        return validate_audio_bank_result(selector, result);
    }
    if (std::holds_alternative<ScriptMemberOperation>(operation)) {
        return validate_script_member_selected_result(selector, result);
    }
    if (std::holds_alternative<MonIconVisualOperation>(operation)) {
        return validate_mon_icon_visual_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<MonIndexedPortraitOperation>(operation)) {
        return validate_mon_indexed_portrait_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<MonPortraitVisualOperation>(operation)) {
        return validate_mon_portrait_visual_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<EmitBundle>(operation) &&
        !std::holds_alternative<std::monostate>(selector)) {
        return validate_operation_result(operation, result);
    }
    if (std::holds_alternative<BattleEffectOperation>(operation)) {
        return validate_battle_effect_result(std::get<BattleEffectOperation>(operation), selector,
                                             result);
    }
    if (std::holds_alternative<BattleSceneOperation>(operation)) {
        return validate_battle_scene_result(std::get<BattleSceneOperation>(operation), selector,
                                            result);
    }
    if (std::holds_alternative<MapOperation>(operation)) {
        return validate_map_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<MonPagePackOperation>(operation)) {
        return validate_mon_page_pack_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<MonCatalogOperation>(operation) ||
        std::holds_alternative<MonLayoutOperation>(operation)) {
        return validate_mon_catalog_layout_selected_result(operation, selector, result);
    }
    if (std::holds_alternative<FieldMessageBankOperation>(operation)) {
        return validate_message_bank_selected_result(selector, result);
    }
    if (!std::holds_alternative<std::monostate>(selector)) {
        return Result<std::monostate>::failure(
            invalid("operation selector does not match its family"));
    }
    return validate_operation_result(operation, result);
}

namespace {

bool source_ids_are_canonical(const std::vector<std::uint32_t>& ids) {
    return std::is_sorted(ids.begin(), ids.end()) &&
           std::adjacent_find(ids.begin(), ids.end()) == ids.end();
}

bool source_cell_less(const SourceCellSelector& left, const SourceCellSelector& right) {
    return left.matrix_member_id < right.matrix_member_id ||
           (left.matrix_member_id == right.matrix_member_id && left.index < right.index);
}

Result<std::monostate> validate_source_script_identity(const SourceInventory& inventory) {
    const bool has_script_identity = !inventory.script_generation_key.empty() ||
                                     !inventory.script_marker.empty() ||
                                     !inventory.script_member_schema.empty();
    const std::size_t script_marker_first = inventory.script_marker.find(':');
    const std::size_t script_marker_last = inventory.script_marker.rfind(':');
    if (has_script_identity &&
        (inventory.script_generation_key.size() != 40U || inventory.script_marker.empty() ||
         !std::all_of(inventory.script_generation_key.begin(),
                      inventory.script_generation_key.end(),
                      [](unsigned char value) {
                          return (value >= '0' && value <= '9') || (value >= 'a' && value <= 'f');
                      }) ||
         !inventory.script_marker.ends_with(":" + inventory.script_generation_key) ||
         script_marker_first == std::string::npos || script_marker_last == script_marker_first ||
         inventory.script_marker.substr(0U, script_marker_first) !=
             schema_ids::script_cache_format ||
         script_marker_last - script_marker_first - 1U != 40U ||
         !std::all_of(inventory.script_marker.begin() +
                          static_cast<std::ptrdiff_t>(script_marker_first + 1U),
                      inventory.script_marker.begin() +
                          static_cast<std::ptrdiff_t>(script_marker_last),
                      [](unsigned char value) {
                          return (value >= '0' && value <= '9') || (value >= 'a' && value <= 'f');
                      }) ||
         inventory.script_member_schema != schema_ids::script_member_schema))
        return Result<std::monostate>::failure(
            invalid("source inventory script identity is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_canonical_ids(const SourceInventory& inventory) {
    if (!source_ids_are_canonical(inventory.map_ids) ||
        !source_ids_are_canonical(inventory.message_bank_ids) ||
        !source_ids_are_canonical(inventory.map_data_ids) ||
        !source_ids_are_canonical(inventory.script_member_ids) ||
        !source_ids_are_canonical(inventory.skipped_script_member_ids) ||
        !source_ids_are_canonical(inventory.audio_bank_ids) ||
        !std::is_sorted(inventory.cells.begin(), inventory.cells.end(), source_cell_less) ||
        std::adjacent_find(inventory.cells.begin(), inventory.cells.end()) != inventory.cells.end())
        return Result<std::monostate>::failure(invalid("source inventory IDs are not canonical"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_cell_index(const SourceInventory& inventory) {
    std::optional<std::uint32_t> previous_matrix;
    for (const SourceCellMatrix& matrix : inventory.cell_index) {
        if ((previous_matrix && matrix.matrix_member_id <= *previous_matrix) || matrix.width == 0 ||
            matrix.height == 0 || matrix.width > 255 || matrix.height > 255 ||
            static_cast<std::uint64_t>(matrix.width) * matrix.height > 799 ||
            !std::is_sorted(matrix.cells.begin(), matrix.cells.end(),
                            [](const auto& left, const auto& right) {
                                return left.selector.index < right.selector.index;
                            }))
            return Result<std::monostate>::failure(
                invalid("source inventory cell index is not canonical"));
        std::optional<std::uint32_t> previous_cell;
        for (const SourceCellDescriptor& cell : matrix.cells) {
            if (cell.selector.matrix_member_id != matrix.matrix_member_id ||
                cell.selector.index >= static_cast<std::uint64_t>(matrix.width) * matrix.height ||
                (previous_cell && cell.selector.index <= *previous_cell) ||
                cell.x != cell.selector.index % matrix.width ||
                cell.z != cell.selector.index / matrix.width || cell.altitude > 255 ||
                cell.land_data_member_id == 0xffffU)
                return Result<std::monostate>::failure(
                    invalid("source inventory cell descriptor is invalid"));
            previous_cell = cell.selector.index;
        }
        if (!matrix.safari_variants.empty()) {
            constexpr std::uint32_t safari_matrix_member_id = 212U;
            constexpr std::uint32_t safari_area_type_count = 12U;
            constexpr std::uint32_t safari_first_land_member = 652U;
            const std::uint64_t base_count =
                static_cast<std::uint64_t>(matrix.width) * matrix.height;
            bool variants_valid = matrix.matrix_member_id == safari_matrix_member_id &&
                                  matrix.safari_variants.size() == 72U;
            std::optional<std::uint32_t> previous_variant;
            for (const SourceCellDescriptor& variant : matrix.safari_variants) {
                const bool shape_valid =
                    variant.selector.matrix_member_id == safari_matrix_member_id &&
                    variant.area_type && *variant.area_type < safari_area_type_count &&
                    variant.x >= 1U && variant.x <= 3U && variant.z >= 1U && variant.z <= 2U &&
                    !variant.headerless;
                const std::uint32_t slot = (variant.z - 1U) * 3U + (variant.x - 1U);
                variants_valid = variants_valid && shape_valid &&
                                 variant.selector.index ==
                                     base_count +
                                         static_cast<std::uint64_t>(slot) * safari_area_type_count +
                                         variant.area_type.value_or(0) &&
                                 variant.land_data_member_id ==
                                     safari_first_land_member + variant.area_type.value_or(0) &&
                                 (!previous_variant || variant.selector.index > *previous_variant);
                previous_variant = variant.selector.index;
            }
            if (!variants_valid)
                return Result<std::monostate>::failure(
                    invalid("source inventory safari variants are not canonical"));
        }
        previous_matrix = matrix.matrix_member_id;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_selected_cells(const SourceInventory& inventory) {
    std::vector<SourceCellSelector> indexed_cells;
    for (const SourceCellMatrix& matrix : inventory.cell_index) {
        for (const SourceCellDescriptor& cell : matrix.cells)
            indexed_cells.push_back(cell.selector);
    }
    std::sort(indexed_cells.begin(), indexed_cells.end(), source_cell_less);
    if (!std::all_of(inventory.cells.begin(), inventory.cells.end(), [&](const auto& cell) {
            return std::binary_search(indexed_cells.begin(), indexed_cells.end(), cell,
                                      source_cell_less);
        }))
        return Result<std::monostate>::failure(
            invalid("source inventory selected cell is absent from its index"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_script_members(const SourceInventory& inventory) {
    if (inventory.script_members.size() != inventory.script_member_ids.size())
        return Result<std::monostate>::failure(
            invalid("source inventory script member projection is incomplete"));
    std::set<std::string> resource_ids;
    for (std::size_t index = 0; index < inventory.script_members.size(); ++index) {
        const SourceScriptMember& member = inventory.script_members[index];
        if (member.member_id != inventory.script_member_ids[index] || member.resources.empty() ||
            (index != 0 && inventory.script_members[index - 1].member_id >= member.member_id))
            return Result<std::monostate>::failure(
                invalid("source inventory script members are not canonical"));
        for (std::size_t resource_index = 0; resource_index < member.resources.size();
             ++resource_index) {
            const SourceScriptResource& resource = member.resources[resource_index];
            if (resource.script_index != resource_index || resource.resource_id.empty() ||
                !resource_ids.insert(resource.resource_id).second)
                return Result<std::monostate>::failure(
                    invalid("source inventory script resources are not canonical"));
        }
    }
    if (std::any_of(inventory.skipped_script_member_ids.begin(),
                    inventory.skipped_script_member_ids.end(), [&](std::uint32_t member_id) {
                        return std::binary_search(inventory.script_member_ids.begin(),
                                                  inventory.script_member_ids.end(), member_id);
                    }))
        return Result<std::monostate>::failure(
            invalid("source inventory script member is both used and skipped"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_map_edges(const SourceInventory& inventory) {
    if (!std::is_sorted(
            inventory.map_cells.begin(), inventory.map_cells.end(),
            [](const auto& left, const auto& right) { return left.map_id < right.map_id; }) ||
        inventory.map_cells.size() != inventory.map_ids.size())
        return Result<std::monostate>::failure(
            invalid("source inventory map edges are not canonical"));
    std::optional<std::uint32_t> previous_map;
    for (std::size_t index = 0; index < inventory.map_cells.size(); ++index) {
        const SourceMapCells& map = inventory.map_cells[index];
        if ((previous_map && map.map_id <= *previous_map) ||
            map.map_id != inventory.map_ids[index] ||
            !std::binary_search(inventory.map_ids.begin(), inventory.map_ids.end(), map.map_id) ||
            !std::is_sorted(map.cells.begin(), map.cells.end(), source_cell_less) ||
            std::adjacent_find(map.cells.begin(), map.cells.end()) != map.cells.end() ||
            !std::all_of(map.cells.begin(), map.cells.end(), [&](const auto& cell) {
                return std::binary_search(inventory.cells.begin(), inventory.cells.end(), cell,
                                          source_cell_less);
            }))
            return Result<std::monostate>::failure(invalid("source inventory map edge is invalid"));
        previous_map = map.map_id;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_source_audio_and_exclusions(const SourceInventory& inventory) {
    const auto sequence_less = [](const SourceAudioSequence& left,
                                  const SourceAudioSequence& right) {
        return std::tie(left.sequence_id, left.symbol, left.bank_id) <
               std::tie(right.sequence_id, right.symbol, right.bank_id);
    };
    if (!std::is_sorted(inventory.audio_sequences.begin(), inventory.audio_sequences.end(),
                        sequence_less) ||
        !std::is_sorted(
            inventory.excluded_maps.begin(), inventory.excluded_maps.end(),
            [](const auto& left, const auto& right) { return left.map_id < right.map_id; }))
        return Result<std::monostate>::failure(
            invalid("source inventory records are not canonical"));
    std::map<std::uint32_t, std::uint32_t> banks_by_sequence;
    for (const SourceAudioSequence& sequence : inventory.audio_sequences) {
        if ((sequence.symbol && sequence.symbol->empty()) ||
            !std::binary_search(inventory.audio_bank_ids.begin(), inventory.audio_bank_ids.end(),
                                sequence.bank_id))
            return Result<std::monostate>::failure(
                invalid("source inventory audio binding is invalid"));
        const auto [entry, inserted] =
            banks_by_sequence.emplace(sequence.sequence_id, sequence.bank_id);
        if (!inserted && entry->second != sequence.bank_id)
            return Result<std::monostate>::failure(
                invalid("source inventory audio aliases disagree"));
    }
    std::optional<std::uint32_t> previous_excluded;
    for (const SourceExcludedMap& map : inventory.excluded_maps) {
        if ((previous_excluded && map.map_id <= *previous_excluded) || map.reason.empty() ||
            std::binary_search(inventory.map_ids.begin(), inventory.map_ids.end(), map.map_id))
            return Result<std::monostate>::failure(
                invalid("source inventory exclusion is invalid"));
        previous_excluded = map.map_id;
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::monostate> validate_source_inventory(const SourceInventory& inventory) {
    if (auto valid = validate_source_script_identity(inventory); !valid)
        return valid;
    if (auto valid = validate_source_canonical_ids(inventory); !valid)
        return valid;
    if (auto valid = validate_source_cell_index(inventory); !valid)
        return valid;
    if (auto valid = validate_source_selected_cells(inventory); !valid)
        return valid;
    if (auto valid = validate_source_script_members(inventory); !valid)
        return valid;
    if (auto valid = validate_source_map_edges(inventory); !valid)
        return valid;
    return validate_source_audio_and_exclusions(inventory);
}

Result<std::monostate> validate_field_cell_result(const FieldCellResult& cell) {
    if (cell.schema != schema_ids::field_cell_schema || cell.x > UINT32_MAX / 32U ||
        cell.z > UINT32_MAX / 32U || cell.origin.x != cell.x * 32U ||
        cell.origin.z != cell.z * 32U || !std::isfinite(cell.origin.y) ||
        cell.collision.width != 32 || cell.collision.height != 32 ||
        cell.terrain.schema != schema_ids::map_terrain_schema ||
        !std::isfinite(cell.calibration.model_extent_tiles_x) ||
        !std::isfinite(cell.calibration.model_extent_tiles_z) ||
        !std::isfinite(cell.calibration.pos_scale) || cell.calibration.model_extent_tiles_x <= 0 ||
        cell.calibration.model_extent_tiles_z <= 0 || cell.calibration.pos_scale <= 0 ||
        !valid_generated_file_path(cell.collision.file) ||
        !valid_generated_file_path(cell.terrain.file) ||
        cell.collision.file != "data/generated/field/cells/" +
                                   std::to_string(cell.matrix_member_id) + "/" +
                                   std::to_string(cell.index) + "/collision.g4collision" ||
        cell.terrain.file != "data/generated/field/cells/" + std::to_string(cell.matrix_member_id) +
                                 "/" + std::to_string(cell.index) + "/terrain.lua") {
        return Result<std::monostate>::failure(
            invalid("field-cell identity or artifact reference is invalid"));
    }
    for (const FieldCellBatch& batch : cell.batches) {
        if (!valid_generated_file_path(batch.geometry.file) ||
            batch.geometry.draw_index > INT32_MAX ||
            (batch.transform_mode && *batch.transform_mode != "billboard") ||
            (batch.base_transform && batch.base_transform->size() != 16) ||
            (batch.transform_mode.has_value() != batch.base_transform.has_value()) ||
            (batch.alpha_class != "opaque" && batch.alpha_class != "translucent" &&
             batch.alpha_class != "cutout" && batch.alpha_class != "wireframe" &&
             batch.alpha_class != "mixed") ||
            (batch.cull_mode != "back" && batch.cull_mode != "front" &&
             batch.cull_mode != "none") ||
            (batch.polygon_mode != "modulation" && batch.polygon_mode != "decal" &&
             batch.polygon_mode != "toon" && batch.polygon_mode != "shadow") ||
            batch.polygon_id > 63 || batch.polygon_alpha > 31 || batch.light_mask > 15 ||
            batch.translucent_depth_write || batch.depth_equal) {
            return Result<std::monostate>::failure(invalid("field-cell batch is invalid"));
        }
        if (batch.base_transform &&
            !std::all_of(batch.base_transform->begin(), batch.base_transform->end(),
                         [](double value) { return std::isfinite(value); })) {
            return Result<std::monostate>::failure(
                invalid("field-cell batch transform is invalid"));
        }
    }
    const auto valid_texture = [](const FieldCellTexture& texture) {
        if (const auto* file = std::get_if<std::string>(&texture))
            return !file->empty();
        const auto& reference = std::get<FieldCellTextureReference>(texture);
        return valid_generated_file_path(reference.file) && !reference.texture_name.empty();
    };
    for (const FieldCellMaterial& material : cell.materials) {
        // Untextured materials legitimately carry zero texture dimensions
        // (the Lua terrain-material check requires positive dims only for
        // textured materials).
        const bool dims_invalid =
            material.texture && (material.tex_width == 0U || material.tex_height == 0U);
        if (material.name.empty() || dims_invalid || material.tex_mtx_mode != 0U ||
            (material.texture && !valid_texture(*material.texture)))
            return Result<std::monostate>::failure(invalid("field-cell material is invalid"));
    }
    if (const auto* absent = std::get_if<bool>(&cell.terrain_animations.texture_srt);
        absent != nullptr && *absent)
        return Result<std::monostate>::failure(
            invalid("field-cell texture SRT absence must be false"));
    for (const FieldCellBuildingInstance& building : cell.building_instances) {
        if (building.model_key.empty() || building.transform.size() != 16 ||
            !std::all_of(building.transform.begin(), building.transform.end(),
                         [](double value) { return std::isfinite(value); })) {
            return Result<std::monostate>::failure(
                invalid("field-cell building instance is invalid"));
        }
    }
    for (const auto& [member_id, model_key] : cell.model_key_of) {
        static_cast<void>(member_id);
        if (model_key.empty())
            return Result<std::monostate>::failure(invalid("field-cell model key is empty"));
    }
    for (const FieldCellBuildingInstance& building : cell.building_instances) {
        const bool found = std::any_of(
            cell.model_key_of.begin(), cell.model_key_of.end(),
            [&building](const auto& model) { return model.second == building.model_key; });
        if (!found)
            return Result<std::monostate>::failure(
                invalid("field-cell building model is undeclared"));
    }
    return Result<std::monostate>::success();
}

template <typename T> inline constexpr bool always_false_v = false;

// Overload-set dispatch over the closed result variant: a result
// alternative without an overload below is a compile error, not a
// silent fallthrough. Alternatives with no path contract succeed,
// matching the previous field-cell fallthrough for non-cell results.
struct ResultPathValidator final {
    const OperationResult& result;
    const std::vector<std::string>& output_paths;

    template <typename T> Result<std::monostate> operator()(const T&) const {
        static_assert(always_false_v<T>, "result alternative needs a path validator");
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const std::monostate&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const SourceInventory&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const FieldCellResult&) const {
        return validate_field_cell_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const AudioCatalogResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const MonCatalogResult&) const {
        return validate_mon_catalog_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const MonLayoutResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const MonIconVisualResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const MonPortraitVisualResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const MonIndexedPortraitResult&) const {
        return validate_mon_indexed_portrait_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const MonFootprintAtlasResult&) const {
        return validate_mon_footprint_atlas_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const MonPagePackResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const AudioSummaryResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const ScriptMemberResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const ScriptSummaryResult&) const {
        return validate_script_summary_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const BundleDefinitionResult&) const {
        if (output_paths.empty())
            return Result<std::monostate>::failure(
                invalid("bundle definition output paths are invalid"));
        std::set<std::string> seen;
        for (const std::string& path : output_paths) {
            if (!valid_generated_file_path(path) || !seen.insert(path).second)
                return Result<std::monostate>::failure(
                    invalid("bundle definition output paths are invalid"));
        }
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const RasterComposeResult&) const {
        return validate_raster_compose_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const RasterMetricsResult&) const {
        return validate_raster_metrics_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dCellResult&) const {
        return validate_g2d_cell_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dCellBankResult&) const {
        return validate_g2d_cell_bank_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dArchiveScanResult&) const {
        return validate_g2d_archive_scan_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dTilesResult&) const {
        return validate_g2d_tiles_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dAnimationResult&) const {
        return validate_g2d_animation_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dPaletteResult&) const {
        return validate_g2d_palette_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const MessageEntriesResult&) const {
        return validate_message_entries_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const SourceFactsResult&) const {
        return validate_source_facts_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dAnimationMetadataResult&) const {
        return validate_g2d_animation_metadata_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dAnimationBankResult&) const {
        return validate_g2d_animation_bank_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const PhonebookResult&) const {
        return validate_phonebook_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const ResdatValidateResult&) const {
        return validate_g2d_resdat_validate_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const RasterPackResult&) const {
        return validate_raster_pack_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const ResdatFramesResult&) const {
        return validate_g2d_resdat_frames_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G3dModelResult&) const {
        return validate_g3d_model_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const PatternModelResult&) const {
        return validate_pattern_model_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const BuildingModelResult&) const {
        return validate_building_model_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const RasterIndexedHighlightsResult&) const {
        return validate_raster_indexed_highlights_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const SplParticlesResult& spl_result) const {
        const std::set<std::string> expected(spl_result.texture_paths.begin(),
                                             spl_result.texture_paths.end());
        const std::set<std::string> actual(output_paths.begin(), output_paths.end());
        return output_paths.size() == expected.size() && actual == expected
                   ? Result<std::monostate>::success()
                   : Result<std::monostate>::failure(
                         invalid("SPL particle output paths are invalid"));
    }
    Result<std::monostate> operator()(const PokemonCareCatalogResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const FollowerInteractionsCatalogResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const FieldActorVisualsResult&) const {
        return validate_field_actor_visuals_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const FieldActorLoaderVisualsResult&) const {
        return validate_field_actor_loader_visuals_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dScreenResult&) const {
        return validate_g2d_screen_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dScreenRendersResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const OverlayWordsResult&) const {
        return validate_overlay_words_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const FieldFontResult&) const {
        return validate_field_font_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const PictureTracksResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const PokedexResult&) const {
        return validate_pokedex_data_result_paths(result, output_paths);
    }
    Result<std::monostate> operator()(const G2dCatalogResourcesResult&) const {
        return Result<std::monostate>::success();
    }
    Result<std::monostate> operator()(const BattleSceneResult& typed) const {
        return validate_battle_scene_result_paths(typed, output_paths);
    }
    Result<std::monostate> operator()(const BattleEffectResult& typed) const {
        return validate_battle_effect_result_paths(typed, output_paths);
    }
    Result<std::monostate> operator()(const FollowerModelTexturesResult&) const {
        return validate_follower_model_textures_result_paths(result, output_paths);
    }
};

Result<std::monostate>
validate_operation_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths) {
    return std::visit(ResultPathValidator{result, output_paths}, result);
}

// Overload-set dispatch over the closed operation variant: an
// alternative without an arm below is a compile error, not a silent
// fallthrough to the emit.bytes tail.
template <typename T>
inline constexpr bool operation_executor_first_group_v =
    std::is_same_v<T, RasterComposeOperation> || std::is_same_v<T, RasterMetricsOperation> ||
    std::is_same_v<T, RasterIndexedHighlightsOperation> || std::is_same_v<T, RasterPackOperation> ||
    std::is_same_v<T, G3dModelOperation> || std::is_same_v<T, PatternModelOperation> ||
    std::is_same_v<T, BuildingModelOperation> || std::is_same_v<T, G2dCellOperation> ||
    std::is_same_v<T, G2dCellBankOperation> || std::is_same_v<T, G2dArchiveScanOperation> ||
    std::is_same_v<T, G2dTilesOperation> || std::is_same_v<T, G2dColumnFramesOperation> ||
    std::is_same_v<T, G2dAnimationOperation> || std::is_same_v<T, G2dAnimationMetadataOperation> ||
    std::is_same_v<T, G2dResdatFramesOperation> || std::is_same_v<T, G2dPaletteOperation> ||
    std::is_same_v<T, MessageEntriesOperation> || std::is_same_v<T, SourceFactsOperation> ||
    std::is_same_v<T, OverlayWordsOperation> || std::is_same_v<T, FollowerModelTexturesOperation> ||
    std::is_same_v<T, PictureTracksOperation> || std::is_same_v<T, PhonebookOperation> ||
    std::is_same_v<T, ResdatValidateOperation> || std::is_same_v<T, MonCatalogOperation> ||
    std::is_same_v<T, MonLayoutOperation> || std::is_same_v<T, MonIconVisualOperation> ||
    std::is_same_v<T, MonPortraitVisualOperation> ||
    std::is_same_v<T, MonIndexedPortraitOperation> ||
    std::is_same_v<T, MonFootprintAtlasOperation> || std::is_same_v<T, MonPagePackOperation>;

struct OperationExecutor final {
    const Operation& operation_;
    const JobRef& job_;
    std::vector<JobRef>& depends_;
    const rom::SourceOwner& source_owner_;
    std::vector<DependencyArtifact>& dependency_artifacts_;
    const std::shared_ptr<storage::ByteAccounting>& accounting_;
    const OperationSelector& selector_;
    std::string_view producer_fingerprint_;
    std::string_view version_id_;
    const BundleFinalize* finalize_;
    const std::shared_ptr<const std::atomic<bool>>& cancelled_;

    [[nodiscard]] OperationExecutionContext context() {
        return OperationExecutionContext{operation_,
                                         job_,
                                         std::move(depends_),
                                         source_owner_,
                                         std::move(dependency_artifacts_),
                                         accounting_,
                                         selector_,
                                         producer_fingerprint_,
                                         version_id_,
                                         finalize_,
                                         cancelled_};
    }

    [[nodiscard]] Result<PreparedArtifact> pack_single(storage::ImmutableBuffer logical,
                                                       std::string path) {
        auto packed = storage::StoredBlob::pack(std::move(logical), accounting_);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        std::vector<PreparedOutput> outputs;
        outputs.push_back(PreparedOutput{std::move(path), std::move(packed).value()});
        return Result<PreparedArtifact>::success(
            PreparedArtifact{job_, std::move(depends_), std::move(outputs), OperationResult{}});
    }

    [[nodiscard]] Result<PreparedArtifact> operator()(const EmitBundle& bundle_config) {
        if (finalize_ == nullptr)
            return Result<PreparedArtifact>::failure(
                invalid("emit.bundle requires a finalized job definition"));
        const auto valid_bytes_record = [](const BundleRecord& record) {
            if (record.bytes == nullptr || record.bytes->size() > 4096U)
                return false;
            return std::all_of(record.bytes->bytes().begin(), record.bytes->bytes().end(),
                               [](std::byte value) {
                                   const auto character = static_cast<unsigned char>(value);
                                   return character >= 0x20U && character <= 0x7eU;
                               });
        };
        std::map<std::string, std::string> path_by_role;
        for (const BundleOutput& output : bundle_config.outputs) {
            if (output.id_binding) {
                auto stem = bundle_id_stem(selector_);
                if (!stem)
                    return Result<PreparedArtifact>::failure(stem.error());
                path_by_role.emplace(output.role, output.id_binding->directory +
                                                      std::move(stem).value() +
                                                      output.id_binding->suffix);
            } else {
                path_by_role.emplace(output.role, output.path);
            }
        }
        std::set<std::string> seen_roles;
        for (const BundleRecord& record : finalize_->records) {
            if (!path_by_role.contains(record.role) || !seen_roles.insert(record.role).second ||
                (record.bytes_kind && !valid_bytes_record(record)))
                return Result<PreparedArtifact>::failure(
                    invalid("emit.bundle records do not match the frozen output roles"));
        }
        if (seen_roles.size() != path_by_role.size())
            return Result<PreparedArtifact>::failure(
                invalid("emit.bundle records do not match the frozen output roles"));
        std::vector<PreparedOutput> outputs;
        outputs.reserve(finalize_->records.size());
        for (const BundleRecord& record : finalize_->records) {
            storage::ImmutableBuffer logical;
            if (record.bytes_kind) {
                logical = record.bytes;
            } else {
                auto encoded = codec::encode_lua_data(record.literal);
                if (!encoded)
                    return Result<PreparedArtifact>::failure(encoded.error());
                auto generated = make_buffer(encoded.value(), accounting_);
                if (!generated)
                    return Result<PreparedArtifact>::failure(generated.error());
                logical = std::move(generated).value();
            }
            auto blob = storage::StoredBlob::pack(std::move(logical), accounting_);
            if (!blob)
                return Result<PreparedArtifact>::failure(blob.error());
            outputs.push_back({path_by_role.at(record.role), std::move(blob).value()});
        }
        OperationResult bundle_result{
            BundleDefinitionResult{bundle_definition_digest(depends_, *finalize_)}};
        auto valid_result = validate_operation_result(operation_, bundle_result);
        if (!valid_result)
            return Result<PreparedArtifact>::failure(valid_result.error());
        return Result<PreparedArtifact>::success(PreparedArtifact{
            job_, std::move(depends_), std::move(outputs), std::move(bundle_result)});
    }

    [[nodiscard]] Result<PreparedArtifact> operator()(const SplParticlesOperation& spl_operation) {
        auto member = resolve_raster_source(spl_operation.source, source_owner_, accounting_);
        if (!member)
            return Result<PreparedArtifact>::failure(member.error());
        auto decoded_spl = nitro::spl::decode(member.value()->bytes());
        if (!decoded_spl)
            return Result<PreparedArtifact>::failure(decoded_spl.error());
        const std::uint32_t emitter_count = spl_operation.emitter_count.value_or(
            static_cast<std::uint32_t>(decoded_spl.value().emitters.size()));
        const auto texture_path = [textures = &spl_operation.textures](std::uint32_t texture_id) {
            return textures->directory +
                   zero_padded(texture_id + textures->id_base, textures->min_digits) +
                   textures->suffix;
        };
        auto compiled =
            spl_operation.embed_pixels
                ? particle::compile_embedded(member.value()->bytes())
                : (spl_operation.staged_shape
                       ? particle::compile_staged(member.value()->bytes(), emitter_count,
                                                  texture_path)
                       : particle::compile(member.value()->bytes(), emitter_count, texture_path));
        if (!compiled)
            return Result<PreparedArtifact>::failure(compiled.error());
        SplParticlesResult spl_result;
        spl_result.emitters = std::move(compiled.value().emitters);
        spl_result.textures = std::move(compiled.value().textures);
        std::vector<PreparedOutput> outputs;
        for (auto& [path, bytes] : compiled.value().files) {
            auto buffer = make_buffer(bytes, accounting_);
            if (!buffer)
                return Result<PreparedArtifact>::failure(buffer.error());
            auto blob = storage::StoredBlob::pack(std::move(buffer).value(), accounting_);
            if (!blob)
                return Result<PreparedArtifact>::failure(blob.error());
            spl_result.texture_sha1s.push_back(
                codec::sha1_hex(std::as_bytes(std::span<const char>(bytes.data(), bytes.size()))));
            spl_result.texture_paths.push_back(path);
            outputs.push_back(PreparedOutput{path, std::move(blob).value()});
        }
        OperationResult result{std::move(spl_result)};
        auto valid_result = validate_operation_result(operation_, result);
        if (!valid_result)
            return Result<PreparedArtifact>::failure(valid_result.error());
        std::vector<std::string> paths;
        paths.reserve(outputs.size());
        for (const PreparedOutput& output : outputs)
            paths.push_back(output.path);
        auto valid_paths = validate_operation_result_paths(result, paths);
        if (!valid_paths)
            return Result<PreparedArtifact>::failure(valid_paths.error());
        return Result<PreparedArtifact>::success(
            PreparedArtifact{job_, std::move(depends_), std::move(outputs), std::move(result)});
    }

    [[nodiscard]] Result<PreparedArtifact> operator()(const EmitBytes& emit) {
        if (!emit.bytes)
            return Result<PreparedArtifact>::failure(invalid("emit.bytes owner is empty"));
        return pack_single(emit.bytes, emit.output.path);
    }

    [[nodiscard]] Result<PreparedArtifact> operator()(const EmitLuaData& lua_data) {
        auto source = codec::encode_lua_data(lua_data.value);
        if (!source)
            return Result<PreparedArtifact>::failure(source.error());
        auto generated = make_buffer(source.value(), accounting_);
        if (!generated)
            return Result<PreparedArtifact>::failure(generated.error());
        return pack_single(std::move(generated).value(), lua_data.output.path);
    }

    template <typename T>
    [[nodiscard]] std::optional<Result<PreparedArtifact>>
    dispatch_operation_first_group(const T& configuration) {
        using U = std::decay_t<T>;
        if constexpr (std::is_same_v<U, RasterComposeOperation>) {
            return execute_raster_compose(configuration, context());
        } else if constexpr (std::is_same_v<U, RasterMetricsOperation>) {
            return execute_raster_metrics(configuration, context());
        } else if constexpr (std::is_same_v<U, RasterIndexedHighlightsOperation>) {
            return execute_raster_indexed_highlights(configuration, context());
        } else if constexpr (std::is_same_v<U, RasterPackOperation>) {
            return execute_raster_pack(configuration, context());
        } else if constexpr (std::is_same_v<U, G3dModelOperation>) {
            return execute_g3d_model(configuration, context());
        } else if constexpr (std::is_same_v<U, PatternModelOperation>) {
            return execute_pattern_model(configuration, context());
        } else if constexpr (std::is_same_v<U, BuildingModelOperation>) {
            return execute_building_model(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dCellOperation>) {
            return execute_g2d_cell(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dCellBankOperation>) {
            return execute_g2d_cell_bank(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dArchiveScanOperation>) {
            return execute_g2d_archive_scan(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dTilesOperation>) {
            return execute_g2d_tiles(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dColumnFramesOperation>) {
            return execute_g2d_column_frames(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dAnimationOperation>) {
            return execute_g2d_animation(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dAnimationMetadataOperation>) {
            return execute_g2d_animation_metadata(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dResdatFramesOperation>) {
            return execute_g2d_resdat_frames(configuration, context());
        } else if constexpr (std::is_same_v<U, G2dPaletteOperation>) {
            return execute_g2d_palette(configuration, context());
        } else if constexpr (std::is_same_v<U, MessageEntriesOperation>) {
            return execute_message_entries(configuration, context());
        } else if constexpr (std::is_same_v<U, SourceFactsOperation>) {
            return execute_source_facts(configuration, context());
        } else if constexpr (std::is_same_v<U, OverlayWordsOperation>) {
            return execute_overlay_words(configuration, context());
        } else if constexpr (std::is_same_v<U, FollowerModelTexturesOperation>) {
            return execute_follower_model_textures(configuration, context());
        } else if constexpr (std::is_same_v<U, PictureTracksOperation>) {
            return execute_g2d_picture_tracks(configuration, context());
        } else if constexpr (std::is_same_v<U, PhonebookOperation>) {
            return execute_phonebook(configuration, context());
        } else if constexpr (std::is_same_v<U, ResdatValidateOperation>) {
            return execute_g2d_resdat_validate(configuration, context());
        } else if constexpr (std::is_same_v<U, MonCatalogOperation>) {
            return execute_mon_catalog(configuration, context());
        } else if constexpr (std::is_same_v<U, MonLayoutOperation>) {
            return execute_mon_layout(configuration, context());
        } else if constexpr (std::is_same_v<U, MonIconVisualOperation>) {
            return execute_mon_icon_visual(configuration, context());
        } else if constexpr (std::is_same_v<U, MonPortraitVisualOperation>) {
            return execute_mon_portrait_visual(configuration, context());
        } else if constexpr (std::is_same_v<U, MonIndexedPortraitOperation>) {
            return execute_mon_indexed_portrait(configuration, context());
        } else if constexpr (std::is_same_v<U, MonFootprintAtlasOperation>) {
            return execute_mon_footprint_atlas(configuration, context());
        } else if constexpr (std::is_same_v<U, MonPagePackOperation>) {
            return execute_mon_page_pack(configuration, context());
        } else {
            static_assert(!operation_executor_first_group_v<U>,
                          "first-group dispatch fell through for a first-group operation");
            return std::nullopt;
        }
    }

    template <typename T>
    [[nodiscard]] Result<PreparedArtifact> dispatch_operation_second_group(const T& configuration) {
        using U = std::decay_t<T>;
        if constexpr (!operation_executor_first_group_v<U>) {
            if constexpr (std::is_same_v<U, FieldCellIndexOperation>) {
                return execute_field_cell_index(configuration, context());
            } else if constexpr (std::is_same_v<U, WorldCatalogOperation>) {
                return execute_world_catalog(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldFontOperation>) {
                return execute_field_font(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldMessageBankOperation>) {
                return execute_message_bank(configuration, context());
            } else if constexpr (std::is_same_v<U, AudioCatalogOperation>) {
                return execute_audio_catalog(configuration, context());
            } else if constexpr (std::is_same_v<U, EasyChatDataOperation>) {
                return execute_easy_chat_data(configuration, context());
            } else if constexpr (std::is_same_v<U, PokedexDataOperation>) {
                return execute_pokedex_data(configuration, context());
            } else if constexpr (std::is_same_v<U, ItemsOperation>) {
                return execute_items(configuration, context());
            } else if constexpr (std::is_same_v<U, PokemonCareOperation>) {
                return execute_pokemon_care(configuration, context());
            } else if constexpr (std::is_same_v<U, FollowerInteractionsOperation>) {
                return execute_follower_interactions(configuration, context());
            } else if constexpr (std::is_same_v<U, BattleEffectOperation>) {
                return execute_battle_effect(configuration, context());
            } else if constexpr (std::is_same_v<U, BattleSceneOperation>) {
                return execute_battle_scene(configuration, context());
            } else if constexpr (std::is_same_v<U, G2dCatalogResourceOperation>) {
                return execute_g2d_catalog_resource(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldActorVisualsOperation>) {
                return execute_field_actor_visuals(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldActorLoaderVisualsOperation>) {
                return execute_field_actor_loader_visuals(configuration, context());
            } else if constexpr (std::is_same_v<U, EncountersOperation>) {
                return execute_encounters(configuration, context());
            } else if constexpr (std::is_same_v<U, BattleDataOperation>) {
                return execute_battle_data(configuration, context());
            } else if constexpr (std::is_same_v<U, TrainersOperation>) {
                return execute_trainers(configuration, context());
            } else if constexpr (std::is_same_v<U, AudioSummaryOperation>) {
                return execute_audio_summary(configuration, context());
            } else if constexpr (std::is_same_v<U, ScriptMemberOperation>) {
                return execute_script_member(configuration, context());
            } else if constexpr (std::is_same_v<U, ScriptSummaryOperation>) {
                return execute_script_summary(configuration, context());
            } else if constexpr (std::is_same_v<U, AudioBankOperation>) {
                return execute_audio_bank(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldCameraOperation>) {
                return execute_field_camera(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldEmotesOperation>) {
                return execute_field_emotes(configuration, context());
            } else if constexpr (std::is_same_v<U, MapDataOperation>) {
                return execute_map_data(configuration, context());
            } else if constexpr (std::is_same_v<U, FieldCellOperation>) {
                return execute_field_cell(configuration, context());
            } else if constexpr (std::is_same_v<U, MapOperation>) {
                return execute_map(configuration, context());
            } else if constexpr (std::is_same_v<U, SourcePlan>) {
                return execute_source_plan(configuration, context());
            } else if constexpr (std::is_same_v<U, G2dTileGrid>) {
                return execute_g2d_tile_grid(configuration, context());
            } else if constexpr (std::is_same_v<U, G2dScreen>) {
                return execute_g2d_screen(configuration, context());
            } else {
                static_assert(always_false_v<U>, "operation alternative needs an execution arm");
                return Result<PreparedArtifact>::failure(invalid("operation has no execution arm"));
            }
        }
        return Result<PreparedArtifact>::failure(invalid("operation has no execution arm"));
    }

    template <typename T>
    [[nodiscard]] Result<PreparedArtifact> operator()(const T& configuration) {
        if (auto dispatched = dispatch_operation_first_group(configuration); dispatched)
            return *dispatched;
        return dispatch_operation_second_group(configuration);
    }
};

Result<PreparedArtifact> execute_operation(
    const Operation& operation, const JobRef& job, std::vector<JobRef> depends,
    const rom::SourceOwner& source_owner, std::vector<DependencyArtifact> dependency_artifacts,
    const std::shared_ptr<storage::ByteAccounting>& accounting, const OperationSelector& selector,
    std::string_view producer_fingerprint, std::string_view version_id,
    const BundleFinalize* finalize, const std::shared_ptr<const std::atomic<bool>>& cancelled) {
    if (cancelled != nullptr && cancelled->load(std::memory_order_acquire))
        return Result<PreparedArtifact>::failure(
            Error{ErrorCode::cancelled, "production job was cancelled"});
    auto dependencies_valid = validate_dependency_artifacts(depends, dependency_artifacts);
    if (!dependencies_valid)
        return Result<PreparedArtifact>::failure(dependencies_valid.error());
    auto artifact = std::visit(
        OperationExecutor{operation, job, depends, source_owner, dependency_artifacts, accounting,
                          selector, producer_fingerprint, version_id, finalize, cancelled},
        operation);
    if (!artifact)
        return artifact;
    // Every result is validated once here, at the single execution
    // owner, so an executor/validator disagreement fails the job
    // visibly instead of being dropped silently on snapshot restore.
    auto result_valid = validate_operation_result(operation, selector, artifact.value().result);
    if (!result_valid)
        return Result<PreparedArtifact>::failure(result_valid.error());
    return artifact;
}

} // namespace portemon::runtime::producer
