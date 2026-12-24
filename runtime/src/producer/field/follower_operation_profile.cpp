// Follower-interactions profile validation.
#include "runtime/src/producer/field/follower_operation.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_follower_interactions_configuration(const FollowerInteractionsOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return true;
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.rules) && archive_valid(configuration.programs) &&
           archive_valid(configuration.motions) && archive_valid(configuration.species_classes) &&
           archive_valid(configuration.messages) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.schema.empty() && !configuration.charmap_version.empty() &&
           configuration.rule_size >= 20U && configuration.rule_size <= 1024U &&
           configuration.common_rule_count > 0U && configuration.common_rule_count <= 4096U &&
           configuration.section_rule_count > 0U && configuration.section_rule_count <= 4096U &&
           configuration.map_section_count > 0U && configuration.map_section_count <= 65536U &&
           configuration.program_size >= 52U && configuration.program_size <= 4096U &&
           configuration.program_count > 0U && configuration.program_count <= 1048576U &&
           configuration.motion_size >= 80U && configuration.motion_size <= 4096U &&
           configuration.motion_count > 0U && configuration.motion_count <= 1048576U &&
           configuration.species_class_size > 0U && configuration.species_class_size <= 1048576U &&
           configuration.species_class_count > 0U && configuration.species_class_count <= 4096U &&
           configuration.max_species > 0U &&
           configuration.max_species <= configuration.species_class_size &&
           configuration.accessory_count > 0U && configuration.accessory_count <= 100U &&
           !configuration.reactions.empty() && !configuration.glyphs.empty() &&
           !configuration.control_names.empty();
}

} // namespace portemon::runtime::producer::operation_detail
