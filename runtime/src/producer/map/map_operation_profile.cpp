// Map and field-cell operation profile validation.
#include "runtime/src/producer/map/map_operation.hpp"

namespace portemon::runtime::producer::operation_detail {

namespace {

bool valid_starter_lab(const std::optional<StarterLabSelection>& starter) {
    return !starter || (!starter->symbol.empty() && !starter->positions.empty());
}

} // namespace

bool valid_field_cell_index_configuration(const FieldCellIndexOperation& configuration) {
    return valid_rom_file_path(configuration.map_matrices_path) &&
           !configuration.map_catalog.empty() && valid_output_path(configuration.output.path);
}

bool valid_world_catalog_configuration(const WorldCatalogOperation& configuration) {
    return valid_rom_file_path(configuration.map_matrices_path) &&
           !configuration.map_catalog.empty() && valid_output_path(configuration.output.path);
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
        !valid_generated_file_path(configuration.map_directory.directory + "0" +
                                   configuration.map_directory.suffix) ||
        (configuration.map_directory.suffix.find('/') != std::string::npos) ||
        configuration.map_directory.min_digits > 10U ||
        !valid_starter_lab(configuration.starter_lab) || configuration.fog_presets.size() != 14U)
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
    if (configuration.map_catalog.empty() || configuration.fog_presets.size() != 14U ||
        configuration.source_paths.size() != 7U || configuration.archives.size() != 7U ||
        configuration.trainer_ranges.size() != 2U || configuration.trainer_sight_types.empty() ||
        configuration.transition_environments.empty() || configuration.battle_backgrounds.empty() ||
        configuration.field_move_policy.union_colosseum.empty() ||
        configuration.field_move_policy.entry_flypoints.empty() ||
        configuration.obstacle_kinds.empty() || configuration.apricorn.tree_by_index.empty() ||
        configuration.apricorn.tree_sprite_id_by_key.empty() ||
        configuration.movement_types.empty() || configuration.std_scripts.names.empty() ||
        configuration.mon_species_keys.empty() ||
        configuration.audio.flag_music_overrides.empty() ||
        configuration.audio.traversal_overrides.empty() ||
        configuration.audio.soundplates.empty() || configuration.rock_smash_tables.empty() ||
        !valid_generated_file_path(configuration.field.directory + "0" +
                                   configuration.field.suffix) ||
        !valid_generated_file_path(configuration.dependencies.directory + "0" +
                                   configuration.dependencies.suffix) ||
        !valid_generated_file_path(configuration.marker.directory + "0" +
                                   configuration.marker.suffix))
        return false;
    for (const std::string& path : configuration.source_paths) {
        if (!valid_rom_file_path(path))
            return false;
    }
    return true;
}

} // namespace portemon::runtime::producer::operation_detail
