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
} // namespace portemon::runtime::codec
