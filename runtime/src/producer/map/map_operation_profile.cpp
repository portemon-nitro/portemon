// Map and field-cell operation profile validation and identity hashing.
#include "runtime/src/producer/map/map_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

namespace {

bool valid_starter_lab(const std::optional<StarterLabSelection>& starter) {
    return !starter || (!starter->symbol.empty() && !starter->positions.empty());
}

void hash_starter_lab(codec::Sha256& producer_context,
                      const std::optional<StarterLabSelection>& starter) {
    producer_context.update_u64(starter ? 1U : 0U);
    if (!starter)
        return;
    producer_context.update_string(starter->symbol);
    producer_context.update_u64(starter->model_member_id);
    producer_context.update_u64(starter->positions.size());
    for (const auto& position : starter->positions)
        for (const std::int64_t axis : position)
            producer_context.update_u64(static_cast<std::uint64_t>(axis));
}

} // namespace

bool valid_field_cell_index_configuration(const FieldCellIndexOperation& configuration) {
    return valid_rom_file_path(configuration.map_matrices_path) &&
           !configuration.map_catalog.empty() &&
           configuration.output.path == "data/generated/field/cells/index.lua";
}

bool valid_world_catalog_configuration(const WorldCatalogOperation& configuration) {
    return valid_rom_file_path(configuration.map_matrices_path) &&
           !configuration.map_catalog.empty() &&
           configuration.output.path == "data/generated/world.lua";
}

bool valid_field_cell_configuration(const FieldCellOperation& configuration) {
    return valid_starter_lab(configuration.starter_lab) &&
           std::is_sorted(configuration.terminal_model_members.begin(),
                          configuration.terminal_model_members.end()) &&
           std::adjacent_find(configuration.terminal_model_members.begin(),
                              configuration.terminal_model_members.end()) ==
               configuration.terminal_model_members.end();
}

bool valid_map_configuration(const MapOperation& configuration) {
    if (!valid_rom_file_path(configuration.area_data_path) ||
        !valid_rom_file_path(configuration.light_profile_path) ||
        configuration.map_catalog.empty() ||
        configuration.map_directory.directory != "data/generated/maps/" ||
        !configuration.map_directory.suffix.empty() ||
        configuration.map_directory.min_digits != 4 ||
        !valid_starter_lab(configuration.starter_lab))
        return false;
    for (std::size_t index = 0; index < configuration.map_catalog.size(); ++index) {
        const auto& map = configuration.map_catalog[index];
        if (map.symbol.empty() || map.map_code.empty() || map.map_section.empty() ||
            map.follow_mode.empty() ||
            (index != 0 && configuration.map_catalog[index - 1].id >= map.id))
            return false;
    }
    return true;
}

bool valid_map_data_configuration(const MapDataOperation& configuration) {
    if (configuration.map_catalog.empty() || configuration.source_paths.size() != 7U ||
        configuration.archives.size() != 7U || configuration.trainer_ranges.size() != 2U ||
        configuration.trainer_sight_types.empty() ||
        configuration.transition_environments.empty() || configuration.battle_backgrounds.empty() ||
        configuration.field_move_policy.union_colosseum.empty() ||
        configuration.field_move_policy.entry_flypoints.empty() ||
        configuration.obstacle_kinds.empty() ||
        configuration.apricorn.tree_by_index.size() != 31U ||
        configuration.apricorn.tree_sprite_id_by_key.empty() ||
        configuration.movement_types.size() != 57U || configuration.std_scripts.names.empty() ||
        configuration.mon_species_keys.empty() ||
        configuration.audio.flag_music_overrides.empty() ||
        configuration.audio.traversal_overrides.empty() ||
        configuration.audio.soundplates.empty() || configuration.rock_smash_tables.size() != 3U ||
        configuration.field.directory != "data/generated/field/maps/" ||
        configuration.field.suffix != "/field.lua" ||
        configuration.dependencies.directory != "data/generated/field/maps/" ||
        configuration.dependencies.suffix != "/dependencies.lua" ||
        configuration.marker.directory != "data/generated/field/maps/" ||
        configuration.marker.suffix != "/complete")
        return false;
    for (const std::string& path : configuration.source_paths) {
        if (!valid_rom_file_path(path))
            return false;
    }
    return true;
}

void hash_world_catalog_configuration(codec::Sha256& producer_context,
                                      const WorldCatalogOperation& configuration) {
    producer_context.update_string(configuration.map_matrices_path);
    for (const SourceMapRecord& map : configuration.map_catalog) {
        producer_context.update_u64(map.id);
        producer_context.update_string(map.symbol);
        producer_context.update_string(map.map_code);
        producer_context.update_u64(map.matrix_member_id);
        producer_context.update_u64(map.area_data_member_id);
        producer_context.update_string(map.map_section);
        producer_context.update_u64(map.map_section_native_id);
        producer_context.update_string(map.follow_mode);
        producer_context.update_u64(map.mom_call_intro_param);
        producer_context.update_u64(map.outgoing_calls ? 1U : 0U);
        producer_context.update_u64(map.incoming_calls ? 1U : 0U);
    }
    producer_context.update_string(configuration.output.path);
}

void hash_field_cell_configuration(codec::Sha256& producer_context,
                                   const FieldCellOperation& configuration) {
    for (const std::string& source_path : configuration.source_paths)
        producer_context.update_string(source_path);
    for (const SourceMapRecord& map : configuration.map_catalog) {
        producer_context.update_u64(map.id);
        producer_context.update_string(map.symbol);
        producer_context.update_string(map.map_code);
        producer_context.update_u64(map.matrix_member_id);
        producer_context.update_u64(map.area_data_member_id);
        producer_context.update_string(map.map_section);
        producer_context.update_u64(map.map_section_native_id);
        producer_context.update_string(map.follow_mode);
        producer_context.update_u64(map.mom_call_intro_param);
        producer_context.update_u64(map.outgoing_calls ? 1U : 0U);
        producer_context.update_u64(map.incoming_calls ? 1U : 0U);
    }
    producer_context.update_u64(configuration.terminal_model_members.size());
    for (const std::uint32_t member_id : configuration.terminal_model_members)
        producer_context.update_u64(member_id);
    for (const SelectorIdOutput* output :
         {&configuration.cell, &configuration.collision, &configuration.terrain,
          &configuration.dependencies, &configuration.marker}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
    }
    producer_context.update_string(configuration.model_directory);
    producer_context.update_string(configuration.model_suffix);
    producer_context.update_string(configuration.texture_bank_directory);
    producer_context.update_string(configuration.texture_bank_suffix);
    producer_context.update_string(configuration.model_descriptor_directory);
    producer_context.update_string(configuration.model_descriptor_suffix);
    hash_starter_lab(producer_context, configuration.starter_lab);
}

void hash_map_data_configuration(codec::Sha256& producer_context,
                                 const MapDataOperation& configuration) {
    for (const std::string& source_path : configuration.source_paths)
        producer_context.update_string(source_path);
    for (const MapDataArchiveIdentity& archive : configuration.archives) {
        producer_context.update_string(archive.symbol);
        producer_context.update_string(archive.alias);
        producer_context.update_u64(archive.narc_id);
    }
    for (const MapCatalogRecord& map : configuration.map_catalog) {
        producer_context.update_u64(map.id);
        producer_context.update_string(map.symbol);
        producer_context.update_string(map.map_code);
        producer_context.update_u64(map.wild_encounter_member_id);
        producer_context.update_u64(map.area_data_member_id);
        producer_context.update_u64(map.move_model_bank);
        producer_context.update_u64(map.world_map_x);
        producer_context.update_u64(map.world_map_y);
        producer_context.update_u64(map.matrix_member_id);
        producer_context.update_u64(map.scripts_member_id);
        producer_context.update_u64(map.script_header_member_id);
        producer_context.update_u64(map.message_member_id);
        producer_context.update_string(map.day_music);
        producer_context.update_string(map.night_music);
        producer_context.update_u64(map.event_member_id);
        producer_context.update_string(map.map_section);
        producer_context.update_u64(map.map_section_native_id);
        producer_context.update_u64(map.area_icon);
        producer_context.update_u64(map.mom_call_intro_param);
        producer_context.update_string(map.region);
        producer_context.update_u64(map.weather);
        producer_context.update_string(map.map_type);
        producer_context.update_u64(map.camera_type);
        producer_context.update_string(map.follow_mode);
        producer_context.update_string(map.battle_background);
        producer_context.update_u64(map.bike_allowed ? 1U : 0U);
        producer_context.update_u64(map.running_allowed_unused ? 1U : 0U);
        producer_context.update_u64(map.escape_rope_allowed ? 1U : 0U);
        producer_context.update_u64(map.fly_allowed ? 1U : 0U);
        producer_context.update_u64(map.outgoing_calls ? 1U : 0U);
        producer_context.update_u64(map.incoming_calls ? 1U : 0U);
        producer_context.update_u64(map.radio_signal ? 1U : 0U);
    }
    for (const MapDataTrainerRange& range : configuration.trainer_ranges) {
        producer_context.update_u64(range.range_start);
        producer_context.update_string(range.partner);
    }
    for (const MapDataSightType& entry : configuration.trainer_sight_types) {
        producer_context.update_u64(entry.id);
        producer_context.update_u64(entry.value);
    }
    for (const MapDataTransitionEnvironment& entry : configuration.transition_environments) {
        producer_context.update_string(entry.map_type);
        producer_context.update_string(entry.environment);
    }
    for (const std::string& background : configuration.battle_backgrounds)
        producer_context.update_string(background);
    producer_context.update_string(configuration.field_move_policy.alph_flash_room);
    producer_context.update_string(configuration.field_move_policy.alph_escape_rope_room);
    producer_context.update_string(configuration.field_move_policy.ice_path_b2f);
    for (const std::string& symbol : configuration.field_move_policy.union_colosseum)
        producer_context.update_string(symbol);
    for (const MapDataFlypoint& entry : configuration.field_move_policy.entry_flypoints) {
        producer_context.update_string(entry.symbol);
        producer_context.update_u64(entry.index);
    }
    for (const MapDataObstacleKind& entry : configuration.obstacle_kinds) {
        producer_context.update_u64(entry.sprite_id);
        producer_context.update_string(entry.kind);
    }
    for (const MapDataApricornTree& entry : configuration.apricorn.tree_by_index) {
        producer_context.update_u64(entry.index);
        producer_context.update_string(entry.key);
    }
    for (const MapDataApricornSprite& entry : configuration.apricorn.tree_sprite_id_by_key) {
        producer_context.update_string(entry.key);
        producer_context.update_u64(entry.sprite_id);
    }
    producer_context.update_u64(configuration.apricorn.depleted_tree_sprite_id);
    for (const std::string& name : configuration.movement_types)
        producer_context.update_string(name);
    for (const MapDataStdScriptName& name : configuration.std_scripts.names) {
        producer_context.update_u64(name.id);
        producer_context.update_string(name.value);
    }
    for (const MapDataStdScriptGroup& group : configuration.std_scripts.groups) {
        producer_context.update_u64(group.threshold);
        producer_context.update_u64(group.member);
    }
    for (const MapDataSpeciesKey& key : configuration.mon_species_keys) {
        producer_context.update_u64(key.id);
        producer_context.update_string(key.key);
    }
    for (const MapDataFlagOverride& rule : configuration.audio.flag_music_overrides) {
        producer_context.update_string(rule.map);
        producer_context.update_u64(rule.flag_id);
        producer_context.update_string(rule.sequence);
    }
    for (const MapDataTraversalOverride& rule : configuration.audio.traversal_overrides) {
        producer_context.update_string(rule.traversal);
        producer_context.update_string(rule.sequence);
        producer_context.update_u64(
            rule.unless_flag_id.value_or(std::numeric_limits<std::uint32_t>::max()));
    }
    for (const MapDataSoundplate& plate : configuration.audio.soundplates) {
        producer_context.update_u64(plate.sound_id);
        producer_context.update_string(plate.sequence);
        producer_context.update_u64(plate.use_field_music_bank ? 1U : 0U);
        for (std::uint32_t level : plate.ambient_levels)
            producer_context.update_u64(level);
        producer_context.update_u64(plate.disable_when ? plate.disable_when->flag_id
                                                       : std::numeric_limits<std::uint32_t>::max());
        if (plate.disable_when && plate.disable_when->map)
            producer_context.update_string(*plate.disable_when->map);
    }
    for (std::uint32_t target : configuration.audio.bgm_duck_targets)
        producer_context.update_u64(target);
    for (const MapDataRockSmashTable& table : configuration.rock_smash_tables) {
        producer_context.update_u64(table.table_type);
        for (const std::string& item : table.items)
            producer_context.update_string(item);
    }
    for (std::uint32_t weight : configuration.headbutt_slot_weights)
        producer_context.update_u64(weight);
    for (const SelectorIdOutput* output :
         {&configuration.field, &configuration.dependencies, &configuration.marker}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
    }
}
} // namespace portemon::runtime::producer::operation_detail
