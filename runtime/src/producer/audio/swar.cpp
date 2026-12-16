// Bounded SWAR member and PCM16LE decoding, following the current Lua Swar/Swav owners.
#include "runtime/src/producer/audio/swar.hpp"

#include <algorithm>
#include <array>
#include <limits>
#include <utility>

namespace portemon::runtime::producer::audio {
namespace {

Result<SwarSample> invalid(std::string message) {
    return Result<SwarSample>::failure(Error{ErrorCode::invalid_input, std::move(message)});
}

bool read_u8(std::span<const std::byte> bytes, std::size_t offset, std::uint8_t& value) {
    if (offset >= bytes.size())
        return false;
    value = std::to_integer<std::uint8_t>(bytes[offset]);
    return true;
}

bool read_u16(std::span<const std::byte> bytes, std::size_t offset, std::uint16_t& value) {
    std::uint8_t low = 0;
    std::uint8_t high = 0;
    if (!read_u8(bytes, offset, low) || !read_u8(bytes, offset + 1U, high))
        return false;
    value = static_cast<std::uint16_t>(low | (static_cast<std::uint16_t>(high) << 8U));
    return true;
}

bool read_u32(std::span<const std::byte> bytes, std::size_t offset, std::uint32_t& value) {
    std::uint16_t low = 0;
    std::uint16_t high = 0;
    if (!read_u16(bytes, offset, low) || !read_u16(bytes, offset + 2U, high))
        return false;
    value = static_cast<std::uint32_t>(low) | (static_cast<std::uint32_t>(high) << 16U);
    return true;
}

void append_i16(std::vector<std::byte>& output, std::int32_t sample) {
    const auto word = static_cast<std::uint16_t>(sample);
    output.push_back(static_cast<std::byte>(word & 0xffU));
    output.push_back(static_cast<std::byte>(word >> 8U));
}

constexpr std::array<std::int32_t, 89> step_table{
    7,     8,     9,     10,    11,    12,    13,    14,    16,    17,    19,    21,    23,
    25,    28,    31,    34,    37,    41,    45,    50,    55,    60,    66,    73,    80,
    88,    97,    107,   118,   130,   143,   157,   173,   190,   209,   230,   253,   279,
    307,   337,   371,   408,   449,   494,   544,   598,   658,   724,   796,   876,   963,
    1060,  1166,  1282,  1411,  1552,  1707,  1878,  2066,  2272,  2499,  2749,  3024,  3327,
    3660,  4026,  4428,  4871,  5358,  5894,  6484,  7132,  7845,  8630,  9493,  10442, 11487,
    12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
};
constexpr std::array<std::int32_t, 8> index_table{-1, -1, -1, -1, 2, 4, 6, 8};

} // namespace

Result<SwarSample> decode_swar_sample(std::span<const std::byte> bytes, std::uint32_t member_id) {
    if (bytes.size() < 0x3cU)
        return invalid("SWAR is shorter than its member table header");
    std::uint32_t count = 0;
    if (!read_u32(bytes, 0x38U, count) || count > (bytes.size() - 0x3cU) / 4U)
        return invalid("SWAR member offset table is out of bounds");
    if (member_id >= count)
        return invalid("SWAR member ID is outside the archive");

    std::uint32_t offset32 = 0;
    if (!read_u32(bytes, 0x3cU + static_cast<std::size_t>(member_id) * 4U, offset32))
        return invalid("SWAR member offset is truncated");
    const std::size_t offset = offset32;
    const std::size_t table_end = 0x3cU + static_cast<std::size_t>(count) * 4U;
    std::size_t next = bytes.size();
    if (member_id + 1U < count) {
        std::uint32_t next32 = 0;
        if (!read_u32(bytes, 0x40U + static_cast<std::size_t>(member_id) * 4U, next32))
            return invalid("SWAR next member offset is truncated");
        next = next32;
    }
    if (offset < table_end || offset > bytes.size() || bytes.size() - offset < 12U ||
        next < offset || next > bytes.size())
        return invalid("SWAR member range is outside the archive");

    const auto member = bytes.subspan(offset, next - offset);
    std::uint8_t format = 0;
    std::uint8_t loop_flag = 0;
    std::uint16_t sample_rate = 0;
    std::uint16_t timer = 0;
    std::uint16_t loop_offset = 0;
    std::uint32_t length = 0;
    if (!read_u8(member, 0U, format) || !read_u8(member, 1U, loop_flag) ||
        !read_u16(member, 2U, sample_rate) || !read_u16(member, 4U, timer) ||
        !read_u16(member, 6U, loop_offset) || !read_u32(member, 8U, length))
        return invalid("SWAV member parameter header is truncated");
    if (format > 2U)
        return invalid("SWAV sample format is unsupported");
    const std::uint64_t source_words = static_cast<std::uint64_t>(loop_offset) + length;
    if (source_words > (std::numeric_limits<std::size_t>::max() - 12U) / 4U ||
        member.size() != 12U + static_cast<std::size_t>(source_words) * 4U)
        return invalid("SWAV member size disagrees with its loop offset and length");

    std::uint64_t frames64 = 0;
    std::int64_t loop_start = 0;
    if (format == 0U) {
        frames64 = source_words * 4U;
        loop_start = static_cast<std::int64_t>(loop_offset) * 4;
    } else if (format == 1U) {
        frames64 = source_words * 2U;
        loop_start = static_cast<std::int64_t>(loop_offset) * 2;
    } else {
        if (source_words == 0U)
            return invalid("SWAV ADPCM frame count is empty");
        frames64 = source_words * 8U - 8U;
        loop_start = (static_cast<std::int64_t>(loop_offset) - 1) * 8;
    }
    if (frames64 == 0U || frames64 > std::numeric_limits<std::uint32_t>::max())
        return invalid("SWAV frame count is outside the supported range");
    const auto frames = static_cast<std::uint32_t>(frames64);
    const bool loop_enabled = loop_flag != 0U;
    std::uint32_t loop_begin = 0;
    if (loop_enabled && loop_start >= 0)
        loop_begin = static_cast<std::uint32_t>(loop_start);
    if (loop_begin >= frames)
        return invalid("SWAV loop window is outside the sample");

    SwarSample result{sample_rate, timer, frames, loop_enabled, loop_begin, frames, {}};
    result.pcm16le.reserve(static_cast<std::size_t>(frames) * 2U);
    if (format == 0U) {
        for (std::size_t index = 0; index < frames; ++index) {
            std::uint8_t raw = 0;
            if (!read_u8(member, 12U + index, raw))
                return invalid("SWAV PCM8 payload is truncated");
            const std::int32_t signed_sample = raw >= 0x80U ? static_cast<std::int32_t>(raw) - 0x100
                                                            : static_cast<std::int32_t>(raw);
            const std::int32_t sample = signed_sample * 256;
            append_i16(result.pcm16le, sample);
        }
    } else if (format == 1U) {
        for (std::size_t index = 0; index < frames; ++index) {
            std::uint16_t raw = 0;
            if (!read_u16(member, 12U + index * 2U, raw))
                return invalid("SWAV PCM16 payload is truncated");
            const std::int32_t sample = raw >= 0x8000U ? static_cast<std::int32_t>(raw) - 0x10000
                                                       : static_cast<std::int32_t>(raw);
            append_i16(result.pcm16le, sample);
        }
    } else {
        std::uint16_t predictor_word = 0;
        std::uint8_t index = 0;
        if (!read_u16(member, 12U, predictor_word) || !read_u8(member, 14U, index))
            return invalid("SWAV ADPCM predictor header is truncated");
        std::int32_t predictor = predictor_word >= 0x8000U
                                     ? static_cast<std::int32_t>(predictor_word) - 0x10000
                                     : static_cast<std::int32_t>(predictor_word);
        index = std::min<std::uint8_t>(index, 88U);
        for (std::uint32_t frame = 0; frame < frames; ++frame) {
            std::uint8_t packed = 0;
            if (!read_u8(member, 16U + frame / 2U, packed))
                return invalid("SWAV ADPCM payload is truncated");
            const std::uint8_t nibble = frame % 2U == 0U ? packed & 0x0fU : packed >> 4U;
            const std::int32_t step = step_table[index];
            std::int32_t difference = step / 8;
            if ((nibble & 1U) != 0U)
                difference += step / 4;
            if ((nibble & 2U) != 0U)
                difference += step / 2;
            if ((nibble & 4U) != 0U)
                difference += step;
            predictor += (nibble & 8U) != 0U ? -difference : difference;
            predictor = std::clamp(predictor, -0x7fff, 0x7fff);
            const std::int32_t index_delta = index_table[nibble & 7U];
            index = static_cast<std::uint8_t>(
                std::clamp(static_cast<std::int32_t>(index) + index_delta, 0, 88));
            append_i16(result.pcm16le, predictor);
        }
    }
    return Result<SwarSample>::success(std::move(result));
}

} // namespace portemon::runtime::producer::audio
