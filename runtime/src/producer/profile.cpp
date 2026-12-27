// Strict profile admission and canonical generation identity.
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/ui/g2d_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/runtime_identity.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cassert>
#include <set>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {
using namespace operation_detail;
namespace {

bool lowercase_hex(std::string_view value) noexcept {
    for (const char character : value) {
        if (!((character >= '0' && character <= '9') || (character >= 'a' && character <= 'f'))) {
            return false;
        }
    }
    return true;
}

Result<GenerationIdentity> invalid_profile(const char* context) {
    return Result<GenerationIdentity>::failure(Error{ErrorCode::invalid_input, context});
}

struct NativeDefinitionField {
    std::string_view domain;
    std::string_view field;
    std::string_view value;
};

constexpr std::array<NativeDefinitionField, 36> k_native_definition_fields = {{
    {"map", "cacheFormat", schema_ids::map_cache_format},
    {"map", "sceneSchema", schema_ids::map_scene_schema},
    {"map", "terrainSchema", schema_ids::map_terrain_schema},
    {"model", "schema", schema_ids::model_schema},
    {"world", "schema", schema_ids::world_schema},
    {"fieldCells", "cacheFormat", schema_ids::field_cell_cache_format},
    {"fieldCells", "indexSchema", schema_ids::field_cell_index_schema},
    {"fieldCells", "cellSchema", schema_ids::field_cell_schema},
    {"fieldCamera", "cacheFormat", schema_ids::field_camera_cache_format},
    {"fieldCamera", "schema", schema_ids::field_camera_schema},
    {"fieldMapData", "cacheFormat", schema_ids::field_map_cache_format},
    {"fieldMapData", "fieldSchema", schema_ids::field_map_schema},
    {"scripts", "cacheFormat", schema_ids::script_cache_format},
    {"scripts", "indexSchema", schema_ids::script_index_schema},
    {"scripts", "memberSchema", schema_ids::script_member_schema},
    {"fieldWeather", "cacheFormat", schema_ids::field_weather_cache_format},
    {"fieldWeather", "schema", schema_ids::field_weather_schema},
    {"fieldEmotes", "cacheFormat", schema_ids::field_emotes_cache_format},
    {"fieldEmotes", "schema", schema_ids::field_emote_schema},
    {"mons", "cacheFormat", schema_ids::mon_cache_format},
    {"mons", "catalogSchema", schema_ids::mon_catalog_schema},
    {"mons", "iconManifestSchema", schema_ids::mon_icon_manifest_schema},
    {"mons", "portraitManifestSchema", schema_ids::mon_portrait_manifest_schema},
    {"battleData", "cacheFormat", schema_ids::battle_data_cache_format},
    {"battleData", "schema", schema_ids::battle_data_schema},
    {"trainerCatalog", "cacheFormat", schema_ids::trainer_catalog_cache_format},
    {"trainerCatalog", "schema", schema_ids::trainer_catalog_schema},
    {"encounterCatalog", "cacheFormat", schema_ids::encounter_catalog_cache_format},
    {"encounterCatalog", "schema", schema_ids::encounter_catalog_schema},
    {"items", "catalogSchema", schema_ids::item_catalog_schema},
    {"pokemonCare", "catalogSchema", schema_ids::pokemon_care_catalog_schema},
    {"audio", "cacheFormat", schema_ids::audio_cache_format},
    {"audio", "indexSchema", schema_ids::audio_index_schema},
    {"audio", "sequenceSchema", schema_ids::audio_sequence_schema},
    {"audio", "bankSchema", schema_ids::audio_bank_schema},
    {"audio", "sampleSchema", schema_ids::audio_sample_schema},
}};

bool valid_native_definitions(const LiteralValue::Table& definitions) {
    std::array<bool, k_native_definition_fields.size()> matched{};
    std::size_t matched_count = 0;
    for (const LiteralEntry& domain_entry : definitions.entries) {
        const auto* domain = std::get_if<std::string>(&domain_entry.key.value);
        const auto* domain_table = std::get_if<LiteralValue::TableOwner>(&domain_entry.value.value);
        if (domain == nullptr || domain_table == nullptr || *domain_table == nullptr) {
            return false;
        }
        std::size_t domain_fields = 0;
        for (const LiteralEntry& field_entry : (*domain_table)->entries) {
            const auto* field = std::get_if<std::string>(&field_entry.key.value);
            const auto* value = std::get_if<std::string>(&field_entry.value.value);
            if (field == nullptr || value == nullptr) {
                return false;
            }
            bool found = false;
            for (std::size_t index = 0; index < k_native_definition_fields.size(); ++index) {
                const NativeDefinitionField& expected = k_native_definition_fields[index];
                if (expected.domain == *domain && expected.field == *field) {
                    if (matched[index] || expected.value != *value) {
                        return false;
                    }
                    matched[index] = true;
                    ++matched_count;
                    found = true;
                    break;
                }
            }
            if (!found) {
                return false;
            }
            ++domain_fields;
        }
        std::size_t expected_fields = 0;
        for (const NativeDefinitionField& expected : k_native_definition_fields) {
            if (expected.domain == *domain) {
                ++expected_fields;
            }
        }
        if (domain_fields != expected_fields) {
            return false;
        }
    }
    std::size_t expected_domains = 0;
    for (std::size_t index = 0; index < k_native_definition_fields.size(); ++index) {
        if (index == 0 || k_native_definition_fields[index].domain !=
                              k_native_definition_fields[index - 1].domain) {
            ++expected_domains;
        }
    }
    return matched_count == k_native_definition_fields.size() &&
           definitions.entries.size() == expected_domains;
}

Result<std::monostate> invalid_header(const char* context) {
    return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
}

Result<std::monostate> validate_profile_header(const Profile& profile) {
    if (profile.version_id.empty() || profile.version_id.find('/') != std::string::npos ||
        profile.version_id.find('\\') != std::string::npos) {
        return invalid_header("profile versionId is invalid");
    }
    if (profile.rom_sha1.size() != 40 || !lowercase_hex(profile.rom_sha1)) {
        return invalid_header("profile romSha1 must be lowercase SHA-1 hex");
    }
    if (profile.lua_digest.size() != 65 || profile.lua_digest.front() != 'd' ||
        !lowercase_hex(std::string_view(profile.lua_digest).substr(1))) {
        return invalid_header("profile luaDigest must be d-prefixed lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest.size() != 64 ||
        !lowercase_hex(profile.asset_contract.source_digest)) {
        return invalid_header("profile asset contract sourceDigest must be lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest != portemon::runtime::asset_contract_source_digest())
        return invalid_header("profile asset contract sourceDigest does not match this runtime");
    if (profile.asset_contract.revision == 0 || profile.asset_contract.script_api == 0) {
        return invalid_header("profile asset contract versions must be positive");
    }
    const auto* definitions =
        std::get_if<LiteralValue::TableOwner>(&profile.asset_contract.definitions.value);
    if (definitions == nullptr || *definitions == nullptr) {
        return invalid_header("profile asset contract definitions must be a table");
    }
    if (!valid_native_definitions(**definitions)) {
        return invalid_header(
            "profile asset contract definitions do not match the native contract");
    }
    return Result<std::monostate>::success();
}

bool valid_g2d_animation_undigested(const G2dAnimationOperation& configuration) {
    std::vector<std::uint32_t> sorted_ids = configuration.frame_ids;
    std::sort(sorted_ids.begin(), sorted_ids.end());
    std::vector<std::uint32_t> sorted_sequences;
    sorted_sequences.reserve(configuration.sequence_palettes.size());
    for (const G2dAnimationSequencePalette& selection : configuration.sequence_palettes)
        sorted_sequences.push_back(selection.sequence_id);
    std::sort(sorted_sequences.begin(), sorted_sequences.end());
    const bool palettes_valid =
        configuration.sequence_palettes.size() <= 4096U &&
        std::adjacent_find(sorted_sequences.begin(), sorted_sequences.end()) ==
            sorted_sequences.end() &&
        std::all_of(configuration.sequence_palettes.begin(), configuration.sequence_palettes.end(),
                    [](const G2dAnimationSequencePalette& selection) {
                        return !selection.palette_override || *selection.palette_override <= 15U;
                    });
    const bool bank_valid =
        configuration.all_sequences
            ? (!configuration.palette_override && configuration.frame_ids.empty() &&
               configuration.frames_output.file.empty() &&
               (configuration.frames_stem ? configuration.frames_sequence_separator.empty()
                                          : !configuration.frames_sequence_separator.empty()) &&
               configuration.frames_sequence_min_digits <= 10U &&
               configuration.frames_sequence_id_base <= 4096U &&
               (!configuration.default_sequence_palette_override ||
                *configuration.default_sequence_palette_override <= 15U) &&
               palettes_valid)
            : (configuration.sequence_palettes.empty() &&
               configuration.frames_sequence_separator.empty() && !configuration.frames_stem &&
               !configuration.default_sequence_palette_override);
    const bool source_index_valid =
        !configuration.source_index ||
        (!configuration.palette_dim && configuration.source_index->palette_base <= 223U &&
         !configuration.source_index->first_slots.empty() &&
         configuration.source_index->first_slots.size() <= 16U &&
         std::all_of(configuration.source_index->first_slots.begin(),
                     configuration.source_index->first_slots.end(),
                     [](std::uint32_t slot) { return slot <= 223U; }) &&
         [&] {
             std::vector<std::uint32_t> slots = configuration.source_index->first_slots;
             std::sort(slots.begin(), slots.end());
             return std::adjacent_find(slots.begin(), slots.end()) == slots.end();
         }() &&
         valid_output_path(configuration.source_index->directory +
                           (configuration.all_sequences ? "0-frame-0-slot-0" : "0-slot-0") +
                           configuration.source_index->suffix));
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) && valid_raster_source(configuration.cells) &&
           valid_raster_source(configuration.animation) &&
           (!configuration.palette_override || *configuration.palette_override <= 15U) &&
           (!configuration.mapping || *configuration.mapping <= 3U) &&
           configuration.frame_ids.size() <= 4096U &&
           std::adjacent_find(sorted_ids.begin(), sorted_ids.end()) == sorted_ids.end() &&
           valid_palette_dim(configuration.palette_dim) && bank_valid && source_index_valid &&
           (configuration.sha1_frames_output.has_value() ||
            configuration.pixels_frames_output.has_value() ||
            configuration.atlas_output.has_value() ||
            (configuration.frames_output.file.empty()
                 ? valid_output_path(configuration.frames_output.directory + "0" +
                                     configuration.frames_output.suffix)
                 : configuration.frame_ids.size() == 1U &&
                       valid_output_path(configuration.frames_output.file))) &&
           (!configuration.sha1_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             valid_sha1_file_output(*configuration.sha1_frames_output))) &&
           (!configuration.pixels_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             valid_pixels_file_output(*configuration.pixels_frames_output))) &&
           (!configuration.atlas_output ||
            (!configuration.all_sequences && !configuration.source_index &&
             configuration.frames_output.directory.empty() &&
             configuration.frames_output.suffix.empty() &&
             configuration.frames_output.file.empty() &&
             valid_output_path(configuration.atlas_output->path))) &&
           (configuration.mask_atlas_output.has_value() == configuration.mask_entry.has_value()) &&
           (!configuration.mask_atlas_output ||
            valid_output_path(configuration.mask_atlas_output->path)) &&
           (!configuration.union_canvas ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.sha1_frames_output && !configuration.pixels_frames_output &&
             !configuration.frames_stem &&
             configuration.empty_cell == G2dEmptyCellPolicy::error)) &&
           (configuration.mask_frames_output.has_value() ==
            (configuration.mask_slot_count != 0U)) &&
           (!configuration.mask_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.sha1_frames_output && !configuration.pixels_frames_output &&
             !configuration.frames_stem && configuration.frames_output.file.empty() &&
             valid_output_path(configuration.mask_frames_output->directory + "0" +
                               configuration.mask_frames_output->suffix))) &&
           (configuration.empty_cell != G2dEmptyCellPolicy::blank ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.pixels_frames_output && !configuration.frames_stem &&
             !configuration.project_pixels_sha1 && !configuration.pixels));
}

bool g2d_screen_edits_valid(const G2dScreen& configuration) {
    return configuration.edits.size() <= 4096U &&
           std::all_of(configuration.edits.begin(), configuration.edits.end(),
                       [](const G2dScreenEdit& edit) {
                           return (!edit.tile || *edit.tile <= 1023U) &&
                                  (!edit.palette || *edit.palette <= 15U) &&
                                  (!edit.add_offset || *edit.add_offset <= 65535U) &&
                                  (edit.tile || edit.palette || edit.flip_h || edit.flip_v ||
                                   edit.source_index || edit.add_offset) &&
                                  !(edit.source_index &&
                                    (edit.tile || edit.palette || edit.flip_h || edit.flip_v ||
                                     edit.add_offset));
                       });
}

bool g2d_screen_region_valid(const G2dScreen& configuration) {
    return !configuration.region ||
           (configuration.region->width_tiles > 0U && configuration.region->height_tiles > 0U);
}

bool g2d_screen_compose_valid(const G2dScreen& configuration) {
    return !configuration.compose ||
           (configuration.compose->width_tiles > 0U && configuration.compose->width_tiles <= 512U &&
            configuration.compose->height_tiles > 0U &&
            configuration.compose->height_tiles <= 512U &&
            static_cast<std::uint64_t>(configuration.compose->width_tiles) *
                    configuration.compose->height_tiles <=
                262144U &&
            configuration.compose->overlays.size() <= 64U && configuration.entry_bytes == 2U &&
            std::all_of(
                configuration.compose->overlays.begin(), configuration.compose->overlays.end(),
                [](const G2dScreenOverlay& entry) {
                    return entry.screen != nullptr
                               ? !entry.screen_path.has_value()
                               : entry.screen_path && valid_rom_file_path(entry.screen_path->path);
                }) &&
            (!configuration.compose->blank ||
             (!configuration.screen_path && !configuration.screen)));
}

bool g2d_screen_renders_valid(const G2dScreen& configuration) {
    return configuration.renders.empty()
               ? (!configuration.renders_output && !configuration.source_indices_output &&
                  !configuration.dedupe_renders && !configuration.overlay_palette_scan)
               : (configuration.renders_output && configuration.renders.size() <= 1024U &&
                  !configuration.frames_output && !configuration.compose &&
                  configuration.edits.empty() && !configuration.region &&
                  configuration.entry_bytes == 2U && !configuration.gradient_reduce &&
                  !configuration.alpha_crop_union && !configuration.palette_dim &&
                  !configuration.force_palette_zero && configuration.palette_copies.empty() &&
                  configuration.palette_loads.empty() && !configuration.source_index_palette_base &&
                  !configuration.source_index_output && !configuration.mask_entry &&
                  !configuration.mask_output && !configuration.indices_output &&
                  !configuration.sha1_output && !configuration.pixels_output &&
                  configuration.output.path.empty() && !configuration.palette_bank &&
                  !configuration.project_pixels_sha1 &&
                  (!configuration.overlay_palette_scan ||
                   (((configuration.overlay_palette_scan->cpu == "arm9" ||
                      configuration.overlay_palette_scan->cpu == "arm7")) &&
                    configuration.overlay_palette_scan->count > 0U &&
                    configuration.overlay_palette_scan->count <= 64U &&
                    configuration.overlay_palette_scan->overlay_id <= 4096U)) &&
                  valid_rom_file_path(configuration.renders_output->directory + "key" +
                                      configuration.renders_output->suffix) &&
                  (!configuration.source_indices_output ||
                   valid_rom_file_path(configuration.source_indices_output->directory + "key" +
                                       configuration.source_indices_output->suffix)));
}

bool g2d_screen_render_entries_valid(const G2dScreen& configuration) {
    bool render_entries_valid = g2d_screen_renders_valid(configuration);
    if (render_entries_valid && !configuration.renders.empty()) {
        std::set<std::string> render_keys;
        for (const G2dScreenRender& render : configuration.renders) {
            render_entries_valid =
                render_entries_valid && (!render.screen || valid_raster_source(*render.screen)) &&
                (!render.palette_overlay || valid_raster_source(*render.palette_overlay)) &&
                !render.key.empty() && render.key.size() <= 128U &&
                render.key.find('/') == std::string::npos &&
                render.key.find("..") == std::string::npos && render.key.front() != '.' &&
                render_keys.insert(render.key).second && render.edits.size() <= 4096U &&
                (!render.region ||
                 (render.region->width_tiles > 0U && render.region->height_tiles > 0U)) &&
                render.palette_loads.size() <= 64U &&
                std::all_of(render.palette_loads.begin(), render.palette_loads.end(),
                            [](const G2dPaletteLoad& load) {
                                return load.color_count > 0U && load.color_count <= 65536U &&
                                       load.source_color <= 65536U && load.dest_color <= 65536U;
                            }) &&
                valid_palette_copies(render.palette_copies,
                                     configuration.palette_overlay.operator bool() ||
                                         configuration.palette_overlay_path.has_value()) &&
                (!render.bank_palette ||
                 (configuration.overlay_palette_scan &&
                  render.bank_palette->type_index < configuration.overlay_palette_scan->count &&
                  render.bank_palette->bank <= 15U)) &&
                (!render.source_index_palette_base || (configuration.source_indices_output &&
                                                       *render.source_index_palette_base <= 255U));
        }
    }
    return render_entries_valid;
}

bool g2d_screen_frames_output_valid(const G2dScreen& configuration) {
    return (
        !configuration.frames_output ||
        (!configuration.frame_characters.empty() && configuration.frame_characters.size() <= 64U &&
         std::all_of(configuration.frame_characters.begin(), configuration.frame_characters.end(),
                     [](const RasterSourceInput& source) { return valid_raster_source(source); }) &&
         !configuration.character && !configuration.character_path &&
         configuration.output.path.empty() && !configuration.sha1_output &&
         !configuration.pixels_output && !configuration.indices_output && !configuration.compose &&
         configuration.edits.empty() && !configuration.region && configuration.entry_bytes == 2U &&
         configuration.frames_output->min_digits <= 10U &&
         configuration.frames_output->id_base <= 4096U &&
         valid_output_path(configuration.frames_output->directory +
                           std::to_string(configuration.frames_output->id_base) +
                           configuration.frames_output->suffix)));
}

bool g2d_screen_source_index_valid(const G2dScreen& configuration) {
    return (
        configuration.source_index_palette_base.has_value() ==
            configuration.source_index_output.has_value() &&
        configuration.mask_entry.has_value() == configuration.mask_output.has_value() &&
        (!configuration.source_index_output ||
         (*configuration.source_index_palette_base <= 255U &&
          valid_rom_file_path(configuration.source_index_output->path) &&
          !configuration.frames_output && !configuration.compose &&
          !configuration.gradient_reduce && !configuration.sha1_output &&
          !configuration.pixels_output && !configuration.indices_output &&
          !configuration.mask_output)) &&
        (!configuration.mask_output ||
         (*configuration.mask_entry <= 255U &&
          valid_rom_file_path(configuration.mask_output->path) && !configuration.frames_output &&
          !configuration.compose && !configuration.gradient_reduce && !configuration.sha1_output &&
          !configuration.pixels_output && !configuration.indices_output &&
          !configuration.source_index_output)));
}

bool valid_g2d_screen_undigested(const G2dScreen& configuration) {
    const auto valid_source = [](const auto& bytes, const auto& path) {
        return bytes != nullptr ? !path.has_value() : path && valid_rom_file_path(path->path);
    };
    return g2d_screen_render_entries_valid(configuration) &&
           (configuration.frames_output ||
            valid_source(configuration.character, configuration.character_path)) &&
           valid_source(configuration.palette, configuration.palette_path) &&
           (valid_source(configuration.screen, configuration.screen_path) ||
            (configuration.compose && configuration.compose->blank && !configuration.screen_path &&
             !configuration.screen)) &&
           g2d_screen_edits_valid(configuration) && g2d_screen_region_valid(configuration) &&
           g2d_screen_compose_valid(configuration) &&
           valid_palette_dim(configuration.palette_dim) &&
           (configuration.entry_bytes == 1U || configuration.entry_bytes == 2U) &&
           (configuration.entry_bytes == 2U ||
            (configuration.edits.empty() && !configuration.region)) &&
           valid_palette_copies(configuration.palette_copies,
                                configuration.palette_overlay.operator bool() ||
                                    configuration.palette_overlay_path.has_value()) &&
           (!configuration.palette_overlay_path ||
            valid_source(configuration.palette_overlay, configuration.palette_overlay_path)) &&
           configuration.palette_loads.size() <= 64U &&
           std::all_of(configuration.palette_loads.begin(), configuration.palette_loads.end(),
                       [](const G2dPaletteLoad& load) {
                           return load.color_count > 0U && load.color_count <= 65536U &&
                                  load.source_color <= 65536U && load.dest_color <= 65536U;
                       }) &&
           (!configuration.indices_output ||
            valid_rom_file_path(configuration.indices_output->path)) &&
           (!configuration.sha1_output || (configuration.output.path.empty() &&
                                           valid_sha1_file_output(*configuration.sha1_output))) &&
           (!configuration.pixels_output ||
            (configuration.output.path.empty() &&
             valid_pixels_file_output(*configuration.pixels_output))) &&
           g2d_screen_frames_output_valid(configuration) &&
           g2d_screen_source_index_valid(configuration) &&
           (!configuration.gradient_reduce ||
            (!configuration.frames_output && !configuration.sha1_output &&
             !configuration.pixels_output && !configuration.indices_output)) &&
           (!configuration.alpha_crop_union || configuration.frames_output);
}

void hash_raster_layer_fallback(codec::Sha256& context, const RasterLayer& layer) {
    context.update_u64(layer.asset_ref   ? 0U
                       : layer.screen    ? 1U
                       : layer.cell      ? 2U
                       : layer.tiles     ? 3U
                       : layer.solid     ? 4U
                       : layer.animation ? 5U
                                         : 6U);
    if (layer.asset_ref) {
        context.update_string(layer.asset_ref->family);
        context.update_string(layer.asset_ref->selector);
        context.update_string(layer.asset_ref->path);
    }
    context.update_u64(static_cast<std::uint64_t>(layer.composition));
    if (layer.composition == raster::Composition::weighted) {
        context.update_u64(layer.blend_a);
        context.update_u64(layer.blend_b);
        context.update_u64(layer.blend_divisor);
    }
    context.update_u64(layer.with_origin ? 1U : 0U);
    context.update_u64(layer.offset ? 1U : 0U);
    if (layer.offset) {
        context.update_u64(static_cast<std::uint64_t>(layer.offset->x));
        context.update_u64(static_cast<std::uint64_t>(layer.offset->y));
    }
    context.update_u64(layer.crop ? 1U : 0U);
    if (layer.crop) {
        context.update_u64(layer.crop->x);
        context.update_u64(layer.crop->y);
        context.update_u64(layer.crop->width);
        context.update_u64(layer.crop->height);
    }
}

// Directly constructed families carry no decoded input tree. Hash only
// the identity-bearing fields such a family can carry (byte/literal
// payloads, bundle roles, raster layer order); decoded production
// families always take the operation_digest path in validate_profile.
void hash_undigested_family(codec::Sha256& context, const Operation& operation) {
    std::visit(
        [&context](const auto& configuration) {
            using T = std::decay_t<decltype(configuration)>;
            if constexpr (std::is_same_v<T, EmitBytes>) {
                if (configuration.bytes)
                    context.update_bytes(configuration.bytes->bytes());
                context.update_string(configuration.output.path);
            } else if constexpr (std::is_same_v<T, EmitLuaData>) {
                hash_literal(context, configuration.value);
                context.update_string(configuration.output.path);
            } else if constexpr (std::is_same_v<T, EmitBundle>) {
                std::vector<BundleOutput> outputs = configuration.outputs;
                std::sort(outputs.begin(), outputs.end(),
                          [](const BundleOutput& left, const BundleOutput& right) {
                              return left.role < right.role;
                          });
                for (const BundleOutput& output : outputs) {
                    context.update_string(output.role);
                    context.update_u64(output.id_binding ? 1U : 0U);
                    context.update_string(output.path);
                    if (output.id_binding) {
                        context.update_string(output.id_binding->directory);
                        context.update_string(output.id_binding->suffix);
                    }
                }
            } else if constexpr (std::is_same_v<T, RasterComposeOperation>) {
                context.update_u64(configuration.width);
                context.update_u64(configuration.height);
                context.update_string(configuration.output.path);
                context.update_u64(configuration.layers.size());
                for (const RasterLayer& layer : configuration.layers)
                    hash_raster_layer_fallback(context, layer);
            } else if constexpr (std::is_same_v<T, RasterMetricsOperation>) {
                context.update_u64(configuration.opaque_bounds ? 1U : 0U);
                context.update_u64(configuration.bottom_edge_colors ? 1U : 0U);
                context.update_u64(configuration.images.size());
                for (const RasterLayer& layer : configuration.images)
                    hash_raster_layer_fallback(context, layer);
            } else if constexpr (std::is_same_v<T, RasterPackOperation>) {
                context.update_u64(configuration.width);
                context.update_string(configuration.output.path);
                context.update_u64(configuration.images.size());
                for (const RasterLayer& layer : configuration.images)
                    hash_raster_layer_fallback(context, layer);
            }
        },
        operation);
}

bool validate_undigested_operation(const Operation& operation) {
    bool valid = true;
    std::visit(
        [&valid](const auto& configuration) {
            using T = std::decay_t<decltype(configuration)>;
            if constexpr (std::is_same_v<T, EmitBytes>) {
                valid =
                    configuration.bytes != nullptr && valid_output_path(configuration.output.path);
            } else if constexpr (std::is_same_v<T, EmitLuaData>) {
                valid = valid_output_path(configuration.output.path);
            } else if constexpr (std::is_same_v<T, EmitBundle>) {
                if (configuration.outputs.empty()) {
                    valid = false;
                } else {
                    std::set<std::string> roles;
                    std::set<std::pair<std::string, std::string>> paths;
                    for (const BundleOutput& output : configuration.outputs) {
                        if (output.role.empty() || !roles.insert(output.role).second) {
                            valid = false;
                            break;
                        }
                        if (output.id_binding) {
                            const std::string& directory = output.id_binding->directory;
                            const std::string& suffix = output.id_binding->suffix;
                            if (!(directory.starts_with("assets/generated/") ||
                                  directory.starts_with("data/generated/")) ||
                                !directory.ends_with('/') || suffix.empty() ||
                                suffix.front() != '.' || suffix.find('/') != std::string::npos ||
                                !paths.insert({directory, suffix}).second) {
                                valid = false;
                                break;
                            }
                        } else if (!valid_output_path(output.path) ||
                                   !paths.insert({output.path, ""}).second) {
                            valid = false;
                            break;
                        }
                    }
                }
            } else if constexpr (std::is_same_v<T, RasterComposeOperation>) {
                valid = configuration.width > 0U && configuration.width <= 4096U &&
                        configuration.height > 0U && configuration.height <= 4096U &&
                        valid_output_path(configuration.output.path) &&
                        valid_raster_layers(configuration.layers);
            } else if constexpr (std::is_same_v<T, RasterMetricsOperation>) {
                valid = valid_raster_layers(configuration.images);
            } else if constexpr (std::is_same_v<T, RasterPackOperation>) {
                valid = configuration.width <= 4096U &&
                        valid_output_path(configuration.output.path) &&
                        valid_raster_layers(configuration.images);
            } else if constexpr (std::is_same_v<T, G2dAnimationOperation>) {
                valid = valid_g2d_animation_undigested(configuration);
            } else if constexpr (std::is_same_v<T, G2dScreen>) {
                const bool content_keyed = configuration.sha1_output.has_value() ||
                                           configuration.pixels_output.has_value() ||
                                           configuration.frames_output.has_value() ||
                                           !configuration.renders.empty();
                valid = (content_keyed ? configuration.output.path.empty()
                                       : valid_output_path(configuration.output.path)) &&
                        valid_g2d_screen_undigested(configuration);
            } else if constexpr (std::is_same_v<T, EasyChatDataOperation>) {
                valid = configuration.tabs.size() == 2U;
            }
        },
        operation);
    return valid;
}

} // namespace

LiteralValue native_definition_values() {
    std::vector<std::pair<std::string, LiteralValue::Table>> grouped;
    for (const NativeDefinitionField& field : k_native_definition_fields) {
        auto found = std::find_if(grouped.begin(), grouped.end(), [&field](const auto& entry) {
            return entry.first == field.domain;
        });
        if (found == grouped.end()) {
            grouped.emplace_back(field.domain, LiteralValue::Table{});
            found = grouped.end() - 1;
        }
        found->second.entries.push_back(LiteralEntry{LiteralKey{std::string(field.field)},
                                                     LiteralValue{std::string(field.value)}});
    }
    auto domains = std::make_shared<LiteralValue::Table>();
    for (auto& [domain, fields] : grouped) {
        domains->entries.push_back(
            LiteralEntry{LiteralKey{domain},
                         LiteralValue{LiteralValue::TableOwner(
                             std::make_shared<const LiteralValue::Table>(std::move(fields)))}});
    }
    return LiteralValue{LiteralValue::TableOwner(std::move(domains))};
}

void hash_literal(codec::Sha256& context, const LiteralValue& literal) {
    context.update_u64(static_cast<std::uint64_t>(literal.value.index()));
    std::visit(
        [&context](const auto& value) {
            using T = std::decay_t<decltype(value)>;
            if constexpr (std::is_same_v<T, std::monostate>) {
                return;
            } else if constexpr (std::is_same_v<T, bool>) {
                context.update_u64(value ? 1U : 0U);
            } else if constexpr (std::is_same_v<T, double>) {
                const double normalized = value == 0.0 ? 0.0 : value;
                context.update_u64(std::bit_cast<std::uint64_t>(normalized));
            } else if constexpr (std::is_same_v<T, std::string>) {
                context.update_string(value);
            } else if constexpr (std::is_same_v<T, LiteralValue::LeafOwner>) {
                // Leaf references never occur in hashed definitions.
                assert(value == nullptr);
            } else {
                context.update_u64(value == nullptr ? 0U : value->entries.size());
                if (value == nullptr)
                    return;
                for (const LiteralEntry& entry : value->entries) {
                    context.update_u64(static_cast<std::uint64_t>(entry.key.value.index()));
                    std::visit(
                        [&context](const auto& key) {
                            using K = std::decay_t<decltype(key)>;
                            if constexpr (std::is_same_v<K, std::string>) {
                                context.update_string(key);
                            } else {
                                context.update_u64(static_cast<std::uint64_t>(key));
                            }
                        },
                        entry.key.value);
                    hash_literal(context, entry.value);
                }
            }
        },
        literal.value);
}

Result<GenerationIdentity> validate_profile(const Profile& profile) {
    // Operation configurations are admitted by decode_operation (the
    // only production constructor of a Family); this layer owns the
    // profile header, family identity, and generation digest alone.
    if (auto header = validate_profile_header(profile); !header)
        return Result<GenerationIdentity>::failure(header.error());
    std::vector<std::string_view> names;
    names.reserve(profile.families.size());
    for (const Family& family : profile.families) {
        if (family.name.empty())
            return invalid_profile("profile family name is required");
        if (family.size != JobSize::normal && family.size != JobSize::heavy &&
            family.size != JobSize::jumbo) {
            return invalid_profile("profile family size is invalid");
        }
        if (std::find(names.begin(), names.end(), family.name) != names.end()) {
            return invalid_profile("profile family names must be unique");
        }
        names.push_back(family.name);
    }

    codec::Sha256 producer_context("portemon-producer-id-v1");
    producer_context.update_string(portemon::runtime::input_digest());
    producer_context.update_string(portemon::runtime::asset_contract_source_digest());
    producer_context.update_string(profile.lua_digest);
    producer_context.update_string(profile.version_id);
    producer_context.update_string(profile.rom_sha1);
    producer_context.update_u64(profile.asset_contract.revision);
    producer_context.update_u64(profile.asset_contract.script_api);
    producer_context.update_string(profile.asset_contract.source_digest);
    hash_literal(producer_context, profile.asset_contract.definitions);
    for (const Family& family : profile.families) {
        producer_context.update_string(family.name);
        producer_context.update_u64(static_cast<std::uint64_t>(family.operation.index()));
        producer_context.update_u64(static_cast<std::uint64_t>(family.size));
        if (!family.operation_digest.empty()) {
            producer_context.update_string(family.operation_digest);
            continue;
        }
        if (!validate_undigested_operation(family.operation)) {
            return invalid_profile("profile family operation configuration is invalid");
        }
        hash_undigested_family(producer_context, family.operation);
    }
    const std::string producer_id = "p:" + producer_context.finish_hex();

    codec::Sha256 generation_context("portemon-generation-id-v1");
    generation_context.update_string(profile.version_id);
    generation_context.update_string(profile.rom_sha1);
    generation_context.update_string(producer_id);
    generation_context.update_u64(profile.asset_contract.revision);
    generation_context.update_u64(profile.asset_contract.script_api);
    const std::string generation_id = "g:" + generation_context.finish_hex();

    return Result<GenerationIdentity>::success(GenerationIdentity{
        3, profile.version_id, profile.rom_sha1, std::to_string(profile.asset_contract.revision),
        std::to_string(profile.asset_contract.script_api), producer_id, generation_id});
}

} // namespace portemon::runtime::producer
