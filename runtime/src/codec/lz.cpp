// Bounded Nintendo LZ10/LZ11 decompression.
#include "runtime/src/codec/lz.hpp"

#include "runtime/src/codec/endian.hpp"

#include <cstdint>
#include <string>
#include <utility>

namespace portemon::runtime::codec {
namespace {
Error lz_error(std::string detail) { return Error{ErrorCode::codec, std::move(detail)}; }
} // namespace

LzKind lz_kind(std::span<const std::byte> input) noexcept {
    if (input.size() < 5U) {
        return LzKind::none;
    }
    const std::uint32_t short_size = load_le_u32(input, 1U) & 0xffffffU;
    if (input[0] == std::byte{0x10}) {
        return short_size > 0U ? LzKind::lz10 : LzKind::none;
    }
    if (input[0] != std::byte{0x11}) {
        return LzKind::none;
    }
    if (short_size > 0U) {
        return LzKind::lz11;
    }
    return input.size() >= 9U && load_le_u32(input, 4U) > 0U ? LzKind::lz11 : LzKind::none;
}

Result<std::vector<std::byte>> decode_lz10(std::span<const std::byte> input) {
    if (input.size() < 4U || input[0] != std::byte{0x10})
        return Result<std::vector<std::byte>>::failure(
            lz_error("LZ10 payload lacks the 0x10 header"));

    const std::size_t output_size =
        std::to_integer<std::uint8_t>(input[1]) |
        (static_cast<std::size_t>(std::to_integer<std::uint8_t>(input[2])) << 8U) |
        (static_cast<std::size_t>(std::to_integer<std::uint8_t>(input[3])) << 16U);
    auto allocated =
        allocate_or_error([&output_size] { return std::vector<std::byte>(output_size); },
                          "could not allocate LZ10 output");
    if (!allocated)
        return Result<std::vector<std::byte>>::failure(allocated.error());
    auto output = std::move(allocated).value();
    std::size_t written = 0;
    std::size_t source = 4U;
    while (written < output_size) {
        if (source >= input.size())
            return Result<std::vector<std::byte>>::failure(
                lz_error("LZ10 stream ends in the middle of a token"));
        const std::uint8_t flags = std::to_integer<std::uint8_t>(input[source++]);
        for (unsigned bit = 0; bit < 8U && written < output_size; ++bit) {
            const bool compressed = (flags & (0x80U >> bit)) != 0U;
            if (!compressed) {
                if (source >= input.size())
                    return Result<std::vector<std::byte>>::failure(
                        lz_error("LZ10 stream ends in the middle of a token"));
                output[written++] = input[source++];
                continue;
            }
            if (input.size() - source < 2U)
                return Result<std::vector<std::byte>>::failure(
                    lz_error("LZ10 stream ends in the middle of a token"));
            const std::uint8_t first = std::to_integer<std::uint8_t>(input[source++]);
            const std::uint8_t second = std::to_integer<std::uint8_t>(input[source++]);
            const std::size_t length = static_cast<std::size_t>(first >> 4U) + 3U;
            const std::size_t displacement =
                ((static_cast<std::size_t>(first & 0x0fU) << 8U) | second) + 1U;
            if (displacement > written)
                return Result<std::vector<std::byte>>::failure(
                    lz_error("LZ10 match at output byte " + std::to_string(written) +
                             " reaches before the decoded start"));
            if (length > output_size - written)
                return Result<std::vector<std::byte>>::failure(
                    lz_error("LZ10 match at output byte " + std::to_string(written) +
                             " extends past the declared output size"));
            for (std::size_t count = 0; count < length; ++count)
                output[written] = output[written - displacement], ++written;
        }
    }
    return Result<std::vector<std::byte>>::success(std::move(output));
}

Result<std::vector<std::byte>> decode_lz11(std::span<const std::byte> input) {
    if (input.size() < 4U || input[0] != std::byte{0x11})
        return Result<std::vector<std::byte>>::failure(
            lz_error("LZ11 payload lacks the 0x11 header"));
    const auto source_has = [&input](std::size_t offset, std::size_t count) {
        return offset <= input.size() && count <= input.size() - offset;
    };
    std::uint32_t output_size =
        std::to_integer<std::uint8_t>(input[1]) |
        (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(input[2])) << 8U) |
        (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(input[3])) << 16U);
    std::size_t source = 4U;
    if (output_size == 0U) {
        if (!source_has(source, 4U))
            return Result<std::vector<std::byte>>::failure(
                lz_error("LZ11 extended size is truncated"));
        output_size =
            std::to_integer<std::uint32_t>(input[source]) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(input[source + 1U])) << 8U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(input[source + 2U])) << 16U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(input[source + 3U])) << 24U);
        if (output_size == 0U)
            return Result<std::vector<std::byte>>::failure(
                lz_error("LZ11 extended size is invalid"));
        source += 4U;
    }
    const std::size_t remaining = input.size() - source;
    if (output_size > static_cast<std::uint64_t>(remaining) * 16384U + 16U)
        return Result<std::vector<std::byte>>::failure(
            lz_error("LZ11 declared output size exceeds the encodable bound"));
    auto allocated =
        allocate_or_error([&output_size] { return std::vector<std::byte>(output_size); },
                          "could not allocate LZ11 output");
    if (!allocated)
        return Result<std::vector<std::byte>>::failure(allocated.error());
    auto output = std::move(allocated).value();
    std::size_t written = 0;
    while (written < output_size) {
        if (!source_has(source, 1U))
            return Result<std::vector<std::byte>>::failure(
                lz_error("LZ11 stream ends in the middle of a token"));
        const std::uint8_t flags = std::to_integer<std::uint8_t>(input[source++]);
        for (unsigned bit = 0; bit < 8U && written < output_size; ++bit) {
            if ((flags & (0x80U >> bit)) == 0U) {
                if (!source_has(source, 1U))
                    return Result<std::vector<std::byte>>::failure(
                        lz_error("LZ11 literal is truncated"));
                output[written++] = input[source++];
                continue;
            }
            if (!source_has(source, 2U))
                return Result<std::vector<std::byte>>::failure(lz_error("LZ11 match is truncated"));
            const std::uint8_t first = std::to_integer<std::uint8_t>(input[source]);
            const unsigned prefix = first >> 4U;
            std::size_t length = 0;
            std::size_t displacement = 0;
            if (prefix == 0U) {
                if (!source_has(source, 3U))
                    return Result<std::vector<std::byte>>::failure(
                        lz_error("LZ11 long match is truncated"));
                const std::uint8_t second = std::to_integer<std::uint8_t>(input[source + 1U]);
                const std::uint8_t third = std::to_integer<std::uint8_t>(input[source + 2U]);
                length = ((first & 15U) << 4U) + (second >> 4U) + 0x11U;
                displacement = ((second & 15U) << 8U) + third + 1U;
                source += 3U;
            } else if (prefix == 1U) {
                if (!source_has(source, 4U))
                    return Result<std::vector<std::byte>>::failure(
                        lz_error("LZ11 extended match is truncated"));
                const std::uint8_t second = std::to_integer<std::uint8_t>(input[source + 1U]);
                const std::uint8_t third = std::to_integer<std::uint8_t>(input[source + 2U]);
                const std::uint8_t fourth = std::to_integer<std::uint8_t>(input[source + 3U]);
                length = ((first & 15U) << 12U) + (static_cast<std::size_t>(second) << 4U) +
                         (third >> 4U) + 0x111U;
                displacement = ((third & 15U) << 8U) + fourth + 1U;
                source += 4U;
            } else {
                length = prefix + 1U;
                displacement =
                    ((first & 15U) << 8U) + std::to_integer<std::uint8_t>(input[source + 1U]) + 1U;
                source += 2U;
            }
            if (displacement > written || length > output_size - written)
                return Result<std::vector<std::byte>>::failure(
                    lz_error("LZ11 match is out of bounds"));
            for (std::size_t count = 0; count < length; ++count)
                output[written] = output[written - displacement], ++written;
        }
    }
    return Result<std::vector<std::byte>>::success(std::move(output));
}
} // namespace portemon::runtime::codec
