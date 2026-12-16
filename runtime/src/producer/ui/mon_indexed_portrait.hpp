// Indexed front/back portrait plane decoding for the closed
// hgss.mon_indexed_portrait operation: the selector character member
// unscrambles into its two 80x80 indexed frames (the same mechanics
// hgss.mon_portrait_visual renders to RGBA) beside the decoded
// sixteen-color palette. Producer-only personalization consumers read
// indices and palette entries here; runtime pixels keep flowing
// through the RGBA/page path so both exports share one decode.
#pragma once

#include "runtime/src/error.hpp"

#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::mon_indexed_portrait {

struct PaletteEntry final {
    std::uint8_t r = 0;
    std::uint8_t g = 0;
    std::uint8_t b = 0;
    std::uint8_t a = 0;
};

struct Decoded final {
    std::vector<std::string> frames;
    std::vector<PaletteEntry> palette;
};

[[nodiscard]] Result<Decoded> decode_indexed_portrait(std::span<const std::byte> character_bytes,
                                                      std::span<const std::byte> palette_bytes);

} // namespace portemon::runtime::producer::mon_indexed_portrait
