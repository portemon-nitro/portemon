// Pokemon care operation inputs.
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

struct CareFormMember final {
    std::uint32_t species_id;
    std::uint32_t form;
    std::uint32_t member;
};

struct CareTradeLanguage final {
    std::uint32_t id;
    std::string name;
};

struct CareIncenseRow final {
    std::string baby;
    std::string item;
    std::string parent;
};

struct CareTutorMove final {
    std::string move;
    std::uint32_t cost;
    std::string npc;
};

struct PokemonCareOperation final {
    ItemsArchiveSource egg_species;
    ItemsArchiveSource egg_moves;
    ItemsArchiveSource trades;
    ItemsArchiveSource messages;
    ItemsArchiveSource tutor_learnsets;
    std::uint32_t egg_entry_size = 0;
    std::uint32_t egg_first_species = 0;
    std::uint32_t egg_last_species = 0;
    std::uint32_t egg_moves_member = 0;
    std::uint32_t egg_header_base = 0;
    std::uint32_t egg_scan_limit = 0;
    std::uint32_t egg_max_moves = 0;
    std::uint32_t trade_count = 0;
    std::uint32_t trade_entry_size = 0;
    std::uint32_t trade_messages_member = 0;
    std::uint32_t trade_ot_name_offset = 0;
    std::vector<CareTutorMove> tutor_moves;
    std::vector<std::string> tutor_npc_names;
    std::uint32_t tutor_entry_size = 0;
    std::uint32_t tutor_species_count = 0;
    std::uint32_t tutor_first_species = 0;
    std::uint32_t tutor_last_species = 0;
    std::uint32_t tutor_egg_species = 0;
    std::uint32_t tutor_bad_egg_species = 0;
    std::uint32_t tutor_last_form_species = 0;
    std::vector<CareTradeLanguage> trade_languages;
    std::vector<CareIncenseRow> incense_rows;
    std::vector<MonCatalogKey> species_keys;
    std::vector<MonCatalogKey> move_keys;
    std::vector<MonCatalogKey> item_keys;
    std::vector<CareFormMember> form_members;
    std::string ditto;
    std::string manaphy;
    std::string phione;
    std::uint32_t egg_gender_male = 0;
    std::string charmap_version;
    std::vector<ItemsGlyph> glyphs;
    std::vector<ItemsTextControl> text_controls;
    FileOutput catalog;
};
struct PokemonCareCatalogResult final {
    LiteralValue catalog;
    friend bool operator==(const PokemonCareCatalogResult&,
                           const PokemonCareCatalogResult&) = default;
};

// nitro.g2d.screen result projection: the rendered surface geometry (and
// its index-plane path when one was published), for Lua manifest assembly.

} // namespace portemon::runtime::producer
