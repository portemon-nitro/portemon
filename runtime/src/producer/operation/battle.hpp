// Encounters, battle-data and trainers operation inputs.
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

struct EncounterLayoutOffsets final {
    std::uint32_t walk_rate = 0;
    std::uint32_t surf_rate = 0;
    std::uint32_t rock_rate = 0;
    std::uint32_t old_rate = 0;
    std::uint32_t good_rate = 0;
    std::uint32_t super_rate = 0;
    std::uint32_t land_levels = 0;
    std::uint32_t morning = 0;
    std::uint32_t day = 0;
    std::uint32_t night = 0;
    std::uint32_t radio_hoenn = 0;
    std::uint32_t radio_sinnoh = 0;
    std::uint32_t surf = 0;
    std::uint32_t rock = 0;
    std::uint32_t old_rod = 0;
    std::uint32_t good_rod = 0;
    std::uint32_t super_rod = 0;
    std::uint32_t land_swarm = 0;
    std::uint32_t surf_swarm = 0;
    std::uint32_t night_fish = 0;
    std::uint32_t fish_swarm = 0;
};

struct EncounterLayout final {
    std::uint32_t member_size = 0;
    std::uint32_t land_slots = 0;
    std::uint32_t surf_slots = 0;
    std::uint32_t rock_slots = 0;
    std::uint32_t rod_slots = 0;
    std::uint32_t radio_slots = 0;
    EncounterLayoutOffsets offsets;
};

struct EncounterSlotWeights final {
    std::vector<std::uint32_t> land;
    std::vector<std::uint32_t> surf;
    std::vector<std::uint32_t> rod;
    std::vector<std::uint32_t> rock;
};

struct EncounterReplacementSlots final {
    std::array<std::uint32_t, 2> radio_first{};
    std::array<std::uint32_t, 2> radio_second{};
    std::array<std::uint32_t, 2> land_swarm{};
    std::array<std::uint32_t, 1> surf_swarm{};
    std::uint32_t night_fish_good_rod = 0;
    std::uint32_t night_fish_super_rod = 0;
    std::vector<std::uint32_t> fish_swarm_old_rod;
    std::vector<std::uint32_t> fish_swarm_good_rod;
    std::vector<std::uint32_t> fish_swarm_super_rod;
};

struct EncounterRoamerSlot final {
    std::uint32_t slot = 0;
    std::string key;
    std::string species;
    std::uint32_t level = 0;
    std::uint32_t region_min = 0;
    std::uint32_t region_count = 0;
};

struct EncounterRoamers final {
    std::vector<std::string> routes;
    std::vector<std::vector<std::uint32_t>> adjacency;
    std::vector<EncounterRoamerSlot> slots;
};

struct EncounterSafariObject final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t object_type = 0;
    bool placement_requires_surf = false;
    std::string model_key;
    std::optional<std::string> female_model_key;
};

struct EncountersOperation final {
    ItemsArchiveSource encounters;
    ItemsArchiveSource bug_contest_encounters;
    ItemsArchiveSource bug_contest_trainers;
    ItemsArchiveSource safari;
    ItemsArchiveSource pokeathlon;
    std::vector<EncounterSafariObject> safari_objects;
    std::string version_id;
    EncounterLayout layout;
    EncounterSlotWeights slot_weights;
    EncounterReplacementSlots replacement_slots;
    std::vector<MonCatalogKey> species_keys;
    EncounterRoamers roamers;
    FileOutput catalog;
    FileOutput marker;
};

struct BattleDataMoveBinding final {
    std::uint32_t native_id;
    std::string key;
    std::string behavior;
    std::uint32_t params_native_id;
};

struct BattleDataOperation final {
    ItemsArchiveSource moves;
    ItemsArchiveSource messages;
    std::string version_id;
    std::string language;
    std::vector<MonCatalogKey> move_keys;
    std::vector<BattleDataMoveBinding> move_bindings;
    std::vector<MonCatalogKey> damage_categories;
    std::vector<MonCatalogKey> type_keys;
    std::array<std::uint32_t, 2> message_bank_ids{};
    std::array<std::uint32_t, 2> message_counts{};
    std::string charmap_version;
    std::vector<ItemsGlyph> glyphs;
    std::vector<ItemsTextControl> text_controls;
    FileOutput catalog;
    FileOutput marker;
};

struct TrainersPrizeRate final {
    std::uint32_t trainer_class = 0;
    std::uint32_t rate = 0;
};

struct TrainersEncounterMusicEntry final {
    std::uint32_t trainer_class = 0;
    std::string johto;
    std::string kanto;
};

struct TrainersEncounterMusic final {
    std::string default_johto;
    std::string default_kanto;
    std::vector<TrainersEncounterMusicEntry> entries;
};

struct TrainersLayout final {
    std::uint32_t record_size = 0;
    std::array<std::uint32_t, 4> member_sizes{};
    std::uint32_t species_mask = 0;
    std::uint32_t form_shift = 0;
    std::uint32_t rival_class = 0;
    std::uint32_t ai_doubles_bit = 0;
    std::uint32_t member_alignment = 0;
};

struct TrainersOperation final {
    ItemsArchiveSource trainer_data;
    ItemsArchiveSource trainer_parties;
    ItemsArchiveSource field_offsets;
    ItemsArchiveSource field_pairs;
    ItemsArchiveSource messages;
    std::string version_id;
    TrainersLayout layout;
    std::vector<TrainersPrizeRate> prize_rates;
    TrainersEncounterMusic encounter_music;
    std::vector<std::string> movement_types;
    std::uint32_t trainer_names_bank = 0;
    std::uint32_t field_message_member = 0;
    std::uint32_t field_offset_size = 0;
    std::uint32_t field_pair_size = 0;
    std::uint32_t field_message_bank = 0;
    std::vector<MonCatalogKey> item_keys;
    std::vector<MonCatalogKey> species_keys;
    std::vector<MonCatalogKey> move_keys;
    std::string charmap_version;
    std::vector<ItemsGlyph> glyphs;
    std::vector<ItemsTextControl> text_controls;
    FileOutput catalog;
    FileOutput marker;
};

} // namespace portemon::runtime::producer
