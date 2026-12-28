// Shared G2D screen rasterization for producer operations.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstddef>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::storage {
class ByteAccounting;
}

namespace portemon::runtime::producer::g2d {

struct AnimationFrame final {
    std::uint16_t cell;
    std::uint16_t duration;
    std::string element;
    std::int32_t translate_x;
    std::int32_t translate_y;
    double scale_x;
    double scale_y;
    double rotation;
    // First UAAT user-attribute channel for the frame, 0 when the
    // animation bank carries no UAAT extension.
    std::uint32_t user_attr = 0;
};

struct AnimationSequence final {
    std::vector<AnimationFrame> frames;
    std::string play_mode;
    std::uint16_t loop_start_frame_idx;
    std::uint16_t animation_type;
    std::uint16_t cell_type;
};

struct CellObject final {
    std::int32_t x;
    std::int32_t y;
    std::uint16_t tile;
    std::uint8_t palette;
    std::uint16_t width;
    std::uint16_t height;
    bool flip_h;
    bool flip_v;
    std::uint8_t shape;
    std::uint8_t size;
    std::uint8_t priority;
    std::uint8_t mode;
    bool affine;
    bool disabled;
    bool mosaic;
    bool color_256;
};

struct Cell final {
    std::vector<CellObject> objects;
};

struct CellBank final {
    std::vector<Cell> cells;
    std::uint32_t mapping;
};

struct SpriteImage final {
    storage::ImmutableBuffer image;
    std::int32_t offset_x;
    std::int32_t offset_y;
};

struct RenderedAnimationFrame final {
    SpriteImage sprite;
    std::uint16_t duration;
    std::string play_mode;
    std::uint16_t loop_start_frame_idx;
};

// Ordered palette bank copies applied to a decoded palette before
// rendering: destination banks receive whole banks copied from the base
// palette snapshot (or the alternate palette when from_alternate is set),
// in order, so later copies win over earlier ones.
struct PaletteBankCopy final {
    std::uint32_t dest_bank = 0;
    std::uint32_t source_bank = 0;
    bool from_alternate = false;
    friend bool operator==(const PaletteBankCopy&, const PaletteBankCopy&) = default;
};

struct PaletteColor final {
    std::uint8_t r;
    std::uint8_t g;
    std::uint8_t b;
    std::uint8_t a;
    friend bool operator==(const PaletteColor&, const PaletteColor&) = default;
};

struct PaletteEntryOverride final {
    std::uint32_t index = 0;
    PaletteColor color{0, 0, 0, 255};
    friend bool operator==(const PaletteEntryOverride&, const PaletteEntryOverride&) = default;
};

// One ordered partial palette load: `color_count` entries copied from the
// decoded palette snapshot at `source_color` into the destination at
// `dest_color` (the retail GXLoadPal partial-load replay).
struct PaletteLoad final {
    std::uint32_t source_color = 0;
    std::uint32_t color_count = 0;
    std::uint32_t dest_color = 0;
    // When true, source colors read from the alternate palette instead
    // of the pre-remap snapshot of the base palette.
    bool from_alternate = false;
    friend bool operator==(const PaletteLoad&, const PaletteLoad&) = default;
};

struct PaletteRemap final {
    // Owned vectors, never spans: a remap is stored and passed across
    // calls, so a view into a caller-local table would dangle.
    std::vector<PaletteBankCopy> copies;
    // Alternate palette bytes consulted by from_alternate copies; empty
    // when no copy reads it.
    std::vector<std::byte> alternate;
    // Single-entry replacements applied after the bank copies.
    std::vector<PaletteEntryOverride> entries;
    // Palette banks darkened toward black after the copies (and before
    // the entry replacements): each listed bank's 5-bit channels blend
    // by source + floor(-source * dim_numerator / dim_divisor).
    std::vector<std::uint32_t> dim_banks{};
    std::uint32_t dim_numerator = 0;
    std::uint32_t dim_divisor = 0;
    // Partial palette loads applied from the pre-remap snapshot before the
    // bank copies.
    std::vector<PaletteLoad> loads{};
};

[[nodiscard]] Result<CellBank> decode_cell_bank(std::span<const std::byte> cell);

// Rescales OBJ tile bases from the bank's mapping units (32 << mapping
// bytes) to character-tile indices at the paired character depth
// (3 = 4bpp, 4 = 8bpp).
[[nodiscard]] Result<std::monostate> normalize_cell_tiles(CellBank& bank, std::uint32_t depth);

// Decoded NCGR tiles owned by the caller: `tiles` holds every tile at
// `depth` bytes-per-pixel packing (3 = 4bpp, 4 = 8bpp).
struct DecodedTiles final {
    std::uint32_t depth = 0;
    std::vector<std::byte> tiles;
};

[[nodiscard]] Result<DecodedTiles> decode_tiles(std::span<const std::byte> character);

// Blits one tile into an image at a pixel origin, clipped to the
// canvas. Pixel value zero stays transparent when `transparent_zero`;
// a palette index past `colors` fails.
[[nodiscard]] Result<std::monostate> blit_tile(raster::Image& image, std::int32_t dest_x,
                                               std::int32_t dest_y, const DecodedTiles& tiles,
                                               std::uint32_t tile, std::uint32_t bank, bool flip_h,
                                               bool flip_v, std::span<const PaletteColor> colors,
                                               bool transparent_zero = true);

// Image-returning cell render (G2D-2): tiles and palette decode once
// and blit directly; render_cell is the encoded wrapper for callers
// that publish a file.
struct SpriteImageData final {
    raster::Image image;
    std::int32_t offset_x = 0;
    std::int32_t offset_y = 0;
};

[[nodiscard]] Result<SpriteImageData>
render_cell_image(std::span<const std::byte> character, std::span<const std::byte> palette,
                  const Cell& cell, std::uint32_t mapping,
                  std::optional<std::uint8_t> palette_override = std::nullopt,
                  const std::optional<PaletteRemap>& remap = std::nullopt);

[[nodiscard]] Result<SpriteImage>
render_cell(std::span<const std::byte> character, std::span<const std::byte> palette,
            const Cell& cell, std::uint32_t mapping,
            std::shared_ptr<storage::ByteAccounting> accounting,
            std::optional<std::uint8_t> palette_override = std::nullopt,
            const std::optional<PaletteRemap>& remap = std::nullopt);

struct RenderedAnimationFrameData final {
    SpriteImageData sprite;
    std::uint16_t duration = 0;
    std::string play_mode;
    std::uint16_t loop_start_frame_idx = 0;
};

// Animation renders take the palette override and the OBJ VRAM mapping
// explicitly: an empty mapping_override renders under the cell bank's own
// mapping, a value replaces it (sources that render under mapping 0).
[[nodiscard]] Result<RenderedAnimationFrameData> render_animation_frame_image(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::size_t frame_index,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap = std::nullopt);

[[nodiscard]] Result<RenderedAnimationFrame>
render_animation_frame(std::span<const std::byte> character, std::span<const std::byte> palette,
                       const CellBank& cells, const AnimationSequence& sequence,
                       std::size_t frame_index, std::shared_ptr<storage::ByteAccounting> accounting,
                       std::optional<std::uint8_t> palette_override,
                       std::optional<std::uint32_t> mapping_override,
                       const std::optional<PaletteRemap>& remap = std::nullopt);

// One frame of a union-canvas sequence render: every frame shares the
// same canvas size and origin (the union of all frames' transformed
// cell bounds, clamped to include the origin).
struct UnionRenderedFrame final {
    storage::ImmutableBuffer image;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
};

struct UnionRenderedFrameImage final {
    raster::Image image;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
};

[[nodiscard]] Result<std::vector<UnionRenderedFrameImage>> render_animation_sequence_union_image(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::span<const std::size_t> frame_ids,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap = std::nullopt);

// Union-canvas sequence render (the intro/nojumpoak oracle semantics):
// cell objects composite in source order onto each frame's cell canvas,
// identity frames blit onto the union canvas, transformed frames sample
// by the integer inverse transform (no pixel-center offset), and the
// element string never short-circuits the transform. Empty cells fail.
[[nodiscard]] Result<std::vector<UnionRenderedFrame>> render_animation_sequence_union(
    std::span<const std::byte> character, std::span<const std::byte> palette, const CellBank& cells,
    const AnimationSequence& sequence, std::span<const std::size_t> frame_ids,
    const std::shared_ptr<storage::ByteAccounting>& accounting,
    std::optional<std::uint8_t> palette_override, std::optional<std::uint32_t> mapping_override,
    const std::optional<PaletteRemap>& remap = std::nullopt);

[[nodiscard]] Result<std::vector<AnimationSequence>>
decode_animation_bank(std::span<const std::byte> animation);

// Order of a screen member's entries in the file. A 512-pixel-wide
// two-byte text screen uploaded as a VRAM image stores consecutive
// 32x32-tile blocks (`hardware_blocks`); every other shape, and screens
// retail reads row-major, are `linear`. Screens produced by this API's
// composition helpers are always linear.
enum class ScreenLayout : std::uint8_t { linear, hardware_blocks };

// Image-returning screen render: decoded once, encoded once by callers
// that publish a file; render_screen is the encoded wrapper.
[[nodiscard]] Result<raster::Image> render_screen_image(
    std::span<const std::byte> character, std::span<const std::byte> palette,
    std::span<const std::byte> screen, ScreenLayout layout, bool transparent_zero, bool backdrop,
    const std::shared_ptr<storage::ByteAccounting>& accounting, bool force_palette_zero = false,
    std::optional<std::uint8_t> palette_bank = std::nullopt,
    const std::optional<PaletteRemap>& remap = std::nullopt, std::uint32_t entry_bytes = 2U);

[[nodiscard]] Result<storage::ImmutableBuffer> render_screen(
    std::span<const std::byte> character, std::span<const std::byte> palette,
    std::span<const std::byte> screen, ScreenLayout layout, bool transparent_zero, bool backdrop,
    std::shared_ptr<storage::ByteAccounting> accounting, bool force_palette_zero = false,
    std::optional<std::uint8_t> palette_bank = std::nullopt,
    const std::optional<PaletteRemap>& remap = std::nullopt, std::uint32_t entry_bytes = 2U);

// One screen's per-pixel palette-index plane: one raw tile pixel value per
// output pixel (zero wherever no tile pixel is drawn), mirroring the
// predecessor index rasterization. `entry_bytes` selects the one-byte
// affine map form or the two-byte text form.
[[nodiscard]] Result<storage::ImmutableBuffer>
render_screen_indices(std::span<const std::byte> character, std::span<const std::byte> screen,
                      ScreenLayout layout, std::uint32_t entry_bytes,
                      std::shared_ptr<storage::ByteAccounting> accounting);

struct DecodedPalette final {
    std::uint32_t depth;
    std::vector<PaletteColor> colors;
};

// Decoded NCLR/RLCN palette colors in the renderer's RGB555 expansion;
// `depth` is 3 (4bpp, 16 colors per bank) or 4 (8bpp, 256 per bank).
[[nodiscard]] Result<DecodedPalette> decode_palette_colors(std::span<const std::byte> palette);

struct ScreenGeometry final {
    std::uint32_t width = 0U;
    std::uint32_t height = 0U;
};

// Dimensions declared by a screen member's SCRN block (no rendering).
[[nodiscard]] Result<ScreenGeometry> screen_geometry(std::span<const std::byte> screen,
                                                     std::uint32_t entry_bytes);

// Applies ordered bank copies to a decoded palette. Sources read the
// pre-copy snapshot of the base (and the decoded alternate), matching the
// predecessor effective-palette replays; short palettes fail.
[[nodiscard]] Result<DecodedPalette> apply_palette_bank_copies(DecodedPalette base,
                                                               const PaletteRemap& remap);

struct TileValueRemap final {
    std::uint32_t value = 0;
    std::uint32_t mapped = 0;
};

struct TilePlacement final {
    std::uint32_t source_index = 0;
    std::uint32_t dest_x_tiles = 0;
    std::uint32_t dest_y_tiles = 0;
    std::uint32_t bank = 0;
    bool flip_h = false;
    bool flip_v = false;
    // When non-empty, only listed pixel values draw (mapped through the
    // entry bank); unlisted non-zero values stay transparent.
    std::span<const TileValueRemap> remap;
};

// Ordered explicit tile arrangement on a transparent canvas (the
// renderTiles/renderTileStrip predecessor semantics): each entry blits
// its source tile in order, pixel value zero stays transparent.
[[nodiscard]] Result<raster::Image>
render_tiles_image(std::span<const std::byte> character, std::span<const std::byte> palette,
                   std::uint32_t width_tiles, std::uint32_t height_tiles,
                   std::span<const TilePlacement> entries, bool backdrop = false);

[[nodiscard]] Result<storage::ImmutableBuffer>
render_tiles(std::span<const std::byte> character, std::span<const std::byte> palette,
             std::uint32_t width_tiles, std::uint32_t height_tiles,
             std::span<const TilePlacement> entries,
             std::shared_ptr<storage::ByteAccounting> accounting, bool backdrop = false);

// Tile arrangement over already-decoded tile bytes and palette colors:
// the shared placement loop behind render_tiles, for callers that
// extend the tile set or remap the palette before rendering.
[[nodiscard]] Result<raster::Image>
render_tile_arrangement_image(std::span<const std::byte> tiles, std::uint32_t depth,
                              std::span<const PaletteColor> colors, std::uint32_t width_tiles,
                              std::uint32_t height_tiles, std::span<const TilePlacement> entries,
                              bool backdrop = false);

[[nodiscard]] Result<storage::ImmutableBuffer>
render_tile_arrangement(std::span<const std::byte> tiles, std::uint32_t depth,
                        std::span<const PaletteColor> colors, std::uint32_t width_tiles,
                        std::uint32_t height_tiles, std::span<const TilePlacement> entries,
                        std::shared_ptr<storage::ByteAccounting> accounting, bool backdrop = false);

[[nodiscard]] Result<raster::Image>
render_tile_grid_image(std::span<const std::byte> character, std::span<const std::byte> palette,
                       std::uint32_t first_tile, std::uint32_t columns, std::uint32_t rows,
                       std::uint32_t palette_bank,
                       const std::optional<PaletteRemap>& remap = std::nullopt);

[[nodiscard]] Result<storage::ImmutableBuffer>
render_tile_grid(std::span<const std::byte> character, std::span<const std::byte> palette,
                 std::uint32_t first_tile, std::uint32_t columns, std::uint32_t rows,
                 std::uint32_t palette_bank, std::shared_ptr<storage::ByteAccounting> accounting,
                 const std::optional<PaletteRemap>& remap = std::nullopt);

struct ScreenEdit final {
    std::uint32_t index = 0;
    std::optional<std::uint32_t> tile;
    std::optional<std::uint32_t> palette;
    std::optional<bool> flip_h;
    std::optional<bool> flip_v;
    // When set, the edited entry copies the current entry at this index
    // wholesale; no per-field replacement may accompany it.
    std::optional<std::uint32_t> source_index;
    // When set, the raw entry value is incremented by this offset
    // before any per-field replacements (menu feedback patches).
    std::optional<std::uint32_t> add_offset = std::nullopt;
};

struct ScreenRegion final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width_tiles = 0;
    std::uint32_t height_tiles = 0;
};

// Applies checked replacement edits to a screen's linear entry list and
// extracts the selected tile-aligned region, returning scratch screen
// bytes for `render_screen` (entries stay in the renderer's linear
// order; indices are zero-based entry positions).
[[nodiscard]] Result<storage::ImmutableBuffer>
apply_screen_edits(std::span<const std::byte> screen, std::span<const ScreenEdit> edits,
                   std::optional<ScreenRegion> region, ScreenLayout layout,
                   std::shared_ptr<storage::ByteAccounting> accounting);
// One overlay screen blitted onto a composed entry plane at a tile
// offset (clipped to the plane), in declaration order.
struct ScreenBlit final {
    std::span<const std::byte> screen;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
};

// Composes a two-byte-entry screen plane: blank (all-zero entries) or
// the base screen blitted at (0,0) clipped, then each overlay blitted
// clipped in order. Returns scratch screen bytes for render_screen /
// apply_screen_edits (entries stay in linear order).
[[nodiscard]] Result<storage::ImmutableBuffer>
compose_screen_plane(std::optional<std::span<const std::byte>> base,
                     std::span<const ScreenBlit> overlays, std::uint32_t width_tiles,
                     std::uint32_t height_tiles, ScreenLayout layout,
                     std::shared_ptr<storage::ByteAccounting> accounting);

} // namespace portemon::runtime::producer::g2d
