// Field-actor visuals operation inputs and result projection.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation/emit.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {

struct FieldActorArchiveInfo final {
    std::string symbol;
    std::string alias;
    std::uint32_t narc_id = 0;
    friend bool operator==(const FieldActorArchiveInfo&, const FieldActorArchiveInfo&) = default;
};

struct FieldActorIdleMode final {
    std::uint32_t family = 0;
    std::string mode;
    friend bool operator==(const FieldActorIdleMode&, const FieldActorIdleMode&) = default;
};

struct FieldActorGestureBinding final {
    std::uint32_t range_index = 0;
    std::string name;
    double offset_x = 0.0;
    double offset_y = 0.0;
    double offset_z = 0.0;
    friend bool operator==(const FieldActorGestureBinding&,
                           const FieldActorGestureBinding&) = default;
};

struct FieldActorGestureGroup final {
    std::string key;
    std::vector<FieldActorGestureBinding> gestures;
    friend bool operator==(const FieldActorGestureGroup&, const FieldActorGestureGroup&) = default;
};

struct FieldActorFacingShift final {
    std::string direction;
    std::int32_t x = 0;
    std::int32_t z = 0;
    friend bool operator==(const FieldActorFacingShift&, const FieldActorFacingShift&) = default;
};

struct FieldActorAvatarState final {
    std::string state;
    std::uint32_t sprite_id = 0;
    friend bool operator==(const FieldActorAvatarState&, const FieldActorAvatarState&) = default;
};

struct FieldActorAvatar final {
    std::string id;
    std::uint32_t gender = 0;
    std::vector<FieldActorAvatarState> states;
    friend bool operator==(const FieldActorAvatar&, const FieldActorAvatar&) = default;
};

struct FieldActorApricornPair final {
    std::string key;
    std::uint32_t sprite_id = 0;
    friend bool operator==(const FieldActorApricornPair&, const FieldActorApricornPair&) = default;
};

// hgss.field_actor_visuals: decode the overlay-1 actor tables and compile
// every selected sprite (map actors plus remapped follower visuals) into
// one visual definition and one RGBA atlas per sprite, published through
// id-bound outputs at their final cache paths. The result carries the
// index/provenance literals and the dependency-fact projection the Lua
// finalizer needs to reproduce the preserved marker and to assert the
// follower capability and collision contracts over the published set.
struct FieldActorVisualsOperation final {
    std::string overlay_cpu;
    std::uint32_t overlay_id = 0;
    std::string models_path;
    std::string statics_path;
    std::string follower_params_path;
    std::string zone_events_path;
    FieldActorArchiveInfo models_info;
    FieldActorArchiveInfo statics_info;
    FieldActorArchiveInfo follower_params_info;
    std::uint32_t graphics_address = 0;
    std::uint32_t expected_record_count = 0;
    std::uint32_t expected_terminator_offset = 0;
    std::uint32_t descriptors_address = 0;
    std::uint32_t descriptor_count = 0;
    std::uint32_t model_keys_address = 0;
    std::uint32_t timeline_keys_address = 0;
    std::uint32_t effect_flags_address = 0;
    std::uint32_t effect_flags_count = 0;
    std::uint32_t static_descriptor = 0;
    std::uint32_t static_table_address = 0;
    std::uint32_t static_table_count = 0;
    std::uint32_t reflection_member_id = 0;
    std::uint32_t large_reflection_member_id = 0;
    std::uint32_t no_visual_sprite_id = 0;
    std::uint32_t variable_first = 0;
    std::uint32_t variable_last = 0;
    std::uint32_t manifest_schema = 0;
    std::string provenance_repo;
    std::string cache_format;
    std::string map_catalog_version;
    std::string visual_schema;
    std::string index_schema;
    std::string provenance_schema;
    std::string rom_version_id;
    std::vector<std::string> direction_order;
    double pivot_x = 0.0;
    double pivot_y = 0.0;
    double model_offset_x = 0.0;
    double model_offset_y = 0.0;
    double model_offset_z = 0.0;
    std::string billboard_mode;
    bool mirror_east_west = false;
    std::uint32_t source_units_per_tile = 0;
    double follower_display_offset = 0.0;
    std::vector<std::uint32_t> avatar_sprite_ids;
    std::vector<std::uint32_t> ripe_apricorn_sprite_ids;
    std::vector<std::uint32_t> apricorn_selection_sprite_ids;
    std::vector<std::uint32_t> map_event_member_ids;
    std::vector<std::uint32_t> param_indexes;
    std::uint32_t follower_sprite_base = 0;
    std::uint32_t follower_visual_base = 0;
    std::vector<FieldActorIdleMode> idle_modes;
    std::vector<std::string> legend_bird_keys;
    std::vector<FieldActorGestureGroup> gesture_groups;
    std::vector<FieldActorFacingShift> facing_shifts_large;
    std::vector<FieldActorFacingShift> facing_shifts_standard;
    std::uint32_t large_model_key = 0;
    std::vector<FieldActorAvatar> avatars;
    std::uint32_t apricorn_depleted_tree_sprite_id = 0;
    std::vector<FieldActorApricornPair> apricorn_tree_pairs;
    std::vector<FieldActorApricornPair> apricorn_fruit_pairs;
    std::uint32_t variable_base = 0;
    IdOutput visuals_output;
    IdOutput atlases_output;
};

struct FieldActorArchiveFact final {
    std::string symbol;
    std::string alias;
    std::uint32_t narc_id = 0;
    std::uint32_t file_id = 0;
    std::string path;
    std::string sha1;
    friend bool operator==(const FieldActorArchiveFact&, const FieldActorArchiveFact&) = default;
};

// One explicitly selected loader subject: the Lua recipe names the
// atlas key (heroes/ethan, followers/<speciesId>) and the source sprite.
struct FieldActorLoaderSubject final {
    std::string key;
    std::uint32_t sprite_id = 0;
    friend bool operator==(const FieldActorLoaderSubject&,
                           const FieldActorLoaderSubject&) = default;
};

// hgss.startup_loader_visuals: compile exactly the recipe-selected
// walking subjects through the shared field-actor sprite pipeline
// (large=false, no follower remap) and publish only their atlases at
// key-bound loader paths. The result carries the per-subject frame and
// east-walk facts the Lua finalizer needs to assemble the walking
// catalog; selection and the >=2-frame contract stay in Lua.
struct FieldActorLoaderVisualsOperation final {
    std::string overlay_cpu;
    std::uint32_t overlay_id = 0;
    std::string models_path;
    std::string statics_path;
    FieldActorArchiveInfo models_info;
    FieldActorArchiveInfo statics_info;
    std::uint32_t graphics_address = 0;
    std::uint32_t expected_record_count = 0;
    std::uint32_t expected_terminator_offset = 0;
    std::uint32_t descriptors_address = 0;
    std::uint32_t descriptor_count = 0;
    std::uint32_t model_keys_address = 0;
    std::uint32_t timeline_keys_address = 0;
    std::uint32_t effect_flags_address = 0;
    std::uint32_t effect_flags_count = 0;
    std::uint32_t static_descriptor = 0;
    std::uint32_t static_table_address = 0;
    std::uint32_t static_table_count = 0;
    std::uint32_t reflection_member_id = 0;
    std::vector<std::string> direction_order;
    double pivot_x = 0.0;
    double pivot_y = 0.0;
    double model_offset_x = 0.0;
    double model_offset_y = 0.0;
    double model_offset_z = 0.0;
    double follower_display_offset = 0.0;
    std::string billboard_mode;
    bool mirror_east_west = false;
    std::uint32_t source_units_per_tile = 0;
    std::uint32_t large_model_key = 0;
    std::vector<FieldActorIdleMode> idle_modes;
    std::vector<std::string> legend_bird_keys;
    std::vector<FieldActorGestureGroup> gesture_groups;
    std::vector<FieldActorFacingShift> facing_shifts_large;
    std::vector<FieldActorFacingShift> facing_shifts_standard;
    std::vector<FieldActorLoaderSubject> subjects;
    SelectorIdOutput atlases_output;
    friend bool operator==(const FieldActorLoaderVisualsOperation&,
                           const FieldActorLoaderVisualsOperation&) = default;
};

struct FieldActorLoaderSubjectFact final {
    std::string key;
    std::string path;
    std::uint32_t sprite_id = 0;
    std::string kind;
    std::uint32_t frame_width = 0;
    std::uint32_t frame_height = 0;
    std::uint32_t frame_count = 0;
    std::optional<LiteralValue> east_walk;
    std::string atlas_sha1;
    friend bool operator==(const FieldActorLoaderSubjectFact&,
                           const FieldActorLoaderSubjectFact&) = default;
};

struct FieldActorLoaderVisualsResult final {
    std::vector<FieldActorLoaderSubjectFact> subjects;
    std::vector<std::string> atlas_paths;
    std::string overlay_span_sha1;
    std::string effect_flags_sha1;
    FieldActorArchiveFact archive;
    FieldActorArchiveFact static_archive;
    friend bool operator==(const FieldActorLoaderVisualsResult&,
                           const FieldActorLoaderVisualsResult&) = default;
};

struct FieldActorFollowerFact final {
    std::uint32_t visual_id = 0;
    std::uint32_t sprite_id = 0;
    std::string kind;
    bool all_directions_idle_walk = false;
    bool all_directions_shiny_idle = false;
    std::uint32_t distinct_idle_walk_frames = 0;
    friend bool operator==(const FieldActorFollowerFact&, const FieldActorFollowerFact&) = default;
};

struct FieldActorVisualsResult final {
    LiteralValue index;
    LiteralValue provenance;
    std::string overlay_cpu;
    std::uint32_t overlay_id = 0;
    std::uint32_t ram_address = 0;
    std::uint32_t table_offset = 0;
    std::uint32_t span_bytes = 0;
    std::string overlay_span_sha1;
    std::string effect_flags_sha1;
    FieldActorArchiveFact archive;
    FieldActorArchiveFact static_archive;
    FieldActorArchiveFact follower_params;
    std::vector<std::uint32_t> actor_sprite_ids;
    std::vector<std::uint32_t> follower_visual_ids;
    std::vector<std::uint32_t> param_indexes;
    std::vector<FieldActorFollowerFact> follower_facts;
    std::vector<std::string> visual_paths;
    std::vector<std::string> atlas_paths;
    friend bool operator==(const FieldActorVisualsResult&,
                           const FieldActorVisualsResult&) = default;
};

} // namespace portemon::runtime::producer
