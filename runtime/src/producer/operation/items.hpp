// Items catalog operation inputs.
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

struct ItemsArchiveSource final {
    storage::ImmutableBuffer bytes;
    std::string path;
    bool literal = false;
};

struct ItemsPocketKey final {
    std::uint32_t id;
    std::string key;
};

struct ItemsPocketSpec final {
    std::string key;
    std::uint32_t native_id;
    std::uint32_t capacity;
    std::uint32_t max_quantity;
    std::string ordering;
};

struct ItemsMachineMove final {
    std::uint32_t index;
    std::string move;
    std::uint32_t native_id;
};

struct ItemsHeldBinding final {
    std::string item_key;
    std::string behavior;
    std::uint32_t native_id;
};

struct ItemsMood final {
    std::string key;
    std::int32_t mood;
};

struct ItemsDirectFlute final {
    std::string key;
    std::string flute;
};

struct ItemsDataMember final {
    std::uint32_t native_id;
    std::uint32_t member;
};

struct ItemsGlyph final {
    std::uint16_t code;
    std::string text;
};

struct ItemsTextControl final {
    std::uint16_t code;
    std::string name;
};

struct ItemsIconGraphic final {
    std::uint32_t native_id;
    std::uint32_t ncgr;
    std::uint32_t nclr;
};

struct ItemsOperation final {
    ItemsArchiveSource item_data;
    ItemsArchiveSource messages;
    std::optional<ItemsArchiveSource> item_icons;
    std::string version_id;
    std::string language;
    std::vector<MonCatalogKey> item_keys;
    std::vector<MonCatalogKey> type_keys;
    std::array<std::uint32_t, 6> message_bank_ids{};
    std::array<std::uint32_t, 6> message_counts{};
    std::vector<ItemsPocketKey> pocket_keys;
    std::uint32_t first_tm = 0;
    std::uint32_t last_tm = 0;
    std::uint32_t first_hm = 0;
    std::uint32_t last_hm = 0;
    std::uint32_t first_berry = 0;
    std::uint32_t last_berry = 0;
    std::uint32_t first_mail = 0;
    std::uint32_t last_mail = 0;
    std::uint32_t hold_friendship_up = 0;
    std::uint32_t hold_money_up = 0;
    std::uint32_t hold_no_evolve = 0;
    std::uint32_t full_restore_id = 0;
    std::uint32_t griseous_orb_id = 0;
    std::uint32_t first_plate = 0;
    std::uint32_t last_plate = 0;
    std::vector<ItemsMachineMove> machine_moves;
    std::vector<std::uint32_t> ball_ids;
    std::vector<std::uint32_t> johto_ball_ids;
    std::vector<ItemsHeldBinding> held_bindings;
    std::vector<ItemsMood> moods;
    std::vector<std::string> direct_use_repel_keys;
    std::vector<ItemsDirectFlute> direct_use_flutes;
    std::vector<std::string> direct_use_honey_keys;
    std::vector<std::string> icon_representatives;
    std::vector<std::string> form_change_keys;
    std::vector<ItemsPocketSpec> pocket_specs;
    std::vector<ItemsDataMember> data_members;
    std::uint32_t hp_restore_all = 0;
    std::uint32_t hp_restore_half = 0;
    std::uint32_t hp_restore_quarter = 0;
    std::uint32_t pp_restore_all = 0;
    std::uint32_t bitfield_offset = 0;
    std::uint32_t prevent_toss_bit = 0;
    std::uint32_t selectable_bit = 0;
    std::uint32_t field_pocket_shift = 0;
    std::uint32_t field_pocket_mask = 0;
    std::uint32_t battle_pocket_shift = 0;
    std::uint32_t battle_pocket_mask = 0;
    std::uint32_t item_data_size = 0;
    std::uint32_t hold_effect_offset = 0;
    std::uint32_t field_use_func_offset = 0;
    std::uint32_t battle_use_func_offset = 0;
    std::uint32_t party_use_offset = 0;
    std::uint32_t party_param_offset = 0;
    std::string charmap_version;
    std::vector<ItemsGlyph> glyphs;
    std::vector<ItemsTextControl> text_controls;
    std::string provenance_repo;
    std::vector<ItemsIconGraphic> icon_graphics;
    FileOutput catalog;
    FileOutput provenance;
    FileOutput index;
    FileOutput icon_manifest;
    FileOutput icons;
    FileOutput marker;
};

} // namespace portemon::runtime::producer
