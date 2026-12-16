// Snapshot result encode/decode pairs shared by snapshot framing.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <json.hpp>

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <string_view>

namespace portemon::runtime::storage::snapshot_detail {

[[nodiscard]] Error malformed(const char* context);
[[nodiscard]] bool exact_unsigned(const nlohmann::json& value, std::uint64_t maximum,
                                  std::uint64_t& result);
[[nodiscard]] bool exact_fields(const nlohmann::json& value,
                                std::initializer_list<std::string_view> fields);
[[nodiscard]] bool allowed_fields(const nlohmann::json& value,
                                  std::initializer_list<std::string_view> required,
                                  std::initializer_list<std::string_view> optional);
[[nodiscard]] bool read_u32(const nlohmann::json& value, std::uint32_t& result);
[[nodiscard]] bool read_i32(const nlohmann::json& value, std::int32_t& result);
[[nodiscard]] bool read_i64(const nlohmann::json& value, std::int64_t& result);
[[nodiscard]] bool read_finite(const nlohmann::json& value, double& result);

[[nodiscard]] nlohmann::json json_literal_value(const producer::LiteralValue& value,
                                                std::uint32_t depth);
[[nodiscard]] bool decode_literal_value(const nlohmann::json& value, producer::LiteralValue& output,
                                        std::uint32_t depth, std::size_t& budget);

[[nodiscard]] nlohmann::json json_source_inventory(const producer::SourceInventory& inventory);
[[nodiscard]] Result<producer::SourceInventory>
decode_source_inventory(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_field_cell(const producer::FieldCellResult& cell);
[[nodiscard]] Result<producer::FieldCellResult> decode_field_cell(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_raster_compose(const producer::RasterComposeResult& result);
[[nodiscard]] Result<producer::RasterComposeResult>
decode_raster_compose(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_raster_pack(const producer::RasterPackResult& result);
[[nodiscard]] Result<producer::RasterPackResult> decode_raster_pack(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_raster_metrics(const producer::RasterMetricsResult& result);
[[nodiscard]] Result<producer::RasterMetricsResult>
decode_raster_metrics(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_raster_indexed_highlights(const producer::RasterIndexedHighlightsResult& result);
[[nodiscard]] Result<producer::RasterIndexedHighlightsResult>
decode_raster_indexed_highlights(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_g2d_cell(const producer::G2dCellResult& result);
[[nodiscard]] Result<producer::G2dCellResult> decode_g2d_cell(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_cell_bank(const producer::G2dCellBankResult& result);
[[nodiscard]] Result<producer::G2dCellBankResult> decode_g2d_cell_bank(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_archive_scan(const producer::G2dArchiveScanResult& result);
[[nodiscard]] Result<producer::G2dArchiveScanResult>
decode_g2d_archive_scan(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_tiles(const producer::G2dTilesResult& result);
[[nodiscard]] Result<producer::G2dTilesResult> decode_g2d_tiles(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_animation(const producer::G2dAnimationResult& result);
[[nodiscard]] Result<producer::G2dAnimationResult>
decode_g2d_animation(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_g2d_animation_bank(const producer::G2dAnimationBankResult& result);
[[nodiscard]] Result<producer::G2dAnimationBankResult>
decode_g2d_animation_bank(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_picture_tracks(const producer::PictureTracksResult& result);
[[nodiscard]] Result<producer::PictureTracksResult>
decode_picture_tracks(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_resdat_validate(const producer::ResdatValidateResult& result);
[[nodiscard]] Result<producer::ResdatValidateResult>
decode_resdat_validate(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_palette(const producer::G2dPaletteResult& result);
[[nodiscard]] Result<producer::G2dPaletteResult> decode_g2d_palette(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_g2d_animation_metadata(const producer::G2dAnimationMetadataResult& result);
[[nodiscard]] Result<producer::G2dAnimationMetadataResult>
decode_g2d_animation_metadata(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_resdat_frames(const producer::ResdatFramesResult& result);
[[nodiscard]] Result<producer::ResdatFramesResult>
decode_g2d_resdat_frames(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_g2d_screen(const producer::G2dScreenResult& result);
[[nodiscard]] Result<producer::G2dScreenResult> decode_g2d_screen(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_g2d_screen_renders(const producer::G2dScreenRendersResult& result);
[[nodiscard]] Result<producer::G2dScreenRendersResult>
decode_g2d_screen_renders(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_audio_catalog(const producer::AudioCatalogResult& result);
[[nodiscard]] Result<producer::AudioCatalogResult>
decode_audio_catalog(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_audio_summary(const producer::AudioSummaryResult& result);
[[nodiscard]] Result<producer::AudioSummaryResult>
decode_audio_summary(const nlohmann::json& value);

[[nodiscard]] nlohmann::json
json_pokemon_care_catalog(const producer::PokemonCareCatalogResult& result);
[[nodiscard]] Result<producer::PokemonCareCatalogResult>
decode_pokemon_care_catalog(const nlohmann::json& value);

[[nodiscard]] nlohmann::json
json_g2d_catalog_resource(const producer::G2dCatalogResourceResult& result);
[[nodiscard]] Result<producer::G2dCatalogResourceResult>
decode_g2d_catalog_resource(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_g2d_catalog_resources(const producer::G2dCatalogResourcesResult& result);
[[nodiscard]] Result<producer::G2dCatalogResourcesResult>
decode_g2d_catalog_resources(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_battle_scene(const producer::BattleSceneResult& result);
[[nodiscard]] Result<producer::BattleSceneResult> decode_battle_scene(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_battle_effect(const producer::BattleEffectResult& result);
[[nodiscard]] Result<producer::BattleEffectResult>
decode_battle_effect(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_follower_interactions_catalog(const producer::FollowerInteractionsCatalogResult& result);
[[nodiscard]] Result<producer::FollowerInteractionsCatalogResult>
decode_follower_interactions_catalog(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_field_actor_visuals(const producer::FieldActorVisualsResult& result);
[[nodiscard]] Result<producer::FieldActorVisualsResult>
decode_field_actor_visuals(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_field_actor_loader_visuals(const producer::FieldActorLoaderVisualsResult& result);
[[nodiscard]] Result<producer::FieldActorLoaderVisualsResult>
decode_field_actor_loader_visuals(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_mon_catalog(const producer::MonCatalogResult& result);
[[nodiscard]] Result<producer::MonCatalogResult> decode_mon_catalog(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_mon_layout(const producer::MonLayoutResult& result);
[[nodiscard]] Result<producer::MonLayoutResult> decode_mon_layout(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_mon_icon_visual(const producer::MonIconVisualResult& result);
[[nodiscard]] Result<producer::MonIconVisualResult>
decode_mon_icon_visual(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_mon_indexed_portrait(const producer::MonIndexedPortraitResult& result);
[[nodiscard]] Result<producer::MonIndexedPortraitResult>
decode_mon_indexed_portrait(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_mon_portrait_visual(const producer::MonPortraitVisualResult& result);
[[nodiscard]] Result<producer::MonPortraitVisualResult>
decode_mon_portrait_visual(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_mon_page_pack(const producer::MonPagePackResult& result);
[[nodiscard]] Result<producer::MonPagePackResult> decode_mon_page_pack(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_phonebook(const producer::PhonebookResult& result);
[[nodiscard]] Result<producer::PhonebookResult> decode_phonebook(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_message_entries(const producer::MessageEntriesResult& result);
[[nodiscard]] Result<producer::MessageEntriesResult>
decode_message_entries(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_source_facts(const producer::SourceFactsResult& result);
[[nodiscard]] Result<producer::SourceFactsResult> decode_source_facts(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_overlay_words(const producer::OverlayWordsResult& result);
[[nodiscard]] Result<producer::OverlayWordsResult>
decode_overlay_words(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_field_font(const producer::FieldFontResult& result);
[[nodiscard]] Result<producer::FieldFontResult> decode_field_font(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_pokedex(const producer::PokedexResult& result);
[[nodiscard]] Result<producer::PokedexResult> decode_pokedex(const nlohmann::json& value);
[[nodiscard]] nlohmann::json
json_mon_footprint_atlas(const producer::MonFootprintAtlasResult& result);
[[nodiscard]] Result<producer::MonFootprintAtlasResult>
decode_mon_footprint_atlas(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_script_member(const producer::ScriptMemberResult& result);
[[nodiscard]] Result<producer::ScriptMemberResult>
decode_script_member(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_script_summary(const producer::ScriptSummaryResult& result);
[[nodiscard]] Result<producer::ScriptSummaryResult>
decode_script_summary(const nlohmann::json& value);

[[nodiscard]] nlohmann::json json_g3d_model(const producer::G3dModelResult& model);
[[nodiscard]] Result<producer::G3dModelResult> decode_g3d_model(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_pattern_model(const producer::PatternModelResult& pattern);
[[nodiscard]] Result<producer::PatternModelResult>
decode_pattern_model(const nlohmann::json& value);
[[nodiscard]] nlohmann::json json_building_model(const producer::BuildingModelResult& building);
[[nodiscard]] Result<producer::BuildingModelResult>
decode_building_model(const nlohmann::json& value);

} // namespace portemon::runtime::storage::snapshot_detail
