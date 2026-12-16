// Checked Nintendo DS backwards-LZ overlay normalization.
#include "runtime/src/rom/overlay.hpp"

#include <algorithm>
#include <cstdint>
#include <limits>
#include <new>
#include <set>

namespace portemon::runtime::rom {
namespace {

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 3])) << 24U);
}

Result<std::vector<std::byte>> malformed(const char* context) {
    return Result<std::vector<std::byte>>::failure(Error{ErrorCode::codec, context});
}

} // namespace

Result<std::vector<std::byte>> decode_backwards_overlay(std::span<const std::byte> packed,
                                                        std::size_t expected_size) {
    if (packed.size() < 8)
        return malformed("compressed overlay is shorter than its footer");
    const std::uint32_t header = read_u32(packed, packed.size() - 8);
    const std::size_t packed_length = header & 0x00ffffffU;
    const std::size_t header_length = header >> 24U;
    const std::size_t added_length = read_u32(packed, packed.size() - 4);
    if (header_length < 8 || packed_length > packed.size() || packed_length < header_length)
        return malformed("invalid backwards-LZ footer");
    if (added_length > std::numeric_limits<std::size_t>::max() - packed.size())
        return malformed("decompressed overlay size overflows");
    const std::size_t output_length = packed.size() + added_length;
    if (output_length != expected_size)
        return malformed("decompressed overlay size does not match its RAM size");

    const std::size_t raw_prefix_length = packed.size() - packed_length;
    try {
        std::vector<std::byte> output(output_length);
        std::copy(packed.begin(), packed.begin() + static_cast<std::ptrdiff_t>(raw_prefix_length),
                  output.begin());
        std::size_t source_offset = packed.size() - header_length - 1;
        std::size_t output_offset = output_length - 1;
        bool output_complete = false;
        bool source_exhausted = false;
        while (source_offset >= raw_prefix_length && !source_exhausted && !output_complete) {
            const unsigned flags = std::to_integer<unsigned>(packed[source_offset]);
            if (source_offset == raw_prefix_length)
                source_exhausted = true;
            else
                --source_offset;
            unsigned mask = 0x80U;
            while (mask != 0 && !output_complete) {
                if ((flags & mask) != 0) {
                    if (source_exhausted || source_offset < raw_prefix_length + 1)
                        return malformed("truncated backwards-LZ match");
                    const unsigned first = std::to_integer<unsigned>(packed[source_offset]);
                    const unsigned second = std::to_integer<unsigned>(packed[source_offset - 1]);
                    if (source_offset <= raw_prefix_length + 1)
                        source_exhausted = true;
                    else
                        source_offset -= 2;
                    const std::size_t length = (first >> 4U) + 3U;
                    const std::size_t displacement = ((first & 0x0fU) << 8U) + second + 3U;
                    for (std::size_t index = 0; index < length; ++index) {
                        if (displacement > output_length - 1 - output_offset)
                            return malformed("backwards-LZ match is out of bounds");
                        const std::size_t copy_offset = output_offset + displacement;
                        if (copy_offset >= output_length ||
                            (copy_offset >= raw_prefix_length && copy_offset <= output_offset))
                            return malformed("backwards-LZ match is out of bounds");
                        output[output_offset] = output[copy_offset];
                        if (output_offset == raw_prefix_length) {
                            output_complete = true;
                            break;
                        }
                        --output_offset;
                    }
                } else {
                    if (source_exhausted || source_offset < raw_prefix_length)
                        return malformed("truncated backwards-LZ literal");
                    output[output_offset] = packed[source_offset];
                    if (source_offset == raw_prefix_length)
                        source_exhausted = true;
                    else
                        --source_offset;
                    if (output_offset == raw_prefix_length)
                        output_complete = true;
                    else
                        --output_offset;
                }
                mask >>= 1U;
            }
        }
        if (!output_complete)
            return malformed("backwards-LZ stream ended before the output was complete");
        return Result<std::vector<std::byte>>::success(std::move(output));
    } catch (const std::bad_alloc&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate decompressed overlay"});
    }
}

Result<std::vector<OverlayTableEntry>> parse_overlay_table(std::span<const std::byte> bytes,
                                                           std::size_t fat_count) {
    if (bytes.size() % 32 != 0)
        return Result<std::vector<OverlayTableEntry>>::failure(
            Error{ErrorCode::codec, "NDS overlay table size is not a multiple of 32"});
    std::set<std::uint32_t> overlay_ids;
    std::set<std::uint32_t> file_ids;
    std::vector<OverlayTableEntry> entries;
    try {
        entries.reserve(bytes.size() / 32);
        for (std::size_t offset = 0; offset < bytes.size(); offset += 32) {
            const std::uint32_t overlay_id = read_u32(bytes, offset);
            const std::uint32_t file_id = read_u32(bytes, offset + 24);
            const std::uint32_t flags = read_u32(bytes, offset + 28);
            if (file_id >= fat_count)
                return Result<std::vector<OverlayTableEntry>>::failure(
                    Error{ErrorCode::codec, "NDS overlay references a file outside the FAT"});
            if (!overlay_ids.insert(overlay_id).second || !file_ids.insert(file_id).second)
                return Result<std::vector<OverlayTableEntry>>::failure(
                    Error{ErrorCode::codec, "NDS overlay table contains duplicate identity"});
            entries.push_back(
                OverlayTableEntry{overlay_id, read_u32(bytes, offset + 4),
                                  read_u32(bytes, offset + 8), read_u32(bytes, offset + 12),
                                  read_u32(bytes, offset + 16), read_u32(bytes, offset + 20),
                                  file_id, flags, flags & 0x00ffffffU, ((flags >> 24U) & 1U) != 0});
        }
    } catch (const std::bad_alloc&) {
        return Result<std::vector<OverlayTableEntry>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate NDS overlay table"});
    }
    return Result<std::vector<OverlayTableEntry>>::success(std::move(entries));
}

} // namespace portemon::runtime::rom
