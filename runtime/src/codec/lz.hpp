// Bounded Nintendo LZ10/LZ11 decompression.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <span>
#include <vector>

namespace portemon::runtime::codec {
[[nodiscard]] Result<std::vector<std::byte>> decode_lz10(std::span<const std::byte> input);
// Strict LZ11: the stream must carry the 0x11 header (no passthrough).
[[nodiscard]] Result<std::vector<std::byte>> decode_lz11(std::span<const std::byte> input);

enum class LzKind : std::uint8_t { none, lz10, lz11 };

// The one envelope test for LZ10/LZ11 payloads: a 0x10/0x11 lead byte
// with a nonzero declared length (the u24 short form, or the u32
// extended form for LZ11), needing at least 5 bytes (9 for extended).
[[nodiscard]] LzKind lz_kind(std::span<const std::byte> input) noexcept;
} // namespace portemon::runtime::codec
