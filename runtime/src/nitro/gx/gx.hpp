// Semantic display-list projection for the Nitro geometry engine.
#pragma once

#include "runtime/src/error.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::nitro::gx {

struct Vertex final {
    std::array<float, 3> position;
    std::array<float, 2> texture_coordinate;
    std::array<float, 3> normal;
    std::array<std::uint8_t, 4> color;
    std::uint8_t color_source;
    bool color_source_explicit;
};

struct Geometry final {
    std::vector<Vertex> vertices;
    std::vector<std::uint32_t> indices;
    std::array<float, 6> bounds;
};

struct DynamicSegment final {
    std::optional<std::uint8_t> restore_slot;
    Geometry geometry;
    std::vector<std::optional<std::uint8_t>> straddle_sources;
};

struct DecodedTexturePixels final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<std::uint8_t> rgba;
    bool has_zero_alpha = false;
    bool has_partial_alpha = false;
    bool has_opaque_alpha = false;
};

// Row-major straight-alpha RGBA8 decode of one Nitro texture image in
// the shared texel/palette layout for the indexed and direct-color
// formats the particle compiler stages; the compressed format needs
// index data the SPL texture blocks do not carry and fails here.
[[nodiscard]] Result<DecodedTexturePixels>
decode_texture_pixels(std::uint8_t format, std::uint32_t width, std::uint32_t height,
                      std::span<const std::byte> texels, std::span<const std::byte> palette,
                      bool color0_transparent);

// Expands one BGR555 colour word to 8-bit channels.
[[nodiscard]] std::array<std::uint8_t, 3> rgb555_to_rgb888(std::uint16_t word);

[[nodiscard]] Result<Geometry> decode_display_list(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<DynamicSegment>>
decode_dynamic_display_list(std::span<const std::byte> source);

} // namespace portemon::runtime::nitro::gx
