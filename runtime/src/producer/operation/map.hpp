// Field-cell, map and map-data operation inputs, plus source inventory records.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

// One map-scoped runtime-prop selection (the starter_lab catalog): when a
// map's catalog symbol matches, its scene carries the selected building
// model as a runtime prop at the catalogued prop-base positions.
struct StarterLabSelection final {
    std::string symbol;
    std::uint32_t model_member_id = 0;
    std::vector<std::array<std::int64_t, 3>> positions;
};

// Recipe-declared rebinding of one interior build model's animation
// records onto another's descriptor (the Cianwood water/winch records).
struct FieldCellExtraClipBinding final {
    std::uint32_t target_member_id = 0;
    std::uint32_t source_member_id = 0;
    std::string id_prefix;
    bool per_record_index = false;
    bool first_clip_only = false;
    bool interior_only = false;
    friend bool operator==(const FieldCellExtraClipBinding&,
                           const FieldCellExtraClipBinding&) = default;
};

struct FieldCellOperation final {
    std::array<std::string, 13> source_paths;
    std::vector<SourceMapRecord> map_catalog;
    std::optional<StarterLabSelection> starter_lab;
    std::vector<std::uint32_t> terminal_model_members;
    std::vector<FieldCellExtraClipBinding> extra_clip_bindings;
    SelectorIdOutput cell;
    SelectorIdOutput collision;
    SelectorIdOutput terrain;
    SelectorIdOutput dependencies;
    SelectorIdOutput marker;
    std::string model_directory;
    std::string model_suffix;
    std::string texture_bank_directory;
    std::string texture_bank_suffix;
    std::string model_descriptor_directory;
    std::string model_descriptor_suffix;
};

struct FieldCellIndexOperation final {
    std::string map_matrices_path;
    std::vector<SourceMapRecord> map_catalog;
    FileOutput output;
};

struct WorldCatalogOperation final {
    std::string map_matrices_path;
    std::vector<SourceMapRecord> map_catalog;
    FileOutput output;
};

struct MapCatalogRecord final {
    std::uint32_t id;
    std::string symbol;
    std::string map_code;
    std::uint32_t wild_encounter_member_id;
    std::uint32_t area_data_member_id;
    std::uint32_t move_model_bank;
    std::uint32_t world_map_x;
    std::uint32_t world_map_y;
    std::uint32_t matrix_member_id;
    std::uint32_t scripts_member_id;
    std::uint32_t script_header_member_id;
    std::uint32_t message_member_id;
    std::string day_music;
    std::string night_music;
    std::uint32_t event_member_id;
    std::string map_section;
    std::uint16_t map_section_native_id;
    std::uint32_t area_icon;
    std::uint32_t mom_call_intro_param;
    std::string region;
    std::uint32_t weather;
    std::string map_type;
    std::uint32_t camera_type;
    std::string follow_mode;
    std::string battle_background;
    bool bike_allowed;
    bool running_allowed_unused;
    bool escape_rope_allowed;
    bool fly_allowed;
    bool outgoing_calls;
    bool incoming_calls;
    bool radio_signal;
    friend bool operator==(const MapCatalogRecord&, const MapCatalogRecord&) = default;
};

struct MapDirectoryOutput final {
    std::string directory;
    std::string suffix;
    std::uint8_t min_digits;
    friend bool operator==(const MapDirectoryOutput&, const MapDirectoryOutput&) = default;
};

// One HGSS fog preset by weather id, supplied by the Lua recipe: the
// single preset table lives in the recipe, and the map/map-data
// compilers only project the selected entry.
struct FogPreset final {
    bool enabled = false;
    std::uint32_t slope = 0;
    std::uint32_t offset = 0;
    std::uint32_t color = 0;
    std::uint32_t alpha = 0;
    bool flash_table = false;
    friend bool operator==(const FogPreset&, const FogPreset&) = default;
};

struct MapOperation final {
    std::string area_data_path;
    std::string light_profile_path;
    std::vector<MapCatalogRecord> map_catalog;
    MapDirectoryOutput map_directory;
    std::optional<StarterLabSelection> starter_lab;
    std::vector<FogPreset> fog_presets;
};

// Closed single-map field-data policy for hgss.map_data. Every table below
// is evaluated Lua source data frozen in the profile; the native handler
// implements only the checked decode and current FieldMapDataCache encoding.
struct MapDataTrainerRange final {
    std::uint32_t range_start;
    std::string partner;
};

struct MapDataSightType final {
    std::uint32_t id;
    std::uint32_t value;
};

struct MapDataTransitionEnvironment final {
    std::string map_type;
    std::string environment;
};

struct MapDataFlypoint final {
    std::string symbol;
    std::uint32_t index;
};

struct MapDataFieldMovePolicy final {
    std::string alph_flash_room;
    std::string alph_escape_rope_room;
    std::string ice_path_b2f;
    std::vector<std::string> union_colosseum;
    std::vector<MapDataFlypoint> entry_flypoints;
};

struct MapDataObstacleKind final {
    std::uint32_t sprite_id;
    std::string kind;
};

struct MapDataApricornTree final {
    std::uint32_t index;
    std::string key;
};

struct MapDataApricornSprite final {
    std::string key;
    std::uint32_t sprite_id;
};

struct MapDataApricorn final {
    std::vector<MapDataApricornTree> tree_by_index;
    std::vector<MapDataApricornSprite> tree_sprite_id_by_key;
    std::uint32_t depleted_tree_sprite_id;
};

struct MapDataStdScriptName final {
    std::uint32_t id;
    std::string value;
};

struct MapDataStdScriptGroup final {
    std::uint32_t threshold;
    std::uint32_t member;
};

struct MapDataStdScripts final {
    std::vector<MapDataStdScriptName> names;
    std::vector<MapDataStdScriptGroup> groups;
};

struct MapDataSpeciesKey final {
    std::uint32_t id;
    std::string key;
};

struct MapDataFlagOverride final {
    std::string map;
    std::uint32_t flag_id;
    std::string sequence;
};

struct MapDataTraversalOverride final {
    std::string traversal;
    std::string sequence;
    std::optional<std::uint32_t> unless_flag_id;
};

struct MapDataSoundDisable final {
    std::uint32_t flag_id;
    std::optional<std::string> map;
};

struct MapDataSoundplate final {
    std::uint32_t sound_id;
    std::string sequence;
    bool use_field_music_bank;
    std::array<std::uint32_t, 3> ambient_levels;
    std::optional<MapDataSoundDisable> disable_when;
};

struct MapDataAudio final {
    std::vector<MapDataFlagOverride> flag_music_overrides;
    std::vector<MapDataTraversalOverride> traversal_overrides;
    std::vector<MapDataSoundplate> soundplates;
    std::array<std::uint32_t, 3> bgm_duck_targets;
};

struct MapDataRockSmashTable final {
    std::uint32_t table_type;
    std::array<std::string, 8> items;
};

struct MapDataArchiveIdentity final {
    std::string symbol;
    std::string alias;
    std::uint32_t narc_id;
};

struct MapDataOperation final {
    std::array<std::string, 7> source_paths;
    std::array<MapDataArchiveIdentity, 7> archives;
    std::vector<MapCatalogRecord> map_catalog;
    std::vector<MapDataTrainerRange> trainer_ranges;
    std::vector<MapDataSightType> trainer_sight_types;
    std::vector<MapDataTransitionEnvironment> transition_environments;
    std::vector<std::string> battle_backgrounds;
    MapDataFieldMovePolicy field_move_policy;
    std::vector<MapDataObstacleKind> obstacle_kinds;
    MapDataApricorn apricorn;
    std::vector<std::string> movement_types;
    MapDataStdScripts std_scripts;
    std::vector<MapDataSpeciesKey> mon_species_keys;
    MapDataAudio audio;
    std::vector<MapDataRockSmashTable> rock_smash_tables;
    std::array<std::uint32_t, 6> headbutt_slot_weights;
    std::vector<FogPreset> fog_presets;
    SelectorIdOutput field;
    SelectorIdOutput dependencies;
    SelectorIdOutput marker;
};
struct SourceCellSelector final {
    std::uint32_t matrix_member_id;
    std::uint32_t index;
    friend bool operator==(const SourceCellSelector&, const SourceCellSelector&) = default;
};
struct SourceCellDescriptor final {
    SourceCellSelector selector;
    std::uint32_t x;
    std::uint32_t z;
    std::uint32_t map_header_id;
    std::uint32_t altitude;
    std::uint32_t land_data_member_id;
    std::uint32_t area_data_member_id;
    // A headerless matrix shared by several logical maps carries no
    // intrinsic logical map; the active map owns the cell at runtime.
    bool headerless = false;
    // Safari alternate descriptors (matrix 212 only): the area type
    // whose substituted land member this variant compiles against.
    std::optional<std::uint32_t> area_type;
    friend bool operator==(const SourceCellDescriptor&, const SourceCellDescriptor&) = default;
};

struct SourceCellMatrix final {
    std::uint32_t matrix_member_id;
    std::uint32_t width;
    std::uint32_t height;
    std::vector<SourceCellDescriptor> cells;
    std::vector<SourceCellDescriptor> safari_variants;
    friend bool operator==(const SourceCellMatrix&, const SourceCellMatrix&) = default;
};

struct SourceMapCells final {
    std::uint32_t map_id;
    std::vector<SourceCellSelector> cells;
    friend bool operator==(const SourceMapCells&, const SourceMapCells&) = default;
};

struct SourceAudioSequence final {
    std::uint32_t sequence_id;
    std::optional<std::string> symbol;
    std::uint32_t bank_id;
    friend bool operator==(const SourceAudioSequence&, const SourceAudioSequence&) = default;
};

struct SourceExcludedMap final {
    std::uint32_t map_id;
    std::string reason;
    friend bool operator==(const SourceExcludedMap&, const SourceExcludedMap&) = default;
};

// Compact, value-only discovery facts consumed by Lua planning and native dependents.
struct SourceInventory final {
    std::vector<std::uint32_t> map_ids;
    std::vector<std::uint32_t> message_bank_ids;
    std::vector<std::uint32_t> map_data_ids;
    std::vector<SourceCellSelector> cells;
    std::vector<SourceCellMatrix> cell_index;
    std::vector<SourceMapCells> map_cells;
    std::vector<std::uint32_t> script_member_ids;
    std::vector<SourceScriptMember> script_members;
    std::vector<std::uint32_t> skipped_script_member_ids;
    std::string script_generation_key;
    std::string script_marker;
    std::string script_member_schema;
    std::vector<std::uint32_t> audio_bank_ids;
    std::vector<SourceAudioSequence> audio_sequences;
    std::vector<SourceExcludedMap> excluded_maps;
    friend bool operator==(const SourceInventory&, const SourceInventory&) = default;
};

} // namespace portemon::runtime::producer
