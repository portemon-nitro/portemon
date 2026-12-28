// Shared G2D rasterization bodies extracted from operation.cpp: screens,
// tile arrangements, cells and animation frames over checked NCGR/NCLR/
// NSCR/NCER/NANR inputs. Palette decoding lives here once and feeds the
// screen renderer, tile placement and the palette projection operation.
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/producer/ui/raster.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <map>
#include <numbers>
#include <set>
#include <utility>

namespace portemon::runtime::producer {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

std::uint16_t u16(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset])) |
           static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset + 1]) << 8U);
}

std::uint32_t u32(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 3])) << 24U);
}

struct Block final {
    std::size_t payload;
    std::size_t size;
};

// File position of the entry at (row, column) in a two-byte-entry
// screen. A blocked 512-wide screen stores consecutive 32x32-tile
// blocks; every other shape is row-major.
[[nodiscard]] std::size_t screen_entry_index(std::size_t row, std::size_t column, std::size_t width,
                                             std::size_t height, g2d::ScreenLayout layout) {
    const std::size_t columns = width / 8U;
    if (layout == g2d::ScreenLayout::hardware_blocks && width == 512U && height % 256U == 0U)
        return ((row / 32U) * 2U + (column >= 32U ? 1U : 0U)) * 1024U + (row % 32U) * 32U +
               (column % 32U);
    return row * columns + column;
}

Result<std::map<std::string, Block>> g2d_blocks(std::span<const std::byte> bytes,
                                                std::string_view expected_magic) {
    // Retail background CHAR envelopes declare exactly sixteen bytes past
    // the complete blocks (one wholly-missing trailing block); every
    // other overshoot stays rejected, mirroring the retired decoder's
    // retail-tail option.
    const std::size_t declared_size = bytes.size() < 16 ? 0 : u32(bytes, 8);
    const bool retail_tail = declared_size == bytes.size() + 16U;
    if (bytes.size() < 16 || u16(bytes, 4) != 0xfeffU ||
        (declared_size != bytes.size() && !retail_tail))
        return Result<std::map<std::string, Block>>::failure(invalid("G2D header is malformed"));
    std::array<char, 4> file_magic{};
    for (std::size_t index = 0; index < file_magic.size(); ++index)
        file_magic[index] = static_cast<char>(std::to_integer<unsigned char>(bytes[3 - index]));
    if (std::string_view(file_magic.data(), file_magic.size()) != expected_magic)
        return Result<std::map<std::string, Block>>::failure(invalid("G2D file kind is invalid"));
    const std::size_t header_size = u16(bytes, 12);
    const std::size_t count = u16(bytes, 14);
    if (header_size < 16 || header_size > bytes.size())
        return Result<std::map<std::string, Block>>::failure(invalid("G2D header size is invalid"));
    std::map<std::string, Block> blocks;
    std::size_t offset = header_size;
    std::size_t parsed = 0;
    for (std::size_t index = 0; index < count; ++index) {
        if (offset > bytes.size() || bytes.size() - offset < 8) {
            if (retail_tail)
                break;
            return Result<std::map<std::string, Block>>::failure(
                invalid("G2D block header is truncated"));
        }
        ++parsed;
        std::array<char, 4> magic{};
        for (std::size_t byte = 0; byte < magic.size(); ++byte)
            magic[byte] =
                static_cast<char>(std::to_integer<unsigned char>(bytes[offset + 3 - byte]));
        const std::size_t size = u32(bytes, offset + 4);
        if (size < 8 || size > bytes.size() - offset ||
            !blocks.emplace(std::string(magic.data(), magic.size()), Block{offset + 8, size - 8})
                 .second)
            return Result<std::map<std::string, Block>>::failure(
                invalid("G2D block is duplicated or out of bounds"));
        offset += size;
    }
    if (retail_tail) {
        if (parsed >= count)
            return Result<std::map<std::string, Block>>::failure(
                invalid("G2D header is malformed"));
    } else if (offset != bytes.size()) {
        return Result<std::map<std::string, Block>>::failure(
            invalid("G2D blocks do not fill the file"));
    }
    return Result<std::map<std::string, Block>>::success(std::move(blocks));
}

struct Rgba final {
    std::uint8_t r, g, b, a;
};

Result<storage::ImmutableBuffer>
make_g2d_buffer(std::span<const std::byte> bytes,
                std::shared_ptr<storage::ByteAccounting> accounting) {
    auto builder = storage::BufferBuilder::create(bytes.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(bytes);
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

} // namespace

namespace g2d {

Result<DecodedPalette> decode_palette_colors(std::span<const std::byte> palette_bytes) {
    const codec::Reader palette_reader(palette_bytes);
    const auto palette_signature = palette_reader.ascii(0, 4);
    const bool direct_rlcn = palette_signature && palette_signature.value() == "RLCN";
    DecodedPalette decoded{};
    if (direct_rlcn) {
        auto palette = nitro::g2d::decode_nclr(palette_bytes);
        if (!palette)
            return Result<DecodedPalette>::failure(palette.error());
        decoded.depth = palette.value().depth;
        decoded.colors.reserve(palette.value().colors.size());
        for (const nitro::g2d::RgbColor& color : palette.value().colors)
            decoded.colors.push_back(PaletteColor{static_cast<std::uint8_t>(color.r),
                                                  static_cast<std::uint8_t>(color.g),
                                                  static_cast<std::uint8_t>(color.b), 255});
    } else {
        auto palette_blocks = g2d_blocks(palette_bytes, "RLCN");
        if (!palette_blocks)
            return Result<DecodedPalette>::failure(palette_blocks.error());
        const auto palette_block = palette_blocks.value().find("PLTT");
        if (palette_block == palette_blocks.value().end())
            return Result<DecodedPalette>::failure(invalid("G2D input block is missing"));
        const auto pb =
            palette_bytes.subspan(palette_block->second.payload, palette_block->second.size);
        if (pb.size() < 14U)
            return Result<DecodedPalette>::failure(invalid("G2D palette block is truncated"));
        const std::uint32_t palette_depth = std::to_integer<std::uint8_t>(pb[0]);
        const std::size_t color_count = u16(pb, 2);
        const std::size_t palette_offset = u32(pb, 8);
        if ((palette_depth != 3U && palette_depth != 4U) || color_count == 0U ||
            palette_offset < 12U || palette_offset > pb.size() ||
            color_count > (pb.size() - palette_offset) / 2U)
            return Result<DecodedPalette>::failure(invalid("G2D palette metadata is invalid"));
        decoded.depth = palette_depth;
        decoded.colors.reserve(color_count);
        for (std::size_t index = 0; index < color_count; ++index) {
            const std::uint16_t word = u16(pb, palette_offset + index * 2U);
            const std::uint32_t red = word & 31U;
            const std::uint32_t green = (word >> 5U) & 31U;
            const std::uint32_t blue = (word >> 10U) & 31U;
            decoded.colors.push_back(
                PaletteColor{static_cast<std::uint8_t>((red * 255U + 15U) / 31U),
                             static_cast<std::uint8_t>((green * 255U + 15U) / 31U),
                             static_cast<std::uint8_t>((blue * 255U + 15U) / 31U), 255});
        }
    }
    if (decoded.colors.empty())
        return Result<DecodedPalette>::failure(invalid("G2D palette has no colors"));
    return Result<DecodedPalette>::success(std::move(decoded));
}

static Result<std::monostate> apply_palette_dim(DecodedPalette& base, const PaletteRemap& remap,
                                                std::size_t bank_size) {
    if (!remap.dim_banks.empty()) {
        if (remap.dim_divisor == 0U)
            return Result<std::monostate>::failure(invalid("G2D palette dim divisor is invalid"));
        const auto dim_channel = [](std::uint8_t expanded, std::uint32_t numerator,
                                    std::uint32_t divisor) -> Result<std::uint8_t> {
            std::int32_t source_channel = -1;
            for (std::int32_t channel = 0; channel < 32; ++channel) {
                if (static_cast<std::uint32_t>((channel * 255 + 15) / 31) == expanded) {
                    source_channel = channel;
                    break;
                }
            }
            if (source_channel < 0)
                return Result<std::uint8_t>::failure(
                    invalid("G2D palette dim needs a source 5-bit channel"));
            const std::int64_t scaled =
                -static_cast<std::int64_t>(source_channel) * static_cast<std::int64_t>(numerator);
            std::int64_t blended = source_channel + scaled / static_cast<std::int64_t>(divisor);
            if (scaled % static_cast<std::int64_t>(divisor) != 0 && scaled < 0)
                blended -= 1;
            if (blended < 0)
                blended = 0;
            return Result<std::uint8_t>::success(
                static_cast<std::uint8_t>((blended * 255 + 15) / 31));
        };
        for (std::size_t index = 0; index < base.colors.size(); ++index) {
            const std::uint32_t bank = static_cast<std::uint32_t>(index / bank_size);
            if (std::find(remap.dim_banks.begin(), remap.dim_banks.end(), bank) ==
                remap.dim_banks.end())
                continue;
            PaletteColor& color = base.colors[index];
            auto red = dim_channel(color.r, remap.dim_numerator, remap.dim_divisor);
            auto green = dim_channel(color.g, remap.dim_numerator, remap.dim_divisor);
            auto blue = dim_channel(color.b, remap.dim_numerator, remap.dim_divisor);
            if (!red || !green || !blue)
                return Result<std::monostate>::failure(invalid("G2D palette dim is invalid"));
            color.r = red.value();
            color.g = green.value();
            color.b = blue.value();
        }
    }
    return Result<std::monostate>::success();
}

Result<DecodedPalette> apply_palette_bank_copies(DecodedPalette base, const PaletteRemap& remap) {
    if (base.depth != 3U && base.depth != 4U)
        return Result<DecodedPalette>::failure(invalid("G2D palette depth is invalid"));
    const std::size_t bank_size = base.depth == 3U ? 16U : 256U;
    const bool needs_alternate =
        std::any_of(remap.copies.begin(), remap.copies.end(),
                    [](const PaletteBankCopy& copy) { return copy.from_alternate; }) ||
        std::any_of(remap.loads.begin(), remap.loads.end(),
                    [](const PaletteLoad& load) { return load.from_alternate; });
    std::optional<DecodedPalette> alternate;
    if (needs_alternate) {
        if (remap.alternate.empty())
            return Result<DecodedPalette>::failure(
                invalid("G2D palette bank copy needs an alternate palette"));
        auto decoded = decode_palette_colors(remap.alternate);
        if (!decoded)
            return Result<DecodedPalette>::failure(decoded.error());
        alternate = std::move(decoded).value();
    }
    const std::vector<PaletteColor> snapshot = base.colors;
    for (const PaletteLoad& load : remap.loads) {
        const std::size_t source_begin = load.source_color;
        const std::size_t dest_begin = load.dest_color;
        const std::vector<PaletteColor>* source = &snapshot;
        if (load.from_alternate) {
            if (!alternate)
                return Result<DecodedPalette>::failure(
                    invalid("G2D palette bank copy needs an alternate palette"));
            source = &alternate.value().colors;
        }
        if (load.color_count == 0U || source_begin > source->size() ||
            load.color_count > source->size() - source_begin || dest_begin > base.colors.size() ||
            load.color_count > base.colors.size() - dest_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette load exceeds the decoded palette"));
        std::copy_n(source->begin() + static_cast<std::ptrdiff_t>(source_begin), load.color_count,
                    base.colors.begin() + static_cast<std::ptrdiff_t>(dest_begin));
    }
    for (const PaletteBankCopy& copy : remap.copies) {
        const std::size_t dest_begin = static_cast<std::size_t>(copy.dest_bank) * bank_size;
        const std::size_t source_begin = static_cast<std::size_t>(copy.source_bank) * bank_size;
        if (dest_begin > base.colors.size() || bank_size > base.colors.size() - dest_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette bank copy exceeds the base palette"));
        const std::vector<PaletteColor>* source = &snapshot;
        if (copy.from_alternate) {
            if (!alternate)
                return Result<DecodedPalette>::failure(
                    invalid("G2D palette bank copy needs an alternate palette"));
            source = &alternate.value().colors;
        }
        if (source_begin > source->size() || bank_size > source->size() - source_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette bank copy exceeds its source palette"));
        std::copy_n(source->begin() + static_cast<std::ptrdiff_t>(source_begin), bank_size,
                    base.colors.begin() + static_cast<std::ptrdiff_t>(dest_begin));
    }
    if (auto dimmed = apply_palette_dim(base, remap, bank_size); !dimmed)
        return Result<DecodedPalette>::failure(dimmed.error());
    for (const PaletteEntryOverride& entry : remap.entries) {
        if (entry.index >= base.colors.size())
            return Result<DecodedPalette>::failure(
                invalid("G2D palette entry override exceeds the base palette"));
        base.colors[entry.index] = entry.color;
    }
    return Result<DecodedPalette>::success(std::move(base));
}

static unsigned tile_pixel_value(std::span<const std::byte> tiles, std::uint32_t depth,
                                 std::size_t tile, std::size_t x, std::size_t y) {
    const std::size_t offset =
        tile * (depth == 3U ? 32U : 64U) + (depth == 3U ? y * 4U + x / 2U : y * 8U + x);
    const unsigned packed = std::to_integer<unsigned>(tiles[offset]);
    return depth == 3U ? ((x & 1U) == 0U ? packed & 15U : packed >> 4U) : packed;
}

static Result<std::monostate> blit_tile_span(raster::Image& image, std::int32_t dest_x,
                                             std::int32_t dest_y, std::span<const std::byte> tiles,
                                             std::uint32_t depth, std::size_t tile,
                                             std::size_t bank, bool flip_h, bool flip_v,
                                             std::span<const PaletteColor> colors,
                                             bool transparent_zero, bool skip_zero_alpha) {
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    if (depth != 3U && depth != 4U)
        return Result<std::monostate>::failure(invalid("G2D tile depth is invalid"));
    if (tile >= tiles.size() / bytes_per_tile)
        return Result<std::monostate>::failure(invalid("G2D tile index is invalid"));
    const std::size_t per_bank = depth == 3U ? 16U : 256U;
    for (std::size_t y = 0; y < 8U; ++y) {
        const std::int32_t py = dest_y + static_cast<std::int32_t>(flip_v ? 7U - y : y);
        if (py < 0 || py >= static_cast<std::int32_t>(image.height))
            continue;
        for (std::size_t x = 0; x < 8U; ++x) {
            const std::int32_t px = dest_x + static_cast<std::int32_t>(flip_h ? 7U - x : x);
            if (px < 0 || px >= static_cast<std::int32_t>(image.width))
                continue;
            const unsigned value = tile_pixel_value(tiles, depth, tile, x, y);
            if (value == 0U && transparent_zero)
                continue;
            const std::size_t palette_index = bank * per_bank + value;
            if (palette_index >= colors.size())
                return Result<std::monostate>::failure(invalid("G2D pixel exceeds its palette"));
            const PaletteColor& color = colors[palette_index];
            if (skip_zero_alpha && color.a == 0U)
                continue;
            const std::size_t at =
                (static_cast<std::size_t>(py) * image.width + static_cast<std::size_t>(px)) * 4U;
            image.pixels[at] = color.r;
            image.pixels[at + 1U] = color.g;
            image.pixels[at + 2U] = color.b;
            image.pixels[at + 3U] = color.a;
        }
    }
    return Result<std::monostate>::success();
}

static Result<DecodedPalette> effective_palette(std::span<const std::byte> palette_bytes,
                                                std::uint32_t character_depth,
                                                const std::optional<PaletteRemap>& remap) {
    const codec::Reader palette_reader(palette_bytes);
    const auto palette_signature = palette_reader.ascii(0, 4);
    const bool direct_rlcn = palette_signature && palette_signature.value() == "RLCN";
    auto decoded_palette = decode_palette_colors(palette_bytes);
    if (!decoded_palette)
        return Result<DecodedPalette>::failure(decoded_palette.error());
    if (direct_rlcn && remap && (!remap->copies.empty() || !remap->dim_banks.empty()) &&
        decoded_palette.value().depth != character_depth)
        return Result<DecodedPalette>::failure(invalid("G2D palette depth is invalid"));
    if (remap) {
        auto remapped = apply_palette_bank_copies(std::move(decoded_palette).value(), *remap);
        if (!remapped)
            return Result<DecodedPalette>::failure(remapped.error());
        decoded_palette = std::move(remapped);
    }
    return decoded_palette;
}

Result<storage::ImmutableBuffer> static encode_image_buffer(
    const raster::Image& image, std::shared_ptr<storage::ByteAccounting> accounting) {
    auto encoded = raster::encode_g4im(image);
    if (!encoded)
        return Result<storage::ImmutableBuffer>::failure(encoded.error());
    return make_g2d_buffer(std::as_bytes(std::span<const char>(encoded.value())),
                           std::move(accounting));
}

struct CellBounds final {
    std::int32_t min_x = 0;
    std::int32_t min_y = 0;
    std::size_t width = 0;
    std::size_t height = 0;
};

static CellBounds cell_bounds(const Cell& cell) {
    std::int32_t min_x = cell.objects.front().x;
    std::int32_t min_y = cell.objects.front().y;
    std::int32_t max_x = min_x + cell.objects.front().width;
    std::int32_t max_y = min_y + cell.objects.front().height;
    for (const CellObject& object : cell.objects) {
        min_x = std::min(min_x, object.x);
        min_y = std::min(min_y, object.y);
        max_x = std::max(max_x, object.x + object.width);
        max_y = std::max(max_y, object.y + object.height);
    }
    return CellBounds{min_x, min_y, static_cast<std::size_t>(max_x - min_x),
                      static_cast<std::size_t>(max_y - min_y)};
}

Result<DecodedTiles> decode_tiles(std::span<const std::byte> character) {
    auto decoded = nitro::g2d::decode_ncgr(character);
    if (!decoded)
        return Result<DecodedTiles>::failure(decoded.error());
    DecodedTiles result;
    result.depth = decoded.value().depth;
    result.tiles.assign(decoded.value().tiles.begin(), decoded.value().tiles.end());
    return Result<DecodedTiles>::success(std::move(result));
}

Result<std::monostate> blit_tile(raster::Image& image, std::int32_t dest_x, std::int32_t dest_y,
                                 const DecodedTiles& tiles, std::uint32_t tile, std::uint32_t bank,
                                 bool flip_h, bool flip_v, std::span<const PaletteColor> colors,
                                 bool transparent_zero) {
    return blit_tile_span(image, dest_x, dest_y, tiles.tiles, tiles.depth, tile, bank, flip_h,
                          flip_v, colors, transparent_zero, false);
}

static Result<raster::Image>
render_screen_impl(std::span<const std::byte> char_bytes, std::span<const std::byte> palette_bytes,
                   std::span<const std::byte> screen_bytes, ScreenLayout layout,
                   bool transparent_zero, bool backdrop, bool force_palette_zero,
                   std::optional<std::uint8_t> palette_bank,
                   const std::optional<PaletteRemap>& remap, std::uint32_t entry_bytes) {
    if (entry_bytes != 1U && entry_bytes != 2U)
        return Result<raster::Image>::failure(invalid("G2D screen entry width is invalid"));
    auto character = nitro::g2d::decode_ncgr(char_bytes);
    if (!character)
        return Result<raster::Image>::failure(character.error());
    auto screen_blocks = g2d_blocks(screen_bytes, "NSCR");
    if (!screen_blocks)
        return Result<raster::Image>::failure(screen_blocks.error());
    const auto screen_block = screen_blocks.value().find("SCRN");
    if (screen_block == screen_blocks.value().end())
        return Result<raster::Image>::failure(invalid("G2D input block is missing"));
    auto decoded_palette = effective_palette(palette_bytes, character.value().depth, remap);
    if (!decoded_palette)
        return Result<raster::Image>::failure(decoded_palette.error());
    const std::uint32_t depth = character.value().depth;
    const auto tiles = character.value().tiles;
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    const std::span<const PaletteColor> colors = decoded_palette.value().colors;

    const auto sb = screen_bytes.subspan(screen_block->second.payload, screen_block->second.size);
    if (sb.size() < 12)
        return Result<raster::Image>::failure(invalid("G2D screen block is truncated"));
    const std::size_t width = u16(sb, 0);
    const std::size_t height = u16(sb, 2);
    const std::size_t screen_size = u32(sb, 8);
    const std::size_t columns = width / 8;
    const std::size_t rows = height / 8;
    if (width == 0 || height == 0 || width % 8 != 0 || height % 8 != 0 ||
        columns > std::numeric_limits<std::size_t>::max() / rows ||
        columns * rows > (sb.size() - 12) / entry_bytes ||
        screen_size != columns * rows * entry_bytes || screen_size > sb.size() - 12 ||
        width > 4096 || height > 4096)
        return Result<raster::Image>::failure(
            invalid("G2D screen dimensions or entries are invalid"));
    if (width > std::numeric_limits<std::size_t>::max() / height / 4)
        return Result<raster::Image>::failure(
            Error{ErrorCode::overflow, "G2D raster size overflows"});
    const std::size_t pixel_count = width * height;
    if (pixel_count > (64U * 1024U * 1024U) / 4U)
        return Result<raster::Image>::failure(invalid("G2D raster exceeds its byte limit"));
    raster::Image image;
    image.width = static_cast<std::uint32_t>(width);
    image.height = static_cast<std::uint32_t>(height);
    image.pixels.assign(pixel_count * 4U, 0U);
    if (backdrop) {
        if (colors.empty())
            return Result<raster::Image>::failure(invalid("G2D backdrop needs palette color zero"));
        const PaletteColor& color = colors.front();
        for (std::size_t at = 0; at < image.pixels.size(); at += 4U) {
            image.pixels[at] = color.r;
            image.pixels[at + 1U] = color.g;
            image.pixels[at + 2U] = color.b;
            image.pixels[at + 3U] = color.a;
        }
    }
    const ScreenLayout entry_layout = entry_bytes == 2U ? layout : ScreenLayout::linear;
    const std::size_t tile_count = tiles.size() / bytes_per_tile;
    for (std::size_t row = 0; row < rows; ++row) {
        for (std::size_t column = 0; column < columns; ++column) {
            const std::size_t entry_index =
                screen_entry_index(row, column, width, height, entry_layout);
            const std::uint16_t entry =
                entry_bytes == 1U
                    ? static_cast<std::uint16_t>(std::to_integer<unsigned>(sb[12 + entry_index]))
                    : u16(sb, 12 + entry_index * 2U);
            const std::size_t tile = entry_bytes == 1U ? entry : entry & 1023U;
            const bool flip_h = entry_bytes == 2U && (entry & 1024U) != 0;
            const bool flip_v = entry_bytes == 2U && (entry & 2048U) != 0;
            const std::size_t bank =
                force_palette_zero || entry_bytes == 1U
                    ? 0U
                    : palette_bank.value_or(static_cast<std::uint8_t>(entry >> 12U));
            if (tile >= tile_count)
                return Result<raster::Image>::failure(
                    invalid("G2D screen references a missing tile"));
            auto blitted = blit_tile_span(image, static_cast<std::int32_t>(column * 8U),
                                          static_cast<std::int32_t>(row * 8U), tiles, depth, tile,
                                          bank, flip_h, flip_v, colors, transparent_zero, false);
            if (!blitted)
                return Result<raster::Image>::failure(blitted.error());
        }
    }
    return Result<raster::Image>::success(std::move(image));
}

Result<CellBank> decode_cell_bank(std::span<const std::byte> cell) {
    auto blocks = g2d_blocks(cell, "NCER");
    if (!blocks)
        return Result<CellBank>::failure(blocks.error());
    const auto found = blocks.value().find("CEBK");
    if (found == blocks.value().end())
        return Result<CellBank>::failure(invalid("G2D cell block is missing"));
    const auto payload = cell.subspan(found->second.payload, found->second.size);
    if (payload.size() < 0x20U)
        return Result<CellBank>::failure(invalid("G2D cell block is truncated"));
    const std::size_t cell_count = u16(payload, 0);
    const std::uint16_t entry_size = u16(payload, 2);
    const std::size_t table_offset = u32(payload, 4);
    const std::uint32_t mapping = u32(payload, 8);
    if (cell_count == 0U || (entry_size != 0U && entry_size != 1U) || mapping > 3U)
        return Result<CellBank>::failure(invalid("G2D cell table metadata is invalid"));
    const std::size_t stride = entry_size == 0U ? 8U : 16U;
    if (table_offset > payload.size() || cell_count > (payload.size() - table_offset) / stride)
        return Result<CellBank>::failure(invalid("G2D cell table exceeds its block"));
    const std::size_t attr_table = table_offset + cell_count * stride;
    constexpr std::array<std::array<std::array<std::uint16_t, 2>, 4>, 3> dimensions{
        {{{{8, 8}, {16, 16}, {32, 32}, {64, 64}}},
         {{{16, 8}, {32, 8}, {32, 16}, {64, 32}}},
         {{{8, 16}, {8, 32}, {16, 32}, {32, 64}}}}};
    CellBank bank{};
    bank.mapping = mapping;
    bank.cells.reserve(cell_count);
    for (std::size_t index = 0; index < cell_count; ++index) {
        const std::size_t record = table_offset + index * stride;
        const std::size_t object_count = u16(payload, record);
        const std::size_t objects_offset = u32(payload, record + 4U);
        if (objects_offset > payload.size() - attr_table ||
            object_count > (payload.size() - attr_table - objects_offset) / 6U)
            return Result<CellBank>::failure(invalid("G2D cell object table exceeds its block"));
        Cell decoded{};
        decoded.objects.reserve(object_count);
        for (std::size_t object_index = 0; object_index < object_count; ++object_index) {
            const std::size_t object = attr_table + objects_offset + object_index * 6U;
            const std::uint16_t attr0 = u16(payload, object);
            const std::uint16_t attr1 = u16(payload, object + 2U);
            const std::uint16_t attr2 = u16(payload, object + 4U);
            const std::uint8_t shape = static_cast<std::uint8_t>(attr0 >> 14U);
            const std::uint8_t size = static_cast<std::uint8_t>(attr1 >> 14U);
            if (shape >= dimensions.size())
                return Result<CellBank>::failure(invalid("G2D cell object shape is reserved"));
            std::int32_t x = attr1 & 0x1ffU;
            std::int32_t y = attr0 & 0xffU;
            if (x >= 256)
                x -= 512;
            if (y >= 128)
                y -= 256;
            const bool affine = (attr0 & 0x0100U) != 0U;
            decoded.objects.push_back(CellObject{
                x, y, static_cast<std::uint16_t>(attr2 & 0x03ffU),
                static_cast<std::uint8_t>(attr2 >> 12U), dimensions[shape][size][0],
                dimensions[shape][size][1], (attr1 & 0x1000U) != 0U, (attr1 & 0x2000U) != 0U, shape,
                size, static_cast<std::uint8_t>((attr2 >> 10U) & 3U),
                static_cast<std::uint8_t>((attr0 >> 10U) & 3U), affine,
                !affine && (attr0 & 0x0200U) != 0U, (attr0 & 0x1000U) != 0U,
                (attr0 & 0x2000U) != 0U});
        }
        bank.cells.push_back(std::move(decoded));
    }
    return Result<CellBank>::success(std::move(bank));
}

Result<std::monostate> normalize_cell_tiles(CellBank& bank, std::uint32_t depth) {
    const std::uint32_t mapping = bank.mapping;
    if (mapping > 3U || (depth != 3U && depth != 4U))
        return Result<std::monostate>::failure(invalid("cell tile mapping is invalid"));
    const std::uint32_t scale =
        depth == 3U ? (1U << mapping) : (mapping >= 1U ? (1U << (mapping - 1U)) : 1U);
    for (Cell& cell : bank.cells) {
        for (CellObject& object : cell.objects) {
            const std::uint32_t scaled = static_cast<std::uint32_t>(object.tile) * scale;
            if (scaled > 65535U)
                return Result<std::monostate>::failure(invalid("cell tile base is out of range"));
            object.tile = static_cast<std::uint16_t>(scaled);
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> apply_animation_uaat(std::span<const std::byte> payload,
                                                   std::vector<AnimationSequence>& sequences) {
    // UAAT user animation attributes: an optional extension past the
    // ABNK header's extended-data pointer (header word at +20), holding
    // one attribute bank per sequence. The first attribute channel of
    // each frame is the native ManagedSprite user attribute.
    const std::size_t extension_offset = u32(payload, 20U);
    if (extension_offset != 0U) {
        if (extension_offset > payload.size() || payload.size() - extension_offset < 8U)
            return Result<std::monostate>::failure(
                invalid("G2D UAAT user animation attributes are invalid"));
        const auto extension = payload.subspan(extension_offset);
        if (u32(extension, 0) == 0x55414154U) {
            const std::size_t extension_size = u32(extension, 4U);
            if (extension_size < 16U || extension_size > extension.size())
                return Result<std::monostate>::failure(
                    invalid("G2D UAAT user animation attributes are invalid"));
            const auto bank = extension.subspan(8U, extension_size - 8U);
            const std::size_t sequence_count = u16(bank, 0);
            const std::size_t attribute_count = u16(bank, 2U);
            const std::size_t sequence_offset = u32(bank, 4U);
            if (sequence_count > sequences.size() || attribute_count == 0U ||
                sequence_offset > bank.size() ||
                sequence_count > (bank.size() - sequence_offset) / 12U)
                return Result<std::monostate>::failure(
                    invalid("G2D UAAT user animation attributes are invalid"));
            for (std::size_t index = 0; index < sequence_count; ++index) {
                const std::size_t entry = sequence_offset + index * 12U;
                const std::size_t uaat_frame_count = u16(bank, entry);
                const std::size_t values_offset = u32(bank, entry + 4U);
                const std::size_t frame_attributes_offset = u32(bank, entry + 8U);
                if (uaat_frame_count != 0U && uaat_frame_count != sequences[index].frames.size())
                    return Result<std::monostate>::failure(
                        invalid("G2D UAAT user animation attributes are invalid"));
                if (values_offset > bank.size() ||
                    attribute_count > (bank.size() - values_offset) / 4U ||
                    frame_attributes_offset > bank.size() ||
                    uaat_frame_count > (bank.size() - frame_attributes_offset) / 4U)
                    return Result<std::monostate>::failure(
                        invalid("G2D UAAT user animation attributes are invalid"));
                for (std::size_t frame_index = 0; frame_index < uaat_frame_count; ++frame_index) {
                    const std::size_t value_offset =
                        u32(bank, frame_attributes_offset + frame_index * 4U);
                    if (value_offset > bank.size() ||
                        attribute_count > (bank.size() - value_offset) / 4U)
                        return Result<std::monostate>::failure(
                            invalid("G2D UAAT user animation attributes are invalid"));
                    sequences[index].frames[frame_index].user_attr = u32(bank, value_offset);
                }
            }
        }
    }
    return Result<std::monostate>::success();
}

static Result<AnimationFrame> decode_animation_frame_record(std::span<const std::byte> payload,
                                                            std::size_t record,
                                                            std::size_t data_offset,
                                                            std::uint16_t duration,
                                                            std::uint16_t animation_type) {
    const std::size_t frame_data = u32(payload, record);
    const std::size_t data_record = data_offset + frame_data;
    const std::size_t property_size = animation_type == 0U ? 2U : animation_type == 2U ? 8U : 16U;
    if (data_record > payload.size() || property_size > payload.size() - data_record)
        return Result<AnimationFrame>::failure(invalid("G2D animation frame data is truncated"));
    AnimationFrame frame{};
    frame.cell = u16(payload, data_record);
    frame.duration = duration;
    frame.element = animation_type == 0U ? "none" : animation_type == 2U ? "translate" : "affine";
    frame.scale_x = 1.0;
    frame.scale_y = 1.0;
    if (animation_type == 2U) {
        const std::uint16_t tx = u16(payload, data_record + 4U);
        const std::uint16_t ty = u16(payload, data_record + 6U);
        frame.translate_x = tx < 0x8000U ? tx : static_cast<std::int32_t>(tx) - 0x10000;
        frame.translate_y = ty < 0x8000U ? ty : static_cast<std::int32_t>(ty) - 0x10000;
    } else if (animation_type == 1U) {
        const std::uint16_t rotation = u16(payload, data_record + 2U);
        const std::uint32_t scale_x = u32(payload, data_record + 4U);
        const std::uint32_t scale_y = u32(payload, data_record + 8U);
        const std::int32_t signed_x =
            scale_x < 0x80000000U
                ? static_cast<std::int32_t>(scale_x)
                : static_cast<std::int32_t>(static_cast<std::int64_t>(scale_x) - 0x100000000LL);
        const std::int32_t signed_y =
            scale_y < 0x80000000U
                ? static_cast<std::int32_t>(scale_y)
                : static_cast<std::int32_t>(static_cast<std::int64_t>(scale_y) - 0x100000000LL);
        const std::uint16_t tx = u16(payload, data_record + 12U);
        const std::uint16_t ty = u16(payload, data_record + 14U);
        frame.scale_x = static_cast<double>(signed_x) / 4096.0;
        frame.scale_y = static_cast<double>(signed_y) / 4096.0;
        frame.rotation = static_cast<double>(rotation) * 360.0 / 65536.0;
        frame.translate_x = tx < 0x8000U ? tx : static_cast<std::int32_t>(tx) - 0x10000;
        frame.translate_y = ty < 0x8000U ? ty : static_cast<std::int32_t>(ty) - 0x10000;
        if (frame.scale_x == 0.0 || frame.scale_y == 0.0)
            return Result<AnimationFrame>::failure(invalid("G2D animation scale is zero"));
    }
    return Result<AnimationFrame>::success(std::move(frame));
}

Result<std::vector<AnimationSequence>> decode_animation_bank(std::span<const std::byte> animation) {
    auto blocks = g2d_blocks(animation, "NANR");
    if (!blocks)
        return Result<std::vector<AnimationSequence>>::failure(blocks.error());
    const auto found = blocks.value().find("ABNK");
    if (found == blocks.value().end())
        return Result<std::vector<AnimationSequence>>::failure(
            invalid("G2D animation block is missing"));
    const auto payload = animation.subspan(found->second.payload, found->second.size);
    if (payload.size() < 24U)
        return Result<std::vector<AnimationSequence>>::failure(
            invalid("G2D animation block is truncated"));
    const std::size_t animation_count = u16(payload, 0);
    const std::size_t frame_count = u16(payload, 2);
    const std::size_t animations_offset = u32(payload, 4);
    const std::size_t frames_offset = u32(payload, 8);
    const std::size_t data_offset = u32(payload, 12);
    if (animation_count == 0U || animations_offset > payload.size() ||
        animation_count > (payload.size() - animations_offset) / 16U ||
        frames_offset > payload.size() || frame_count > (payload.size() - frames_offset) / 8U ||
        data_offset > payload.size())
        return Result<std::vector<AnimationSequence>>::failure(
            invalid("G2D animation tables are invalid"));
    std::vector<AnimationSequence> sequences;
    sequences.reserve(animation_count);
    constexpr std::array<std::string_view, 5> play_modes{"", "forward", "forward_loop", "reverse",
                                                         "reverse_loop"};
    for (std::size_t index = 0; index < animation_count; ++index) {
        const std::size_t offset = animations_offset + index * 16U;
        const std::size_t sequence_frames = u16(payload, offset);
        const std::uint16_t loop_start = u16(payload, offset + 2U);
        const std::uint32_t type = u32(payload, offset + 4U);
        const std::uint32_t play_mode = u32(payload, offset + 8U);
        const std::size_t first_frame = u32(payload, offset + 12U);
        const std::uint16_t animation_type = static_cast<std::uint16_t>(type & 0xffffU);
        const std::uint16_t cell_type = static_cast<std::uint16_t>(type >> 16U);
        if (sequence_frames == 0U || loop_start >= sequence_frames || play_mode < 1U ||
            play_mode > 4U ||
            (animation_type != 0U && animation_type != 1U && animation_type != 2U) ||
            (cell_type != 1U && cell_type != 2U) || first_frame % 8U != 0U ||
            first_frame / 8U > frame_count || sequence_frames > frame_count - first_frame / 8U)
            return Result<std::vector<AnimationSequence>>::failure(
                invalid("G2D animation sequence is invalid"));
        AnimationSequence sequence{};
        sequence.frames.reserve(sequence_frames);
        sequence.play_mode = std::string(play_modes[play_mode]);
        sequence.loop_start_frame_idx = loop_start;
        sequence.animation_type = animation_type;
        sequence.cell_type = cell_type;
        std::uint64_t total_duration = 0;
        for (std::size_t frame_index = 0; frame_index < sequence_frames; ++frame_index) {
            const std::size_t record = frames_offset + (first_frame / 8U + frame_index) * 8U;
            const std::uint16_t duration = u16(payload, record + 4U);
            total_duration += duration;
            auto decoded_frame = decode_animation_frame_record(payload, record, data_offset,
                                                               duration, animation_type);
            if (!decoded_frame)
                return Result<std::vector<AnimationSequence>>::failure(decoded_frame.error());
            sequence.frames.push_back(std::move(decoded_frame).value());
        }
        if (total_duration == 0U && (play_mode == 2U || play_mode == 4U))
            return Result<std::vector<AnimationSequence>>::failure(
                invalid("G2D looping animation cannot advance"));
        sequences.push_back(std::move(sequence));
    }
    const std::size_t extension_offset = u32(payload, 20U);
    if (extension_offset != 0U) {
        if (auto applied = apply_animation_uaat(payload, sequences); !applied)
            return Result<std::vector<AnimationSequence>>::failure(applied.error());
    }
    return Result<std::vector<AnimationSequence>>::success(std::move(sequences));
}

Result<SpriteImageData> render_cell_image(std::span<const std::byte> character,
                                          std::span<const std::byte> palette, const Cell& cell,
                                          std::uint32_t mapping,
                                          std::optional<std::uint8_t> palette_override,
                                          const std::optional<PaletteRemap>& remap) {
    if (cell.objects.empty() || mapping > 3U)
        return Result<SpriteImageData>::failure(
            invalid("G2D sprite cell is empty or has invalid mapping"));
    const CellBounds bounds = cell_bounds(cell);
    if (bounds.width == 0U || bounds.height == 0U || bounds.width > 4096U ||
        bounds.height > 4096U || bounds.width > (64U * 1024U * 1024U) / 4U / bounds.height)
        return Result<SpriteImageData>::failure(invalid("G2D sprite cell extent is invalid"));
    auto decoded_tiles = decode_tiles(character);
    if (!decoded_tiles)
        return Result<SpriteImageData>::failure(decoded_tiles.error());
    auto decoded_palette = effective_palette(palette, decoded_tiles.value().depth, remap);
    if (!decoded_palette)
        return Result<SpriteImageData>::failure(decoded_palette.error());
    const DecodedTiles& tiles = decoded_tiles.value();
    const std::span<const PaletteColor> colors = decoded_palette.value().colors;
    const std::size_t tile_count = tiles.tiles.size() / (tiles.depth == 3U ? 32U : 64U);
    const std::uint32_t tile_scale =
        tiles.depth == 3U ? (1U << mapping) : (mapping == 0U ? 1U : 1U << (mapping - 1U));
    raster::Image image;
    image.width = static_cast<std::uint32_t>(bounds.width);
    image.height = static_cast<std::uint32_t>(bounds.height);
    image.pixels.assign(bounds.width * bounds.height * 4U, 0U);
    for (auto object_it = cell.objects.rbegin(); object_it != cell.objects.rend(); ++object_it) {
        const CellObject& object = *object_it;
        if (object.width == 0U || object.height == 0U || object.width % 8U != 0U ||
            object.height % 8U != 0U)
            return Result<SpriteImageData>::failure(
                invalid("G2D sprite object dimensions are invalid"));
        const std::size_t columns = object.width / 8U;
        const std::size_t rows = object.height / 8U;
        const std::uint32_t bank = palette_override.value_or(object.palette);
        for (std::size_t row = 0; row < rows; ++row) {
            for (std::size_t column = 0; column < columns; ++column) {
                const std::uint64_t tile_index =
                    static_cast<std::uint64_t>(object.tile) * tile_scale +
                    static_cast<std::uint64_t>(row * columns + column);
                if (tile_index >= tile_count)
                    return Result<SpriteImageData>::failure(
                        invalid("G2D sprite object tile index is invalid"));
                const std::size_t dest_column = object.flip_h ? columns - 1U - column : column;
                const std::size_t dest_row = object.flip_v ? rows - 1U - row : row;
                auto blitted = blit_tile_span(
                    image,
                    static_cast<std::int32_t>(object.x - bounds.min_x +
                                              static_cast<std::int32_t>(dest_column * 8U)),
                    static_cast<std::int32_t>(object.y - bounds.min_y +
                                              static_cast<std::int32_t>(dest_row * 8U)),
                    tiles.tiles, tiles.depth, static_cast<std::size_t>(tile_index), bank,
                    object.flip_h, object.flip_v, colors, true, true);
                if (!blitted)
                    return Result<SpriteImageData>::failure(blitted.error());
            }
        }
    }
    return Result<SpriteImageData>::success(
        SpriteImageData{std::move(image), bounds.min_x, bounds.min_y});
}

Result<SpriteImage> render_cell(std::span<const std::byte> character,
                                std::span<const std::byte> palette, const Cell& cell,
                                std::uint32_t mapping,
                                std::shared_ptr<storage::ByteAccounting> accounting,
                                std::optional<std::uint8_t> palette_override,
                                const std::optional<PaletteRemap>& remap) {
    auto rendered = render_cell_image(character, palette, cell, mapping, palette_override, remap);
    if (!rendered)
        return Result<SpriteImage>::failure(rendered.error());
    auto encoded = encode_image_buffer(rendered.value().image, std::move(accounting));
    if (!encoded)
        return Result<SpriteImage>::failure(encoded.error());
    return Result<SpriteImage>::success(SpriteImage{
        std::move(encoded).value(), rendered.value().offset_x, rendered.value().offset_y});
}

static Result<SpriteImageData> transform_sprite_image(const SpriteImageData& source,
                                                      const AnimationFrame& frame) {
    const double radians = frame.rotation * std::numbers::pi / 180.0;
    const double cosine = std::cos(radians);
    const double sine = std::sin(radians);
    const auto transformed = [&](double x, double y) {
        const double scaled_x = x * frame.scale_x;
        const double scaled_y = y * frame.scale_y;
        return std::pair<double, double>{scaled_x * cosine - scaled_y * sine + frame.translate_x,
                                         scaled_x * sine + scaled_y * cosine + frame.translate_y};
    };
    const double source_x = source.offset_x;
    const double source_y = source.offset_y;
    const std::array<std::pair<double, double>, 4> corners{
        transformed(source_x, source_y), transformed(source_x + source.image.width, source_y),
        transformed(source_x, source_y + source.image.height),
        transformed(source_x + source.image.width, source_y + source.image.height)};
    double min_x = corners[0].first;
    double max_x = corners[0].first;
    double min_y = corners[0].second;
    double max_y = corners[0].second;
    for (const auto& [x, y] : corners) {
        min_x = std::min(min_x, x);
        max_x = std::max(max_x, x);
        min_y = std::min(min_y, y);
        max_y = std::max(max_y, y);
    }
    const std::int32_t origin_x = static_cast<std::int32_t>(std::floor(min_x));
    const std::int32_t origin_y = static_cast<std::int32_t>(std::floor(min_y));
    const std::size_t width = static_cast<std::size_t>(std::ceil(max_x) - origin_x);
    const std::size_t height = static_cast<std::size_t>(std::ceil(max_y) - origin_y);
    if (width == 0U || height == 0U || width > 4096U || height > 4096U ||
        width > (64U * 1024U * 1024U) / 4U / height)
        return Result<SpriteImageData>::failure(
            invalid("G2D animation transformed extent is invalid"));
    raster::Image image;
    image.width = static_cast<std::uint32_t>(width);
    image.height = static_cast<std::uint32_t>(height);
    image.pixels.assign(width * height * 4U, 0U);
    for (std::size_t y = 0; y < height; ++y) {
        for (std::size_t x = 0; x < width; ++x) {
            const double world_x = static_cast<double>(x) + origin_x + 0.5 - frame.translate_x;
            const double world_y = static_cast<double>(y) + origin_y + 0.5 - frame.translate_y;
            const double rotated_x = world_x * cosine + world_y * sine;
            const double rotated_y = -world_x * sine + world_y * cosine;
            const double px = rotated_x / frame.scale_x - source_x - 0.5;
            const double py = rotated_y / frame.scale_y - source_y - 0.5;
            const std::int64_t sample_x = static_cast<std::int64_t>(std::floor(px + 0.5));
            const std::int64_t sample_y = static_cast<std::int64_t>(std::floor(py + 0.5));
            if (sample_x < 0 || sample_y < 0 || sample_x >= source.image.width ||
                sample_y >= source.image.height)
                continue;
            const std::size_t from = (static_cast<std::size_t>(sample_y) * source.image.width +
                                      static_cast<std::size_t>(sample_x)) *
                                     4U;
            const std::size_t to = (y * width + x) * 4U;
            for (std::size_t channel = 0; channel < 4U; ++channel)
                image.pixels[to + channel] = source.image.pixels[from + channel];
        }
    }
    return Result<SpriteImageData>::success(SpriteImageData{std::move(image), origin_x, origin_y});
}

Result<RenderedAnimationFrameData> render_animation_frame_image(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::size_t frame_index,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap) {
    if (frame_index >= sequence.frames.size())
        return Result<RenderedAnimationFrameData>::failure(
            invalid("G2D animation frame index is out of range"));
    const AnimationFrame& frame = sequence.frames[frame_index];
    if (frame.cell >= cells.cells.size())
        return Result<RenderedAnimationFrameData>::failure(
            invalid("G2D animation references an absent cell"));
    auto source =
        render_cell_image(character, palette, cells.cells[frame.cell],
                          mapping_override.value_or(cells.mapping), palette_override, remap);
    if (!source)
        return Result<RenderedAnimationFrameData>::failure(source.error());
    SpriteImageData sprite = std::move(source).value();
    if (frame.element == "none")
        return Result<RenderedAnimationFrameData>::success(RenderedAnimationFrameData{
            std::move(sprite), frame.duration, sequence.play_mode, sequence.loop_start_frame_idx});
    if (frame.element != "translate" && frame.element != "affine")
        return Result<RenderedAnimationFrameData>::failure(
            invalid("G2D animation element type is unknown"));
    auto transformed = transform_sprite_image(sprite, frame);
    if (!transformed)
        return Result<RenderedAnimationFrameData>::failure(transformed.error());
    return Result<RenderedAnimationFrameData>::success(
        RenderedAnimationFrameData{std::move(transformed).value(), frame.duration,
                                   sequence.play_mode, sequence.loop_start_frame_idx});
}

Result<RenderedAnimationFrame>
render_animation_frame(std::span<const std::byte> character, std::span<const std::byte> palette,
                       const CellBank& cells, const AnimationSequence& sequence,
                       std::size_t frame_index, std::shared_ptr<storage::ByteAccounting> accounting,
                       std::optional<std::uint8_t> palette_override,
                       std::optional<std::uint32_t> mapping_override,
                       const std::optional<PaletteRemap>& remap) {
    auto rendered = render_animation_frame_image(character, palette, cells, sequence, frame_index,
                                                 palette_override, mapping_override, remap);
    if (!rendered)
        return Result<RenderedAnimationFrame>::failure(rendered.error());
    auto encoded = encode_image_buffer(rendered.value().sprite.image, std::move(accounting));
    if (!encoded)
        return Result<RenderedAnimationFrame>::failure(encoded.error());
    SpriteImage sprite{std::move(encoded).value(), rendered.value().sprite.offset_x,
                       rendered.value().sprite.offset_y};
    const auto duration = rendered.value().duration;
    const auto play_mode = rendered.value().play_mode;
    const auto loop_start_frame_idx = rendered.value().loop_start_frame_idx;
    return Result<RenderedAnimationFrame>::success(
        RenderedAnimationFrame{std::move(sprite), duration, play_mode, loop_start_frame_idx});
}

namespace {

struct UnionCellCanvas final {
    raster::Image image;
    std::int32_t min_x = 0;
    std::int32_t min_y = 0;
};

// One cell rendered object-by-object in source order onto its cell
// bounds canvas (the oracle renderCell order): later objects overwrite
// earlier ones wherever they draw an opaque pixel. Each object renders
// through render_cell_image as a single-object cell, so tile decoding
// stays single-owned.
Result<UnionCellCanvas> render_union_cell(std::span<const std::byte> character,
                                          std::span<const std::byte> palette, const Cell& cell,
                                          std::uint32_t mapping,
                                          std::optional<std::uint8_t> palette_override,
                                          const std::optional<PaletteRemap>& remap) {
    if (cell.objects.empty())
        return Result<UnionCellCanvas>::failure(invalid("G2D union cell is empty"));
    const CellBounds bounds = cell_bounds(cell);
    UnionCellCanvas canvas;
    canvas.min_x = bounds.min_x;
    canvas.min_y = bounds.min_y;
    canvas.image.width = static_cast<std::uint32_t>(bounds.width);
    canvas.image.height = static_cast<std::uint32_t>(bounds.height);
    canvas.image.pixels.assign(bounds.width * bounds.height * 4U, 0U);
    for (const CellObject& object : cell.objects) {
        Cell single;
        single.objects = {object};
        auto sprite =
            render_cell_image(character, palette, single, mapping, palette_override, remap);
        if (!sprite)
            return Result<UnionCellCanvas>::failure(sprite.error());
        const raster::Image& object_image = sprite.value().image;
        const std::size_t origin_x =
            static_cast<std::size_t>(sprite.value().offset_x - bounds.min_x);
        const std::size_t origin_y =
            static_cast<std::size_t>(sprite.value().offset_y - bounds.min_y);
        for (std::size_t y = 0; y < object_image.height; ++y) {
            for (std::size_t x = 0; x < object_image.width; ++x) {
                const std::size_t from = (y * object_image.width + x) * 4U;
                if (object_image.pixels[from + 3U] == 0U)
                    continue;
                const std::size_t to = ((origin_y + y) * bounds.width + origin_x + x) * 4U;
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    canvas.image.pixels[to + channel] = object_image.pixels[from + channel];
            }
        }
    }
    return Result<UnionCellCanvas>::success(std::move(canvas));
}

raster::Image compose_union_frame(const UnionCellCanvas& canvas, const AnimationFrame& frame,
                                  double bounds_min_x, double bounds_min_y, std::int64_t width,
                                  std::int64_t height) {
    raster::Image image;
    image.width = static_cast<std::uint32_t>(width);
    image.height = static_cast<std::uint32_t>(height);
    image.pixels.assign(static_cast<std::size_t>(width) * static_cast<std::size_t>(height) * 4U,
                        0U);
    const auto put_pixel = [&](std::size_t dx, std::size_t dy, std::size_t sx, std::size_t sy) {
        const std::size_t from = (sy * canvas.image.width + sx) * 4U;
        if (canvas.image.pixels[from + 3U] == 0U)
            return;
        const std::size_t to = (dy * static_cast<std::size_t>(width) + dx) * 4U;
        for (std::size_t channel = 0; channel < 4U; ++channel)
            image.pixels[to + channel] = canvas.image.pixels[from + channel];
    };
    const bool identity = frame.translate_x == 0 && frame.translate_y == 0 &&
                          frame.scale_x == 1.0 && frame.scale_y == 1.0 && frame.rotation == 0.0;
    if (identity) {
        const std::size_t base_x = static_cast<std::size_t>(canvas.min_x - bounds_min_x);
        const std::size_t base_y = static_cast<std::size_t>(canvas.min_y - bounds_min_y);
        for (std::size_t y = 0; y < canvas.image.height; ++y)
            for (std::size_t x = 0; x < canvas.image.width; ++x)
                put_pixel(base_x + x, base_y + y, x, y);
        return image;
    }
    const double radians = frame.rotation * std::numbers::pi / 180.0;
    const double cosine = std::cos(radians);
    const double sine = std::sin(radians);
    for (std::size_t dy = 0; dy < static_cast<std::size_t>(height); ++dy) {
        for (std::size_t dx = 0; dx < static_cast<std::size_t>(width); ++dx) {
            const double world_x = bounds_min_x + static_cast<double>(dx) - frame.translate_x;
            const double world_y = bounds_min_y + static_cast<double>(dy) - frame.translate_y;
            const double rotated_x = world_x * cosine + world_y * sine;
            const double rotated_y = -world_x * sine + world_y * cosine;
            const double source_x = rotated_x / frame.scale_x - canvas.min_x;
            const double source_y = rotated_y / frame.scale_y - canvas.min_y;
            const std::int64_t sample_x = static_cast<std::int64_t>(std::floor(source_x + 0.5));
            const std::int64_t sample_y = static_cast<std::int64_t>(std::floor(source_y + 0.5));
            if (sample_x >= 0 && sample_y >= 0 && sample_x < canvas.image.width &&
                sample_y < canvas.image.height)
                put_pixel(dx, dy, static_cast<std::size_t>(sample_x),
                          static_cast<std::size_t>(sample_y));
        }
    }
    return image;
}

} // namespace

Result<std::vector<UnionRenderedFrameImage>> render_animation_sequence_union_image(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::span<const std::size_t> frame_ids,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap) {
    using ResultType = Result<std::vector<UnionRenderedFrameImage>>;
    if (frame_ids.empty())
        return ResultType::failure(invalid("G2D union sequence has no frames"));
    const std::uint32_t mapping = mapping_override.value_or(cells.mapping);
    std::vector<UnionCellCanvas> canvases;
    canvases.reserve(frame_ids.size());
    double union_min_x = std::numeric_limits<double>::infinity();
    double union_min_y = std::numeric_limits<double>::infinity();
    double union_max_x = -std::numeric_limits<double>::infinity();
    double union_max_y = -std::numeric_limits<double>::infinity();
    for (const std::size_t frame_id : frame_ids) {
        if (frame_id >= sequence.frames.size())
            return ResultType::failure(invalid("G2D union frame index is out of range"));
        const AnimationFrame& frame = sequence.frames[frame_id];
        if (frame.cell >= cells.cells.size())
            return ResultType::failure(invalid("G2D union frame references an absent cell"));
        auto canvas = render_union_cell(character, palette, cells.cells[frame.cell], mapping,
                                        palette_override, remap);
        if (!canvas)
            return ResultType::failure(canvas.error());
        const double radians = frame.rotation * std::numbers::pi / 180.0;
        const double cosine = std::cos(radians);
        const double sine = std::sin(radians);
        const double cell_max_x = static_cast<double>(canvas.value().min_x) +
                                  static_cast<double>(canvas.value().image.width);
        const double cell_max_y = static_cast<double>(canvas.value().min_y) +
                                  static_cast<double>(canvas.value().image.height);
        const std::array<std::pair<double, double>, 4> corners{
            {{static_cast<double>(canvas.value().min_x), static_cast<double>(canvas.value().min_y)},
             {cell_max_x, static_cast<double>(canvas.value().min_y)},
             {static_cast<double>(canvas.value().min_x), cell_max_y},
             {cell_max_x, cell_max_y}}};
        for (const auto& [corner_x, corner_y] : corners) {
            const double scaled_x = corner_x * frame.scale_x;
            const double scaled_y = corner_y * frame.scale_y;
            const double world_x =
                (frame.rotation == 0.0 ? scaled_x : scaled_x * cosine - scaled_y * sine) +
                frame.translate_x;
            const double world_y =
                (frame.rotation == 0.0 ? scaled_y : scaled_x * sine + scaled_y * cosine) +
                frame.translate_y;
            union_min_x = std::min(union_min_x, world_x);
            union_max_x = std::max(union_max_x, world_x);
            union_min_y = std::min(union_min_y, world_y);
            union_max_y = std::max(union_max_y, world_y);
        }
        canvases.push_back(std::move(canvas).value());
    }
    const double bounds_min_x = std::min(std::floor(union_min_x + 0.5), 0.0);
    const double bounds_min_y = std::min(std::floor(union_min_y + 0.5), 0.0);
    const double bounds_max_x = std::max(std::ceil(union_max_x - 0.5), 0.0);
    const double bounds_max_y = std::max(std::ceil(union_max_y - 0.5), 0.0);
    const std::int64_t width =
        static_cast<std::int64_t>(std::max(bounds_max_x - bounds_min_x, 1.0));
    const std::int64_t height =
        static_cast<std::int64_t>(std::max(bounds_max_y - bounds_min_y, 1.0));
    if (width > 4096 || height > 4096 ||
        width > static_cast<std::int64_t>((64U * 1024U * 1024U) / 4U) / height)
        return ResultType::failure(invalid("G2D union canvas extent is invalid"));
    const auto origin_x = static_cast<std::int32_t>(bounds_min_x);
    const auto origin_y = static_cast<std::int32_t>(bounds_min_y);
    std::vector<UnionRenderedFrameImage> rendered;
    rendered.reserve(frame_ids.size());
    for (std::size_t index = 0; index < frame_ids.size(); ++index) {
        const AnimationFrame& frame = sequence.frames[frame_ids[index]];
        rendered.push_back(UnionRenderedFrameImage{
            compose_union_frame(canvases[index], frame, bounds_min_x, bounds_min_y, width, height),
            origin_x, origin_y});
    }
    return ResultType::success(std::move(rendered));
}

Result<std::vector<UnionRenderedFrame>> render_animation_sequence_union(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::span<const std::size_t> frame_ids,
    const std::shared_ptr<storage::ByteAccounting>& accounting,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap) {
    using ResultType = Result<std::vector<UnionRenderedFrame>>;
    auto rendered = render_animation_sequence_union_image(
        character, palette, cells, sequence, frame_ids, palette_override, mapping_override, remap);
    if (!rendered)
        return ResultType::failure(rendered.error());
    std::vector<UnionRenderedFrame> frames;
    frames.reserve(rendered.value().size());
    for (UnionRenderedFrameImage& frame : rendered.value()) {
        auto encoded = encode_image_buffer(frame.image, accounting);
        if (!encoded)
            return ResultType::failure(encoded.error());
        frames.push_back(
            UnionRenderedFrame{std::move(encoded).value(), frame.origin_x, frame.origin_y});
    }
    return ResultType::success(std::move(frames));
}

Result<storage::ImmutableBuffer>
render_screen(std::span<const std::byte> character, std::span<const std::byte> palette,
              std::span<const std::byte> screen, ScreenLayout layout, bool transparent_zero,
              bool backdrop, std::shared_ptr<storage::ByteAccounting> accounting,
              bool force_palette_zero, std::optional<std::uint8_t> palette_bank,
              const std::optional<PaletteRemap>& remap, std::uint32_t entry_bytes) {
    if (palette_bank && *palette_bank > 15U)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D palette bank is invalid"));
    auto image =
        render_screen_image(character, palette, screen, layout, transparent_zero, backdrop,
                            accounting, force_palette_zero, palette_bank, remap, entry_bytes);
    if (!image)
        return Result<storage::ImmutableBuffer>::failure(image.error());
    auto encoded = raster::encode_g4im(image.value());
    if (!encoded)
        return Result<storage::ImmutableBuffer>::failure(encoded.error());
    return make_g2d_buffer(std::as_bytes(std::span<const char>(encoded.value())),
                           std::move(accounting));
}

Result<raster::Image>
render_screen_image(std::span<const std::byte> character, std::span<const std::byte> palette,
                    std::span<const std::byte> screen, ScreenLayout layout, bool transparent_zero,
                    bool backdrop, const std::shared_ptr<storage::ByteAccounting>&,
                    bool force_palette_zero, std::optional<std::uint8_t> palette_bank,
                    const std::optional<PaletteRemap>& remap, std::uint32_t entry_bytes) {
    if (palette_bank && *palette_bank > 15U)
        return Result<raster::Image>::failure(invalid("G2D palette bank is invalid"));
    return render_screen_impl(character, palette, screen, layout, transparent_zero, backdrop,
                              force_palette_zero, palette_bank, remap, entry_bytes);
}

Result<ScreenGeometry> screen_geometry(std::span<const std::byte> screen,
                                       std::uint32_t entry_bytes) {
    if (entry_bytes != 1U && entry_bytes != 2U)
        return Result<ScreenGeometry>::failure(invalid("G2D screen entry width is invalid"));
    auto blocks = g2d_blocks(screen, "NSCR");
    if (!blocks)
        return Result<ScreenGeometry>::failure(blocks.error());
    const auto found = blocks.value().find("SCRN");
    if (found == blocks.value().end())
        return Result<ScreenGeometry>::failure(invalid("G2D input block is missing"));
    const auto sb = screen.subspan(found->second.payload, found->second.size);
    if (sb.size() < 12)
        return Result<ScreenGeometry>::failure(invalid("G2D screen block is truncated"));
    const std::size_t width = u16(sb, 0);
    const std::size_t height = u16(sb, 2);
    const std::size_t data_size = u32(sb, 8);
    if (width == 0 || height == 0 || width % 8 != 0 || height % 8 != 0 || width > 4096 ||
        height > 4096 || data_size != (width / 8) * (height / 8) * entry_bytes ||
        12 + data_size > sb.size())
        return Result<ScreenGeometry>::failure(invalid("G2D screen dimensions are invalid"));
    return Result<ScreenGeometry>::success(
        ScreenGeometry{static_cast<std::uint32_t>(width), static_cast<std::uint32_t>(height)});
}

static void write_screen_tile_indices(std::vector<std::byte>& indices, std::size_t width,
                                      std::span<const std::byte> tiles, std::uint32_t depth,
                                      std::size_t tile, bool flip_h, bool flip_v,
                                      std::size_t column, std::size_t row) {
    for (std::size_t y = 0; y < 8; ++y) {
        for (std::size_t x = 0; x < 8; ++x) {
            const unsigned value = tile_pixel_value(tiles, depth, tile, x, y);
            const std::size_t px = column * 8 + (flip_h ? 7 - x : x);
            const std::size_t py = row * 8 + (flip_v ? 7 - y : y);
            indices[py * width + px] = static_cast<std::byte>(value);
        }
    }
}

Result<storage::ImmutableBuffer>
render_screen_indices(std::span<const std::byte> character, std::span<const std::byte> screen,
                      ScreenLayout layout, std::uint32_t entry_bytes,
                      std::shared_ptr<storage::ByteAccounting> accounting) {
    if (entry_bytes != 1U && entry_bytes != 2U)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D screen entry width is invalid"));
    auto decoded = nitro::g2d::decode_ncgr(character);
    if (!decoded)
        return Result<storage::ImmutableBuffer>::failure(decoded.error());
    auto geometry = screen_geometry(screen, entry_bytes);
    if (!geometry)
        return Result<storage::ImmutableBuffer>::failure(geometry.error());
    auto blocks = g2d_blocks(screen, "NSCR");
    if (!blocks)
        return Result<storage::ImmutableBuffer>::failure(blocks.error());
    const auto found = blocks.value().find("SCRN");
    if (found == blocks.value().end())
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D input block is missing"));
    const auto sb = screen.subspan(found->second.payload, found->second.size);
    const std::size_t width = geometry.value().width;
    const std::size_t height = geometry.value().height;
    const std::size_t columns = width / 8;
    const std::size_t rows = height / 8;
    const std::uint32_t depth = decoded.value().depth;
    const auto tiles = decoded.value().tiles;
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    const std::size_t tile_count = tiles.size() / bytes_per_tile;
    std::vector<std::byte> indices(width * height, std::byte{0});
    for (std::size_t row = 0; row < rows; ++row) {
        for (std::size_t column = 0; column < columns; ++column) {
            const std::size_t entry_index = screen_entry_index(
                row, column, width, height, entry_bytes == 2U ? layout : ScreenLayout::linear);
            const std::uint16_t entry =
                entry_bytes == 1U
                    ? static_cast<std::uint16_t>(std::to_integer<unsigned>(sb[12 + entry_index]))
                    : u16(sb, 12 + entry_index * 2);
            const std::size_t tile = entry_bytes == 1U ? entry : entry & 1023U;
            const bool flip_h = entry_bytes == 2U && (entry & 1024U) != 0;
            const bool flip_v = entry_bytes == 2U && (entry & 2048U) != 0;
            if (tile >= tile_count)
                return Result<storage::ImmutableBuffer>::failure(
                    invalid("G2D screen references a missing tile"));
            write_screen_tile_indices(indices, width, tiles, depth, tile, flip_h, flip_v, column,
                                      row);
        }
    }
    auto builder = storage::BufferBuilder::create(indices.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(indices);
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

Result<raster::Image> render_tile_grid_image(std::span<const std::byte> character,
                                             std::span<const std::byte> palette,
                                             std::uint32_t first_tile, std::uint32_t columns,
                                             std::uint32_t rows, std::uint32_t palette_bank,
                                             const std::optional<PaletteRemap>& remap) {
    const std::uint64_t tile_count = static_cast<std::uint64_t>(columns) * rows;
    const std::uint64_t last_tile = static_cast<std::uint64_t>(first_tile) + tile_count;
    if (columns > std::numeric_limits<std::uint16_t>::max() / 8U ||
        rows > std::numeric_limits<std::uint16_t>::max() / 8U || tile_count == 0 ||
        last_tile > 1024U || palette_bank > 15U)
        return Result<raster::Image>::failure(invalid("G2D tile grid range is invalid"));
    auto decoded_tiles = decode_tiles(character);
    if (!decoded_tiles)
        return Result<raster::Image>::failure(decoded_tiles.error());
    auto decoded_palette = effective_palette(palette, decoded_tiles.value().depth, remap);
    if (!decoded_palette)
        return Result<raster::Image>::failure(decoded_palette.error());
    std::vector<TilePlacement> entries;
    entries.reserve(static_cast<std::size_t>(tile_count));
    for (std::uint64_t offset = 0; offset < tile_count; ++offset) {
        TilePlacement entry;
        entry.source_index = first_tile + static_cast<std::uint32_t>(offset);
        entry.dest_x_tiles = static_cast<std::uint32_t>(offset % columns);
        entry.dest_y_tiles = static_cast<std::uint32_t>(offset / columns);
        entry.bank = palette_bank;
        entries.push_back(entry);
    }
    return render_tile_arrangement_image(decoded_tiles.value().tiles, decoded_tiles.value().depth,
                                         decoded_palette.value().colors, columns, rows, entries,
                                         false);
}

Result<storage::ImmutableBuffer>
render_tile_grid(std::span<const std::byte> character, std::span<const std::byte> palette,
                 std::uint32_t first_tile, std::uint32_t columns, std::uint32_t rows,
                 std::uint32_t palette_bank, std::shared_ptr<storage::ByteAccounting> accounting,
                 const std::optional<PaletteRemap>& remap) {
    auto image =
        render_tile_grid_image(character, palette, first_tile, columns, rows, palette_bank, remap);
    if (!image)
        return Result<storage::ImmutableBuffer>::failure(image.error());
    return encode_image_buffer(image.value(), std::move(accounting));
}

Result<raster::Image> render_tiles_image(std::span<const std::byte> character,
                                         std::span<const std::byte> palette,
                                         std::uint32_t width_tiles, std::uint32_t height_tiles,
                                         std::span<const TilePlacement> entries, bool backdrop) {
    auto decoded_tiles = decode_tiles(character);
    if (!decoded_tiles)
        return Result<raster::Image>::failure(decoded_tiles.error());
    auto decoded_palette = decode_palette_colors(palette);
    if (!decoded_palette)
        return Result<raster::Image>::failure(decoded_palette.error());
    return render_tile_arrangement_image(decoded_tiles.value().tiles, decoded_tiles.value().depth,
                                         decoded_palette.value().colors, width_tiles, height_tiles,
                                         entries, backdrop);
}

Result<storage::ImmutableBuffer> render_tiles(std::span<const std::byte> character,
                                              std::span<const std::byte> palette,
                                              std::uint32_t width_tiles, std::uint32_t height_tiles,
                                              std::span<const TilePlacement> entries,
                                              std::shared_ptr<storage::ByteAccounting> accounting,
                                              bool backdrop) {
    auto image =
        render_tiles_image(character, palette, width_tiles, height_tiles, entries, backdrop);
    if (!image)
        return Result<storage::ImmutableBuffer>::failure(image.error());
    return encode_image_buffer(image.value(), std::move(accounting));
}

namespace {

Result<std::monostate> blit_tile_placement(raster::Image& image, std::span<const std::byte> tiles,
                                           std::uint32_t depth,
                                           std::span<const PaletteColor> colors,
                                           const TilePlacement& entry, std::uint32_t width_tiles,
                                           std::uint32_t height_tiles, bool backdrop) {
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    const std::size_t per_bank = depth == 3U ? 16U : 256U;
    const std::size_t tile_count = tiles.size() / bytes_per_tile;
    const std::uint32_t width = width_tiles * 8U;
    if (entry.dest_x_tiles >= width_tiles || entry.dest_y_tiles >= height_tiles || entry.bank > 15U)
        return Result<std::monostate>::failure(invalid("G2D tile placement is outside the canvas"));
    if (entry.source_index >= tile_count)
        return Result<std::monostate>::failure(
            invalid("G2D tile placement references a missing tile"));
    for (std::size_t y = 0; y < 8U; ++y) {
        for (std::size_t x = 0; x < 8U; ++x) {
            const unsigned source_value = tile_pixel_value(tiles, depth, entry.source_index, x, y);
            unsigned value = source_value;
            if (value == 0U && entry.remap.empty() && !backdrop)
                continue;
            if (!entry.remap.empty()) {
                value = 0U;
                for (const TileValueRemap& mapping : entry.remap) {
                    if (mapping.value == source_value) {
                        value = mapping.mapped;
                        break;
                    }
                }
                if (value == 0U)
                    continue;
            }
            const std::size_t palette_index =
                static_cast<std::size_t>(entry.bank) * per_bank + value;
            if (palette_index >= colors.size())
                return Result<std::monostate>::failure(invalid("G2D pixel exceeds its palette"));
            const PaletteColor& color = colors[palette_index];
            const std::size_t px =
                static_cast<std::size_t>(entry.dest_x_tiles) * 8U + (entry.flip_h ? 7U - x : x);
            const std::size_t py =
                static_cast<std::size_t>(entry.dest_y_tiles) * 8U + (entry.flip_v ? 7U - y : y);
            const std::size_t at = (py * width + px) * 4U;
            image.pixels[at] = color.r;
            image.pixels[at + 1U] = color.g;
            image.pixels[at + 2U] = color.b;
            image.pixels[at + 3U] =
                backdrop && value == 0U ? static_cast<std::uint8_t>(255U) : color.a;
        }
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<raster::Image>
render_tile_arrangement_image(std::span<const std::byte> tiles, std::uint32_t depth,
                              std::span<const PaletteColor> colors, std::uint32_t width_tiles,
                              std::uint32_t height_tiles, std::span<const TilePlacement> entries,
                              bool backdrop) {
    if (width_tiles == 0U || height_tiles == 0U || width_tiles > 512U || height_tiles > 512U ||
        entries.empty() || static_cast<std::uint64_t>(width_tiles) * height_tiles > 262144U)
        return Result<raster::Image>::failure(
            invalid("G2D tile arrangement dimensions are invalid"));
    if (depth != 3U && depth != 4U)
        return Result<raster::Image>::failure(invalid("G2D tile depth is invalid"));
    const std::uint32_t width = width_tiles * 8U;
    const std::uint32_t height = height_tiles * 8U;
    raster::Image image{
        width, height,
        std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
    if (backdrop) {
        if (colors.empty())
            return Result<raster::Image>::failure(
                invalid("G2D tiles backdrop needs palette color zero"));
        const PaletteColor& backdrop_color = colors.front();
        for (std::size_t at = 0; at < image.pixels.size(); at += 4U) {
            image.pixels[at] = backdrop_color.r;
            image.pixels[at + 1U] = backdrop_color.g;
            image.pixels[at + 2U] = backdrop_color.b;
            image.pixels[at + 3U] = 255U;
        }
    }
    for (const TilePlacement& entry : entries) {
        if (auto blitted = blit_tile_placement(image, tiles, depth, colors, entry, width_tiles,
                                               height_tiles, backdrop);
            !blitted)
            return Result<raster::Image>::failure(blitted.error());
    }
    return Result<raster::Image>::success(std::move(image));
}

Result<storage::ImmutableBuffer>
render_tile_arrangement(std::span<const std::byte> tiles, std::uint32_t depth,
                        std::span<const PaletteColor> colors, std::uint32_t width_tiles,
                        std::uint32_t height_tiles, std::span<const TilePlacement> entries,
                        std::shared_ptr<storage::ByteAccounting> accounting, bool backdrop) {
    auto image = render_tile_arrangement_image(tiles, depth, colors, width_tiles, height_tiles,
                                               entries, backdrop);
    if (!image)
        return Result<storage::ImmutableBuffer>::failure(image.error());
    return encode_image_buffer(image.value(), std::move(accounting));
}

Result<storage::ImmutableBuffer>
apply_screen_edits(std::span<const std::byte> screen_bytes, std::span<const ScreenEdit> edits,
                   std::optional<ScreenRegion> region, ScreenLayout layout,
                   std::shared_ptr<storage::ByteAccounting> accounting) {
    auto screen_blocks = g2d_blocks(screen_bytes, "NSCR");
    if (!screen_blocks)
        return Result<storage::ImmutableBuffer>::failure(screen_blocks.error());
    const auto screen_block = screen_blocks.value().find("SCRN");
    if (screen_block == screen_blocks.value().end())
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D input block is missing"));
    const auto sb = screen_bytes.subspan(screen_block->second.payload, screen_block->second.size);
    if (sb.size() < 12U)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D screen block is truncated"));
    const std::size_t width = u16(sb, 0);
    const std::size_t height = u16(sb, 2);
    const std::size_t screen_size = u32(sb, 8);
    const std::size_t columns = width / 8U;
    const std::size_t rows = height / 8U;
    if (width == 0U || height == 0U || width % 8U != 0U || height % 8U != 0U ||
        columns * rows > (sb.size() - 12U) / 2U || screen_size != columns * rows * 2U ||
        screen_size > sb.size() - 12U || width > 4096U || height > 4096U)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D screen dimensions or entries are invalid"));
    // Edit indices address the row-major entry list, so hardware
    // blocks are unswizzled on the way in; the output stays linear.
    std::vector<std::uint16_t> entries;
    entries.reserve(columns * rows);
    for (std::size_t row = 0; row < rows; ++row)
        for (std::size_t column = 0; column < columns; ++column)
            entries.push_back(
                u16(sb, 12U + screen_entry_index(row, column, width, height, layout) * 2U));
    for (const ScreenEdit& edit : edits) {
        if (edit.index >= entries.size() || (edit.tile && *edit.tile > 1023U) ||
            (edit.palette && *edit.palette > 15U) ||
            (edit.add_offset && *edit.add_offset > 65535U) ||
            (edit.source_index && *edit.source_index >= entries.size()))
            return Result<storage::ImmutableBuffer>::failure(
                invalid("G2D screen tile edit is out of range"));
        if (edit.source_index) {
            entries[edit.index] = entries[*edit.source_index];
            continue;
        }
        std::uint16_t& entry = entries[edit.index];
        if (edit.add_offset) {
            const std::uint32_t patched = static_cast<std::uint32_t>(entry) + *edit.add_offset;
            if (patched > 65535U)
                return Result<storage::ImmutableBuffer>::failure(
                    invalid("G2D screen tile edit offset escapes its entry"));
            entry = static_cast<std::uint16_t>(patched);
        }
        if (edit.tile)
            entry = static_cast<std::uint16_t>((entry & ~0x03ffU) | *edit.tile);
        if (edit.palette)
            entry = static_cast<std::uint16_t>((entry & 0x0fffU) | (*edit.palette << 12U));
        if (edit.flip_h)
            entry = static_cast<std::uint16_t>(*edit.flip_h ? entry | 0x0400U : entry & ~0x0400U);
        if (edit.flip_v)
            entry = static_cast<std::uint16_t>(*edit.flip_v ? entry | 0x0800U : entry & ~0x0800U);
    }
    const ScreenRegion selected = region.value_or(
        ScreenRegion{0, 0, static_cast<std::uint32_t>(columns), static_cast<std::uint32_t>(rows)});
    if (selected.width_tiles == 0U || selected.height_tiles == 0U || selected.x > columns ||
        selected.y > rows || selected.width_tiles > columns - selected.x ||
        selected.height_tiles > rows - selected.y)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D screen region is outside the screen"));
    const std::size_t data_size =
        static_cast<std::size_t>(selected.width_tiles) * selected.height_tiles * 2U;
    std::string bytes;
    bytes.reserve(36U + data_size);
    const auto append_u16 = [&bytes](std::uint16_t value) {
        bytes.push_back(static_cast<char>(value & 0xffU));
        bytes.push_back(static_cast<char>(value >> 8U));
    };
    const auto append_u32 = [&append_u16](std::uint32_t value) {
        append_u16(static_cast<std::uint16_t>(value & 0xffffU));
        append_u16(static_cast<std::uint16_t>(value >> 16U));
    };
    bytes.append("RCSN", 4);
    bytes.append("\xff\xfe", 2);
    append_u16(0x0100U);
    append_u32(static_cast<std::uint32_t>(36U + data_size));
    append_u16(0x10U);
    append_u16(1U);
    bytes.append("NRCS", 4);
    append_u32(static_cast<std::uint32_t>(20U + data_size));
    append_u16(static_cast<std::uint16_t>(selected.width_tiles * 8U));
    append_u16(static_cast<std::uint16_t>(selected.height_tiles * 8U));
    append_u32(0U);
    append_u32(static_cast<std::uint32_t>(data_size));
    for (std::uint32_t row = 0; row < selected.height_tiles; ++row)
        for (std::uint32_t column = 0; column < selected.width_tiles; ++column)
            append_u16(entries[(selected.y + row) * columns + selected.x + column]);
    return make_g2d_buffer(std::as_bytes(std::span(bytes)), std::move(accounting));
}

Result<storage::ImmutableBuffer>
compose_screen_plane(std::optional<std::span<const std::byte>> base,
                     std::span<const ScreenBlit> overlays, std::uint32_t width_tiles,
                     std::uint32_t height_tiles, ScreenLayout layout,
                     std::shared_ptr<storage::ByteAccounting> accounting) {
    if (width_tiles == 0U || height_tiles == 0U || width_tiles > 512U || height_tiles > 512U ||
        static_cast<std::uint64_t>(width_tiles) * height_tiles > 262144ULL)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D composed plane dimensions are invalid"));
    std::vector<std::uint16_t> entries(static_cast<std::size_t>(width_tiles) * height_tiles, 0U);
    const auto blit = [&entries, width_tiles, height_tiles,
                       layout](std::span<const std::byte> screen, std::uint32_t offset_x,
                               std::uint32_t offset_y) -> Result<std::monostate> {
        auto screen_blocks = g2d_blocks(screen, "NSCR");
        if (!screen_blocks)
            return Result<std::monostate>::failure(screen_blocks.error());
        const auto screen_block = screen_blocks.value().find("SCRN");
        if (screen_block == screen_blocks.value().end())
            return Result<std::monostate>::failure(invalid("G2D input block is missing"));
        const auto sb = screen.subspan(screen_block->second.payload, screen_block->second.size);
        if (sb.size() < 12U)
            return Result<std::monostate>::failure(invalid("G2D screen block is truncated"));
        const std::size_t width = u16(sb, 0);
        const std::size_t height = u16(sb, 2);
        const std::size_t screen_size = u32(sb, 8);
        const std::size_t columns = width / 8U;
        const std::size_t rows = height / 8U;
        if (width == 0U || height == 0U || width % 8U != 0U || height % 8U != 0U ||
            columns * rows > (sb.size() - 12U) / 2U || screen_size != columns * rows * 2U ||
            screen_size > sb.size() - 12U || width > 4096U || height > 4096U)
            return Result<std::monostate>::failure(
                invalid("G2D screen dimensions or entries are invalid"));
        for (std::size_t row = 0; row < rows; ++row) {
            const std::size_t dest_y = static_cast<std::size_t>(offset_y) + row;
            if (dest_y >= height_tiles)
                continue;
            for (std::size_t column = 0; column < columns; ++column) {
                const std::size_t dest_x = static_cast<std::size_t>(offset_x) + column;
                if (dest_x >= width_tiles)
                    continue;
                entries[dest_y * width_tiles + dest_x] =
                    u16(sb, 12U + screen_entry_index(row, column, width, height, layout) * 2U);
            }
        }
        return Result<std::monostate>::success();
    };
    if (base) {
        if (auto applied = blit(*base, 0U, 0U); !applied)
            return Result<storage::ImmutableBuffer>::failure(applied.error());
    }
    for (const ScreenBlit& overlay : overlays) {
        if (auto applied = blit(overlay.screen, overlay.x, overlay.y); !applied)
            return Result<storage::ImmutableBuffer>::failure(applied.error());
    }
    const std::size_t data_size = entries.size() * 2U;
    std::string bytes;
    bytes.reserve(36U + data_size);
    const auto append_u16 = [&bytes](std::uint16_t value) {
        bytes.push_back(static_cast<char>(value & 0xffU));
        bytes.push_back(static_cast<char>(value >> 8U));
    };
    const auto append_u32 = [&bytes](std::uint32_t value) {
        bytes.push_back(static_cast<char>(value & 0xffU));
        bytes.push_back(static_cast<char>(value >> 8U));
        bytes.push_back(static_cast<char>(value >> 16U));
        bytes.push_back(static_cast<char>(value >> 24U));
    };
    bytes.append("RCSN", 4);
    bytes.append("\xff\xfe", 2);
    append_u16(0x0100U);
    append_u32(static_cast<std::uint32_t>(36U + data_size));
    append_u16(0x10U);
    append_u16(1U);
    bytes.append("NRCS", 4);
    append_u32(static_cast<std::uint32_t>(20U + data_size));
    append_u16(static_cast<std::uint16_t>(width_tiles * 8U));
    append_u16(static_cast<std::uint16_t>(height_tiles * 8U));
    append_u32(0U);
    append_u32(static_cast<std::uint32_t>(data_size));
    for (const std::uint16_t entry : entries)
        append_u16(entry);
    return make_g2d_buffer(std::as_bytes(std::span(bytes)), std::move(accounting));
}

} // namespace g2d

} // namespace portemon::runtime::producer
