// Raster compose/metrics/pack operation inputs.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

enum class Lz10Mode : std::uint8_t {
    none,
    strict,
    auto_detect,
};

struct G2dSourceReference final {
    std::string path;
    std::optional<std::uint32_t> member_id;
    Lz10Mode lz10_mode = Lz10Mode::none;
};

// One source-backed raster input: literal bytes or one ROM reference,
// exactly one of the two (mirrors the G2D screen source shape).
struct RasterSourceInput final {
    storage::ImmutableBuffer bytes;
    std::optional<G2dSourceReference> rom_source;
};

// Committed-dependency reference carried by value; converted to the typed
// AssetRef at admission/execution (see job.hpp).
struct RasterAssetRef final {
    std::string family;
    std::string selector;
    std::string path;
    friend bool operator==(const RasterAssetRef&, const RasterAssetRef&) = default;
};

struct RasterCrop final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterCrop&, const RasterCrop&) = default;
};

struct RasterOffset final {
    std::int32_t x = 0;
    std::int32_t y = 0;
    friend bool operator==(const RasterOffset&, const RasterOffset&) = default;
};

// One ordered palette bank copy for raster screen/animation layers:
// whole destination bank receives the source bank of the base palette
// snapshot (or of the layer's alternate palette when from_alternate).
struct G2dScreenEdit final {
    std::uint32_t index = 0;
    std::optional<std::uint32_t> tile;
    std::optional<std::uint32_t> palette;
    std::optional<bool> flip_h;
    std::optional<bool> flip_v;
    std::optional<std::uint32_t> source_index;
    std::optional<std::uint32_t> add_offset = std::nullopt;
    friend bool operator==(const G2dScreenEdit&, const G2dScreenEdit&) = default;
};

struct PaletteBankCopy final {
    std::uint32_t dest_bank = 0;
    std::uint32_t source_bank = 0;
    bool from_alternate = false;
    friend bool operator==(const PaletteBankCopy&, const PaletteBankCopy&) = default;
};

// One ordered partial palette load for the screen operation: entries
// copied from the decoded palette snapshot (see g2d::PaletteLoad).
struct G2dPaletteLoad final {
    std::uint32_t source_color = 0;
    std::uint32_t color_count = 0;
    std::uint32_t dest_color = 0;
    bool from_alternate = false;
    friend bool operator==(const G2dPaletteLoad&, const G2dPaletteLoad&) = default;
};

struct RasterScreenLayer final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput screen;
    bool transparent_zero = true;
    bool backdrop = false;
    std::optional<std::uint8_t> palette_bank;
    std::vector<G2dScreenEdit> edits;
    std::vector<PaletteBankCopy> palette_copies;
};

struct RasterCellLayer final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput cell;
    std::uint32_t cell_id = 0;
    std::optional<std::uint8_t> palette_bank;
};

// One rendered animation frame as a raster layer: the frame's cell is
// resolved by the native sequence/frame selection, so recipes never name
// opaque cell ids. state_palette feeds from_alternate palette copies.
struct RasterAnimationLayer final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput cell;
    RasterSourceInput animation;
    std::uint32_t sequence_id = 0;
    std::uint32_t frame_id = 0;
    std::optional<std::uint8_t> palette_override;
    std::optional<std::uint32_t> mapping;
    RasterSourceInput state_palette;
    std::vector<PaletteBankCopy> palette_copies;
};

struct RasterTilesLayer final {
    RasterSourceInput character;
    RasterSourceInput palette;
    std::uint32_t first_tile = 0;
    std::uint32_t columns = 0;
    std::uint32_t rows = 0;
    std::uint32_t palette_bank = 0;
};

struct RasterSolidLayer final {
    RasterSourceInput palette;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t bank = 0;
    std::uint32_t index = 0;
};

// Exactly one input form is populated; crop/offset/composition describe
// placement for raster.compose (metrics images carry no placement).
// Chroma key applied to a rendered layer before placement: either a
// palette-entry color (pixels equal to it turn transparent) or the
// color sampled at one point of the rendered (post-crop) image
// (sample_x -1 reads the last column).
struct RasterKeyColor final {
    RasterSourceInput palette;
    std::uint32_t bank = 0;
    std::uint32_t index = 0;
};

struct RasterKey final {
    std::optional<RasterKeyColor> palette_color;
    std::int32_t sample_x = 0;
    std::int32_t sample_y = 0;
    bool from_sample = false;
};
struct RasterStamp final {
    std::vector<std::string> rows;
    RasterCrop interior;
    RasterKeyColor fill;
    std::array<RasterKeyColor, 3> bevels;
};
struct RasterFlatten final {
    std::uint32_t inset_left = 0;
    std::uint32_t inset_top = 0;
    std::uint32_t inset_right = 0;
    std::uint32_t inset_bottom = 0;
    std::uint32_t sample_x = 0;
    // -1 reads the middle row of the rendered image.
    std::int32_t sample_y = -1;
    friend bool operator==(const RasterFlatten&, const RasterFlatten&) = default;
};
// Crop this layer to the footprint of one frame of a committed
// animation dependency (its result frame dimensions), at the crop
// origin. Mutually exclusive with an explicit crop.
struct RasterCropToFrame final {
    RasterAssetRef asset;
    std::uint32_t frame_id = 0;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    friend bool operator==(const RasterCropToFrame&, const RasterCropToFrame&) = default;
};
struct RasterInkLayer final {
    std::vector<std::string> rows;
    raster::Color ink;
    raster::Color shadow;
    bool trim = false;
    friend bool operator==(const RasterInkLayer&, const RasterInkLayer&) = default;
};

struct RasterLayer final {
    std::optional<RasterAssetRef> asset_ref;
    std::optional<RasterScreenLayer> screen;
    std::optional<RasterCellLayer> cell;
    std::optional<RasterTilesLayer> tiles;
    std::optional<RasterSolidLayer> solid;
    std::optional<RasterAnimationLayer> animation;
    std::optional<RasterInkLayer> ink;
    std::optional<RasterCrop> crop;
    std::optional<RasterCropToFrame> crop_to;
    std::optional<RasterKey> key;
    std::optional<RasterStamp> stamp;
    std::optional<RasterFlatten> flatten;
    std::optional<RasterOffset> offset;
    raster::Composition composition = raster::Composition::alpha_over;
    // Weighted-blend coefficients; meaningful only with Composition::weighted.
    std::uint32_t blend_a = 0;
    std::uint32_t blend_b = 0;
    std::uint32_t blend_divisor = 0;
    // When set, placement sums the layer offset with the rendered frame's
    // intrinsic origin instead of replacing it.
    bool with_origin = false;
};

// Indexed-screen effects over a base/overlay screen pair sharing one
// 4bpp character set and palette view: per-entry highlight frame sets
// (changed pixels are the overlay users of a palette entry, blended to
// white per level over the base) plus binary touch masks (overlay
// pixels whose character index equals the reject index). Frame files
// are named directory + position + separator + level + suffix.
struct RasterHighlightControl final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterHighlightControl&, const RasterHighlightControl&) = default;
};

struct RasterIndexedHighlightsOperation final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput base_screen;
    RasterSourceInput overlay_screen;
    std::vector<PaletteBankCopy> palette_copies;
    std::uint32_t entry_base = 0;
    std::uint32_t entry_count = 0;
    std::uint32_t level_max = 0;
    std::uint32_t blend_ev_a = 0;
    std::uint32_t blend_ev_b = 0;
    std::uint32_t blend_divisor = 0;
    std::uint32_t touch_reject_index = 0;
    std::vector<RasterHighlightControl> controls;
    std::string frames_directory;
    std::string frames_separator;
    std::string frames_suffix;
    std::uint8_t frames_min_digits = 0;
    std::uint32_t frames_id_base = 0;
};

struct RasterComposeOperation final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<RasterLayer> layers;
    FileOutput output;
};

struct RasterMetricsOperation final {
    std::vector<RasterLayer> images;
    bool opaque_bounds = false;
    bool bottom_edge_colors = false;
};

// Ordered atlas packing: render each layer image and pack them left to
// right, wrapping at the canvas width (see raster::pack).
struct RasterPackOperation final {
    std::uint32_t width = 0;
    std::vector<RasterLayer> images;
    FileOutput output;
};

// Tile-aligned selected region of a screen, in tiles.
struct RasterComposeResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterComposeResult&, const RasterComposeResult&) = default;
};

struct RasterImageSize final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterImageSize&, const RasterImageSize&) = default;
};

struct RasterPackFrameResult final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterPackFrameResult&, const RasterPackFrameResult&) = default;
};

struct RasterPackResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<RasterPackFrameResult> frames;
    friend bool operator==(const RasterPackResult&, const RasterPackResult&) = default;
};

struct RasterMetricsResult final {
    std::vector<RasterImageSize> image_sizes;
    std::optional<raster::Rect> opaque_bounds;
    std::vector<raster::Color> bottom_edge_colors;
    friend bool operator==(const RasterMetricsResult&, const RasterMetricsResult&) = default;
};
struct RasterHighlightFrameResult final {
    std::string path;
    std::uint32_t position = 0;
    std::uint32_t level = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const RasterHighlightFrameResult&,
                           const RasterHighlightFrameResult&) = default;
};

struct RasterHighlightSetResult final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<RasterHighlightFrameResult> frames;
    friend bool operator==(const RasterHighlightSetResult&,
                           const RasterHighlightSetResult&) = default;
};

struct RasterHitMaskResult final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::vector<std::string> rows;
    friend bool operator==(const RasterHitMaskResult&, const RasterHitMaskResult&) = default;
};

struct RasterIndexedHighlightsResult final {
    std::vector<RasterHighlightSetResult> highlights;
    std::vector<RasterHitMaskResult> hit_masks;
    friend bool operator==(const RasterIndexedHighlightsResult&,
                           const RasterIndexedHighlightsResult&) = default;
};

} // namespace portemon::runtime::producer
