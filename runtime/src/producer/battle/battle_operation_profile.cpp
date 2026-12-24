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
           configuration.safari_objects.size() == 24U &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.layout.member_size == 196U && configuration.layout.land_slots == 12U &&
           configuration.layout.surf_slots == 5U && configuration.layout.rock_slots == 2U &&
           configuration.layout.rod_slots == 5U && configuration.layout.radio_slots == 2U &&
           configuration.slot_weights.land.size() == 12U &&
           configuration.slot_weights.surf.size() == 5U &&
           configuration.slot_weights.rod.size() == 5U &&
           configuration.slot_weights.rock.size() == 2U && !configuration.species_keys.empty() &&
           !configuration.roamers.routes.empty() &&
           configuration.roamers.adjacency.size() == configuration.roamers.routes.size() &&
           !configuration.roamers.slots.empty() &&
           configuration.catalog.path == "data/generated/battle/encounters.lua" &&
           configuration.marker.path == "data/generated/battle/encounters.complete";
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
           !configuration.move_bindings.empty() && configuration.damage_categories.size() == 3U &&
           configuration.type_keys.size() == 18U && !configuration.glyphs.empty() &&
           !configuration.text_controls.empty() &&
           configuration.catalog.path == "data/generated/battle/battle_data.lua" &&
           configuration.marker.path == "data/generated/battle/battle_data.complete";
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
           configuration.layout.record_size == 20U && configuration.layout.species_mask == 0x3ffU &&
           configuration.layout.form_shift == 10U && configuration.layout.rival_class == 23U &&
           configuration.layout.ai_doubles_bit == 7U &&
           configuration.layout.member_alignment == 4U &&
           configuration.prize_rates.size() == 129U && !configuration.movement_types.empty() &&
           !configuration.item_keys.empty() && !configuration.species_keys.empty() &&
           !configuration.move_keys.empty() && !configuration.glyphs.empty() &&
           !configuration.text_controls.empty() &&
           configuration.catalog.path == "data/generated/battle/trainers.lua" &&
           configuration.marker.path == "data/generated/battle/trainers.complete";
}

} // namespace portemon::runtime::producer::operation_detail
