// Checked Nintendo DS backwards-LZ overlay normalization.
#include "runtime/src/rom/overlay.hpp"

#include "runtime/src/codec/endian.hpp"

#include <algorithm>
#include <cstdint>
#include <limits>
#include <new>
#include <set>

namespace portemon::runtime::rom {
namespace {

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return codec::load_le_u32(bytes, offset);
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
    auto allocated =
        allocate_or_error([&output_length] { return std::vector<std::byte>(output_length); },
                          "could not allocate decompressed overlay");
    if (!allocated)
        return Result<std::vector<std::byte>>::failure(allocated.error());
    auto output = std::move(allocated).value();
    std::copy(packed.begin(), packed.begin() + static_cast<std::ptrdiff_t>(raw_prefix_length),
              output.begin());
    // One-past indices: source_end/output_end are exclusive ends, so
    // `header_length == packed_length == packed.size()` leaves
    // source_end == raw_prefix_length and the loop never runs instead
    // of wrapping to SIZE_MAX.
    std::size_t source_end = packed.size() - header_length;
    std::size_t output_end = output_length;
    while (source_end > raw_prefix_length && output_end > raw_prefix_length) {
        const unsigned flags = std::to_integer<unsigned>(packed[source_end - 1]);
        --source_end;
        unsigned mask = 0x80U;
        while (mask != 0 && output_end > raw_prefix_length) {
            if ((flags & mask) != 0) {
                if (source_end - raw_prefix_length < 2)
                    return malformed("truncated backwards-LZ match");
                const unsigned first = std::to_integer<unsigned>(packed[source_end - 1]);
                const unsigned second = std::to_integer<unsigned>(packed[source_end - 2]);
                source_end -= 2;
                const std::size_t length = (first >> 4U) + 3U;
                const std::size_t displacement = ((first & 0x0fU) << 8U) + second + 3U;
                for (std::size_t index = 0; index < length; ++index) {
                    const std::size_t written = output_length - output_end;
                    if (displacement > written)
                        return malformed("backwards-LZ match is out of bounds");
                    output[output_end - 1] = output[output_end - 1 + displacement];
                    --output_end;
                    if (output_end == raw_prefix_length)
                        break;
                }
            } else {
                if (source_end == raw_prefix_length)
                    return malformed("truncated backwards-LZ literal");
                output[output_end - 1] = packed[source_end - 1];
                --source_end;
                --output_end;
            }
            mask >>= 1U;
        }
    }
    if (output_end != raw_prefix_length)
        return malformed("backwards-LZ stream ended before the output was complete");
    return Result<std::vector<std::byte>>::success(std::move(output));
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
        entries.reserve(std::min(bytes.size() / 32, std::size_t{1024}));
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
    } catch (const std::length_error&) {
        return Result<std::vector<OverlayTableEntry>>::failure(
            Error{ErrorCode::allocation_failed, "could not allocate NDS overlay table"});
    }
    return Result<std::vector<OverlayTableEntry>>::success(std::move(entries));
}

} // namespace portemon::runtime::rom
