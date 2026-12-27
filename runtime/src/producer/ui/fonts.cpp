// Checked field-font glyph member decoding.
#include "runtime/src/producer/ui/fonts.hpp"

#include <algorithm>
#include <array>
#include <limits>
#include <map>
#include <optional>
#include <set>

namespace portemon::runtime::producer::fonts {
namespace {

Error invalid(const char* message) { return Error{ErrorCode::invalid_input, message}; }

bool read_u32(std::span<const std::byte> bytes, std::size_t offset, std::uint32_t& value) {
    if (offset > bytes.size() || bytes.size() - offset < 4U)
        return false;
    value = 0;
    for (std::size_t index = 0; index < 4U; ++index)
        value |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + index]))
                 << static_cast<unsigned>(index * 8U);
    return true;
}

} // namespace

Result<GlyphFontMember> decode_glyph_member(std::span<const std::byte> bytes) {
    if (bytes.size() < 16U)
        return Result<GlyphFontMember>::failure(
            invalid("font glyph member has a truncated header"));
    std::uint32_t header_size = 0;
    std::uint32_t width_start = 0;
    std::uint32_t glyph_count = 0;
    if (!read_u32(bytes, 0U, header_size) || !read_u32(bytes, 4U, width_start) ||
        !read_u32(bytes, 8U, glyph_count))
        return Result<GlyphFontMember>::failure(invalid("font glyph header is truncated"));
    const auto fixed_width = std::to_integer<std::uint8_t>(bytes[12U]);
    const auto fixed_height = std::to_integer<std::uint8_t>(bytes[13U]);
    const auto tile_columns = std::to_integer<std::uint8_t>(bytes[14U]);
    const auto tile_rows = std::to_integer<std::uint8_t>(bytes[15U]);
    if (header_size < 16U || header_size > width_start || glyph_count == 0U ||
        glyph_count > 0x1000U || tile_columns == 0U || tile_columns > 2U || tile_rows == 0U ||
        tile_rows > 2U)
        return Result<GlyphFontMember>::failure(invalid("font glyph header fields are invalid"));
    const std::uint64_t glyph_size = std::uint64_t{16U} * tile_columns * tile_rows;
    const std::uint64_t tiles_end = static_cast<std::uint64_t>(header_size) +
                                    glyph_size * static_cast<std::uint64_t>(glyph_count);
    const std::uint64_t widths_end = static_cast<std::uint64_t>(width_start) + glyph_count;
    if (tiles_end > width_start || widths_end > bytes.size())
        return Result<GlyphFontMember>::failure(
            invalid("font glyph tiles or width table exceed the member"));
    const std::uint32_t width = static_cast<std::uint32_t>(tile_columns) * 8U;
    const std::uint32_t height = static_cast<std::uint32_t>(tile_rows) * 8U;
    const std::uint64_t pixel_count = static_cast<std::uint64_t>(width) * height * glyph_count;
    if (pixel_count > std::numeric_limits<std::size_t>::max())
        return Result<GlyphFontMember>::failure(invalid("font glyph pixel count is too large"));

    GlyphFontMember result{glyph_count, fixed_width, fixed_height, tile_columns, tile_rows, {}, {}};
    result.widths.reserve(glyph_count);
    for (std::uint32_t glyph = 0; glyph < glyph_count; ++glyph)
        result.widths.push_back(std::to_integer<std::uint8_t>(bytes[width_start + glyph]));
    result.pixels.resize(static_cast<std::size_t>(pixel_count));
    for (std::uint32_t glyph = 0; glyph < glyph_count; ++glyph) {
        const std::size_t glyph_start =
            static_cast<std::size_t>(header_size) +
            static_cast<std::size_t>(glyph) * static_cast<std::size_t>(glyph_size);
        const std::size_t glyph_pixel_start = static_cast<std::size_t>(glyph) * width * height;
        for (std::uint32_t tile = 0; tile < static_cast<std::uint32_t>(tile_columns) * tile_rows;
             ++tile) {
            const std::uint32_t tile_x = (tile % tile_columns) * 8U;
            const std::uint32_t tile_y = (tile / tile_columns) * 8U;
            const std::size_t tile_start = glyph_start + static_cast<std::size_t>(tile) * 16U;
            for (std::uint32_t row = 0; row < 8U; ++row) {
                const auto left = std::to_integer<std::uint8_t>(
                    bytes[tile_start + static_cast<std::size_t>(row) * 2U + 1U]);
                const auto right = std::to_integer<std::uint8_t>(
                    bytes[tile_start + static_cast<std::size_t>(row) * 2U]);
                for (std::uint32_t pixel = 0; pixel < 4U; ++pixel) {
                    const std::size_t y = tile_y + row;
                    result.pixels[glyph_pixel_start + static_cast<std::size_t>(y) * width + tile_x +
                                  pixel] =
                        static_cast<std::uint8_t>((left >> (6U - pixel * 2U)) & 3U);
                    result.pixels[glyph_pixel_start + y * width + tile_x + 4U + pixel] =
                        static_cast<std::uint8_t>((right >> (6U - pixel * 2U)) & 3U);
                }
            }
        }
    }
    return Result<GlyphFontMember>::success(std::move(result));
}

static void set_font_pixel(RgbaImage& image, std::uint32_t x, std::uint32_t y, std::uint8_t red,
                           std::uint8_t green, std::uint8_t blue, std::uint8_t alpha) {
    const std::size_t offset = (static_cast<std::size_t>(y) * image.width + x) * 4U;
    image.pixels[offset] = static_cast<std::byte>(red);
    image.pixels[offset + 1U] = static_cast<std::byte>(green);
    image.pixels[offset + 2U] = static_cast<std::byte>(blue);
    image.pixels[offset + 3U] = static_cast<std::byte>(alpha);
}

static void stamp_glyph_atlas(FontProjection& result, const GlyphFontMember& font,
                              const FontParameters& parameters, std::uint32_t glyphs_per_row,
                              std::uint32_t color_variant_count, std::uint32_t base_height) {
    for (std::uint32_t glyph_index = 0; glyph_index < font.glyph_count; ++glyph_index) {
        const std::uint32_t origin_x = (glyph_index % glyphs_per_row) * 16U;
        const std::uint32_t origin_y = (glyph_index / glyphs_per_row) * 16U;
        const std::size_t source = static_cast<std::size_t>(glyph_index) * 256U;
        for (std::uint32_t y = 0; y < 16U; ++y) {
            for (std::uint32_t x = 0; x < 16U; ++x) {
                const std::uint8_t value =
                    font.pixels[source + static_cast<std::size_t>(y) * 16U + x];
                if (value == 1U || value == 2U || value == 3U) {
                    set_font_pixel(result.mask_atlas, origin_x + x, origin_y + y,
                                   value == 1U ? 255U : 0U, value == 2U ? 255U : 0U,
                                   value == 3U ? 255U : 0U, 255U);
                }
                if (value == 1U || value == 2U) {
                    const std::uint32_t slot = value == 1U ? parameters.foreground_palette_index
                                                           : parameters.shadow_palette_index;
                    for (std::uint32_t variant = 0; variant < color_variant_count; ++variant) {
                        const auto& variant_color = result.palette[variant * 2U + slot];
                        set_font_pixel(result.atlas, origin_x + x,
                                       origin_y + variant * base_height + y,
                                       static_cast<std::uint8_t>(variant_color.r),
                                       static_cast<std::uint8_t>(variant_color.g),
                                       static_cast<std::uint8_t>(variant_color.b), 255U);
                    }
                }
            }
        }
    }
}

static Result<std::monostate> build_font_charmap(FontProjection& result,
                                                 const std::vector<GlyphMapping>& source_charmap) {
    std::map<std::string, std::uint32_t> text_to_code;
    for (const GlyphMapping& mapping : source_charmap) {
        std::size_t leading_bytes = 0;
        for (const char character : mapping.text) {
            const auto byte = static_cast<unsigned char>(character);
            if (byte < 0x80U || byte >= 0xc0U)
                ++leading_bytes;
        }
        if (leading_bytes == 1U && !text_to_code.emplace(mapping.text, mapping.code).second)
            return Result<std::monostate>::failure(
                invalid("field-font charmap repeats a single character"));
    }
    for (const auto& [text, code] : text_to_code)
        result.charmap.emplace_back(text, code);
    return Result<std::monostate>::success();
}

Result<std::monostate> static stamp_focus_indicators(
    FontProjection& result, const nitro::g2d::NcgrCharacter& focus, std::uint32_t focus_count,
    std::uint32_t focus_frame_width, std::uint32_t focus_frame_height,
    std::uint64_t tiles_per_frame, const std::vector<std::uint32_t>& focus_palette_slots) {
    for (std::uint32_t frame = 0; frame < focus_count; ++frame) {
        for (std::uint32_t y = 0; y < focus_frame_height; ++y) {
            for (std::uint32_t x = 0; x < focus_frame_width; ++x) {
                const std::uint32_t tile = static_cast<std::uint32_t>(
                    static_cast<std::uint64_t>(frame) * tiles_per_frame +
                    static_cast<std::uint64_t>(y / 8U) * (focus_frame_width / 8U) + x / 8U);
                const std::size_t offset = static_cast<std::size_t>(tile) * 32U +
                                           static_cast<std::size_t>(y % 8U) * 4U + (x % 8U) / 2U;
                const std::uint8_t packed = std::to_integer<std::uint8_t>(focus.tiles[offset]);
                const std::uint32_t value = (x % 2U == 0U) ? packed & 15U : packed >> 4U;
                if (value == 0U)
                    continue;
                const auto slot =
                    std::find(focus_palette_slots.begin(), focus_palette_slots.end(), value);
                if (slot == focus_palette_slots.end())
                    return Result<std::monostate>::failure(
                        invalid("field-font focus member uses an unsupported palette slot"));
                const std::uint32_t column =
                    static_cast<std::uint32_t>(slot - focus_palette_slots.begin());
                set_font_pixel(result.focus_indicators, column * focus_frame_width + x,
                               frame * focus_frame_height + y, 255U, 255U, 255U, 255U);
            }
        }
    }
    return Result<std::monostate>::success();
}

Result<FontProjection> compile_font(std::uint32_t font_id, std::span<const std::byte> glyph_member,
                                    std::span<const std::byte> focus_member,
                                    std::span<const std::byte> palette_member,
                                    const FontParameters& parameters,
                                    const std::vector<GlyphMapping>& source_charmap) {
    const std::uint32_t glyphs_per_row = parameters.glyphs_per_row;
    if (glyphs_per_row == 0U || glyphs_per_row > 0x1000U)
        return Result<FontProjection>::failure(invalid("field-font atlas row width is invalid"));
    if (parameters.focus_frame_width == 0U || parameters.focus_frame_width % 8U != 0U ||
        parameters.focus_frame_height == 0U || parameters.focus_frame_height % 8U != 0U ||
        parameters.focus_frame_count == 0U || parameters.color_variant_count == 0U ||
        parameters.focus_palette_slots.empty())
        return Result<FontProjection>::failure(
            invalid("field-font presentation parameters are invalid"));
    auto font = decode_glyph_member(glyph_member);
    if (!font)
        return Result<FontProjection>::failure(font.error());
    auto palette = nitro::g2d::decode_nclr(palette_member);
    if (!palette)
        return Result<FontProjection>::failure(palette.error());
    if (palette.value().colors.size() < 16U)
        return Result<FontProjection>::failure(
            invalid("field-font palette has fewer than 16 colors"));
    // Every variant/slot pair the rasterizer indexes must exist in the
    // decoded palette, checked before any allocation sized by the
    // variant count. This also bounds color_variant_count itself.
    if ((static_cast<std::uint64_t>(parameters.color_variant_count) - 1U) * 2U +
            std::max(parameters.foreground_palette_index, parameters.shadow_palette_index) >=
        palette.value().colors.size())
        return Result<FontProjection>::failure(
            invalid("field-font palette variant slot is out of range"));
    auto focus = nitro::g2d::decode_ncgr(focus_member);
    if (!focus)
        return Result<FontProjection>::failure(focus.error());
    const std::uint32_t focus_count = parameters.focus_frame_count;
    const std::uint32_t focus_frame_width = parameters.focus_frame_width;
    const std::uint32_t focus_frame_height = parameters.focus_frame_height;
    if (focus_frame_width > 4096U || focus_frame_height > 4096U || focus_count > 4096U ||
        parameters.focus_palette_slots.size() > 4096U)
        return Result<FontProjection>::failure(
            invalid("field-font focus-indicator geometry is out of range"));
    const std::uint64_t tiles_per_frame =
        static_cast<std::uint64_t>(focus_frame_width / 8U) * (focus_frame_height / 8U);
    const std::uint32_t color_variant_count = parameters.color_variant_count;
    const std::vector<std::uint32_t>& focus_palette_slots = parameters.focus_palette_slots;
    if (focus.value().depth != 3U ||
        focus.value().tiles.size() !=
            static_cast<std::size_t>(static_cast<std::uint64_t>(focus_count) * tiles_per_frame *
                                     32U))
        return Result<FontProjection>::failure(
            invalid("field-font focus member has an unsupported tile layout"));
    const std::uint32_t glyph_width = static_cast<std::uint32_t>(font.value().tile_columns) * 8U;
    const std::uint32_t glyph_height = static_cast<std::uint32_t>(font.value().tile_rows) * 8U;
    if (glyph_width != 16U || glyph_height != 16U)
        return Result<FontProjection>::failure(
            invalid("field-font glyphs must be 16 by 16 pixels"));
    const std::uint32_t rows = (font.value().glyph_count + glyphs_per_row - 1U) / glyphs_per_row;
    const std::uint32_t atlas_width = glyphs_per_row * 16U;
    const std::uint32_t base_height = rows * 16U;
    const std::uint64_t atlas_height_wide =
        static_cast<std::uint64_t>(base_height) * color_variant_count;
    const std::uint64_t atlas_bytes = static_cast<std::uint64_t>(atlas_width) *
                                      static_cast<std::uint64_t>(atlas_height_wide) * 4U;
    const std::uint64_t mask_bytes =
        static_cast<std::uint64_t>(atlas_width) * static_cast<std::uint64_t>(base_height) * 4U;
    const std::uint64_t focus_width = static_cast<std::uint64_t>(focus_frame_width) *
                                      static_cast<std::uint64_t>(focus_palette_slots.size());
    const std::uint64_t focus_height = static_cast<std::uint64_t>(focus_frame_height) * focus_count;
    const std::uint64_t focus_bytes = focus_width * focus_height * 4U;
    constexpr std::uint64_t maximum_image_bytes = std::uint64_t{64U} * 1024U * 1024U;
    if (atlas_bytes > maximum_image_bytes || mask_bytes > maximum_image_bytes ||
        focus_bytes > maximum_image_bytes)
        return Result<FontProjection>::failure(
            invalid("field-font raster exceeds the image limit"));
    const std::uint32_t atlas_height = static_cast<std::uint32_t>(atlas_height_wide);

    FontProjection result{};
    result.font_id = font_id;
    result.line_height = font.value().fixed_height;
    result.glyph_count = font.value().glyph_count;
    result.fallback_code = 0U;
    result.fixed_width = font.value().fixed_width;
    result.fixed_height = font.value().fixed_height;
    result.atlas_width = atlas_width;
    result.atlas_height = atlas_height;
    result.atlas_base_height = base_height;
    result.glyphs_per_row = glyphs_per_row;
    result.palette = palette.value().colors;
    result.atlas = {atlas_width, atlas_height,
                    std::vector<std::byte>(static_cast<std::size_t>(atlas_bytes))};
    result.mask_atlas = {atlas_width, base_height,
                         std::vector<std::byte>(static_cast<std::size_t>(mask_bytes))};
    result.focus_indicators = {static_cast<std::uint32_t>(focus_width),
                               static_cast<std::uint32_t>(focus_height),
                               std::vector<std::byte>(static_cast<std::size_t>(focus_bytes))};

    stamp_glyph_atlas(result, font.value(), parameters, glyphs_per_row, color_variant_count,
                      base_height);
    if (auto built = build_font_charmap(result, source_charmap); !built)
        return Result<FontProjection>::failure(built.error());
    const auto glyph_advance = [&font](std::uint32_t glyph_index) -> std::optional<std::uint32_t> {
        std::uint32_t width_index = glyph_index;
        if (glyph_index >= font.value().glyph_count)
            width_index = 427U;
        if (width_index >= font.value().widths.size())
            return std::nullopt;
        return font.value().widths[width_index];
    };
    const auto add_glyph = [&result, &glyph_advance, &font,
                            glyphs_per_row](std::uint32_t code, std::uint32_t glyph_index) {
        const auto advance = glyph_advance(glyph_index);
        result.glyphs.push_back(GlyphDefinition{
            code, (glyph_index % glyphs_per_row) * 16U, (glyph_index / glyphs_per_row) * 16U,
            font.value().fixed_width, font.value().fixed_height, advance});
    };
    for (std::uint32_t code = 1; code <= font.value().glyph_count; ++code)
        add_glyph(code, code - 1U);
    add_glyph(0U, 427U);

    if (auto stamped =
            stamp_focus_indicators(result, focus.value(), focus_count, focus_frame_width,
                                   focus_frame_height, tiles_per_frame, focus_palette_slots);
        !stamped)
        return Result<FontProjection>::failure(stamped.error());
    return Result<FontProjection>::success(std::move(result));
}

} // namespace portemon::runtime::producer::fonts
