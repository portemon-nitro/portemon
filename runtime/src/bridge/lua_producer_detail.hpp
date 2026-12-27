// Shared Lua push helpers for producer metadata projections.
#pragma once

#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

struct lua_State;

namespace portemon::runtime::bridge::lua_producer_detail {

void push_string_field(lua_State* state, int table, const char* name, const std::string& value);
// One-line field setters for metadata projections (push + setfield).
void set_field(lua_State* state, int table, const char* name, const std::string& value);
void set_field(lua_State* state, int table, const char* name, bool value);
void set_field(lua_State* state, int table, const char* name, double value);
void set_field(lua_State* state, int table, const char* name, std::int64_t value);
void set_field(lua_State* state, int table, const char* name, std::uint32_t value);
void set_field(lua_State* state, int table, const char* name,
               const std::optional<std::string>& value);
void set_field(lua_State* state, int table, const char* name, const producer::LiteralValue& value);
void set_field(lua_State* state, int table, const char* name,
               const std::vector<std::uint32_t>& value);
void push_literal_value(lua_State* state, const producer::LiteralValue& value);
int lua_array_length(std::size_t size);
int lua_array_index(std::size_t zero_based_index);
void push_raster_compose_metadata(lua_State* state, const producer::RasterComposeResult& result);
void push_raster_pack_metadata(lua_State* state, const producer::RasterPackResult& result);
void push_raster_metrics_metadata(lua_State* state, const producer::RasterMetricsResult& result);
void push_raster_indexed_highlights_metadata(lua_State* state,
                                             const producer::RasterIndexedHighlightsResult& result);

void push_id_sequence(lua_State* state, const std::vector<std::uint32_t>& ids);
// Emits one SourceInspectionResult (lua_inspection.cpp); signature
// matches the protected-emit function pointer used for tickets.
int inspection_take_emit(lua_State* state, void* data);
void push_g2d_cell_metadata(lua_State* state, const producer::G2dCellResult& cell);
void push_g2d_cell_bank_metadata(lua_State* state, const producer::G2dCellBankResult& bank);
void push_g2d_archive_scan_metadata(lua_State* state, const producer::G2dArchiveScanResult& scan);
void push_g2d_tiles_metadata(lua_State* state, const producer::G2dTilesResult& tiles);
void push_g2d_animation_metadata(lua_State* state, const producer::G2dAnimationResult& animation);
void push_g2d_animation_bank_metadata(lua_State* state,
                                      const producer::G2dAnimationBankResult& bank);
void push_picture_tracks_metadata(lua_State* state, const producer::PictureTracksResult& tracks);
void push_follower_model_textures_metadata(lua_State* state,
                                           const producer::FollowerModelTexturesResult& textures);
void push_resdat_validate_metadata(lua_State* state, const producer::ResdatValidateResult& resdat);
void push_g2d_palette_metadata(lua_State* state, const producer::G2dPaletteResult& palette);
void push_g2d_animation_metadata_metadata(
    lua_State* state, const producer::G2dAnimationMetadataResult& animation_metadata);
void push_g2d_screen_metadata(lua_State* state, const producer::G2dScreenResult& screen);
void push_g2d_screen_renders_metadata(lua_State* state,
                                      const producer::G2dScreenRendersResult& renders);
void push_g2d_resdat_frames_metadata(lua_State* state, const producer::ResdatFramesResult& resdat);

void push_audio_catalog_metadata(lua_State* state, const producer::AudioCatalogResult& catalog);
void push_audio_summary_metadata(lua_State* state, const producer::AudioSummaryResult& summary);
void push_pokemon_care_catalog_metadata(lua_State* state,
                                        const producer::PokemonCareCatalogResult& care);
void push_g2d_catalog_resources_metadata(lua_State* state,
                                         const producer::G2dCatalogResourcesResult& result);
void push_battle_scene_metadata(lua_State* state, const producer::BattleSceneResult& result);
void push_battle_effect_metadata(lua_State* state, const producer::BattleEffectResult& result);
void push_follower_interactions_catalog_metadata(
    lua_State* state, const producer::FollowerInteractionsCatalogResult& result);
void push_field_actor_visuals_metadata(lua_State* state,
                                       const producer::FieldActorVisualsResult& result);
void push_field_actor_loader_visuals_metadata(
    lua_State* state, const producer::FieldActorLoaderVisualsResult& result);

void push_mon_indexed_portrait_metadata(lua_State* state,
                                        const producer::MonIndexedPortraitResult& indexed);
void push_mon_layout_metadata(lua_State* state, const producer::MonLayoutResult& layout);
void push_mon_page_pack_metadata(lua_State* state, const producer::MonPagePackResult& pack);
void push_mon_catalog_metadata(lua_State* state, const producer::MonCatalogResult& catalog);
void push_mon_icon_visual_metadata(lua_State* state, const producer::MonIconVisualResult& visual);

void push_mon_footprint_atlas_metadata(lua_State* state,
                                       const producer::MonFootprintAtlasResult& atlas);
void push_phonebook_metadata(lua_State* state, const producer::PhonebookResult& phonebook);
void push_message_entries_metadata(lua_State* state,
                                   const producer::MessageEntriesResult& messages);
void push_overlay_words_metadata(lua_State* state, const producer::OverlayWordsResult& overlay);
void push_field_font_metadata(lua_State* state, const producer::FieldFontResult& font);
void push_pokedex_metadata(lua_State* state, const producer::PokedexResult& pokedex);
void push_source_facts_metadata(lua_State* state, const producer::SourceFactsResult& facts);

void push_script_member_metadata(lua_State* state, const producer::ScriptMemberResult& member);
void push_script_summary_metadata(lua_State* state, const producer::ScriptSummaryResult& summary);
void push_source_inventory_metadata(lua_State* state, const producer::SourceInventory& inventory);

void push_g3d_model_metadata(lua_State* state, const producer::G3dModelResult& model);
void push_pattern_model_metadata(lua_State* state, const producer::PatternModelResult& pattern);
void push_building_model_metadata(lua_State* state, const producer::BuildingModelResult& building);

} // namespace portemon::runtime::bridge::lua_producer_detail
