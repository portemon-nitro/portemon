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
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/script/script_operation.hpp"
#include "runtime/src/producer/ui/follower_model_textures.hpp"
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

template <typename T> inline constexpr bool always_false_v = false;

// Overload-set dispatch for profile configuration validation: adding an
// operation alternative without an overload (or a generic-template case
// below) is a compile error, not a silent pass.
struct ConfigurationValidator final {
    template <typename T> bool operator()(const T& configuration) const {
        using U = std::decay_t<T>;
        if constexpr (std::is_same_v<U, EmitBytes>) {
            return configuration.bytes != nullptr && valid_output_path(configuration.output.path);
        } else if constexpr (std::is_same_v<U, EmitLuaData>) {
            return valid_output_path(configuration.output.path);
        } else if constexpr (std::is_same_v<U, G2dScreen>) {
            const bool content_keyed =
                configuration.sha1_output.has_value() || configuration.pixels_output.has_value() ||
                configuration.frames_output.has_value() || !configuration.renders.empty();
            if (content_keyed) {
                if (!configuration.output.path.empty())
                    return false;
            } else if (!valid_output_path(configuration.output.path)) {
                return false;
            }
            return valid_g2d_screen_configuration(configuration);
        } else if constexpr (std::is_same_v<U, G2dCellOperation>) {
            if (configuration.sha1_output.has_value()) {
                if (!configuration.output.path.empty())
                    return false;
            } else if (!valid_output_path(configuration.output.path)) {
                return false;
            }
            return valid_g2d_cell_configuration(configuration);
        } else if constexpr (std::is_same_v<U, G2dCellBankOperation>) {
            return valid_g2d_cell_bank_configuration(configuration);
        } else if constexpr (std::is_same_v<U, G2dArchiveScanOperation>) {
            return valid_g2d_archive_scan_configuration(configuration);
        } else if constexpr (std::is_same_v<U, G2dTilesOperation>) {
            return valid_output_path(configuration.output.path) &&
                   valid_g2d_tiles_configuration(configuration);
        } else if constexpr (std::is_same_v<U, G2dTileGrid>) {
            return valid_output_path(configuration.output.path) &&
                   valid_g2d_tile_grid_configuration(configuration);
        } else if constexpr (std::is_same_v<U, MapDataOperation>) {
            return valid_map_data_configuration(configuration);
        } else {
            static_assert(always_false_v<U>, "operation alternative needs a profile validator");
            return false;
        }
    }

    bool operator()(const SourcePlan& configuration) const {
        return valid_source_plan_configuration(configuration);
    }
    bool operator()(const FieldCellIndexOperation& configuration) const {
        return valid_field_cell_index_configuration(configuration);
    }
    bool operator()(const WorldCatalogOperation& configuration) const {
        return valid_world_catalog_configuration(configuration);
    }
    bool operator()(const FieldCellOperation& configuration) const {
        return valid_field_cell_configuration(configuration);
    }
    bool operator()(const MapOperation& configuration) const {
        return valid_map_configuration(configuration);
    }
    bool operator()(const FieldCameraOperation& configuration) const {
        return valid_field_camera_configuration(configuration);
    }
    bool operator()(const FieldWeatherOperation& configuration) const {
        return valid_field_weather_configuration(configuration);
    }
    bool operator()(const FieldEmotesOperation& configuration) const {
        return valid_field_emotes_configuration(configuration);
    }
    bool operator()(const FieldFontOperation& configuration) const {
        return valid_field_font_configuration(configuration);
    }
    bool operator()(const FieldMessageBankOperation& configuration) const {
        return valid_message_bank_configuration(configuration);
    }
    bool operator()(const AudioBankOperation& configuration) const {
        return valid_audio_bank_configuration(configuration);
    }
    bool operator()(const AudioCatalogOperation& configuration) const {
        return valid_audio_catalog_configuration(configuration);
    }
    bool operator()(const MonCatalogOperation& configuration) const {
        return valid_mon_catalog_configuration(configuration);
    }
    bool operator()(const MonLayoutOperation& configuration) const {
        return valid_mon_layout_configuration(configuration);
    }
    bool operator()(const MonIconVisualOperation& configuration) const {
        return valid_mon_icon_visual_configuration(configuration);
    }
    bool operator()(const MonPortraitVisualOperation& configuration) const {
        return valid_mon_portrait_visual_configuration(configuration);
    }
    bool operator()(const MonIndexedPortraitOperation& configuration) const {
        return valid_mon_indexed_portrait_configuration(configuration);
    }
    bool operator()(const MonFootprintAtlasOperation& configuration) const {
        return valid_mon_footprint_atlas_configuration(configuration);
    }
    bool operator()(const MonPagePackOperation& configuration) const {
        return valid_mon_page_pack_configuration(configuration);
    }
    bool operator()(const EasyChatDataOperation& configuration) const {
        return valid_easy_chat_data_configuration(configuration);
    }
    bool operator()(const PokedexDataOperation& configuration) const {
        return valid_pokedex_data_configuration(configuration);
    }
    bool operator()(const ItemsOperation& configuration) const {
        return valid_items_configuration(configuration);
    }
    bool operator()(const PokemonCareOperation& configuration) const {
        return valid_pokemon_care_configuration(configuration);
    }
    bool operator()(const FollowerInteractionsOperation& configuration) const {
        return valid_follower_interactions_configuration(configuration);
    }
    bool operator()(const FieldActorVisualsOperation& configuration) const {
        return valid_field_actor_visuals_configuration(configuration);
    }
    bool operator()(const FieldActorLoaderVisualsOperation& configuration) const {
        return valid_field_actor_loader_visuals_configuration(configuration);
    }
    bool operator()(const EncountersOperation& configuration) const {
        return valid_encounters_configuration(configuration);
    }
    bool operator()(const BattleDataOperation& configuration) const {
        return valid_battle_data_configuration(configuration);
    }
    bool operator()(const TrainersOperation& configuration) const {
        return valid_trainers_configuration(configuration);
    }
    bool operator()(const BattleEffectOperation& configuration) const {
        return valid_battle_effect_configuration(configuration);
    }
    bool operator()(const BattleSceneOperation& configuration) const {
        return valid_battle_scene_configuration(configuration);
    }
    bool operator()(const G2dCatalogResourceOperation& configuration) const {
        return valid_g2d_catalog_resource_configuration(configuration);
    }
    bool operator()(const AudioSummaryOperation& configuration) const {
        return valid_audio_summary_configuration(configuration);
    }
    bool operator()(const ScriptMemberOperation& configuration) const {
        return valid_script_member_configuration(configuration);
    }
    bool operator()(const ScriptSummaryOperation& configuration) const {
        return valid_script_summary_configuration(configuration);
    }
    bool operator()(const EmitBundle& configuration) const {
        if (configuration.outputs.empty())
            return false;
        std::set<std::string> roles;
        std::set<std::pair<std::string, std::string>> paths;
        for (const BundleOutput& output : configuration.outputs) {
            if (output.role.empty() || !roles.insert(output.role).second)
                return false;
            if (output.id_binding) {
                const std::string& directory = output.id_binding->directory;
                const std::string& suffix = output.id_binding->suffix;
                if (!(directory.starts_with("assets/generated/") ||
                      directory.starts_with("data/generated/")) ||
                    !directory.ends_with('/') || suffix.empty() || suffix.front() != '.' ||
                    suffix.find('/') != std::string::npos ||
                    !paths.insert({directory, suffix}).second)
                    return false;
            } else if (!valid_output_path(output.path) || !paths.insert({output.path, ""}).second) {
                return false;
            }
        }
        return true;
    }
    bool operator()(const RasterComposeOperation& configuration) const {
        return valid_raster_compose_configuration(configuration);
    }
    bool operator()(const RasterMetricsOperation& configuration) const {
        return valid_raster_metrics_configuration(configuration);
    }
    bool operator()(const RasterPackOperation& configuration) const {
        return valid_raster_pack_configuration(configuration);
    }
    bool operator()(const G2dColumnFramesOperation& configuration) const {
        return valid_g2d_column_frames_configuration(configuration);
    }
    bool operator()(const G2dAnimationOperation& configuration) const {
        return valid_g2d_animation_configuration(configuration);
    }
    bool operator()(const G2dPaletteOperation& configuration) const {
        return valid_g2d_palette_configuration(configuration);
    }
    bool operator()(const G3dModelOperation& configuration) const {
        return valid_g3d_model_configuration(configuration);
    }
    bool operator()(const PatternModelOperation& configuration) const {
        return valid_pattern_model_configuration(configuration);
    }
    bool operator()(const BuildingModelOperation& configuration) const {
        return valid_building_model_configuration(configuration);
    }
    bool operator()(const G2dAnimationMetadataOperation& configuration) const {
        return valid_g2d_animation_metadata_configuration(configuration);
    }
    bool operator()(const G2dResdatFramesOperation& configuration) const {
        return valid_g2d_resdat_frames_configuration(configuration);
    }
    bool operator()(const MessageEntriesOperation& configuration) const {
        return valid_message_entries_configuration(configuration);
    }
    bool operator()(const SourceFactsOperation& configuration) const {
        return valid_source_facts_configuration(configuration);
    }
    bool operator()(const SplParticlesOperation& configuration) const {
        return valid_raster_source(configuration.source) &&
               (!configuration.emitter_count ||
                (*configuration.emitter_count > 0U && *configuration.emitter_count <= 4096U)) &&
               (configuration.embed_pixels ||
                (configuration.textures.min_digits <= 10U &&
                 configuration.textures.id_base <= 4096U && configuration.textures.file.empty() &&
                 valid_profile_generated_file_path(configuration.textures.directory +
                                                   std::to_string(configuration.textures.id_base) +
                                                   configuration.textures.suffix)));
    }
    bool operator()(const OverlayWordsOperation& configuration) const {
        return valid_overlay_words_configuration(configuration);
    }
    bool operator()(const PictureTracksOperation& configuration) const {
        return valid_g2d_picture_tracks_configuration(configuration);
    }
    bool operator()(const FollowerModelTexturesOperation& configuration) const {
        return valid_follower_model_textures_configuration(configuration);
    }
    bool operator()(const PhonebookOperation& configuration) const {
        return valid_phonebook_configuration(configuration);
    }
    bool operator()(const ResdatValidateOperation& configuration) const {
        return valid_g2d_resdat_validate_configuration(configuration);
    }
    bool operator()(const RasterIndexedHighlightsOperation& configuration) const {
        return valid_raster_indexed_highlights_configuration(configuration);
    }
};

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
        const bool valid_configuration = std::visit(ConfigurationValidator{}, family.operation);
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
        if (!family.operation_digest.empty()) {
            producer_context.update_string(family.operation_digest);
            continue;
        }
        // Directly constructed families carry no decoded input tree.
        // Hash only the identity-bearing fields such a family can carry
        // (byte/literal payloads, bundle roles, raster layer order);
        // decoded production families always take the digest path above.
        const auto hash_raster_layer_fallback = [&producer_context](const RasterLayer& layer) {
            producer_context.update_u64(layer.asset_ref   ? 0U
                                        : layer.screen    ? 1U
                                        : layer.cell      ? 2U
                                        : layer.tiles     ? 3U
                                        : layer.solid     ? 4U
                                        : layer.animation ? 5U
                                                          : 6U);
            if (layer.asset_ref) {
                producer_context.update_string(layer.asset_ref->family);
                producer_context.update_string(layer.asset_ref->selector);
                producer_context.update_string(layer.asset_ref->path);
            }
            producer_context.update_u64(static_cast<std::uint64_t>(layer.composition));
            if (layer.composition == raster::Composition::weighted) {
                producer_context.update_u64(layer.blend_a);
                producer_context.update_u64(layer.blend_b);
                producer_context.update_u64(layer.blend_divisor);
            }
            producer_context.update_u64(layer.with_origin ? 1U : 0U);
            producer_context.update_u64(layer.offset ? 1U : 0U);
            if (layer.offset) {
                producer_context.update_u64(static_cast<std::uint64_t>(layer.offset->x));
                producer_context.update_u64(static_cast<std::uint64_t>(layer.offset->y));
            }
            producer_context.update_u64(layer.crop ? 1U : 0U);
            if (layer.crop) {
                producer_context.update_u64(layer.crop->x);
                producer_context.update_u64(layer.crop->y);
                producer_context.update_u64(layer.crop->width);
                producer_context.update_u64(layer.crop->height);
            }
        };
        std::visit(
            [&producer_context, &hash_raster_layer_fallback](const auto& configuration) {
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
                    producer_context.update_u64(configuration.width);
                    producer_context.update_u64(configuration.height);
                    producer_context.update_string(configuration.output.path);
                    producer_context.update_u64(configuration.layers.size());
                    for (const RasterLayer& layer : configuration.layers)
                        hash_raster_layer_fallback(layer);
                } else if constexpr (std::is_same_v<T, RasterMetricsOperation>) {
                    producer_context.update_u64(configuration.opaque_bounds ? 1U : 0U);
                    producer_context.update_u64(configuration.bottom_edge_colors ? 1U : 0U);
                    producer_context.update_u64(configuration.images.size());
                    for (const RasterLayer& layer : configuration.images)
                        hash_raster_layer_fallback(layer);
                } else if constexpr (std::is_same_v<T, RasterPackOperation>) {
                    producer_context.update_u64(configuration.width);
                    producer_context.update_string(configuration.output.path);
                    producer_context.update_u64(configuration.images.size());
                    for (const RasterLayer& layer : configuration.images)
                        hash_raster_layer_fallback(layer);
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
