// Encounters, battle-data and trainers operation profile validation.
#include "runtime/src/producer/battle/battle_operation.hpp"

#include <cstdint>
#include <string>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

bool valid_encounters_configuration(const EncountersOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return !source.bytes->bytes().empty();
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.encounters) &&
           archive_valid(configuration.bug_contest_encounters) &&
           archive_valid(configuration.bug_contest_trainers) &&
           archive_valid(configuration.safari) && archive_valid(configuration.pokeathlon) &&
           !configuration.safari_objects.empty() &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.layout.member_size > 0U && configuration.layout.land_slots > 0U &&
           configuration.slot_weights.land.size() == configuration.layout.land_slots &&
           configuration.slot_weights.surf.size() == configuration.layout.surf_slots &&
           configuration.slot_weights.rod.size() == configuration.layout.rod_slots &&
           configuration.slot_weights.rock.size() == configuration.layout.rock_slots &&
           !configuration.species_keys.empty() && !configuration.roamers.routes.empty() &&
           configuration.roamers.adjacency.size() == configuration.roamers.routes.size() &&
           !configuration.roamers.slots.empty() &&
           valid_generated_file_path(configuration.catalog.path) &&
           valid_generated_file_path(configuration.marker.path);
}

bool valid_battle_data_configuration(const BattleDataOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return !source.bytes->bytes().empty();
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.moves) && archive_valid(configuration.messages) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.language.empty() && !configuration.move_keys.empty() &&
           !configuration.move_bindings.empty() && !configuration.damage_categories.empty() &&
           !configuration.type_keys.empty() && !configuration.glyphs.empty() &&
           !configuration.text_controls.empty() &&
           valid_generated_file_path(configuration.catalog.path) &&
           valid_generated_file_path(configuration.marker.path);
}

bool valid_trainers_configuration(const TrainersOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return !source.bytes->bytes().empty();
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.trainer_data) &&
           archive_valid(configuration.trainer_parties) &&
           archive_valid(configuration.field_offsets) && archive_valid(configuration.field_pairs) &&
           archive_valid(configuration.messages) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.layout.record_size > 0U && configuration.layout.species_mask != 0U &&
           configuration.layout.member_alignment > 0U && !configuration.prize_rates.empty() &&
           !configuration.movement_types.empty() && !configuration.item_keys.empty() &&
           !configuration.species_keys.empty() && !configuration.move_keys.empty() &&
           !configuration.glyphs.empty() && !configuration.text_controls.empty() &&
           valid_generated_file_path(configuration.catalog.path) &&
           valid_generated_file_path(configuration.marker.path);
}

} // namespace portemon::runtime::producer::operation_detail
