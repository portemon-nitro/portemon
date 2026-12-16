// Source-shaped field-font member decoding.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/nitro/g2d.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::fonts {

struct GlyphFontMember final {
    std::uint32_t glyph_count;
    std::uint8_t fixed_width;
    std::uint8_t fixed_height;
    std::uint8_t tile_columns;
    std::uint8_t tile_rows;
    std::vector<std::uint8_t> widths;
    std::vector<std::uint8_t> pixels;
};

struct GlyphMapping final {
    std::uint32_t code;
    std::string text;
};

struct GlyphDefinition final {
    std::uint32_t code;
    std::uint32_t x;
    std::uint32_t y;
    std::uint32_t width;
    std::uint32_t height;
    std::optional<std::uint32_t> advance;
};

struct RgbaImage final {
    std::uint32_t width;
    std::uint32_t height;
    std::vector<std::byte> pixels;
};

// Lua-selected presentation parameters for one font compile: atlas row
// packing, focus-indicator geometry and palette slots, color-variant
// band count, and the foreground/shadow palette indices. Membership of
// glyphs and fonts stays with the caller; these values only steer the
// decode/pack mechanics below.
struct FontParameters final {
    std::uint32_t glyphs_per_row = 0;
    std::uint32_t focus_frame_width = 0;
    std::uint32_t focus_frame_height = 0;
    std::uint32_t focus_frame_count = 0;
    std::uint32_t color_variant_count = 0;
    std::uint32_t foreground_palette_index = 0;
    std::uint32_t shadow_palette_index = 0;
    std::vector<std::uint32_t> focus_palette_slots;
};

struct FontProjection final {
    std::uint32_t font_id;
    std::uint32_t line_height;
    std::uint32_t glyph_count;
    std::uint32_t fallback_code;
    std::uint32_t fixed_width;
    std::uint32_t fixed_height;
    std::uint32_t atlas_width;
    std::uint32_t atlas_height;
    std::uint32_t atlas_base_height;
    std::uint32_t glyphs_per_row;
    std::vector<GlyphDefinition> glyphs;
    std::vector<std::pair<std::string, std::uint32_t>> charmap;
    std::vector<nitro::g2d::RgbColor> palette;
    RgbaImage atlas;
    RgbaImage mask_atlas;
    RgbaImage focus_indicators;
};

[[nodiscard]] Result<GlyphFontMember> decode_glyph_member(std::span<const std::byte> bytes);

[[nodiscard]] Result<FontProjection>
compile_font(std::uint32_t font_id, std::span<const std::byte> glyph_member,
             std::span<const std::byte> focus_member, std::span<const std::byte> palette_member,
             const FontParameters& parameters, const std::vector<GlyphMapping>& charmap);

} // namespace portemon::runtime::producer::fonts
