// Strict profile admission and canonical generation identity.
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/audio/audio_operation.hpp"
#include "runtime/src/producer/battle/battle_operation.hpp"
#include "runtime/src/producer/battle/catalog_operation.hpp"
#include "runtime/src/producer/battle/effect_operation.hpp"
#include "runtime/src/producer/battle/scene_operation.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/field_operation.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/items/items_operation.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/model/model_operation.hpp"
#include "runtime/src/producer/mons/mons_operation.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/script/script_operation.hpp"
#include "runtime/src/producer/ui/g2d_operation.hpp"
#include "runtime/src/producer/ui/raster_operation.hpp"
#include "runtime/src/producer/ui/ui_data_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/runtime_identity.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <limits>
#include <set>
#include <string_view>
#include <type_traits>
#include <utility>

namespace portemon::runtime::producer {
using namespace operation_detail;
namespace {
using namespace operation_detail;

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
    {"map", "cacheFormat", "map-cache-v8"},
    {"map", "sceneSchema", "g4-map-scene-v14"},
    {"map", "terrainSchema", "g4-terrain-surfaces-v1"},
    {"model", "schema", "g4-model-v7"},
    {"world", "schema", "g4-world-v2"},
    {"fieldCells", "cacheFormat", "field-cell-cache-v4"},
    {"fieldCells", "indexSchema", "g4-field-cell-index-v3"},
    {"fieldCells", "cellSchema", "g4-field-cell-v5"},
    {"fieldCamera", "cacheFormat", "g4-field-camera-cache-v1"},
    {"fieldCamera", "schema", "g4-field-camera-profiles-v1"},
    {"fieldMapData", "cacheFormat", "g4-field-map-cache-v2"},
    {"fieldMapData", "fieldSchema", "g4-field-map-v19"},
    {"scripts", "cacheFormat", "script-cache-v8"},
    {"scripts", "indexSchema", "g4-script-index-v6"},
    {"scripts", "memberSchema", "g4-script-member-v1"},
    {"fieldWeather", "cacheFormat", "field-weather-cache-v1"},
    {"fieldWeather", "schema", "g4-field-weather-v1"},
    {"fieldEmotes", "cacheFormat", "field-emotes-cache-v4"},
    {"fieldEmotes", "schema", "g4-field-emote-v3"},
    {"mons", "cacheFormat", "mon-cache-v5"},
    {"mons", "catalogSchema", "g4-mon-catalog-v7"},
    {"mons", "iconManifestSchema", "g4-mon-icon-manifest-v2"},
    {"mons", "portraitManifestSchema", "g4-mon-portrait-manifest-v3"},
    {"battleData", "cacheFormat", "battle-data-cache-v5"},
    {"battleData", "schema", "g4-battle-data-v5"},
    {"trainerCatalog", "cacheFormat", "trainer-catalog-cache-v3"},
    {"trainerCatalog", "schema", "g4-trainer-catalog-v3"},
    {"encounterCatalog", "cacheFormat", "encounter-catalog-cache-v5"},
    {"encounterCatalog", "schema", "g4-encounter-catalog-v5"},
    {"items", "catalogSchema", "g4-item-catalog-v6"},
    {"pokemonCare", "catalogSchema", "g4-pokemon-care-catalog-v2"},
    {"audio", "cacheFormat", "g4-audio-cache-v1"},
    {"audio", "indexSchema", "g4-audio-index-v5"},
    {"audio", "sequenceSchema", "g4-audio-sequence-v9"},
    {"audio", "bankSchema", "g4-audio-bank-v5"},
    {"audio", "sampleSchema", "g4-audio-sample-v4"},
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

} // namespace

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
    if (profile.version_id.empty() || profile.version_id.find('/') != std::string::npos ||
        profile.version_id.find('\\') != std::string::npos) {
        return invalid_profile("profile versionId is invalid");
    }
    if (profile.rom_sha1.size() != 40 || !lowercase_hex(profile.rom_sha1)) {
        return invalid_profile("profile romSha1 must be lowercase SHA-1 hex");
    }
    if (profile.lua_digest.size() != 65 || profile.lua_digest.front() != 'd' ||
        !lowercase_hex(std::string_view(profile.lua_digest).substr(1))) {
        return invalid_profile("profile luaDigest must be d-prefixed lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest.size() != 64 ||
        !lowercase_hex(profile.asset_contract.source_digest)) {
        return invalid_profile("profile asset contract sourceDigest must be lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest != portemon::runtime::asset_contract_source_digest())
        return invalid_profile("profile asset contract sourceDigest does not match this runtime");
    if (profile.asset_contract.revision == 0 || profile.asset_contract.script_api == 0) {
        return invalid_profile("profile asset contract versions must be positive");
    }
    const auto* definitions =
        std::get_if<LiteralValue::TableOwner>(&profile.asset_contract.definitions.value);
    if (definitions == nullptr || *definitions == nullptr) {
        return invalid_profile("profile asset contract definitions must be a table");
    }
    if (!valid_native_definitions(**definitions)) {
        return invalid_profile(
            "profile asset contract definitions do not match the native contract");
    }

    std::vector<std::string_view> names;
    names.reserve(profile.families.size());
    for (const Family& family : profile.families) {
        if (family.name.empty())
            return invalid_profile("profile family name is required");
        if (family.size != JobSize::normal && family.size != JobSize::heavy &&
            family.size != JobSize::jumbo) {
            return invalid_profile("profile family size is invalid");
        }
        const bool valid_configuration = std::visit(
            [](const auto& configuration) {
                using T = std::decay_t<decltype(configuration)>;
                if constexpr (std::is_same_v<T, SourcePlan>) {
                    return valid_source_plan_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldCellIndexOperation>) {
                    return valid_field_cell_index_configuration(configuration);
                } else if constexpr (std::is_same_v<T, WorldCatalogOperation>) {
                    return valid_world_catalog_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldCellOperation>) {
                    return valid_field_cell_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MapOperation>) {
                    return valid_map_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldCameraOperation>) {
                    return valid_field_camera_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldWeatherOperation>) {
                    return valid_field_weather_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldEmotesOperation>) {
                    return valid_field_emotes_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldFontOperation>) {
                    return valid_field_font_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldMessageBankOperation>) {
                    return valid_message_bank_configuration(configuration);
                } else if constexpr (std::is_same_v<T, AudioBankOperation>) {
                    return valid_audio_bank_configuration(configuration);
                } else if constexpr (std::is_same_v<T, AudioCatalogOperation>) {
                    return valid_audio_catalog_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonCatalogOperation>) {
                    return valid_mon_catalog_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonLayoutOperation>) {
                    return valid_mon_layout_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonIconVisualOperation>) {
                    return valid_mon_icon_visual_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonPortraitVisualOperation>) {
                    return valid_mon_portrait_visual_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonIndexedPortraitOperation>) {
                    return valid_mon_indexed_portrait_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonFootprintAtlasOperation>) {
                    return valid_mon_footprint_atlas_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MonPagePackOperation>) {
                    return valid_mon_page_pack_configuration(configuration);
                } else if constexpr (std::is_same_v<T, EasyChatDataOperation>) {
                    return valid_easy_chat_data_configuration(configuration);
                } else if constexpr (std::is_same_v<T, PokedexDataOperation>) {
                    return valid_pokedex_data_configuration(configuration);
                } else if constexpr (std::is_same_v<T, ItemsOperation>) {
                    return valid_items_configuration(configuration);
                } else if constexpr (std::is_same_v<T, PokemonCareOperation>) {
                    return valid_pokemon_care_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FollowerInteractionsOperation>) {
                    return valid_follower_interactions_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldActorVisualsOperation>) {
                    return valid_field_actor_visuals_configuration(configuration);
                } else if constexpr (std::is_same_v<T, FieldActorLoaderVisualsOperation>) {
                    return valid_field_actor_loader_visuals_configuration(configuration);
                } else if constexpr (std::is_same_v<T, EncountersOperation>) {
                    return valid_encounters_configuration(configuration);
                } else if constexpr (std::is_same_v<T, BattleDataOperation>) {
                    return valid_battle_data_configuration(configuration);
                } else if constexpr (std::is_same_v<T, TrainersOperation>) {
                    return valid_trainers_configuration(configuration);
                } else if constexpr (std::is_same_v<T, BattleEffectOperation>) {
                    return valid_battle_effect_configuration(configuration);
                } else if constexpr (std::is_same_v<T, BattleSceneOperation>) {
                    return valid_battle_scene_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dCatalogResourceOperation>) {
                    return valid_g2d_catalog_resource_configuration(configuration);
                } else if constexpr (std::is_same_v<T, AudioSummaryOperation>) {
                    return valid_audio_summary_configuration(configuration);
                } else if constexpr (std::is_same_v<T, ScriptMemberOperation>) {
                    return valid_script_member_configuration(configuration);
                } else if constexpr (std::is_same_v<T, ScriptSummaryOperation>) {
                    return valid_script_summary_configuration(configuration);
                } else if constexpr (std::is_same_v<T, SourcePlan>) {
                    return configuration.field.directory == "data/generated/field/maps/" &&
                           configuration.field.suffix == "/field.lua" &&
                           configuration.dependencies.directory == "data/generated/field/maps/" &&
                           configuration.dependencies.suffix == "/dependencies.lua" &&
                           configuration.marker.directory == "data/generated/field/maps/" &&
                           configuration.marker.suffix == "/complete";
                } else if constexpr (std::is_same_v<T, EmitBundle>) {
                    if (configuration.outputs.empty())
                        return false;
                    std::set<std::string> roles;
                    std::set<std::string> paths;
                    for (const BundleOutput& output : configuration.outputs) {
                        if (output.role.empty() || !roles.insert(output.role).second)
                            return false;
                        if (output.id_binding) {
                            const std::string& directory = output.id_binding->directory;
                            const std::string& suffix = output.id_binding->suffix;
                            if (!(directory.starts_with("assets/generated/") ||
                                  directory.starts_with("data/generated/")) ||
                                !directory.ends_with('/') || suffix.empty() ||
                                suffix.front() != '.' || suffix.find('/') != std::string::npos ||
                                !paths.insert(std::string(directory).append("\0").append(suffix))
                                     .second)
                                return false;
                        } else if (!valid_output_path(output.path) ||
                                   !paths.insert(output.path).second) {
                            return false;
                        }
                    }
                    return true;
                } else if constexpr (std::is_same_v<T, RasterComposeOperation>) {
                    return valid_raster_compose_configuration(configuration);
                } else if constexpr (std::is_same_v<T, RasterMetricsOperation>) {
                    return valid_raster_metrics_configuration(configuration);
                } else if constexpr (std::is_same_v<T, RasterPackOperation>) {
                    return valid_raster_pack_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dColumnFramesOperation>) {
                    return valid_g2d_column_frames_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dAnimationOperation>) {
                    return valid_g2d_animation_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dPaletteOperation>) {
                    return valid_g2d_palette_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G3dModelOperation>) {
                    return valid_g3d_model_configuration(configuration);
                } else if constexpr (std::is_same_v<T, PatternModelOperation>) {
                    return valid_pattern_model_configuration(configuration);
                } else if constexpr (std::is_same_v<T, BuildingModelOperation>) {
                    return valid_building_model_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dAnimationMetadataOperation>) {
                    return valid_g2d_animation_metadata_configuration(configuration);
                } else if constexpr (std::is_same_v<T, G2dResdatFramesOperation>) {
                    return valid_g2d_resdat_frames_configuration(configuration);
                } else if constexpr (std::is_same_v<T, MessageEntriesOperation>) {
                    return valid_message_entries_configuration(configuration);
                } else if constexpr (std::is_same_v<T, SourceFactsOperation>) {
                    return valid_source_facts_configuration(configuration);
                } else if constexpr (std::is_same_v<T, SplParticlesOperation>) {
                    return valid_raster_source(configuration.source) &&
                           (!configuration.emitter_count ||
                            (*configuration.emitter_count > 0U &&
                             *configuration.emitter_count <= 4096U)) &&
                           (configuration.embed_pixels ||
                            (configuration.textures.min_digits <= 10U &&
                             configuration.textures.id_base <= 4096U &&
                             configuration.textures.file.empty() &&
                             valid_profile_generated_file_path(
                                 configuration.textures.directory +
                                 std::to_string(configuration.textures.id_base) +
                                 configuration.textures.suffix)));
                } else if constexpr (std::is_same_v<T, OverlayWordsOperation>) {
                    return valid_overlay_words_configuration(configuration);
                } else if constexpr (std::is_same_v<T, PictureTracksOperation>) {
                    return valid_g2d_picture_tracks_configuration(configuration);
                } else if constexpr (std::is_same_v<T, PhonebookOperation>) {
                    return valid_phonebook_configuration(configuration);
                } else if constexpr (std::is_same_v<T, ResdatValidateOperation>) {
                    return valid_g2d_resdat_validate_configuration(configuration);
                } else if constexpr (std::is_same_v<T, RasterIndexedHighlightsOperation>) {
                    return valid_raster_indexed_highlights_configuration(configuration);
                } else {
                    if constexpr (!std::is_same_v<T, MapDataOperation> &&
                                  !std::is_same_v<T, G2dCellBankOperation> &&
                                  !std::is_same_v<T, G2dArchiveScanOperation> &&
                                  !std::is_same_v<T, MonIndexedPortraitOperation> &&
                                  !std::is_same_v<T, MonFootprintAtlasOperation>) {
                        if constexpr (std::is_same_v<T, G2dScreen> ||
                                      std::is_same_v<T, G2dCellOperation>) {
                            bool content_keyed = configuration.sha1_output.has_value();
                            if constexpr (std::is_same_v<T, G2dScreen>) {
                                content_keyed = content_keyed ||
                                                configuration.pixels_output.has_value() ||
                                                configuration.frames_output.has_value() ||
                                                !configuration.renders.empty();
                            }
                            if (content_keyed) {
                                if (!configuration.output.path.empty())
                                    return false;
                            } else if (!valid_output_path(configuration.output.path)) {
                                return false;
                            }
                        } else if (!valid_output_path(configuration.output.path)) {
                            return false;
                        }
                    }
                    if constexpr (std::is_same_v<T, EmitBytes>) {
                        return configuration.bytes != nullptr;
                    } else if constexpr (std::is_same_v<T, G2dScreen>) {
                        return valid_g2d_screen_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, G2dCellOperation>) {
                        return valid_g2d_cell_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, G2dCellBankOperation>) {
                        return valid_g2d_cell_bank_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, G2dArchiveScanOperation>) {
                        return valid_g2d_archive_scan_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, G2dTilesOperation>) {
                        return valid_g2d_tiles_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, G2dTileGrid>) {
                        return valid_g2d_tile_grid_configuration(configuration);
                    } else if constexpr (std::is_same_v<T, MapDataOperation>) {
                        return valid_map_data_configuration(configuration);
                    } else {
                        if (!valid_output_path(configuration.output.path))
                            return false;
                        return true;
                    }
                }
            },
            family.operation);
        if (!valid_configuration) {
            return invalid_profile("profile family operation configuration is invalid");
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
        std::visit(
            [&producer_context](const auto& configuration) {
                using T = std::decay_t<decltype(configuration)>;
                if constexpr (std::is_same_v<T, EmitBytes>) {
                    producer_context.update_bytes(configuration.bytes->bytes());
                    producer_context.update_string(configuration.output.path);
                } else if constexpr (std::is_same_v<T, EmitLuaData>) {
                    hash_literal(producer_context, configuration.value);
                    producer_context.update_string(configuration.output.path);
                } else if constexpr (std::is_same_v<T, EmitBundle>) {
                    std::vector<BundleOutput> outputs = configuration.outputs;
                    std::sort(outputs.begin(), outputs.end(),
                              [](const BundleOutput& left, const BundleOutput& right) {
                                  return left.role < right.role;
                              });
                    for (const BundleOutput& output : outputs) {
                        producer_context.update_string(output.role);
                        producer_context.update_u64(output.id_binding ? 1U : 0U);
                        producer_context.update_string(output.path);
                        if (output.id_binding) {
                            producer_context.update_string(output.id_binding->directory);
                            producer_context.update_string(output.id_binding->suffix);
                        }
                    }
                } else if constexpr (std::is_same_v<T, RasterComposeOperation>) {
                    hash_raster_compose_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, RasterMetricsOperation>) {
                    hash_raster_metrics_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, RasterPackOperation>) {
                    hash_raster_pack_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dScreen>) {
                    hash_g2d_screen_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dTileGrid>) {
                    hash_g2d_tile_grid_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dCellOperation>) {
                    hash_g2d_cell_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dCellBankOperation>) {
                    hash_g2d_cell_bank_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dArchiveScanOperation>) {
                    hash_g2d_archive_scan_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dTilesOperation>) {
                    hash_g2d_tiles_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dColumnFramesOperation>) {
                    hash_g2d_column_frames_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dAnimationOperation>) {
                    hash_g2d_animation_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G3dModelOperation>) {
                    hash_g3d_model_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, PatternModelOperation>) {
                    hash_pattern_model_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, BuildingModelOperation>) {
                    hash_building_model_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dResdatFramesOperation>) {
                    hash_g2d_resdat_frames_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dPaletteOperation>) {
                    hash_g2d_palette_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dAnimationMetadataOperation>) {
                    hash_g2d_animation_metadata_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MessageEntriesOperation>) {
                    hash_message_entries_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, SplParticlesOperation>) {
                    producer_context.update_u64(configuration.source.bytes ? 0U : 1U);
                    if (configuration.source.bytes)
                        producer_context.update_bytes(configuration.source.bytes->bytes());
                    else {
                        producer_context.update_string(configuration.source.rom_source->path);
                        producer_context.update_u64(
                            configuration.source.rom_source->member_id ? 1U : 0U);
                        if (configuration.source.rom_source->member_id)
                            producer_context.update_u64(
                                *configuration.source.rom_source->member_id);
                    }
                    producer_context.update_string(configuration.textures.directory);
                    producer_context.update_string(configuration.textures.suffix);
                    producer_context.update_u64(configuration.textures.min_digits);
                    producer_context.update_u64(configuration.textures.id_base);
                    producer_context.update_u64(configuration.emitter_count ? 1U : 0U);
                    if (configuration.emitter_count)
                        producer_context.update_u64(*configuration.emitter_count);
                    producer_context.update_u64(configuration.staged_shape ? 1U : 0U);
                    if (configuration.embed_pixels)
                        producer_context.update_u64(0xE3BE01U);
                } else if constexpr (std::is_same_v<T, OverlayWordsOperation>) {
                    hash_overlay_words_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, SourceFactsOperation>) {
                    hash_source_facts_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, PictureTracksOperation>) {
                    hash_g2d_picture_tracks_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, PhonebookOperation>) {
                    hash_phonebook_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, ResdatValidateOperation>) {
                    hash_g2d_resdat_validate_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, RasterIndexedHighlightsOperation>) {
                    hash_raster_indexed_highlights_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, WorldCatalogOperation>) {
                    hash_world_catalog_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldCellOperation>) {
                    hash_field_cell_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MapDataOperation>) {
                    hash_map_data_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldCameraOperation>) {
                    hash_field_camera_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldWeatherOperation>) {
                    hash_field_weather_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldMessageBankOperation>) {
                    hash_message_bank_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, AudioBankOperation>) {
                    hash_audio_bank_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, AudioCatalogOperation>) {
                    hash_audio_catalog_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonCatalogOperation>) {
                    hash_mon_catalog_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonLayoutOperation>) {
                    hash_mon_layout_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonIconVisualOperation>) {
                    hash_mon_icon_visual_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonPortraitVisualOperation>) {
                    hash_mon_portrait_visual_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonIndexedPortraitOperation>) {
                    hash_mon_indexed_portrait_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonFootprintAtlasOperation>) {
                    hash_mon_footprint_atlas_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, MonPagePackOperation>) {
                    hash_mon_page_pack_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, EasyChatDataOperation>) {
                    hash_easy_chat_data_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, PokedexDataOperation>) {
                    hash_pokedex_data_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, ItemsOperation>) {
                    hash_items_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, PokemonCareOperation>) {
                    hash_pokemon_care_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FollowerInteractionsOperation>) {
                    hash_follower_interactions_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldActorVisualsOperation>) {
                    hash_field_actor_visuals_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldActorLoaderVisualsOperation>) {
                    hash_field_actor_loader_visuals_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, EncountersOperation>) {
                    hash_encounters_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, BattleDataOperation>) {
                    hash_battle_data_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, TrainersOperation>) {
                    hash_trainers_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, BattleEffectOperation>) {
                    hash_battle_effect_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, BattleSceneOperation>) {
                    hash_battle_scene_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, G2dCatalogResourceOperation>) {
                    hash_g2d_catalog_resource_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, ScriptMemberOperation>) {
                    hash_script_member_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, ScriptSummaryOperation>) {
                    hash_script_summary_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, FieldFontOperation>) {
                    hash_field_font_configuration(producer_context, configuration);
                } else if constexpr (std::is_same_v<T, SourcePlan>) {
                    hash_source_plan_configuration(producer_context, configuration);
                }
            },
            family.operation);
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
