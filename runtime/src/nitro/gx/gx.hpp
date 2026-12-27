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
    std::array<double, 3> position;
    std::array<double, 2> texture_coordinate;
    std::array<double, 3> normal;
    std::array<std::uint8_t, 4> color;
    std::uint8_t color_source;
};

struct Geometry final {
    std::vector<Vertex> vertices;
    std::vector<std::uint32_t> indices;
    std::array<double, 6> bounds;
};

// The geometry engine's persistent colour and normal registers. A
// display list that issues no COLOR or NORMAL before a vertex draws
// with the state the previous list (or the material) left behind.
struct EngineState final {
    std::array<std::uint8_t, 3> color{255, 255, 255};
    std::array<double, 3> normal{0.0, 1.0, 0.0};
    // 0 literal colour, 1 normal-lit, 2 field diffuse; absent until a
    // COLOR or NORMAL command or a seeding material resolves it.
    std::optional<std::uint8_t> color_source;
};

using Matrix = std::array<double, 16>;

// What a display list inherits before its first command: the engine
// registers and the matrix its vertices are transformed by (the SBC draw
// matrix of a static draw, identity otherwise).
struct DecodeStart final {
    EngineState state;
    Matrix matrix{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
};

struct DecodedList final {
    Geometry geometry;
    EngineState final_state;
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

struct DecodedDynamicList final {
    std::vector<DynamicSegment> segments;
    EngineState final_state;
};

// Every emitted vertex needs a resolved colour source: a list that draws
// before COLOR/NORMAL under a start state without one fails.
[[nodiscard]] Result<DecodedList> decode_display_list(std::span<const std::byte> source,
                                                      const DecodeStart& start);
[[nodiscard]] Result<DecodedDynamicList>
decode_dynamic_display_list(std::span<const std::byte> source, const DecodeStart& start);

} // namespace portemon::runtime::nitro::gx
