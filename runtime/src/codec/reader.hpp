// Borrowed, bounds-checked reads for native binary format decoders.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>

namespace portemon::runtime::codec {

class Reader final {
  public:
    explicit Reader(std::span<const std::byte> bytes) noexcept;

    [[nodiscard]] Result<std::uint8_t> u8(std::size_t offset) const;
    [[nodiscard]] Result<std::uint16_t> u16le(std::size_t offset) const;
    [[nodiscard]] Result<std::uint32_t> u32le(std::size_t offset) const;
    [[nodiscard]] Result<std::span<const std::byte>> bytes(std::size_t offset,
                                                           std::size_t size) const;
    [[nodiscard]] Result<std::string> ascii(std::size_t offset, std::size_t size) const;

  private:
    std::span<const std::byte> bytes_;
};

} // namespace portemon::runtime::codec
