// Bounded raw-DEFLATE operations shared by assets and archive members.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <optional>
#include <span>
#include <vector>

namespace portemon::runtime::codec {
[[nodiscard]] Result<std::optional<std::vector<std::byte>>>
try_deflate_smaller(std::span<const std::byte> input, std::size_t stored_size);
[[nodiscard]] Result<std::vector<std::byte>> inflate_exact(std::span<const std::byte> input,
                                                           std::size_t expected_size);
// Inflates into caller-owned storage of exactly the declared size:
// the input must decode to precisely `output.size()` bytes with no
// trailing input, so callers avoid an intermediate vector copy.
[[nodiscard]] Result<std::monostate> inflate_into(std::span<const std::byte> input,
                                                  std::span<std::byte> output);
} // namespace portemon::runtime::codec
