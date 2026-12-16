// Follower-interactions operation inputs and catalog result.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation/field.hpp"
#include "runtime/src/producer/operation/items.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct FollowerReactionDefinition final {
    std::string definition;
    std::string resource_key;
    friend bool operator==(const FollowerReactionDefinition&,
                           const FollowerReactionDefinition&) = default;
};

// hgss.follower_interactions: decode the four follower-interaction
// archives plus the fashion/location name banks into the normalized
// catalog literal. The leaf publishes no files; the catalog projection
// exists solely so the Lua finalizer can reproduce the preserved marker
// dependency hash (which covers the catalog itself) and emit the
// catalog/provenance/marker bundle.
struct FollowerInteractionsOperation final {
    ItemsArchiveSource rules;
    ItemsArchiveSource programs;
    ItemsArchiveSource motions;
    ItemsArchiveSource species_classes;
    ItemsArchiveSource messages;
    std::string version_id;
    std::string schema;
    std::string charmap_version;
    std::uint32_t rule_size = 0;
    std::uint32_t common_rule_count = 0;
    std::uint32_t section_rule_count = 0;
    std::uint32_t map_section_count = 0;
    std::uint32_t program_size = 0;
    std::uint32_t program_count = 0;
    std::uint32_t motion_size = 0;
    std::uint32_t motion_count = 0;
    std::uint32_t species_class_size = 0;
    std::uint32_t species_class_count = 0;
    std::uint32_t max_species = 0;
    std::uint32_t accessory_count = 0;
    std::uint32_t plain_accessory_bank = 0;
    std::uint32_t article_accessory_bank = 0;
    std::uint32_t location_bank = 0;
    std::uint32_t origin_location_bank = 0;
    std::vector<std::uint32_t> section_ids;
    std::vector<FollowerReactionDefinition> reactions;
    std::vector<FieldMessageGlyph> glyphs;
    std::vector<FieldMessageControlName> control_names;
};

struct FollowerInteractionsCatalogResult final {
    LiteralValue catalog;
    // SHA-1 per message bank actually read, in increasing bank-id order.
    std::vector<std::pair<std::uint32_t, std::string>> name_banks;
    friend bool operator==(const FollowerInteractionsCatalogResult&,
                           const FollowerInteractionsCatalogResult&) = default;
};

} // namespace portemon::runtime::producer
