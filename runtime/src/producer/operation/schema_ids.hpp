// Canonical native schema identifiers shared by profile admission and
// operation validation. One spelling per identifier; encoders that emit a
// schema must use these constants instead of repeating the literal.
#pragma once

#include <string_view>

namespace portemon::runtime::producer::schema_ids {

inline constexpr std::string_view map_cache_format = "map-cache-v8";
inline constexpr std::string_view map_scene_schema = "g4-map-scene-v15";
inline constexpr std::string_view map_terrain_schema = "g4-terrain-surfaces-v1";
inline constexpr std::string_view model_schema = "g4-model-v7";
inline constexpr std::string_view world_schema = "g4-world-v2";
inline constexpr std::string_view field_cell_cache_format = "field-cell-cache-v4";
inline constexpr std::string_view field_cell_index_schema = "g4-field-cell-index-v3";
inline constexpr std::string_view field_cell_schema = "g4-field-cell-v5";
inline constexpr std::string_view field_camera_cache_format = "g4-field-camera-cache-v1";
inline constexpr std::string_view field_camera_schema = "g4-field-camera-profiles-v1";
inline constexpr std::string_view field_map_cache_format = "g4-field-map-cache-v2";
inline constexpr std::string_view field_map_schema = "g4-field-map-v20";
inline constexpr std::string_view script_cache_format = "script-cache-v8";
inline constexpr std::string_view script_index_schema = "g4-script-index-v6";
inline constexpr std::string_view script_member_schema = "g4-script-member-v2";
inline constexpr std::string_view field_weather_cache_format = "field-weather-cache-v1";
inline constexpr std::string_view field_weather_schema = "g4-field-weather-v1";
inline constexpr std::string_view field_emotes_cache_format = "field-emotes-cache-v4";
inline constexpr std::string_view field_emote_schema = "g4-field-emote-v3";
inline constexpr std::string_view mon_cache_format = "mon-cache-v6";
inline constexpr std::string_view mon_catalog_schema = "g4-mon-catalog-v8";
inline constexpr std::string_view mon_icon_manifest_schema = "g4-mon-icon-manifest-v2";
inline constexpr std::string_view mon_portrait_manifest_schema = "g4-mon-portrait-manifest-v3";
inline constexpr std::string_view battle_data_cache_format = "battle-data-cache-v5";
inline constexpr std::string_view battle_data_schema = "g4-battle-data-v5";
inline constexpr std::string_view trainer_catalog_cache_format = "trainer-catalog-cache-v3";
inline constexpr std::string_view trainer_catalog_schema = "g4-trainer-catalog-v3";
inline constexpr std::string_view encounter_catalog_cache_format = "encounter-catalog-cache-v5";
inline constexpr std::string_view encounter_catalog_schema = "g4-encounter-catalog-v5";
inline constexpr std::string_view item_cache_format = "item-cache-v7";
inline constexpr std::string_view item_catalog_schema = "g4-item-catalog-v7";
inline constexpr std::string_view item_provenance_schema = "g4-item-provenance-v1";
inline constexpr std::string_view item_icons_schema = "g4-item-icons-v1";
inline constexpr std::string_view item_index_schema = "g4-item-index-v1";
inline constexpr std::string_view pokemon_care_catalog_schema = "g4-pokemon-care-catalog-v2";
inline constexpr std::string_view audio_cache_format = "g4-audio-cache-v1";
inline constexpr std::string_view audio_index_schema = "g4-audio-index-v5";
inline constexpr std::string_view audio_sequence_schema = "g4-audio-sequence-v9";
inline constexpr std::string_view audio_bank_schema = "g4-audio-bank-v5";
inline constexpr std::string_view audio_sample_schema = "g4-audio-sample-v4";

} // namespace portemon::runtime::producer::schema_ids
