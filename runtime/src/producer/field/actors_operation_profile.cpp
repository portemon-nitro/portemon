// Field-actor visuals profile validation.
#include "runtime/src/producer/field/actors_operation.hpp"

#include <bit>
#include <set>

namespace portemon::runtime::producer::operation_detail {
namespace {

bool strictly_ascending(const std::vector<std::uint32_t>& values) {
    for (std::size_t index = 1; index < values.size(); ++index)
        if (values[index - 1U] >= values[index])
            return false;
    return true;
}

} // namespace

bool valid_field_actor_visuals_configuration(const FieldActorVisualsOperation& configuration) {
    const auto archive_valid = [](const FieldActorArchiveInfo& info) {
        return !info.symbol.empty() && !info.alias.empty();
    };
    return (configuration.overlay_cpu == "arm9" || configuration.overlay_cpu == "arm7") &&
           valid_rom_file_path(configuration.models_path) &&
           valid_rom_file_path(configuration.statics_path) &&
           valid_rom_file_path(configuration.follower_params_path) &&
           valid_rom_file_path(configuration.zone_events_path) &&
           archive_valid(configuration.models_info) && archive_valid(configuration.statics_info) &&
           archive_valid(configuration.follower_params_info) &&
           !configuration.cache_format.empty() && !configuration.map_catalog_version.empty() &&
           !configuration.visual_schema.empty() && !configuration.index_schema.empty() &&
           !configuration.provenance_schema.empty() && !configuration.provenance_repo.empty() &&
           (configuration.rom_version_id == "heartgold" ||
            configuration.rom_version_id == "soulsilver") &&
           configuration.graphics_address != 0U && configuration.expected_record_count > 0U &&
           configuration.expected_record_count <= 4096U && configuration.descriptor_count > 0U &&
           configuration.descriptor_count <= 256U && configuration.effect_flags_count > 0U &&
           configuration.static_table_count <= 4096U &&
           configuration.variable_first <= configuration.variable_last &&
           configuration.direction_order.size() == 4U && !configuration.billboard_mode.empty() &&
           configuration.source_units_per_tile > 0U && !configuration.idle_modes.empty() &&
           !configuration.gesture_groups.empty() && !configuration.legend_bird_keys.empty() &&
           configuration.facing_shifts_large.size() == 4U &&
           configuration.facing_shifts_standard.size() == 4U && !configuration.avatars.empty() &&
           !configuration.apricorn_tree_pairs.empty() &&
           !configuration.apricorn_fruit_pairs.empty() && !configuration.param_indexes.empty() &&
           strictly_ascending(configuration.param_indexes) &&
           !configuration.map_event_member_ids.empty() &&
           valid_generated_file_path(configuration.visuals_output.directory + "0" +
                                     configuration.visuals_output.suffix) &&
           valid_generated_file_path(configuration.atlases_output.directory + "0" +
                                     configuration.atlases_output.suffix);
}

bool valid_field_actor_loader_visuals_configuration(
    const FieldActorLoaderVisualsOperation& configuration) {
    const auto archive_valid = [](const FieldActorArchiveInfo& info) {
        return !info.symbol.empty() && !info.alias.empty();
    };
    if (!configuration.subjects.empty()) {
        std::set<std::string> keys;
        for (const FieldActorLoaderSubject& subject : configuration.subjects) {
            if (!keys.insert(subject.key).second)
                return false;
        }
    }
    return (configuration.overlay_cpu == "arm9" || configuration.overlay_cpu == "arm7") &&
           valid_rom_file_path(configuration.models_path) &&
           valid_rom_file_path(configuration.statics_path) &&
           archive_valid(configuration.models_info) && archive_valid(configuration.statics_info) &&
           configuration.graphics_address != 0U && configuration.expected_record_count > 0U &&
           configuration.expected_record_count <= 4096U && configuration.descriptor_count > 0U &&
           configuration.descriptor_count <= 256U && configuration.effect_flags_count > 0U &&
           configuration.static_table_count <= 4096U &&
           configuration.direction_order.size() == 4U && !configuration.billboard_mode.empty() &&
           configuration.source_units_per_tile > 0U && !configuration.idle_modes.empty() &&
           configuration.facing_shifts_large.size() == 4U &&
           configuration.facing_shifts_standard.size() == 4U && !configuration.subjects.empty() &&
           valid_generated_file_path(configuration.atlases_output.directory + "key" +
                                     configuration.atlases_output.suffix);
}

} // namespace portemon::runtime::producer::operation_detail
