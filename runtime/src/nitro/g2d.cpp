// Checked Nitro G2D containers and typed source projections.
#include "runtime/src/nitro/g2d.hpp"

#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/gx/gx.hpp"

#include <algorithm>
#include <limits>
#include <map>
#include <optional>
#include <string>
#include <string_view>

namespace portemon::runtime::nitro::g2d {
namespace {

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

std::string reverse_magic(std::span<const std::byte> bytes, std::size_t offset) {
    std::string magic;
    magic.reserve(4);
    for (std::size_t index = 0; index < 4; ++index)
        magic.push_back(
            static_cast<char>(std::to_integer<unsigned char>(bytes[offset + 3U - index])));
    return magic;
}

Result<NcgrCharacter> malformed(std::string context) {
    return Result<NcgrCharacter>::failure(invalid(std::move(context)));
}

Result<NclrPalette> malformed_palette(std::string context) {
    return Result<NclrPalette>::failure(invalid(std::move(context)));
}

Result<NscrScreen> malformed_screen(std::string context) {
    return Result<NscrScreen>::failure(invalid(std::move(context)));
}

Result<NcerBank> malformed_cell(std::string context) {
    return Result<NcerBank>::failure(invalid(std::move(context)));
}

Result<NanrBank> malformed_animation(std::string context) {
    return Result<NanrBank>::failure(invalid(std::move(context)));
}

// Shared container walk for the strict (blocks-fill-the-file) form.
// The retail-tail form additionally accepts a declared size sixteen
// bytes past the complete blocks with the last block wholly missing.
Result<std::span<const std::byte>> find_block_impl(std::span<const std::byte> bytes,
                                                   std::string_view file_magic,
                                                   std::string_view block_magic, bool retail_tail,
                                                   std::string_view label) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    const bool tail = retail_tail && file_size && file_size.value() == bytes.size() + 16U;
    const auto fail = [&](std::string_view what) {
        return Result<std::span<const std::byte>>::failure(
            invalid(std::string(label) + " " + std::string(what)));
    };
    if (!magic || magic.value() != file_magic || !bom || bom.value() != 0xfeffU || !file_size ||
        (file_size.value() != bytes.size() && !tail) || !header_size || header_size.value() < 16U ||
        header_size.value() > bytes.size() || !block_count)
        return fail("header is malformed");
    std::size_t offset = header_size.value();
    std::size_t parsed = 0;
    std::optional<std::span<const std::byte>> found;
    for (std::size_t index = 0; index < block_count.value(); ++index) {
        if (offset > bytes.size() || bytes.size() - offset < 8U) {
            if (tail)
                break;
            return fail("block header is truncated at offset " + std::to_string(offset));
        }
        ++parsed;
        const std::string block_magic_found = reverse_magic(bytes, offset);
        const auto size = reader.u32le(offset + 4U);
        if (!size || size.value() < 8U || size.value() > bytes.size() - offset)
            return fail("block is out of bounds at offset " + std::to_string(offset));
        if (block_magic_found == block_magic) {
            if (found)
                return fail("block is duplicated at offset " + std::to_string(offset));
            found = bytes.subspan(offset + 8U, size.value() - 8U);
        }
        offset += size.value();
    }
    if (tail) {
        if (parsed >= block_count.value())
            return fail("header is malformed");
    } else if (offset != bytes.size()) {
        return fail("blocks do not fill the file");
    }
    if (!found)
        return fail(std::string(block_magic) + " block is missing");
    return Result<std::span<const std::byte>>::success(*found);
}

} // namespace

Result<std::span<const std::byte>> find_block(std::span<const std::byte> bytes,
                                              std::string_view file_magic,
                                              std::string_view block_magic) {
    return find_block_impl(bytes, file_magic, block_magic, false, std::string(file_magic));
}

Result<NcgrCharacter> decode_ncgr(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    // Retail background CHAR envelopes declare exactly sixteen bytes past
    // the complete blocks (one wholly-missing trailing block); every
    // other overshoot stays rejected.
    const bool retail_tail = file_size && file_size.value() == bytes.size() + 16U;
    if (!magic || magic.value() != "RGCN" || !bom || bom.value() != 0xfeffU || !file_size ||
        (file_size.value() != bytes.size() && !retail_tail) || !header_size ||
        header_size.value() < 16U || header_size.value() > bytes.size() || !block_count)
        return malformed("NCGR header is malformed");

    auto block_found = find_block_impl(bytes, "RGCN", "CHAR", true, "NCGR");
    if (!block_found)
        return malformed(block_found.error().context);
    const auto character = block_found.value();
    const codec::Reader character_reader(character);
    const auto depth = character_reader.u32le(4U);
    const auto tile_byte_count = character_reader.u32le(16U);
    const auto tile_offset = character_reader.u32le(20U);
    if (character.size() < 24U || !depth || !tile_byte_count || !tile_offset)
        return malformed("NCGR character block is truncated");
    const std::uint32_t tile_stride = depth.value() == 3U ? 32U : depth.value() == 4U ? 64U : 0U;
    if (tile_stride == 0U || tile_byte_count.value() == 0U ||
        tile_byte_count.value() % tile_stride != 0U || tile_offset.value() > character.size() ||
        tile_byte_count.value() > character.size() - tile_offset.value())
        return malformed("NCGR tile region is invalid");
    return Result<NcgrCharacter>::success(NcgrCharacter{
        depth.value(), character.subspan(tile_offset.value(), tile_byte_count.value())});
}

NcgrProjection project_ncgr(const NcgrCharacter& decoded) {
    const std::uint32_t tile_stride = decoded.depth == 3U ? 32U : 64U;
    return NcgrProjection{decoded.depth, static_cast<std::uint32_t>(decoded.tiles.size()),
                          static_cast<std::uint32_t>(decoded.tiles.size()) / tile_stride};
}

Result<NclrPalette> decode_nclr(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    if (!magic || (magic.value() != "RLCN" && magic.value() != "NCLR") || !bom ||
        bom.value() != 0xfeffU || !file_size || file_size.value() != bytes.size() || !header_size ||
        header_size.value() < 16U || header_size.value() > bytes.size() || !block_count ||
        block_count.value() == 0U)
        return malformed_palette("NCLR header is malformed");

    const auto palette_offset = reader.u16le(12);
    if (!palette_offset || palette_offset.value() < header_size.value() ||
        palette_offset.value() > bytes.size() || bytes.size() - palette_offset.value() < 24U)
        return malformed_palette("NCLR TTLP block offset is invalid");
    const auto palette_magic = reader.ascii(palette_offset.value(), 4U);
    const auto block_size = reader.u32le(palette_offset.value() + 4U);
    const auto packed_depth = reader.u32le(palette_offset.value() + 8U);
    const auto packed_color_bytes = reader.u32le(palette_offset.value() + 16U);
    const auto packed_data_offset = reader.u32le(palette_offset.value() + 20U);
    if (!palette_magic || palette_magic.value() != "TTLP" || !block_size ||
        block_size.value() < 20U || block_size.value() > bytes.size() - palette_offset.value())
        return malformed_palette("NCLR TTLP block is malformed");

    std::uint32_t depth = 0U;
    std::size_t color_bytes = 0U;
    std::size_t data_offset = 0U;
    bool compact_header = false;
    if (magic.value() == "RLCN" && packed_depth && packed_color_bytes && packed_data_offset &&
        (packed_depth.value() == 3U || packed_depth.value() == 4U ||
         packed_depth.value() == 0xa0004U) &&
        packed_data_offset.value() >= 8U) {
        depth = packed_depth.value();
        color_bytes = packed_color_bytes.value();
        data_offset = packed_data_offset.value();
    } else {
        const auto compact_depth = reader.u8(palette_offset.value() + 8U);
        const auto compact_color_count = reader.u16le(palette_offset.value() + 10U);
        const auto compact_data_offset = reader.u32le(palette_offset.value() + 16U);
        if (!compact_depth || !compact_color_count || !compact_data_offset ||
            (compact_depth.value() != 3U && compact_depth.value() != 4U) ||
            compact_color_count.value() == 0U || compact_data_offset.value() < 12U ||
            block_count.value() != 1U)
            return malformed_palette("NCLR TTLP block is malformed");
        depth = compact_depth.value();
        color_bytes = static_cast<std::size_t>(compact_color_count.value()) * 2U;
        data_offset = compact_data_offset.value();
        compact_header = true;
    }

    const std::size_t block_end = palette_offset.value() + block_size.value();
    const std::size_t payload_start = static_cast<std::size_t>(palette_offset.value()) + 8U;
    if (data_offset > block_end - payload_start)
        return malformed_palette("NCLR color data offset exceeds TTLP block");
    const std::size_t colors_offset = payload_start + data_offset;
    if (!compact_header && block_count.value() >= 2U) {
        if (block_end > bytes.size() || bytes.size() - block_end < 8U)
            return malformed_palette("NCLR PMCP block is truncated");
        const auto compression_magic = reader.ascii(block_end, 4U);
        const auto compression_size = reader.u32le(block_end + 4U);
        if (!compression_magic || compression_magic.value() != "PMCP" || !compression_size ||
            compression_size.value() < 8U || compression_size.value() > bytes.size() - block_end)
            return malformed_palette("NCLR PMCP block is malformed");
        const std::size_t full_palette_bytes = depth == 3U         ? 0x200U
                                               : depth == 0xa0004U ? 0x20U
                                                                   : 0x2000U;
        if (color_bytes > block_end - colors_offset) {
            if (color_bytes >= full_palette_bytes)
                return malformed_palette("NCLR compressed palette size is invalid");
            color_bytes = full_palette_bytes - color_bytes;
        }
    }
    if (color_bytes == 0U) {
        if (colors_offset > block_end)
            return malformed_palette("NCLR color data offset exceeds TTLP block");
        color_bytes = block_end - colors_offset;
    }
    if (color_bytes % 2U != 0U || color_bytes > block_end - colors_offset)
        return malformed_palette("NCLR color data exceeds TTLP block");

    NclrPalette palette{depth == 0xa0004U ? 4U : depth, {}, {}};
    palette.colors.reserve(color_bytes / 2U);
    palette.color_words.reserve(color_bytes / 2U);
    for (std::size_t offset = colors_offset; offset < colors_offset + color_bytes; offset += 2U) {
        const auto word = reader.u16le(offset);
        if (!word)
            return malformed_palette("NCLR color word is truncated");
        palette.color_words.push_back(word.value());
        const auto rgb = nitro::gx::rgb555_to_rgb888(word.value());
        palette.colors.push_back(RgbColor{rgb[0], rgb[1], rgb[2]});
    }
    return Result<NclrPalette>::success(std::move(palette));
}

Result<NscrScreen> decode_nscr(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    if (!magic || magic.value() != "RCSN" || !bom || bom.value() != 0xfeffU || !file_size ||
        file_size.value() != bytes.size() || !header_size || header_size.value() < 16U ||
        header_size.value() > bytes.size() || !block_count)
        return malformed_screen("NSCR header is malformed");

    auto block_found = find_block_impl(bytes, "RCSN", "SCRN", false, "NSCR");
    if (!block_found)
        return malformed_screen(block_found.error().context);
    const std::size_t payload = static_cast<std::size_t>(block_found.value().data() - bytes.data());
    const std::size_t payload_size = block_found.value().size();
    const auto width = reader.u16le(payload);
    const auto height = reader.u16le(payload + 2U);
    const auto color_mode = reader.u32le(payload + 4U);
    const auto data_size = reader.u32le(payload + 8U);
    if (payload_size < 12U || !width || !height || !color_mode || !data_size ||
        width.value() == 0U || height.value() == 0U || width.value() % 8U != 0U ||
        height.value() % 8U != 0U)
        return malformed_screen("NSCR dimensions or header are invalid");
    const std::size_t columns = width.value() / 8U;
    const std::size_t rows = height.value() / 8U;
    const std::size_t entry_count = columns * rows;
    if (entry_count > std::numeric_limits<std::size_t>::max() / 2U ||
        data_size.value() != entry_count * 2U || data_size.value() > payload_size - 12U)
        return malformed_screen("NSCR entry data size is invalid");

    NscrScreen screen{width.value(), height.value(), {}};
    // The header color mode describes the palette arrangement.
    screen.color_mode = color_mode ? color_mode.value() % 16U : 0U;
    screen.entries.resize(entry_count);
    const bool blocked = width.value() == 512U && height.value() % 256U == 0U;
    for (std::size_t index = 0; index < entry_count; ++index) {
        std::size_t position = index;
        if (blocked) {
            const std::size_t block_index = index / 1024U;
            const std::size_t within = index % 1024U;
            const std::size_t row = (block_index / 2U) * 32U + within / 32U;
            position = row * 64U + (block_index % 2U) * 32U + within % 32U;
        }
        const auto entry = reader.u16le(payload + 12U + index * 2U);
        if (!entry)
            return malformed_screen("NSCR map entry is truncated");
        screen.entries[position] =
            NscrEntry{static_cast<std::uint32_t>(entry.value() & 0x03ffU),
                      static_cast<std::uint32_t>(entry.value() >> 12U),
                      (entry.value() & 0x0400U) != 0U, (entry.value() & 0x0800U) != 0U};
    }
    return Result<NscrScreen>::success(std::move(screen));
}

NscrSummary summarize_nscr(const NscrScreen& decoded) {
    NscrSummary summary{decoded.width,
                        decoded.height,
                        static_cast<std::uint32_t>(decoded.entries.size()),
                        0U,
                        0U,
                        0U,
                        0U};
    for (const NscrEntry& entry : decoded.entries) {
        summary.max_referenced_tile = std::max(summary.max_referenced_tile, entry.tile);
        summary.max_referenced_palette = std::max(summary.max_referenced_palette, entry.palette);
        summary.h_flip_count += entry.flip_h ? 1U : 0U;
        summary.v_flip_count += entry.flip_v ? 1U : 0U;
    }
    return summary;
}

Result<NcerBank> decode_ncer(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    if (!magic || magic.value() != "RECN" || !bom || bom.value() != 0xfeffU || !file_size ||
        file_size.value() != bytes.size() || !header_size || header_size.value() < 16U ||
        header_size.value() > bytes.size() || !block_count)
        return malformed_cell("NCER header is malformed");

    auto block_found = find_block_impl(bytes, "RECN", "CEBK", false, "NCER");
    if (!block_found)
        return malformed_cell(block_found.error().context);
    const std::size_t payload = static_cast<std::size_t>(block_found.value().data() - bytes.data());
    const std::size_t chunk_size = block_found.value().size();
    if (chunk_size < 0x20U)
        return malformed_cell("NCER cell block is shorter than its header");
    const auto cell_count = reader.u16le(payload);
    const auto entry_size = reader.u16le(payload + 2U);
    const auto table_offset = reader.u32le(payload + 4U);
    if (!cell_count || !entry_size || !table_offset || cell_count.value() == 0U ||
        (entry_size.value() != 0U && entry_size.value() != 1U))
        return malformed_cell("NCER cell table descriptor is invalid");
    const std::size_t stride = entry_size.value() == 0U ? 8U : 16U;
    if (table_offset.value() > chunk_size ||
        static_cast<std::size_t>(cell_count.value()) > (chunk_size - table_offset.value()) / stride)
        return malformed_cell("NCER cell table exceeds the block");
    const std::size_t attributes_offset = static_cast<std::size_t>(table_offset.value()) +
                                          static_cast<std::size_t>(cell_count.value()) * stride;
    NcerBank bank;
    bank.cells.reserve(cell_count.value());
    std::uint64_t total_objects = 0;
    constexpr std::uint64_t max_total_objects = 1U << 18U;
    constexpr std::uint32_t dimensions[3][4][2] = {
        {{8, 8}, {16, 16}, {32, 32}, {64, 64}},
        {{16, 8}, {32, 8}, {32, 16}, {64, 32}},
        {{8, 16}, {8, 32}, {16, 32}, {32, 64}},
    };
    for (std::size_t cell_index = 0; cell_index < cell_count.value(); ++cell_index) {
        const std::size_t entry = payload + table_offset.value() + cell_index * stride;
        const auto object_count = reader.u16le(entry);
        const auto object_offset = reader.u32le(entry + 4U);
        if (!object_count || !object_offset || attributes_offset > chunk_size ||
            object_offset.value() > chunk_size - attributes_offset ||
            object_count.value() > (chunk_size - attributes_offset - object_offset.value()) / 6U)
            return malformed_cell("NCER object table exceeds the block at cell " +
                                  std::to_string(cell_index) + " offset " + std::to_string(entry));
        total_objects += object_count.value();
        if (total_objects > max_total_objects)
            return malformed_cell("NCER total object count exceeds the limit at cell " +
                                  std::to_string(cell_index));
        NcerCell cell;
        cell.objects.reserve(object_count.value());
        for (std::size_t object_index = 0; object_index < object_count.value(); ++object_index) {
            const std::size_t object =
                payload + attributes_offset + object_offset.value() + object_index * 6U;
            const auto attr0 = reader.u16le(object);
            const auto attr1 = reader.u16le(object + 2U);
            const auto attr2 = reader.u16le(object + 4U);
            if (!attr0 || !attr1 || !attr2)
                return malformed_cell("NCER object attributes are truncated");
            const std::uint32_t shape = attr0.value() >> 14U;
            const std::uint32_t size = attr1.value() >> 14U;
            if (shape >= 3U)
                return malformed_cell("NCER object uses reserved OAM shape");
            std::int32_t x = attr1.value() & 0x01ffU;
            if (x >= 256)
                x -= 512;
            std::int32_t y = attr0.value() & 0x00ffU;
            if (y >= 128)
                y -= 256;
            cell.objects.push_back(
                NcerObject{x, y, static_cast<std::uint32_t>(attr2.value() & 0x03ffU),
                           static_cast<std::uint32_t>(attr2.value() >> 12U), shape, size,
                           dimensions[shape][size][0], dimensions[shape][size][1],
                           (attr1.value() & 0x1000U) != 0U, (attr1.value() & 0x2000U) != 0U});
        }
        bank.cells.push_back(std::move(cell));
    }
    return Result<NcerBank>::success(std::move(bank));
}

NcerSummary summarize_ncer(const NcerBank& decoded) {
    std::uint32_t object_count = 0;
    for (const NcerCell& cell : decoded.cells)
        object_count += static_cast<std::uint32_t>(cell.objects.size());
    return NcerSummary{static_cast<std::uint32_t>(decoded.cells.size()), object_count};
}

namespace {

struct NanrBlockHeader final {
    std::size_t payload;
    std::size_t chunk_size;
    std::uint16_t animation_count;
    std::uint16_t frame_table_count;
    std::uint32_t animations_offset;
    std::uint32_t frames_offset;
    std::uint32_t data_offset;
};

Result<NanrBlockHeader> read_nanr_block_header(const codec::Reader& reader,
                                               std::span<const std::byte> bytes) {
    const auto fail = [](const char* context) {
        return Result<NanrBlockHeader>::failure(invalid(context));
    };
    const auto magic = reader.ascii(0, 4);
    const auto bom = reader.u16le(4);
    const auto file_size = reader.u32le(8);
    const auto header_size = reader.u16le(12);
    const auto block_count = reader.u16le(14);
    if (!magic || magic.value() != "RNAN" || !bom || bom.value() != 0xfeffU || !file_size ||
        file_size.value() != bytes.size() || !header_size || header_size.value() < 16U ||
        header_size.value() > bytes.size() || !block_count)
        return fail("NANR header is malformed");
    auto block_found = find_block_impl(bytes, "RNAN", "ABNK", false, "NANR");
    if (!block_found)
        return Result<NanrBlockHeader>::failure(block_found.error());
    const std::size_t payload = static_cast<std::size_t>(block_found.value().data() - bytes.data());
    const std::size_t chunk_size = block_found.value().size();
    if (chunk_size < 0x18U)
        return fail("NANR animation block is shorter than its header");
    const auto animation_count = reader.u16le(payload);
    const auto frame_table_count = reader.u16le(payload + 2U);
    const auto animations_offset = reader.u32le(payload + 4U);
    const auto frames_offset = reader.u32le(payload + 8U);
    const auto data_offset = reader.u32le(payload + 12U);
    if (!animation_count || !frame_table_count || !animations_offset || !frames_offset ||
        !data_offset || animation_count.value() == 0U || animations_offset.value() > chunk_size ||
        animation_count.value() > (chunk_size - animations_offset.value()) / 16U ||
        frames_offset.value() > chunk_size ||
        frame_table_count.value() > (chunk_size - frames_offset.value()) / 8U ||
        data_offset.value() > chunk_size)
        return fail("NANR animation or frame table exceeds the block");
    return Result<NanrBlockHeader>::success(
        NanrBlockHeader{payload, chunk_size, animation_count.value(), frame_table_count.value(),
                        animations_offset.value(), frames_offset.value(), data_offset.value()});
}

std::int32_t nanr_signed16(std::uint16_t value) {
    return value >= 0x8000U ? static_cast<std::int32_t>(value) - 0x10000
                            : static_cast<std::int32_t>(value);
}

Result<NanrFrame> decode_nanr_frame(const codec::Reader& reader, const NanrBlockHeader& header,
                                    std::uint32_t animation_type, std::size_t frame_table_index,
                                    std::uint16_t& duration) {
    const auto fail = [](const char* context) {
        return Result<NanrFrame>::failure(invalid(context));
    };
    const std::size_t frame_record = header.payload + header.frames_offset + frame_table_index * 8U;
    const auto frame_data_offset = reader.u32le(frame_record);
    const auto duration_word = reader.u16le(frame_record + 4U);
    if (!frame_data_offset || !duration_word ||
        frame_data_offset.value() > header.chunk_size - header.data_offset)
        return fail("NANR frame record exceeds the block");
    duration = duration_word.value();
    const std::size_t property = header.payload + header.data_offset + frame_data_offset.value();
    const std::size_t property_size = animation_type == 0U ? 2U : animation_type == 2U ? 8U : 16U;
    if (property_size > header.chunk_size - header.data_offset - frame_data_offset.value())
        return fail("NANR frame property exceeds the block");
    const auto cell = reader.u16le(property);
    if (!cell)
        return fail("NANR frame cell index is truncated");
    NanrFrame frame{cell.value(), duration, "none", 0, 0, 1.0, 1.0, 0.0};
    if (animation_type == 2U) {
        const auto translate_x = reader.u16le(property + 4U);
        const auto translate_y = reader.u16le(property + 6U);
        if (!translate_x || !translate_y)
            return fail("NANR translation property is truncated");
        frame.element = "translate";
        frame.translate_x = nanr_signed16(translate_x.value());
        frame.translate_y = nanr_signed16(translate_y.value());
    } else if (animation_type == 1U) {
        const auto rotation = reader.u16le(property + 2U);
        const auto scale_x = reader.u32le(property + 4U);
        const auto scale_y = reader.u32le(property + 8U);
        const auto translate_x = reader.u16le(property + 12U);
        const auto translate_y = reader.u16le(property + 14U);
        if (!rotation || !scale_x || !scale_y || !translate_x || !translate_y)
            return fail("NANR affine property is truncated");
        frame.element = "affine";
        frame.translate_x = nanr_signed16(translate_x.value());
        frame.translate_y = nanr_signed16(translate_y.value());
        frame.scale_x = static_cast<double>(static_cast<std::int32_t>(scale_x.value())) / 4096.0;
        frame.scale_y = static_cast<double>(static_cast<std::int32_t>(scale_y.value())) / 4096.0;
        frame.rotation = static_cast<double>(rotation.value()) * 360.0 / 65536.0;
    }
    return Result<NanrFrame>::success(std::move(frame));
}

Result<NanrAnimation> decode_nanr_animation(const codec::Reader& reader,
                                            const NanrBlockHeader& header,
                                            std::size_t animation_index,
                                            std::uint64_t& total_frames) {
    const auto fail = [](std::string context) {
        return Result<NanrAnimation>::failure(invalid(std::move(context)));
    };
    constexpr std::string_view play_modes[] = {"", "forward", "forward_loop", "reverse",
                                               "reverse_loop"};
    const std::size_t sequence = header.payload + header.animations_offset + animation_index * 16U;
    const auto frame_count = reader.u16le(sequence);
    const auto loop_start = reader.u16le(sequence + 2U);
    const auto animation_type_word = reader.u32le(sequence + 4U);
    const auto play_mode = reader.u32le(sequence + 8U);
    const auto first_frame_offset = reader.u32le(sequence + 12U);
    if (!frame_count || !loop_start || !animation_type_word || !play_mode || !first_frame_offset ||
        frame_count.value() == 0U || play_mode.value() > 4U || play_mode.value() == 0U ||
        loop_start.value() >= frame_count.value())
        return fail("NANR animation sequence metadata is invalid at animation " +
                    std::to_string(animation_index) + " offset " + std::to_string(sequence));
    const std::uint32_t animation_type = animation_type_word.value() & 0xffffU;
    const std::uint32_t cell_type = animation_type_word.value() >> 16U;
    if (animation_type > 2U || (cell_type != 1U && cell_type != 2U) ||
        first_frame_offset.value() % 8U != 0U)
        return fail("NANR animation type or frame offset is invalid");
    total_frames += frame_count.value();
    if (total_frames > (1U << 18U))
        return fail("NANR total frame count exceeds the limit at animation " +
                    std::to_string(animation_index));
    const std::size_t first_frame = first_frame_offset.value() / 8U;
    if (first_frame > header.frame_table_count ||
        frame_count.value() > header.frame_table_count - first_frame)
        return fail("NANR animation frame range exceeds the frame table");

    NanrAnimation animation{std::string(play_modes[play_mode.value()]), loop_start.value(), 0U, {}};
    animation.frames.reserve(frame_count.value());
    for (std::size_t frame_index = 0; frame_index < frame_count.value(); ++frame_index) {
        std::uint16_t duration = 0;
        auto frame =
            decode_nanr_frame(reader, header, animation_type, first_frame + frame_index, duration);
        if (!frame)
            return Result<NanrAnimation>::failure(frame.error());
        animation.total_duration += duration;
        animation.frames.push_back(std::move(frame).value());
    }
    if (animation.total_duration == 0U &&
        (animation.play_mode == "forward_loop" || animation.play_mode == "reverse_loop"))
        return fail("NANR looping animation cannot advance");
    return Result<NanrAnimation>::success(std::move(animation));
}

} // namespace

Result<NanrBank> decode_nanr(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto header = read_nanr_block_header(reader, bytes);
    if (!header)
        return malformed_animation(header.error().context);
    NanrBank bank;
    bank.animations.reserve(header.value().animation_count);
    std::uint64_t total_frames = 0;
    for (std::size_t animation_index = 0; animation_index < header.value().animation_count;
         ++animation_index) {
        auto animation =
            decode_nanr_animation(reader, header.value(), animation_index, total_frames);
        if (!animation)
            return malformed_animation(animation.error().context);
        bank.animations.push_back(std::move(animation).value());
    }
    return Result<NanrBank>::success(std::move(bank));
}

NanrSummary summarize_nanr(const NanrBank& decoded) {
    NanrSummary summary{static_cast<std::uint32_t>(decoded.animations.size()), 0U, 0U};
    for (const NanrAnimation& animation : decoded.animations) {
        summary.frame_count += animation.frames.size();
        summary.total_duration += animation.total_duration;
    }
    return summary;
}

} // namespace portemon::runtime::nitro::g2d
