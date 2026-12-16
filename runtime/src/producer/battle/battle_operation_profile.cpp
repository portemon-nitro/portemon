// Encounters, battle-data and trainers operation profile validation and identity hashing.
#include "runtime/src/producer/battle/battle_operation.hpp"

#include "runtime/src/codec/hash.hpp"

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

void hash_encounters_configuration(codec::Sha256& producer_context,
                                   const EncountersOperation& configuration) {
    const auto& encounters = configuration.encounters;
    producer_context.update_u64(encounters.literal ? 0U : 1U);
    if (encounters.literal)
        producer_context.update_bytes(encounters.bytes->bytes());
    else
        producer_context.update_string(encounters.path);
    producer_context.update_string(configuration.version_id);
    const EncounterLayout& layout = configuration.layout;
    for (const std::uint32_t value : {layout.member_size, layout.land_slots, layout.surf_slots,
                                      layout.rock_slots, layout.rod_slots, layout.radio_slots})
        producer_context.update_u64(value);
    const EncounterLayoutOffsets& offsets = layout.offsets;
    for (const std::uint32_t value :
         {offsets.walk_rate, offsets.surf_rate,  offsets.rock_rate,   offsets.old_rate,
          offsets.good_rate, offsets.super_rate, offsets.land_levels, offsets.morning,
          offsets.day,       offsets.night,      offsets.radio_hoenn, offsets.radio_sinnoh,
          offsets.surf,      offsets.rock,       offsets.old_rod,     offsets.good_rod,
          offsets.super_rod, offsets.land_swarm, offsets.surf_swarm,  offsets.night_fish,
          offsets.fish_swarm})
        producer_context.update_u64(value);
    for (const std::vector<std::uint32_t>* weights :
         {&configuration.slot_weights.land, &configuration.slot_weights.surf,
          &configuration.slot_weights.rod, &configuration.slot_weights.rock}) {
        producer_context.update_u64(weights->size());
        for (std::uint32_t weight : *weights)
            producer_context.update_u64(weight);
    }
    const EncounterReplacementSlots& replacements = configuration.replacement_slots;
    for (std::uint32_t slot : replacements.radio_first)
        producer_context.update_u64(slot);
    for (std::uint32_t slot : replacements.radio_second)
        producer_context.update_u64(slot);
    for (std::uint32_t slot : replacements.land_swarm)
        producer_context.update_u64(slot);
    for (std::uint32_t slot : replacements.surf_swarm)
        producer_context.update_u64(slot);
    producer_context.update_u64(replacements.night_fish_good_rod);
    producer_context.update_u64(replacements.night_fish_super_rod);
    for (const std::vector<std::uint32_t>* rods :
         {&replacements.fish_swarm_old_rod, &replacements.fish_swarm_good_rod,
          &replacements.fish_swarm_super_rod}) {
        producer_context.update_u64(rods->size());
        for (std::uint32_t rod : *rods)
            producer_context.update_u64(rod);
    }
    producer_context.update_u64(configuration.species_keys.size());
    for (const MonCatalogKey& row : configuration.species_keys) {
        producer_context.update_u64(row.native_id);
        producer_context.update_string(row.key);
    }
    const EncounterRoamers& roamers = configuration.roamers;
    producer_context.update_u64(roamers.routes.size());
    for (const std::string& route : roamers.routes)
        producer_context.update_string(route);
    producer_context.update_u64(roamers.adjacency.size());
    for (const std::vector<std::uint32_t>& neighbours : roamers.adjacency) {
        producer_context.update_u64(neighbours.size());
        for (std::uint32_t neighbour : neighbours)
            producer_context.update_u64(neighbour);
    }
    producer_context.update_u64(roamers.slots.size());
    for (const EncounterRoamerSlot& slot : roamers.slots) {
        producer_context.update_u64(slot.slot);
        producer_context.update_string(slot.key);
        producer_context.update_string(slot.species);
        producer_context.update_u64(slot.level);
        producer_context.update_u64(slot.region_min);
        producer_context.update_u64(slot.region_count);
    }
    const auto hash_archive_source = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive_source(configuration.bug_contest_encounters);
    hash_archive_source(configuration.bug_contest_trainers);
    hash_archive_source(configuration.safari);
    hash_archive_source(configuration.pokeathlon);
    producer_context.update_u64(configuration.safari_objects.size());
    for (const EncounterSafariObject& object : configuration.safari_objects) {
        producer_context.update_u64(object.width);
        producer_context.update_u64(object.height);
        producer_context.update_u64(object.object_type);
        producer_context.update_u64(object.placement_requires_surf ? 1U : 0U);
        producer_context.update_string(object.model_key);
        producer_context.update_u64(object.female_model_key ? 1U : 0U);
        if (object.female_model_key)
            producer_context.update_string(*object.female_model_key);
    }
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.marker.path);
}

void hash_battle_data_configuration(codec::Sha256& producer_context,
                                    const BattleDataOperation& configuration) {
    const auto hash_archive = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive(configuration.moves);
    hash_archive(configuration.messages);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.language);
    const auto hash_keys = [&producer_context](const std::vector<MonCatalogKey>& keys) {
        producer_context.update_u64(keys.size());
        for (const MonCatalogKey& key : keys) {
            producer_context.update_u64(key.native_id);
            producer_context.update_string(key.key);
        }
    };
    hash_keys(configuration.move_keys);
    hash_keys(configuration.damage_categories);
    hash_keys(configuration.type_keys);
    producer_context.update_u64(configuration.move_bindings.size());
    for (const BattleDataMoveBinding& row : configuration.move_bindings) {
        producer_context.update_u64(row.native_id);
        producer_context.update_string(row.key);
        producer_context.update_string(row.behavior);
        producer_context.update_u64(row.params_native_id);
    }
    for (std::size_t index = 0; index < 2U; ++index) {
        producer_context.update_u64(configuration.message_bank_ids[index]);
        producer_context.update_u64(configuration.message_counts[index]);
    }
    producer_context.update_string(configuration.charmap_version);
    for (const ItemsGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const ItemsTextControl& control : configuration.text_controls) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.marker.path);
}

void hash_trainers_configuration(codec::Sha256& producer_context,
                                 const TrainersOperation& configuration) {
    const auto hash_archive = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive(configuration.trainer_data);
    hash_archive(configuration.trainer_parties);
    hash_archive(configuration.field_offsets);
    hash_archive(configuration.field_pairs);
    hash_archive(configuration.messages);
    producer_context.update_string(configuration.version_id);
    const TrainersLayout& trainers_layout = configuration.layout;
    producer_context.update_u64(trainers_layout.record_size);
    for (std::uint32_t member_size : trainers_layout.member_sizes)
        producer_context.update_u64(member_size);
    producer_context.update_u64(trainers_layout.species_mask);
    producer_context.update_u64(trainers_layout.form_shift);
    producer_context.update_u64(trainers_layout.rival_class);
    producer_context.update_u64(trainers_layout.ai_doubles_bit);
    producer_context.update_u64(trainers_layout.member_alignment);
    producer_context.update_u64(configuration.prize_rates.size());
    for (const TrainersPrizeRate& row : configuration.prize_rates) {
        producer_context.update_u64(row.trainer_class);
        producer_context.update_u64(row.rate);
    }
    producer_context.update_string(configuration.encounter_music.default_johto);
    producer_context.update_string(configuration.encounter_music.default_kanto);
    producer_context.update_u64(configuration.encounter_music.entries.size());
    for (const TrainersEncounterMusicEntry& entry : configuration.encounter_music.entries) {
        producer_context.update_u64(entry.trainer_class);
        producer_context.update_string(entry.johto);
        producer_context.update_string(entry.kanto);
    }
    producer_context.update_u64(configuration.movement_types.size());
    for (const std::string& type : configuration.movement_types)
        producer_context.update_string(type);
    producer_context.update_u64(configuration.trainer_names_bank);
    producer_context.update_u64(configuration.field_message_member);
    producer_context.update_u64(configuration.field_offset_size);
    producer_context.update_u64(configuration.field_pair_size);
    producer_context.update_u64(configuration.field_message_bank);
    const auto hash_keys = [&producer_context](const std::vector<MonCatalogKey>& keys) {
        producer_context.update_u64(keys.size());
        for (const MonCatalogKey& key : keys) {
            producer_context.update_u64(key.native_id);
            producer_context.update_string(key.key);
        }
    };
    hash_keys(configuration.item_keys);
    hash_keys(configuration.species_keys);
    hash_keys(configuration.move_keys);
    producer_context.update_string(configuration.charmap_version);
    for (const ItemsGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const ItemsTextControl& control : configuration.text_controls) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.marker.path);
}

} // namespace portemon::runtime::producer::operation_detail
