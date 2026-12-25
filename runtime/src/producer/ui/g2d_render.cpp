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
                                             std::size_t height, bool hardware_blocks) {
    const std::size_t columns = width / 8U;
    if (hardware_blocks && width == 512U && height % 256U == 0U)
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

Result<storage::ImmutableBuffer>
make_tile_grid_screen(const G2dTileGrid& grid,
                      std::shared_ptr<storage::ByteAccounting> accounting) {
    const std::uint64_t tile_count = static_cast<std::uint64_t>(grid.columns) * grid.rows;
    const std::uint64_t last_tile = static_cast<std::uint64_t>(grid.first_tile) + tile_count;
    if (grid.columns > std::numeric_limits<std::uint16_t>::max() / 8U ||
        grid.rows > std::numeric_limits<std::uint16_t>::max() / 8U || tile_count == 0 ||
        tile_count > std::numeric_limits<std::size_t>::max() / 2U || last_tile > 1024U ||
        grid.palette_bank > 15U)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D tile grid range is invalid"));

    std::string bytes;
    bytes.reserve(36U + static_cast<std::size_t>(tile_count) * 2U);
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
    append_u32(static_cast<std::uint32_t>(36U + tile_count * 2U));
    append_u16(0x10U);
    append_u16(1U);
    bytes.append("NRCS", 4);
    append_u32(static_cast<std::uint32_t>(20U + tile_count * 2U));
    append_u16(static_cast<std::uint16_t>(grid.columns * 8U));
    append_u16(static_cast<std::uint16_t>(grid.rows * 8U));
    append_u32(0U);
    append_u32(static_cast<std::uint32_t>(tile_count * 2U));
    for (std::uint64_t offset = 0; offset < tile_count; ++offset) {
        const auto entry =
            static_cast<std::uint16_t>((grid.palette_bank << 12U) | (grid.first_tile + offset));
        append_u16(entry);
    }
    return make_g2d_buffer(std::as_bytes(std::span(bytes)), std::move(accounting));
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
        const std::vector<PaletteColor>& source =
            load.from_alternate ? alternate.value().colors : snapshot;
        if (load.color_count == 0U || source_begin > source.size() ||
            load.color_count > source.size() - source_begin || dest_begin > base.colors.size() ||
            load.color_count > base.colors.size() - dest_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette load exceeds the decoded palette"));
        std::copy_n(source.begin() + static_cast<std::ptrdiff_t>(source_begin), load.color_count,
                    base.colors.begin() + static_cast<std::ptrdiff_t>(dest_begin));
    }
    for (const PaletteBankCopy& copy : remap.copies) {
        const std::size_t dest_begin = static_cast<std::size_t>(copy.dest_bank) * bank_size;
        const std::size_t source_begin = static_cast<std::size_t>(copy.source_bank) * bank_size;
        if (dest_begin > base.colors.size() || bank_size > base.colors.size() - dest_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette bank copy exceeds the base palette"));
        const std::vector<PaletteColor>& source =
            copy.from_alternate ? alternate.value().colors : snapshot;
        if (source_begin > source.size() || bank_size > source.size() - source_begin)
            return Result<DecodedPalette>::failure(
                invalid("G2D palette bank copy exceeds its source palette"));
        std::copy_n(source.begin() + static_cast<std::ptrdiff_t>(source_begin), bank_size,
                    base.colors.begin() + static_cast<std::ptrdiff_t>(dest_begin));
    }
    if (!remap.dim_banks.empty()) {
        if (remap.dim_divisor == 0U)
            return Result<DecodedPalette>::failure(invalid("G2D palette dim divisor is invalid"));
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
                return Result<DecodedPalette>::failure(invalid("G2D palette dim is invalid"));
            color.r = red.value();
            color.g = green.value();
            color.b = blue.value();
        }
    }
    for (const PaletteEntryOverride& entry : remap.entries) {
        if (entry.index >= base.colors.size())
            return Result<DecodedPalette>::failure(
                invalid("G2D palette entry override exceeds the base palette"));
        base.colors[entry.index] = entry.color;
    }
    return Result<DecodedPalette>::success(std::move(base));
}

static Result<storage::ImmutableBuffer>
render_screen_impl(std::span<const std::byte> char_bytes, std::span<const std::byte> palette_bytes,
                   std::span<const std::byte> screen_bytes, bool transparent_zero, bool backdrop,
                   std::shared_ptr<storage::ByteAccounting> accounting, bool force_palette_zero,
                   std::optional<std::uint8_t> palette_bank,
                   std::optional<PaletteRemap> remap = std::nullopt, std::uint32_t entry_bytes = 2U,
                   bool hardware_blocks = false) {
    if (entry_bytes != 1U && entry_bytes != 2U)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D screen entry width is invalid"));
    auto character = nitro::g2d::decode_ncgr(char_bytes);
    auto screen_blocks = g2d_blocks(screen_bytes, "NSCR");
    if (!character || !screen_blocks)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D input container is malformed"));
    const auto screen_block = screen_blocks.value().find("SCRN");
    if (screen_block == screen_blocks.value().end())
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D input block is missing"));
    const codec::Reader palette_reader(palette_bytes);
    const auto palette_signature = palette_reader.ascii(0, 4);
    const bool direct_rlcn = palette_signature && palette_signature.value() == "RLCN";
    auto decoded_palette = decode_palette_colors(palette_bytes);
    if (!decoded_palette)
        return Result<storage::ImmutableBuffer>::failure(decoded_palette.error());
    // Retail palettes may declare a wider depth than the character data
    // (e.g. a 256-color palette behind 4bpp tiles); indexing follows the
    // character depth with bounds checks below. Palette-bank remaps are
    // depth-driven, so they keep requiring an exact depth match.
    if (direct_rlcn && remap && (!remap->copies.empty() || !remap->dim_banks.empty()) &&
        decoded_palette.value().depth != character.value().depth)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D palette depth is invalid"));
    if (remap) {
        auto remapped = apply_palette_bank_copies(std::move(decoded_palette.value()), *remap);
        if (!remapped)
            return Result<storage::ImmutableBuffer>::failure(remapped.error());
        decoded_palette = std::move(remapped);
    }

    const std::uint32_t depth = character.value().depth;
    const auto tiles = character.value().tiles;
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    std::vector<Rgba> colors;
    colors.reserve(decoded_palette.value().colors.size());
    for (const PaletteColor& color : decoded_palette.value().colors)
        colors.push_back(Rgba{color.r, color.g, color.b, color.a});

    const auto sb = screen_bytes.subspan(screen_block->second.payload, screen_block->second.size);
    if (sb.size() < 12)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D screen block is truncated"));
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
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D screen dimensions or entries are invalid"));
    if (width > std::numeric_limits<std::size_t>::max() / height / 4)
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::overflow, "G2D raster size overflows"});
    const std::size_t pixel_count = width * height;
    if (pixel_count > (64U * 1024U * 1024U) / 4U)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D raster exceeds its byte limit"));
    std::vector<Rgba> pixels(pixel_count, Rgba{0, 0, 0, 0});
    if (backdrop) {
        if (colors.empty())
            return Result<storage::ImmutableBuffer>::failure(
                invalid("G2D backdrop needs palette color zero"));
        std::fill(pixels.begin(), pixels.end(), colors.front());
    }
    // A 512-pixel-wide text background stores its map as consecutive
    // 32x32-tile screen blocks, the order the hardware reads VRAM in;
    // decoded entries are row-major over the whole screen. Other
    // widths (and the one-byte affine form) are already row-major.
    const bool blocked = hardware_blocks && entry_bytes == 2U;
    for (std::size_t row = 0; row < rows; ++row) {
        for (std::size_t column = 0; column < columns; ++column) {
            const std::size_t entry_index = screen_entry_index(row, column, width, height, blocked);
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
            if (tile >= tiles.size() / bytes_per_tile)
                return Result<storage::ImmutableBuffer>::failure(
                    invalid("G2D screen references a missing tile"));
            for (std::size_t y = 0; y < 8; ++y) {
                for (std::size_t x = 0; x < 8; ++x) {
                    const std::size_t source_offset =
                        tile * bytes_per_tile + (depth == 3 ? y * 4 + x / 2 : y * 8 + x);
                    const unsigned packed = std::to_integer<unsigned>(tiles[source_offset]);
                    const unsigned value =
                        depth == 3 ? ((x & 1U) == 0 ? packed & 15U : packed >> 4U) : packed;
                    if (value == 0 && transparent_zero)
                        continue;
                    const std::size_t palette_index = bank * (depth == 3 ? 16U : 256U) + value;
                    if (palette_index >= colors.size())
                        return Result<storage::ImmutableBuffer>::failure(
                            invalid("G2D pixel exceeds its palette"));
                    const std::size_t px = column * 8 + (flip_h ? 7 - x : x);
                    const std::size_t py = row * 8 + (flip_v ? 7 - y : y);
                    pixels[py * width + px] = colors[palette_index];
                }
            }
        }
    }

    std::map<std::uint32_t, std::uint8_t> palette_index;
    std::vector<Rgba> unique;
    std::vector<std::byte> indices;
    indices.reserve(pixel_count);
    for (const Rgba& pixel : pixels) {
        const std::uint32_t word = static_cast<std::uint32_t>(pixel.r) |
                                   (static_cast<std::uint32_t>(pixel.g) << 8U) |
                                   (static_cast<std::uint32_t>(pixel.b) << 16U) |
                                   (static_cast<std::uint32_t>(pixel.a) << 24U);
        auto found = palette_index.find(word);
        if (found == palette_index.end() && unique.size() < 256) {
            const auto index = static_cast<std::uint8_t>(unique.size());
            found = palette_index.emplace(word, index).first;
            unique.push_back(pixel);
        }
        if (found == palette_index.end()) {
            std::vector<std::byte> encoded;
            encoded.reserve(24 + pixel_count * 4);
            const auto append16 = [&encoded](std::uint16_t v) {
                encoded.push_back(static_cast<std::byte>(v & 255U));
                encoded.push_back(static_cast<std::byte>(v >> 8U));
            };
            const auto append32 = [&encoded](std::uint32_t v) {
                for (unsigned shift = 0; shift < 32; shift += 8)
                    encoded.push_back(static_cast<std::byte>((v >> shift) & 255U));
            };
            encoded.insert(encoded.end(),
                           {std::byte{'G'}, std::byte{'4'}, std::byte{'I'}, std::byte{'M'}});
            append16(1);
            append16(2);
            append32(static_cast<std::uint32_t>(width));
            append32(static_cast<std::uint32_t>(height));
            append32(0);
            append32(static_cast<std::uint32_t>(pixel_count * 4));
            for (const Rgba& item : pixels) {
                encoded.push_back(static_cast<std::byte>(item.r));
                encoded.push_back(static_cast<std::byte>(item.g));
                encoded.push_back(static_cast<std::byte>(item.b));
                encoded.push_back(static_cast<std::byte>(item.a));
            }
            auto builder = storage::BufferBuilder::create(encoded.size(), std::move(accounting),
                                                          storage::ByteCategory::active_logical);
            if (!builder)
                return Result<storage::ImmutableBuffer>::failure(builder.error());
            auto appended = builder.value().append(encoded);
            if (!appended)
                return Result<storage::ImmutableBuffer>::failure(appended.error());
            return std::move(builder).value().seal();
        }
        indices.push_back(static_cast<std::byte>(found->second));
    }
    std::vector<std::byte> encoded;
    encoded.reserve(24 + unique.size() * 4 + indices.size());
    const auto append16 = [&encoded](std::uint16_t v) {
        encoded.push_back(static_cast<std::byte>(v & 255U));
        encoded.push_back(static_cast<std::byte>(v >> 8U));
    };
    const auto append32 = [&encoded](std::uint32_t v) {
        for (unsigned shift = 0; shift < 32; shift += 8)
            encoded.push_back(static_cast<std::byte>((v >> shift) & 255U));
    };
    encoded.insert(encoded.end(), {std::byte{'G'}, std::byte{'4'}, std::byte{'I'}, std::byte{'M'}});
    append16(1);
    append16(1);
    append32(static_cast<std::uint32_t>(width));
    append32(static_cast<std::uint32_t>(height));
    append32(static_cast<std::uint32_t>(unique.size()));
    append32(static_cast<std::uint32_t>(unique.size() * 4 + indices.size()));
    for (const Rgba& pixel : unique) {
        encoded.push_back(static_cast<std::byte>(pixel.r));
        encoded.push_back(static_cast<std::byte>(pixel.g));
        encoded.push_back(static_cast<std::byte>(pixel.b));
        encoded.push_back(static_cast<std::byte>(pixel.a));
    }
    encoded.insert(encoded.end(), indices.begin(), indices.end());
    auto builder = storage::BufferBuilder::create(encoded.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(encoded);
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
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
            const std::size_t frame_data = u32(payload, record);
            const std::uint16_t duration = u16(payload, record + 4U);
            total_duration += duration;
            const std::size_t data_record = data_offset + frame_data;
            const std::size_t property_size = animation_type == 0U   ? 2U
                                              : animation_type == 2U ? 8U
                                                                     : 16U;
            if (data_record > payload.size() || property_size > payload.size() - data_record)
                return Result<std::vector<AnimationSequence>>::failure(
                    invalid("G2D animation frame data is truncated"));
            AnimationFrame frame{};
            frame.cell = u16(payload, data_record);
            frame.duration = duration;
            frame.element = animation_type == 0U   ? "none"
                            : animation_type == 2U ? "translate"
                                                   : "affine";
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
                    scale_x < 0x80000000U ? static_cast<std::int32_t>(scale_x)
                                          : static_cast<std::int32_t>(
                                                static_cast<std::int64_t>(scale_x) - 0x100000000LL);
                const std::int32_t signed_y =
                    scale_y < 0x80000000U ? static_cast<std::int32_t>(scale_y)
                                          : static_cast<std::int32_t>(
                                                static_cast<std::int64_t>(scale_y) - 0x100000000LL);
                const std::uint16_t tx = u16(payload, data_record + 12U);
                const std::uint16_t ty = u16(payload, data_record + 14U);
                frame.scale_x = static_cast<double>(signed_x) / 4096.0;
                frame.scale_y = static_cast<double>(signed_y) / 4096.0;
                frame.rotation = static_cast<double>(rotation) * 360.0 / 65536.0;
                frame.translate_x = tx < 0x8000U ? tx : static_cast<std::int32_t>(tx) - 0x10000;
                frame.translate_y = ty < 0x8000U ? ty : static_cast<std::int32_t>(ty) - 0x10000;
                if (frame.scale_x == 0.0 || frame.scale_y == 0.0)
                    return Result<std::vector<AnimationSequence>>::failure(
                        invalid("G2D animation scale is zero"));
            }
            sequence.frames.push_back(std::move(frame));
        }
        if (total_duration == 0U && (play_mode == 2U || play_mode == 4U))
            return Result<std::vector<AnimationSequence>>::failure(
                invalid("G2D looping animation cannot advance"));
        sequences.push_back(std::move(sequence));
    }
    // UAAT user animation attributes: an optional extension past the
    // ABNK header's extended-data pointer (header word at +20), holding
    // one attribute bank per sequence. The first attribute channel of
    // each frame is the native ManagedSprite user attribute.
    const std::size_t extension_offset = u32(payload, 20U);
    if (extension_offset != 0U) {
        const auto uaat_failure = []() {
            return Result<std::vector<AnimationSequence>>::failure(
                invalid("G2D UAAT user animation attributes are invalid"));
        };
        if (extension_offset > payload.size() || payload.size() - extension_offset < 8U)
            return uaat_failure();
        const auto extension = payload.subspan(extension_offset);
        if (u32(extension, 0) == 0x55414154U) {
            const std::size_t extension_size = u32(extension, 4U);
            if (extension_size < 16U || extension_size > extension.size())
                return uaat_failure();
            const auto bank = extension.subspan(8U, extension_size - 8U);
            const std::size_t sequence_count = u16(bank, 0);
            const std::size_t attribute_count = u16(bank, 2U);
            const std::size_t sequence_offset = u32(bank, 4U);
            if (sequence_count > sequences.size() || attribute_count == 0U ||
                sequence_offset > bank.size() ||
                sequence_count > (bank.size() - sequence_offset) / 12U)
                return uaat_failure();
            for (std::size_t index = 0; index < sequence_count; ++index) {
                const std::size_t entry = sequence_offset + index * 12U;
                const std::size_t uaat_frame_count = u16(bank, entry);
                const std::size_t values_offset = u32(bank, entry + 4U);
                const std::size_t frame_attributes_offset = u32(bank, entry + 8U);
                if (uaat_frame_count != 0U && uaat_frame_count != sequences[index].frames.size())
                    return uaat_failure();
                if (values_offset > bank.size() ||
                    attribute_count > (bank.size() - values_offset) / 4U ||
                    frame_attributes_offset > bank.size() ||
                    uaat_frame_count > (bank.size() - frame_attributes_offset) / 4U)
                    return uaat_failure();
                for (std::size_t frame_index = 0; frame_index < uaat_frame_count; ++frame_index) {
                    const std::size_t value_offset =
                        u32(bank, frame_attributes_offset + frame_index * 4U);
                    if (value_offset > bank.size() ||
                        attribute_count > (bank.size() - value_offset) / 4U)
                        return uaat_failure();
                    sequences[index].frames[frame_index].user_attr = u32(bank, value_offset);
                }
            }
        }
    }
    return Result<std::vector<AnimationSequence>>::success(std::move(sequences));
}

Result<SpriteImage> render_cell(std::span<const std::byte> character,
                                std::span<const std::byte> palette, const Cell& cell,
                                std::uint32_t mapping,
                                std::shared_ptr<storage::ByteAccounting> accounting,
                                std::optional<std::uint8_t> palette_override,
                                std::optional<PaletteRemap> remap) {
    if (cell.objects.empty() || mapping > 3U)
        return Result<SpriteImage>::failure(
            invalid("G2D sprite cell is empty or has invalid mapping"));
    std::int32_t min_x = cell.objects.front().x, min_y = cell.objects.front().y;
    std::int32_t max_x = min_x + cell.objects.front().width;
    std::int32_t max_y = min_y + cell.objects.front().height;
    for (const CellObject& object : cell.objects) {
        min_x = std::min(min_x, object.x);
        min_y = std::min(min_y, object.y);
        max_x = std::max(max_x, object.x + object.width);
        max_y = std::max(max_y, object.y + object.height);
    }
    const std::size_t width = static_cast<std::size_t>(max_x - min_x);
    const std::size_t height = static_cast<std::size_t>(max_y - min_y);
    if (width == 0U || height == 0U || width > 4096U || height > 4096U ||
        width > (64U * 1024U * 1024U) / 4U / height)
        return Result<SpriteImage>::failure(invalid("G2D sprite cell extent is invalid"));
    auto character_blocks = g2d_blocks(character, "NCGR");
    if (!character_blocks)
        return Result<SpriteImage>::failure(character_blocks.error());
    const auto char_block = character_blocks.value().find("CHAR");
    if (char_block == character_blocks.value().end())
        return Result<SpriteImage>::failure(invalid("G2D sprite character block is missing"));
    const auto char_payload =
        character.subspan(char_block->second.payload, char_block->second.size);
    if (char_payload.size() < 24U)
        return Result<SpriteImage>::failure(invalid("G2D sprite character block is truncated"));
    const std::uint32_t depth = u32(char_payload, 4U);
    if (depth != 3U && depth != 4U)
        return Result<SpriteImage>::failure(invalid("G2D sprite character depth is unsupported"));

    std::vector<Rgba> pixels(width * height, Rgba{0, 0, 0, 0});
    for (auto object_it = cell.objects.rbegin(); object_it != cell.objects.rend(); ++object_it) {
        const CellObject& object = *object_it;
        if (object.width == 0U || object.height == 0U || object.width % 8U != 0U ||
            object.height % 8U != 0U)
            return Result<SpriteImage>::failure(
                invalid("G2D sprite object dimensions are invalid"));
        const std::size_t columns = object.width / 8U;
        const std::size_t rows = object.height / 8U;
        std::vector<std::byte> screen_payload;
        const auto append16 = [&screen_payload](std::uint16_t value) {
            screen_payload.push_back(static_cast<std::byte>(value & 255U));
            screen_payload.push_back(static_cast<std::byte>(value >> 8U));
        };
        const auto append32 = [&screen_payload](std::uint32_t value) {
            for (unsigned shift = 0; shift < 32U; shift += 8U)
                screen_payload.push_back(static_cast<std::byte>((value >> shift) & 255U));
        };
        append16(object.width);
        append16(object.height);
        append32(0U);
        append32(static_cast<std::uint32_t>(columns * rows * 2U));
        const std::uint32_t tile_scale =
            depth == 3U ? (1U << mapping) : (mapping == 0U ? 1U : 1U << (mapping - 1U));
        for (std::size_t row = 0; row < rows; ++row) {
            for (std::size_t column = 0; column < columns; ++column) {
                const std::size_t dest_column = object.flip_h ? columns - 1U - column : column;
                const std::size_t dest_row = object.flip_v ? rows - 1U - row : row;
                const std::size_t target = dest_row * columns + dest_column;
                std::uint16_t entry =
                    static_cast<std::uint16_t>(object.tile * tile_scale + row * columns + column);
                if (entry >= 1024U)
                    return Result<SpriteImage>::failure(
                        invalid("G2D sprite object tile index is invalid"));
                if (object.flip_h)
                    entry |= 0x0400U;
                if (object.flip_v)
                    entry |= 0x0800U;
                entry |= static_cast<std::uint16_t>(palette_override.value_or(object.palette))
                         << 12U;
                while (screen_payload.size() < 12U + target * 2U)
                    screen_payload.push_back(std::byte{0});
                const std::size_t at = 12U + target * 2U;
                if (screen_payload.size() < at + 2U)
                    screen_payload.resize(at + 2U);
                screen_payload[at] = static_cast<std::byte>(entry & 255U);
                screen_payload[at + 1U] = static_cast<std::byte>(entry >> 8U);
            }
        }
        std::vector<std::byte> screen_bytes;
        const auto put32 = [&screen_bytes](std::uint32_t value) {
            for (unsigned shift = 0; shift < 32U; shift += 8U)
                screen_bytes.push_back(static_cast<std::byte>((value >> shift) & 255U));
        };
        screen_bytes.insert(screen_bytes.end(),
                            {std::byte{'R'}, std::byte{'C'}, std::byte{'S'}, std::byte{'N'},
                             std::byte{0xff}, std::byte{0xfe}, std::byte{0}, std::byte{1}});
        put32(static_cast<std::uint32_t>(16U + 8U + screen_payload.size()));
        screen_bytes.insert(screen_bytes.end(),
                            {std::byte{16}, std::byte{0}, std::byte{1}, std::byte{0},
                             std::byte{'N'}, std::byte{'R'}, std::byte{'C'}, std::byte{'S'}});
        put32(static_cast<std::uint32_t>(8U + screen_payload.size()));
        screen_bytes.insert(screen_bytes.end(), screen_payload.begin(), screen_payload.end());
        auto raster = render_screen_impl(character, palette, screen_bytes, true, false, accounting,
                                         false, std::nullopt, remap);
        if (!raster)
            return Result<SpriteImage>::failure(raster.error());
        const auto raster_bytes = raster.value()->bytes();
        const codec::Reader image_reader(raster_bytes);
        const auto mode = image_reader.u16le(6U);
        const auto image_width = image_reader.u32le(8U);
        const auto image_height = image_reader.u32le(12U);
        const auto color_count = image_reader.u32le(16U);
        if (!mode || !image_width || !image_height || !color_count ||
            image_width.value() != object.width || image_height.value() != object.height)
            return Result<SpriteImage>::failure(invalid("G2D sprite tile raster is malformed"));
        std::vector<Rgba> object_pixels(static_cast<std::size_t>(object.width) * object.height);
        if (mode.value() == 1U) {
            const std::size_t palette_bytes = static_cast<std::size_t>(color_count.value()) * 4U;
            if (color_count.value() == 0U || color_count.value() > 256U ||
                raster_bytes.size() < 24U + palette_bytes + object_pixels.size())
                return Result<SpriteImage>::failure(
                    invalid("G2D sprite indexed raster is truncated"));
            std::vector<Rgba> raster_palette;
            raster_palette.reserve(color_count.value());
            for (std::size_t color = 0; color < color_count.value(); ++color) {
                const std::size_t offset = 24U + color * 4U;
                raster_palette.push_back(
                    {std::to_integer<std::uint8_t>(raster_bytes[offset]),
                     std::to_integer<std::uint8_t>(raster_bytes[offset + 1U]),
                     std::to_integer<std::uint8_t>(raster_bytes[offset + 2U]),
                     std::to_integer<std::uint8_t>(raster_bytes[offset + 3U])});
            }
            for (std::size_t pixel = 0; pixel < object_pixels.size(); ++pixel) {
                const std::size_t slot =
                    std::to_integer<std::uint8_t>(raster_bytes[24U + palette_bytes + pixel]);
                if (slot >= raster_palette.size())
                    return Result<SpriteImage>::failure(
                        invalid("G2D sprite raster index is invalid"));
                object_pixels[pixel] = raster_palette[slot];
            }
        } else if (mode.value() == 2U) {
            if (raster_bytes.size() < 24U + object_pixels.size() * 4U)
                return Result<SpriteImage>::failure(invalid("G2D sprite RGBA raster is truncated"));
            for (std::size_t pixel = 0; pixel < object_pixels.size(); ++pixel) {
                const std::size_t offset = 24U + pixel * 4U;
                object_pixels[pixel] = {std::to_integer<std::uint8_t>(raster_bytes[offset]),
                                        std::to_integer<std::uint8_t>(raster_bytes[offset + 1U]),
                                        std::to_integer<std::uint8_t>(raster_bytes[offset + 2U]),
                                        std::to_integer<std::uint8_t>(raster_bytes[offset + 3U])};
            }
        } else {
            return Result<SpriteImage>::failure(
                invalid("G2D sprite raster representation is unknown"));
        }
        const std::size_t origin_x = static_cast<std::size_t>(object.x - min_x);
        const std::size_t origin_y = static_cast<std::size_t>(object.y - min_y);
        for (std::size_t y = 0; y < object.height; ++y)
            for (std::size_t x = 0; x < object.width; ++x) {
                const Rgba source = object_pixels[y * object.width + x];
                if (source.a != 0U)
                    pixels[(origin_y + y) * width + origin_x + x] = source;
            }
    }
    std::map<std::uint32_t, std::uint8_t> palette_slots;
    std::vector<Rgba> raster_palette;
    std::vector<std::byte> indices;
    indices.reserve(pixels.size());
    for (const Rgba& pixel : pixels) {
        const std::uint32_t word = static_cast<std::uint32_t>(pixel.r) |
                                   (static_cast<std::uint32_t>(pixel.g) << 8U) |
                                   (static_cast<std::uint32_t>(pixel.b) << 16U) |
                                   (static_cast<std::uint32_t>(pixel.a) << 24U);
        const auto found = palette_slots.find(word);
        if (found != palette_slots.end()) {
            indices.push_back(static_cast<std::byte>(found->second));
        } else if (raster_palette.size() < 256U) {
            const auto slot = static_cast<std::uint8_t>(raster_palette.size());
            palette_slots.emplace(word, slot);
            raster_palette.push_back(pixel);
            indices.push_back(static_cast<std::byte>(slot));
        } else {
            std::vector<std::byte> encoded;
            encoded.reserve(24U + pixels.size() * 4U);
            encoded.insert(encoded.end(),
                           {std::byte{'G'}, std::byte{'4'}, std::byte{'I'}, std::byte{'M'},
                            std::byte{1}, std::byte{0}, std::byte{2}, std::byte{0}});
            const auto add32 = [&encoded](std::uint32_t value) {
                for (unsigned shift = 0; shift < 32U; shift += 8U)
                    encoded.push_back(static_cast<std::byte>((value >> shift) & 255U));
            };
            add32(static_cast<std::uint32_t>(width));
            add32(static_cast<std::uint32_t>(height));
            add32(0U);
            add32(static_cast<std::uint32_t>(pixels.size() * 4U));
            for (const Rgba& value : pixels) {
                encoded.push_back(static_cast<std::byte>(value.r));
                encoded.push_back(static_cast<std::byte>(value.g));
                encoded.push_back(static_cast<std::byte>(value.b));
                encoded.push_back(static_cast<std::byte>(value.a));
            }
            auto builder = storage::BufferBuilder::create(encoded.size(), std::move(accounting),
                                                          storage::ByteCategory::active_logical);
            if (!builder)
                return Result<SpriteImage>::failure(builder.error());
            auto appended = builder.value().append(encoded);
            if (!appended)
                return Result<SpriteImage>::failure(appended.error());
            auto image = std::move(builder).value().seal();
            if (!image)
                return Result<SpriteImage>::failure(image.error());
            return Result<SpriteImage>::success({std::move(image).value(), min_x, min_y});
        }
    }
    std::vector<std::byte> encoded;
    encoded.reserve(24U + raster_palette.size() * 4U + indices.size());
    encoded.insert(encoded.end(), {std::byte{'G'}, std::byte{'4'}, std::byte{'I'}, std::byte{'M'},
                                   std::byte{1}, std::byte{0}, std::byte{1}, std::byte{0}});
    const auto add32 = [&encoded](std::uint32_t value) {
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            encoded.push_back(static_cast<std::byte>((value >> shift) & 255U));
    };
    add32(static_cast<std::uint32_t>(width));
    add32(static_cast<std::uint32_t>(height));
    add32(static_cast<std::uint32_t>(raster_palette.size()));
    add32(static_cast<std::uint32_t>(raster_palette.size() * 4U + indices.size()));
    for (const Rgba& color : raster_palette) {
        encoded.push_back(static_cast<std::byte>(color.r));
        encoded.push_back(static_cast<std::byte>(color.g));
        encoded.push_back(static_cast<std::byte>(color.b));
        encoded.push_back(static_cast<std::byte>(color.a));
    }
    encoded.insert(encoded.end(), indices.begin(), indices.end());
    auto builder = storage::BufferBuilder::create(encoded.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!builder)
        return Result<SpriteImage>::failure(builder.error());
    auto appended = builder.value().append(encoded);
    if (!appended)
        return Result<SpriteImage>::failure(appended.error());
    auto image = std::move(builder).value().seal();
    if (!image)
        return Result<SpriteImage>::failure(image.error());
    return Result<SpriteImage>::success({std::move(image).value(), min_x, min_y});
}

Result<RenderedAnimationFrame>
render_animation_frame(std::span<const std::byte> character, std::span<const std::byte> palette,
                       const CellBank& cells, const AnimationSequence& sequence,
                       std::size_t frame_index, std::shared_ptr<storage::ByteAccounting> accounting,
                       std::optional<std::uint8_t> palette_override,
                       std::optional<std::uint32_t> mapping_override,
                       std::optional<PaletteRemap> remap) {
    if (frame_index >= sequence.frames.size())
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation frame index is out of range"));
    const AnimationFrame& frame = sequence.frames[frame_index];
    if (frame.cell >= cells.cells.size())
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation references an absent cell"));
    auto source =
        render_cell(character, palette, cells.cells[frame.cell],
                    mapping_override.value_or(cells.mapping), accounting, palette_override, remap);
    if (!source)
        return Result<RenderedAnimationFrame>::failure(source.error());
    if (frame.element == "none")
        return Result<RenderedAnimationFrame>::success({std::move(source).value(), frame.duration,
                                                        sequence.play_mode,
                                                        sequence.loop_start_frame_idx});
    if (frame.element != "translate" && frame.element != "affine")
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation element type is unknown"));
    const auto source_bytes = source.value().image->bytes();
    const codec::Reader source_reader(source_bytes);
    const auto mode = source_reader.u16le(6U);
    const auto source_width = source_reader.u32le(8U);
    const auto source_height = source_reader.u32le(12U);
    const auto colors = source_reader.u32le(16U);
    if (!mode || !source_width || !source_height || !colors)
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation source raster header is malformed"));
    const std::size_t source_count =
        static_cast<std::size_t>(source_width.value()) * source_height.value();
    std::vector<Rgba> source_pixels(source_count);
    if (mode.value() == 1U) {
        const std::size_t palette_bytes = static_cast<std::size_t>(colors.value()) * 4U;
        if (colors.value() == 0U || colors.value() > 256U ||
            source_bytes.size() < 24U + palette_bytes + source_count)
            return Result<RenderedAnimationFrame>::failure(
                invalid("G2D animation indexed source is truncated"));
        std::vector<Rgba> palette_colors;
        palette_colors.reserve(colors.value());
        for (std::size_t index = 0; index < colors.value(); ++index) {
            const std::size_t offset = 24U + index * 4U;
            palette_colors.push_back({std::to_integer<std::uint8_t>(source_bytes[offset]),
                                      std::to_integer<std::uint8_t>(source_bytes[offset + 1U]),
                                      std::to_integer<std::uint8_t>(source_bytes[offset + 2U]),
                                      std::to_integer<std::uint8_t>(source_bytes[offset + 3U])});
        }
        for (std::size_t index = 0; index < source_count; ++index) {
            const std::size_t slot =
                std::to_integer<std::uint8_t>(source_bytes[24U + palette_bytes + index]);
            if (slot >= palette_colors.size())
                return Result<RenderedAnimationFrame>::failure(
                    invalid("G2D animation raster index is invalid"));
            source_pixels[index] = palette_colors[slot];
        }
    } else if (mode.value() == 2U) {
        if (source_bytes.size() < 24U + source_count * 4U)
            return Result<RenderedAnimationFrame>::failure(
                invalid("G2D animation RGBA source is truncated"));
        for (std::size_t index = 0; index < source_count; ++index) {
            const std::size_t offset = 24U + index * 4U;
            source_pixels[index] = {std::to_integer<std::uint8_t>(source_bytes[offset]),
                                    std::to_integer<std::uint8_t>(source_bytes[offset + 1U]),
                                    std::to_integer<std::uint8_t>(source_bytes[offset + 2U]),
                                    std::to_integer<std::uint8_t>(source_bytes[offset + 3U])};
        }
    } else {
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation source raster mode is invalid"));
    }
    const double radians = frame.rotation * std::numbers::pi / 180.0;
    const double cosine = std::cos(radians), sine = std::sin(radians);
    const auto transformed = [&](double x, double y) {
        const double scaled_x = x * frame.scale_x, scaled_y = y * frame.scale_y;
        return std::pair<double, double>{scaled_x * cosine - scaled_y * sine + frame.translate_x,
                                         scaled_x * sine + scaled_y * cosine + frame.translate_y};
    };
    const double source_x = source.value().offset_x, source_y = source.value().offset_y;
    const std::array<std::pair<double, double>, 4> corners{
        transformed(source_x, source_y), transformed(source_x + source_width.value(), source_y),
        transformed(source_x, source_y + source_height.value()),
        transformed(source_x + source_width.value(), source_y + source_height.value())};
    double min_x = corners[0].first, max_x = corners[0].first;
    double min_y = corners[0].second, max_y = corners[0].second;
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
        return Result<RenderedAnimationFrame>::failure(
            invalid("G2D animation transformed extent is invalid"));
    std::vector<Rgba> transformed_pixels(width * height, Rgba{0, 0, 0, 0});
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
            if (sample_x >= 0 && sample_y >= 0 && sample_x < source_width.value() &&
                sample_y < source_height.value())
                transformed_pixels[y * width + x] =
                    source_pixels[static_cast<std::size_t>(sample_y) * source_width.value() +
                                  static_cast<std::size_t>(sample_x)];
        }
    }
    std::map<std::uint32_t, std::uint8_t> slots;
    std::vector<Rgba> image_palette;
    std::vector<std::byte> indices;
    indices.reserve(transformed_pixels.size());
    bool rgba_mode = false;
    for (const Rgba& pixel : transformed_pixels) {
        const std::uint32_t word = static_cast<std::uint32_t>(pixel.r) |
                                   (static_cast<std::uint32_t>(pixel.g) << 8U) |
                                   (static_cast<std::uint32_t>(pixel.b) << 16U) |
                                   (static_cast<std::uint32_t>(pixel.a) << 24U);
        auto found = slots.find(word);
        if (found == slots.end()) {
            if (image_palette.size() == 256U) {
                rgba_mode = true;
                break;
            }
            const auto slot = static_cast<std::uint8_t>(image_palette.size());
            found = slots.emplace(word, slot).first;
            image_palette.push_back(pixel);
        }
        indices.push_back(static_cast<std::byte>(found->second));
    }
    std::vector<std::byte> encoded;
    encoded.reserve(24U + (rgba_mode ? transformed_pixels.size() * 4U
                                     : image_palette.size() * 4U + indices.size()));
    encoded.insert(encoded.end(),
                   {std::byte{'G'}, std::byte{'4'}, std::byte{'I'}, std::byte{'M'}, std::byte{1},
                    std::byte{0}, static_cast<std::byte>(rgba_mode ? 2 : 1), std::byte{0}});
    const auto append32 = [&encoded](std::uint32_t value) {
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            encoded.push_back(static_cast<std::byte>((value >> shift) & 255U));
    };
    append32(static_cast<std::uint32_t>(width));
    append32(static_cast<std::uint32_t>(height));
    append32(rgba_mode ? 0U : static_cast<std::uint32_t>(image_palette.size()));
    append32(static_cast<std::uint32_t>(rgba_mode ? transformed_pixels.size() * 4U
                                                  : image_palette.size() * 4U + indices.size()));
    if (rgba_mode) {
        for (const Rgba& pixel : transformed_pixels) {
            encoded.push_back(static_cast<std::byte>(pixel.r));
            encoded.push_back(static_cast<std::byte>(pixel.g));
            encoded.push_back(static_cast<std::byte>(pixel.b));
            encoded.push_back(static_cast<std::byte>(pixel.a));
        }
    } else {
        for (const Rgba& color : image_palette) {
            encoded.push_back(static_cast<std::byte>(color.r));
            encoded.push_back(static_cast<std::byte>(color.g));
            encoded.push_back(static_cast<std::byte>(color.b));
            encoded.push_back(static_cast<std::byte>(color.a));
        }
        encoded.insert(encoded.end(), indices.begin(), indices.end());
    }
    auto builder = storage::BufferBuilder::create(encoded.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!builder)
        return Result<RenderedAnimationFrame>::failure(builder.error());
    auto appended = builder.value().append(encoded);
    if (!appended)
        return Result<RenderedAnimationFrame>::failure(appended.error());
    auto image = std::move(builder).value().seal();
    if (!image)
        return Result<RenderedAnimationFrame>::failure(image.error());
    SpriteImage sprite{std::move(image).value(), origin_x, origin_y};
    return Result<RenderedAnimationFrame>::success(
        {std::move(sprite), frame.duration, sequence.play_mode, sequence.loop_start_frame_idx});
}

namespace {

// Decoded RGBA pixels of one rendered sprite image (indexed or direct).
Result<std::vector<Rgba>> decode_sprite_pixels(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto mode = reader.u16le(6U);
    const auto width = reader.u32le(8U);
    const auto height = reader.u32le(12U);
    const auto colors = reader.u32le(16U);
    if (!mode || !width || !height || !colors)
        return Result<std::vector<Rgba>>::failure(invalid("G2D sprite raster header is malformed"));
    const std::size_t count = static_cast<std::size_t>(width.value()) * height.value();
    std::vector<Rgba> pixels(count);
    if (mode.value() == 1U) {
        const std::size_t palette_bytes = static_cast<std::size_t>(colors.value()) * 4U;
        if (colors.value() == 0U || colors.value() > 256U ||
            bytes.size() < 24U + palette_bytes + count)
            return Result<std::vector<Rgba>>::failure(
                invalid("G2D sprite indexed raster is truncated"));
        std::vector<Rgba> palette_colors;
        palette_colors.reserve(colors.value());
        for (std::size_t index = 0; index < colors.value(); ++index) {
            const std::size_t offset = 24U + index * 4U;
            palette_colors.push_back({std::to_integer<std::uint8_t>(bytes[offset]),
                                      std::to_integer<std::uint8_t>(bytes[offset + 1U]),
                                      std::to_integer<std::uint8_t>(bytes[offset + 2U]),
                                      std::to_integer<std::uint8_t>(bytes[offset + 3U])});
        }
        for (std::size_t index = 0; index < count; ++index) {
            const std::size_t slot =
                std::to_integer<std::uint8_t>(bytes[24U + palette_bytes + index]);
            if (slot >= palette_colors.size())
                return Result<std::vector<Rgba>>::failure(
                    invalid("G2D sprite raster index is invalid"));
            pixels[index] = palette_colors[slot];
        }
    } else if (mode.value() == 2U) {
        if (bytes.size() < 24U + count * 4U)
            return Result<std::vector<Rgba>>::failure(
                invalid("G2D sprite RGBA raster is truncated"));
        for (std::size_t index = 0; index < count; ++index) {
            const std::size_t offset = 24U + index * 4U;
            pixels[index] = {std::to_integer<std::uint8_t>(bytes[offset]),
                             std::to_integer<std::uint8_t>(bytes[offset + 1U]),
                             std::to_integer<std::uint8_t>(bytes[offset + 2U]),
                             std::to_integer<std::uint8_t>(bytes[offset + 3U])};
        }
    } else {
        return Result<std::vector<Rgba>>::failure(invalid("G2D sprite raster mode is invalid"));
    }
    return Result<std::vector<Rgba>>::success(std::move(pixels));
}

struct UnionCellCanvas final {
    std::vector<Rgba> pixels;
    std::int32_t min_x = 0;
    std::int32_t min_y = 0;
    std::size_t width = 0;
    std::size_t height = 0;
};

// One cell rendered object-by-object in source order onto its cell
// bounds canvas (the oracle renderCell order): later objects overwrite
// earlier ones wherever they draw an opaque pixel. Each object renders
// through render_cell as a single-object cell, so tile decoding stays
// single-owned.
Result<UnionCellCanvas>
render_union_cell(std::span<const std::byte> character, std::span<const std::byte> palette,
                  const Cell& cell, std::uint32_t mapping,
                  const std::shared_ptr<storage::ByteAccounting>& accounting,
                  std::optional<std::uint8_t> palette_override, std::optional<PaletteRemap> remap) {
    if (cell.objects.empty())
        return Result<UnionCellCanvas>::failure(invalid("G2D union cell is empty"));
    std::int32_t min_x = cell.objects.front().x, min_y = cell.objects.front().y;
    std::int32_t max_x = min_x + cell.objects.front().width;
    std::int32_t max_y = min_y + cell.objects.front().height;
    for (const CellObject& object : cell.objects) {
        min_x = std::min(min_x, object.x);
        min_y = std::min(min_y, object.y);
        max_x = std::max(max_x, object.x + object.width);
        max_y = std::max(max_y, object.y + object.height);
    }
    UnionCellCanvas canvas;
    canvas.min_x = min_x;
    canvas.min_y = min_y;
    canvas.width = static_cast<std::size_t>(max_x - min_x);
    canvas.height = static_cast<std::size_t>(max_y - min_y);
    canvas.pixels.assign(canvas.width * canvas.height, Rgba{0, 0, 0, 0});
    for (const CellObject& object : cell.objects) {
        Cell single;
        single.objects = {object};
        auto sprite =
            render_cell(character, palette, single, mapping, accounting, palette_override, remap);
        if (!sprite)
            return Result<UnionCellCanvas>::failure(sprite.error());
        auto object_pixels = decode_sprite_pixels(sprite.value().image->bytes());
        if (!object_pixels)
            return Result<UnionCellCanvas>::failure(object_pixels.error());
        const codec::Reader header(sprite.value().image->bytes());
        const auto object_width = header.u32le(8U);
        const auto object_height = header.u32le(12U);
        if (!object_width || !object_height ||
            object_pixels.value().size() !=
                static_cast<std::size_t>(object_width.value()) * object_height.value())
            return Result<UnionCellCanvas>::failure(
                invalid("G2D union object raster is malformed"));
        const std::size_t origin_x = static_cast<std::size_t>(sprite.value().offset_x - min_x);
        const std::size_t origin_y = static_cast<std::size_t>(sprite.value().offset_y - min_y);
        for (std::size_t y = 0; y < object_height.value(); ++y)
            for (std::size_t x = 0; x < object_width.value(); ++x) {
                const Rgba pixel = object_pixels.value()[y * object_width.value() + x];
                if (pixel.a != 0U)
                    canvas.pixels[(origin_y + y) * canvas.width + origin_x + x] = pixel;
            }
    }
    return Result<UnionCellCanvas>::success(std::move(canvas));
}

} // namespace

Result<std::vector<UnionRenderedFrame>> render_animation_sequence_union(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::span<const std::size_t> frame_ids,
    const std::shared_ptr<storage::ByteAccounting>& accounting,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    std::optional<PaletteRemap> remap) {
    using ResultType = Result<std::vector<UnionRenderedFrame>>;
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
                                        accounting, palette_override, remap);
        if (!canvas)
            return ResultType::failure(canvas.error());
        const double radians = frame.rotation * std::numbers::pi / 180.0;
        const double cosine = std::cos(radians), sine = std::sin(radians);
        const double cell_max_x =
            static_cast<double>(canvas.value().min_x) + static_cast<double>(canvas.value().width);
        const double cell_max_y =
            static_cast<double>(canvas.value().min_y) + static_cast<double>(canvas.value().height);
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
    std::vector<UnionRenderedFrame> rendered;
    rendered.reserve(frame_ids.size());
    for (std::size_t index = 0; index < frame_ids.size(); ++index) {
        const AnimationFrame& frame = sequence.frames[frame_ids[index]];
        const UnionCellCanvas& canvas = canvases[index];
        std::vector<Rgba> pixels(static_cast<std::size_t>(width) * static_cast<std::size_t>(height),
                                 Rgba{0, 0, 0, 0});
        const bool identity = frame.translate_x == 0 && frame.translate_y == 0 &&
                              frame.scale_x == 1.0 && frame.scale_y == 1.0 && frame.rotation == 0.0;
        if (identity) {
            const std::size_t base_x = static_cast<std::size_t>(canvas.min_x - origin_x);
            const std::size_t base_y = static_cast<std::size_t>(canvas.min_y - origin_y);
            for (std::size_t y = 0; y < canvas.height; ++y)
                for (std::size_t x = 0; x < canvas.width; ++x) {
                    const Rgba pixel = canvas.pixels[y * canvas.width + x];
                    if (pixel.a != 0U)
                        pixels[(base_y + y) * static_cast<std::size_t>(width) + base_x + x] = pixel;
                }
        } else {
            const double radians = frame.rotation * std::numbers::pi / 180.0;
            const double cosine = std::cos(radians), sine = std::sin(radians);
            for (std::size_t dy = 0; dy < static_cast<std::size_t>(height); ++dy)
                for (std::size_t dx = 0; dx < static_cast<std::size_t>(width); ++dx) {
                    const double world_x =
                        bounds_min_x + static_cast<double>(dx) - frame.translate_x;
                    const double world_y =
                        bounds_min_y + static_cast<double>(dy) - frame.translate_y;
                    const double rotated_x = world_x * cosine + world_y * sine;
                    const double rotated_y = -world_x * sine + world_y * cosine;
                    const double source_x = rotated_x / frame.scale_x - canvas.min_x;
                    const double source_y = rotated_y / frame.scale_y - canvas.min_y;
                    const std::int64_t sample_x =
                        static_cast<std::int64_t>(std::floor(source_x + 0.5));
                    const std::int64_t sample_y =
                        static_cast<std::int64_t>(std::floor(source_y + 0.5));
                    if (sample_x >= 0 && sample_y >= 0 &&
                        sample_x < static_cast<std::int64_t>(canvas.width) &&
                        sample_y < static_cast<std::int64_t>(canvas.height)) {
                        const Rgba pixel =
                            canvas.pixels[static_cast<std::size_t>(sample_y) * canvas.width +
                                          static_cast<std::size_t>(sample_x)];
                        if (pixel.a != 0U)
                            pixels[dy * static_cast<std::size_t>(width) + dx] = pixel;
                    }
                }
        }
        raster::Image image{
            static_cast<std::uint32_t>(width), static_cast<std::uint32_t>(height), {}};
        image.pixels.reserve(pixels.size() * 4U);
        for (const Rgba& pixel : pixels)
            image.pixels.insert(image.pixels.end(), {pixel.r, pixel.g, pixel.b, pixel.a});
        auto encoded = raster::encode_g4im(image);
        if (!encoded)
            return ResultType::failure(encoded.error());
        const auto encoded_view = std::as_bytes(std::span<const char>(encoded.value()));
        std::vector<std::byte> encoded_bytes(encoded_view.begin(), encoded_view.end());
        auto builder = storage::BufferBuilder::create(encoded_bytes.size(), accounting,
                                                      storage::ByteCategory::active_logical);
        if (!builder)
            return ResultType::failure(builder.error());
        auto appended = builder.value().append(encoded_bytes);
        if (!appended)
            return ResultType::failure(appended.error());
        auto buffer = std::move(builder).value().seal();
        if (!buffer)
            return ResultType::failure(buffer.error());
        rendered.push_back(UnionRenderedFrame{std::move(buffer).value(), origin_x, origin_y});
    }
    return ResultType::success(std::move(rendered));
}

Result<storage::ImmutableBuffer>
render_screen(std::span<const std::byte> character, std::span<const std::byte> palette,
              std::span<const std::byte> screen, bool transparent_zero, bool backdrop,
              std::shared_ptr<storage::ByteAccounting> accounting, bool force_palette_zero,
              std::optional<std::uint8_t> palette_bank, std::optional<PaletteRemap> remap,
              std::uint32_t entry_bytes, bool hardware_blocks) {
    if (palette_bank && *palette_bank > 15U)
        return Result<storage::ImmutableBuffer>::failure(invalid("G2D palette bank is invalid"));
    return render_screen_impl(character, palette, screen, transparent_zero, backdrop,
                              std::move(accounting), force_palette_zero, palette_bank, remap,
                              entry_bytes, hardware_blocks);
}

Result<ScreenGeometry> screen_geometry(std::span<const std::byte> screen,
                                       std::uint32_t entry_bytes) {
    if (entry_bytes != 1U && entry_bytes != 2U)
        return Result<ScreenGeometry>::failure(invalid("G2D screen entry width is invalid"));
    auto blocks = g2d_blocks(screen, "NSCR");
    if (!blocks)
        return Result<ScreenGeometry>::failure(invalid("G2D input container is malformed"));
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

Result<storage::ImmutableBuffer>
render_screen_indices(std::span<const std::byte> character, std::span<const std::byte> screen,
                      std::uint32_t entry_bytes,
                      std::shared_ptr<storage::ByteAccounting> accounting, bool hardware_blocks) {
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
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D input container is malformed"));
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
            const std::size_t entry_index =
                screen_entry_index(row, column, width, height, hardware_blocks);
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
            for (std::size_t y = 0; y < 8; ++y) {
                for (std::size_t x = 0; x < 8; ++x) {
                    const std::size_t source_offset =
                        tile * bytes_per_tile + (depth == 3 ? y * 4 + x / 2 : y * 8 + x);
                    const unsigned packed = std::to_integer<unsigned>(tiles[source_offset]);
                    const unsigned value =
                        depth == 3 ? ((x & 1U) == 0 ? packed & 15U : packed >> 4U) : packed;
                    const std::size_t px = column * 8 + (flip_h ? 7 - x : x);
                    const std::size_t py = row * 8 + (flip_v ? 7 - y : y);
                    indices[py * width + px] = static_cast<std::byte>(value);
                }
            }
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

Result<storage::ImmutableBuffer>
render_tile_grid(std::span<const std::byte> character, std::span<const std::byte> palette,
                 std::uint32_t first_tile, std::uint32_t columns, std::uint32_t rows,
                 std::uint32_t palette_bank, std::shared_ptr<storage::ByteAccounting> accounting,
                 std::optional<PaletteRemap> remap) {
    G2dTileGrid grid{};
    grid.first_tile = first_tile;
    grid.columns = columns;
    grid.rows = rows;
    grid.palette_bank = palette_bank;
    auto screen = make_tile_grid_screen(grid, accounting);
    if (!screen)
        return Result<storage::ImmutableBuffer>::failure(screen.error());
    return g2d::render_screen(character, palette, screen.value()->bytes(), true, false,
                              std::move(accounting), false, static_cast<std::uint8_t>(palette_bank),
                              remap);
}

Result<storage::ImmutableBuffer> render_tiles(std::span<const std::byte> character,
                                              std::span<const std::byte> palette,
                                              std::uint32_t width_tiles, std::uint32_t height_tiles,
                                              std::span<const TilePlacement> entries,
                                              std::shared_ptr<storage::ByteAccounting> accounting,
                                              bool backdrop) {
    auto decoded_character = nitro::g2d::decode_ncgr(character);
    if (!decoded_character)
        return Result<storage::ImmutableBuffer>::failure(decoded_character.error());
    auto decoded_palette = decode_palette_colors(palette);
    if (!decoded_palette)
        return Result<storage::ImmutableBuffer>::failure(decoded_palette.error());
    return render_tile_arrangement(decoded_character.value().tiles, decoded_character.value().depth,
                                   decoded_palette.value().colors, width_tiles, height_tiles,
                                   entries, std::move(accounting), backdrop);
}

Result<storage::ImmutableBuffer>
render_tile_arrangement(std::span<const std::byte> tiles, std::uint32_t depth,
                        std::span<const PaletteColor> colors, std::uint32_t width_tiles,
                        std::uint32_t height_tiles, std::span<const TilePlacement> entries,
                        std::shared_ptr<storage::ByteAccounting> accounting, bool backdrop) {
    if (width_tiles == 0U || height_tiles == 0U || width_tiles > 512U || height_tiles > 512U ||
        entries.empty() || static_cast<std::uint64_t>(width_tiles) * height_tiles > 262144U)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D tile arrangement dimensions are invalid"));
    const std::size_t bytes_per_tile = depth == 3U ? 32U : 64U;
    const std::size_t per_bank = depth == 3U ? 16U : 256U;
    const std::size_t tile_count = tiles.size() / bytes_per_tile;
    const std::uint32_t width = width_tiles * 8U;
    const std::uint32_t height = height_tiles * 8U;
    raster::Image image{
        width, height,
        std::vector<std::uint8_t>(static_cast<std::size_t>(width) * height * 4U, 0U)};
    if (backdrop) {
        if (colors.empty())
            return Result<storage::ImmutableBuffer>::failure(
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
        if (entry.dest_x_tiles >= width_tiles || entry.dest_y_tiles >= height_tiles ||
            entry.bank > 15U)
            return Result<storage::ImmutableBuffer>::failure(
                invalid("G2D tile placement is outside the canvas"));
        if (entry.source_index >= tile_count)
            return Result<storage::ImmutableBuffer>::failure(
                invalid("G2D tile placement references a missing tile"));
        for (std::size_t y = 0; y < 8U; ++y) {
            for (std::size_t x = 0; x < 8U; ++x) {
                const std::size_t source_offset = entry.source_index * bytes_per_tile +
                                                  (depth == 3U ? y * 4U + x / 2U : y * 8U + x);
                const unsigned packed = std::to_integer<unsigned>(tiles[source_offset]);
                const unsigned source_value =
                    depth == 3U ? ((x & 1U) == 0U ? packed & 15U : packed >> 4U) : packed;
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
                    return Result<storage::ImmutableBuffer>::failure(
                        invalid("G2D pixel exceeds its palette"));
                const PaletteColor& color = colors[palette_index];
                const std::size_t px = entry.dest_x_tiles * 8U + (entry.flip_h ? 7U - x : x);
                const std::size_t py = entry.dest_y_tiles * 8U + (entry.flip_v ? 7U - y : y);
                const std::size_t at = (py * width + px) * 4U;
                image.pixels[at] = color.r;
                image.pixels[at + 1U] = color.g;
                image.pixels[at + 2U] = color.b;
                image.pixels[at + 3U] =
                    backdrop && value == 0U ? static_cast<std::uint8_t>(255U) : color.a;
            }
        }
    }
    auto encoded = raster::encode_g4im(image);
    if (!encoded)
        return Result<storage::ImmutableBuffer>::failure(encoded.error());
    return make_g2d_buffer(std::as_bytes(std::span(encoded.value())), std::move(accounting));
}

Result<storage::ImmutableBuffer>
apply_screen_edits(std::span<const std::byte> screen_bytes, std::span<const ScreenEdit> edits,
                   std::optional<ScreenRegion> region,
                   std::shared_ptr<storage::ByteAccounting> accounting, bool hardware_blocks) {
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
            entries.push_back(u16(
                sb, 12U + screen_entry_index(row, column, width, height, hardware_blocks) * 2U));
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
                     std::uint32_t height_tiles,
                     std::shared_ptr<storage::ByteAccounting> accounting, bool hardware_blocks) {
    if (width_tiles == 0U || height_tiles == 0U || width_tiles > 512U || height_tiles > 512U ||
        static_cast<std::uint64_t>(width_tiles) * height_tiles > 262144ULL)
        return Result<storage::ImmutableBuffer>::failure(
            invalid("G2D composed plane dimensions are invalid"));
    std::vector<std::uint16_t> entries(static_cast<std::size_t>(width_tiles) * height_tiles, 0U);
    const auto blit = [&entries, width_tiles, height_tiles,
                       hardware_blocks](std::span<const std::byte> screen, std::uint32_t offset_x,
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
                entries[dest_y * width_tiles + dest_x] = u16(
                    sb, 12U + screen_entry_index(row, column, width, height, hardware_blocks) * 2U);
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
