// Mon catalog/layout/visual and page-pack operation inputs.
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

struct MonCatalogKey final {
    std::uint32_t native_id;
    std::string key;
};

struct MonCatalogMoveBinding final {
    std::uint32_t native_id;
    std::string key;
    std::string behavior;
};

struct MonCatalogGlyph final {
    std::uint16_t code;
    std::string text;
};

struct MonCatalogTextControl final {
    std::uint16_t code;
    std::string name;
};

struct MonCatalogForm final {
    std::uint32_t species_id;
    std::string species_key;
    std::uint32_t form;
    std::uint32_t personal_member;
    std::optional<std::uint32_t> performance_member;
    std::string icon_selector;
    std::string male_portrait_selector;
    std::optional<std::pair<bool, std::uint32_t>> male_portrait_source;
    std::string female_portrait_selector;
    std::optional<std::pair<bool, std::uint32_t>> female_portrait_source;
    std::optional<std::uint32_t> follower_member;
    std::optional<std::uint32_t> follower_visual_id;
    std::optional<std::uint32_t> female_follower_member;
    std::optional<std::uint32_t> female_follower_visual_id;
};

struct MonCatalogConfig final {
    std::string language;
    std::vector<MonCatalogKey> species;
    std::vector<MonCatalogKey> moves;
    std::vector<MonCatalogKey> abilities;
    std::vector<MonCatalogKey> items;
    std::vector<MonCatalogKey> types;
    std::vector<MonCatalogKey> damage_categories;
    std::vector<MonCatalogKey> egg_groups;
    std::vector<MonCatalogKey> growth_curves;
    std::vector<MonCatalogKey> evolution_methods;
    std::vector<MonCatalogKey> machine_moves;
    std::vector<MonCatalogForm> forms;
    std::uint32_t weight_member_id = 0;
    std::array<std::uint32_t, 5> message_bank_ids{};
    std::array<std::uint32_t, 5> message_counts{};
    std::vector<MonCatalogMoveBinding> move_bindings;
    std::string charmap_version;
    std::vector<MonCatalogGlyph> glyphs;
    std::vector<MonCatalogTextControl> text_controls;
};

struct MonCatalogOperation final {
    std::array<std::string, 11> source_paths;
    std::string version_id;
    MonCatalogConfig config;
    FileOutput catalog;
    FileOutput marker;
};

struct MonLayoutIconSelection final {
    std::string selector;
    std::uint32_t naix;
    std::uint32_t palette;
};

struct MonLayoutPortraitSelection final {
    std::string selector;
    std::uint32_t species_id;
    std::uint32_t form;
    std::uint32_t facing;
    std::string gender;
    bool shiny;
    bool probe_other;
    std::uint32_t probe_member_id;
    bool other;
    std::uint32_t character_member_id;
    std::uint32_t palette_member_id;
};

struct MonLayoutGeometry final {
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t cell;
};

struct MonLayoutConfig final {
    std::string language;
    std::vector<MonLayoutIconSelection> icons;
    std::vector<MonLayoutPortraitSelection> portraits;
    std::vector<std::string> icon_representatives;
    std::vector<std::string> portrait_representatives;
    MonLayoutGeometry icon_page{};
    MonLayoutGeometry portrait_page{};
    std::uint32_t visuals_per_page = 0;
    std::vector<std::vector<std::array<std::uint32_t, 3>>> spinda_spot_rows;
    std::int32_t spinda_second_frame_x_offset = 0;
};

struct MonLayoutOperation final {
    std::array<std::string, 3> source_paths;
    std::string version_id;
    MonLayoutConfig config;
    FileOutput icons;
    FileOutput portraits;
    FileOutput marker;
    FileOutput source_index;
    SelectorIdOutput icon_pages;
    SelectorIdOutput portrait_pages;
};

// One icon visual decoded from the shared icon archive: the character
// member named by the selector rendered through its palette slice.
struct MonIconVisualOperation final {
    std::string icon_archive_path;
    SelectorIdOutput frames;
    // When true, the result carries each frame's decoded RGBA pixels
    // for a Lua finalizer hashing them into an appearance digest.
    bool pixels = false;
};

// One portrait visual decoded from a pokemon_graphics archive: the
// selector's character member unscrambled into its two indexed frames
// plus the RGBA frames and RGB555 palette words.
struct MonPortraitVisualOperation final {
    std::array<std::string, 2> archive_paths;
    SelectorIdOutput frames;
    SelectorIdOutput indices;
    SelectorIdOutput palettes;
};

// Indexed portrait projection (hgss.mon_indexed_portrait): the two
// unscrambled 80x80 index planes plus the decoded sixteen-color
// palette for one selector, consumed by Lua personalization builders.
struct MonIndexedPortraitOperation final {
    std::array<std::string, 2> archive_paths;
};

struct MonIndexedPortraitColorResult final {
    std::uint8_t r = 0;
    std::uint8_t g = 0;
    std::uint8_t b = 0;
    std::uint8_t a = 0;
    friend bool operator==(const MonIndexedPortraitColorResult&,
                           const MonIndexedPortraitColorResult&) = default;
};

struct MonIndexedPortraitResult final {
    std::uint32_t archive_id = 0;
    std::uint32_t character_member_id = 0;
    std::uint32_t palette_member_id = 0;
    std::vector<std::string> frames;
    std::vector<MonIndexedPortraitColorResult> palette;
    friend bool operator==(const MonIndexedPortraitResult&,
                           const MonIndexedPortraitResult&) = default;
};

// Fixed-grid packing of committed visual frames into one layout page.
// The operation reads the typed mon-layout dependency for page plans and
// the visual dependencies declared by the recipe; it emits files only.
struct MonPagePackOperation final {
    bool portraits = false;
    SelectorIdOutput images;
    SelectorIdOutput indices;
    SelectorIdOutput palettes;
};
struct MonCatalogSpecies final {
    std::string key;
    std::uint32_t native_id;
    std::uint8_t gender_ratio;
    std::vector<std::uint32_t> form_ids;
    friend bool operator==(const MonCatalogSpecies&, const MonCatalogSpecies&) = default;
};

struct MonCatalogResult final {
    std::string version_id;
    std::string language;
    std::string catalog_digest;
    std::vector<MonCatalogSpecies> species;
    friend bool operator==(const MonCatalogResult&, const MonCatalogResult&) = default;
};

struct MonLayoutPagePlan final {
    std::uint32_t page_id;
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t cell;
    bool portraits;
    struct Combo final {
        std::uint32_t naix;
        std::uint32_t palette;
        bool other;
        std::uint32_t character_member_id;
        std::uint32_t palette_member_id;
        std::vector<std::string> selectors;
        friend bool operator==(const Combo&, const Combo&) = default;
    };
    struct Representative final {
        std::string selector;
        std::uint32_t x;
        std::uint32_t y;
        std::uint32_t width;
        std::uint32_t height;
        friend bool operator==(const Representative&, const Representative&) = default;
    };
    std::vector<Combo> combos;
    std::vector<Representative> representatives;
    friend bool operator==(const MonLayoutPagePlan&, const MonLayoutPagePlan&) = default;
};

struct MonLayoutResult final {
    std::string version_id;
    std::string marker;
    std::string icon_manifest_digest;
    std::string portrait_manifest_digest;
    std::vector<std::uint32_t> icon_page_ids;
    std::vector<std::uint32_t> portrait_page_ids;
    std::vector<MonLayoutPagePlan> page_plans;
    std::vector<std::string> icon_page_markers;
    std::vector<std::string> portrait_page_markers;
    friend bool operator==(const MonLayoutResult&, const MonLayoutResult&) = default;
};

struct MonIconVisualResult final {
    std::uint32_t naix;
    std::uint32_t palette;
    std::vector<std::string> frame_pixels;
    friend bool operator==(const MonIconVisualResult&, const MonIconVisualResult&) = default;
};

struct MonPortraitVisualResult final {
    std::uint32_t archive_id;
    std::uint32_t character_member_id;
    std::uint32_t palette_member_id;
    friend bool operator==(const MonPortraitVisualResult&,
                           const MonPortraitVisualResult&) = default;
};

struct MonPagePackResult final {
    std::uint32_t page_id;
    std::uint32_t width;
    std::uint32_t height;
    bool portraits = false;
    std::uint32_t palette_count = 0;
    friend bool operator==(const MonPagePackResult&, const MonPagePackResult&) = default;
};

} // namespace portemon::runtime::producer
