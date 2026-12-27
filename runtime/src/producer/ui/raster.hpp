// Shared RGBA raster primitives for producer composition: canonical G4IM
// coding, checked crops, canvas composition with the RgbaImage blend
// rounding, and the opaque-bounds/bottom-edge metrics the mart compiler
// derives from rendered screens. Pure pixel work; no source or store reads.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <vector>

namespace portemon::runtime::producer::raster {

struct Image final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<std::uint8_t> pixels;
};

struct Rect final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const Rect&, const Rect&) = default;
};

struct Color final {
    std::uint8_t r = 0;
    std::uint8_t g = 0;
    std::uint8_t b = 0;
    friend bool operator==(const Color&, const Color&) = default;
};

enum class Composition : std::uint8_t { replace, alpha_over, weighted };

struct PlacedLayer final {
    Image image;
    std::int32_t offset_x = 0;
    std::int32_t offset_y = 0;
    Composition composition = Composition::alpha_over;
    // Saturating weighted blend coefficients for Composition::weighted:
    // channel = min(255, (source * blend_a + destination * blend_b) / blend_divisor).
    std::uint32_t blend_a = 0;
    std::uint32_t blend_b = 0;
    std::uint32_t blend_divisor = 0;
};

[[nodiscard]] Result<Image> make_image(std::uint32_t width, std::uint32_t height);
[[nodiscard]] Result<Image> decode_g4im(std::span<const std::byte> bytes);
[[nodiscard]] Result<std::string> encode_g4im(const Image& image);
[[nodiscard]] Result<Image> crop(const Image& image, const Rect& rect);
[[nodiscard]] Result<Image> compose(std::uint32_t width, std::uint32_t height,
                                    std::span<const PlacedLayer> layers);

// Largest width or height of any raster image or packed atlas.
inline constexpr std::uint32_t k_max_side = 16384U;

struct PackedImage final {
    Image image;
    std::vector<Rect> frames;
};

// Packs images left to right onto a transparent canvas of the given
// width, wrapping to a new row (as tall as its tallest image) whenever
// the next image would cross the width. Pixels copy wholesale;
// returned rects are in input order. Width zero packs one tight row:
// the canvas width is the images' summed width and the height their
// maximum height.
[[nodiscard]] Result<PackedImage> pack(std::uint32_t width, std::span<const Image> images);

// Clears the alpha of every pixel whose RGB equals the key color,
// preserving RGB (the oracle's chroma-key semantics).
void key_out(Image& image, const Color& color);

// Interior flattening: fills the rectangle inset by the given margins
// with the color sampled at (sample_x, sample_y) (sample_y -1 reads the
// middle row), opaque. Margins are left/top/right/bottom insets.
// Invalid arguments fail instead of silently publishing the
// un-flattened image.
[[nodiscard]] Result<std::monostate>
flatten_interior(Image& image, std::uint32_t inset_left, std::uint32_t inset_top,
                 std::uint32_t inset_right, std::uint32_t inset_bottom, std::uint32_t sample_x,
                 std::int32_t sample_y);

// Stamps a one-bit ink mark (rows of '#' ink) into a cleared interior
// rectangle: the interior takes the fill color, then the mark's tight
// bounds are centered inside it with row-band bevel colors (the mark's
// rows split into thirds by the recipe's three bevel entries).
[[nodiscard]] Result<std::monostate> stamp_ink(Image& image, std::span<const std::string> rows,
                                               const Rect& interior, const Color& fill,
                                               std::span<const Color> bevels);

// Renders an outline key from one-bit ink rows: ink pixels take the ink
// color, border-connected exterior stays transparent, enclosed holes
// are transparent, and a one-pixel down-right shadow lands wherever it
// does not cover ink. Fails when the ink carries no enclosed hole.
// When trim is set, the result crops to the opaque bounds plus one
// transparent margin pixel on every side (clamped to the source).
[[nodiscard]] Result<Image> render_ink_key(std::span<const std::string> rows, const Color& ink,
                                           const Color& shadow, bool trim);
[[nodiscard]] Result<std::optional<Rect>> opaque_bounds(const Image& image);
[[nodiscard]] Result<Rect> union_opaque_bounds(std::span<const Image> images);
[[nodiscard]] Result<Color> bottom_edge_color(const Image& image);

} // namespace portemon::runtime::producer::raster
