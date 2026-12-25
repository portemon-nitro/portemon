// G2D screen/cell/tiles/animation/palette/resdat operation inputs.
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

struct G2dScreenRegion final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width_tiles = 0;
    std::uint32_t height_tiles = 0;
    friend bool operator==(const G2dScreenRegion&, const G2dScreenRegion&) = default;
};

// Palette banks darkened toward black before rendering: each listed
// bank's 5-bit channels blend by source + floor(-source * numerator /
// divisor), the retail dim-state palette transform.
struct PaletteDim final {
    std::vector<std::uint32_t> banks;
    std::uint32_t numerator = 0;
    std::uint32_t divisor = 0;
    friend bool operator==(const PaletteDim&, const PaletteDim&) = default;
};

// One overlay screen blitted onto a composed entry plane at a tile
// offset (clipped to the plane), in declaration order.
struct G2dScreenOverlay final {
    storage::ImmutableBuffer screen;
    std::optional<G2dSourceReference> screen_path;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
};

// Entry-plane composition for nitro.g2d.screen: the plane starts blank
// (all-zero entries) or from the base screen blitted at (0,0) clipped,
// then each overlay blits clipped; edits and region apply afterwards
// on plane-linear indices.
struct G2dScreenCompose final {
    std::uint32_t width_tiles = 0;
    std::uint32_t height_tiles = 0;
    bool blank = false;
    std::vector<G2dScreenOverlay> overlays;
};

// One frozen multi-render: the shared character/palette/screen sources
// rendered with this render's edits, region, palette loads/copies and
// optional overlay-scan bank palette, published by key.
struct G2dScreenBankPalette final {
    std::uint32_t type_index = 0;
    std::uint32_t bank = 0;
    friend bool operator==(const G2dScreenBankPalette&, const G2dScreenBankPalette&) = default;
};

struct G2dOverlayPaletteScan final {
    std::string cpu;
    std::uint32_t overlay_id = 0;
    std::uint32_t count = 0;
    friend bool operator==(const G2dOverlayPaletteScan&, const G2dOverlayPaletteScan&) = default;
};

struct G2dScreenRender final {
    std::string key;
    // Optional per-render source overrides; absent renders share the
    // operation-level screen/palette-overlay sources.
    std::optional<RasterSourceInput> screen;
    std::optional<RasterSourceInput> palette_overlay;
    std::vector<G2dScreenEdit> edits;
    std::optional<G2dScreenRegion> region;
    std::vector<G2dPaletteLoad> palette_loads;
    std::vector<PaletteBankCopy> palette_copies;
    std::optional<G2dScreenBankPalette> bank_palette;
    std::optional<std::uint32_t> source_index_palette_base;
};

struct G2dScreen final {
    storage::ImmutableBuffer character;
    storage::ImmutableBuffer palette;
    storage::ImmutableBuffer screen;
    // Optional alternate palette whose banks palette_copies entries
    // with fromState=true copy from (the retail slot-0 variant load).
    storage::ImmutableBuffer palette_overlay;
    std::vector<G2dScreenEdit> edits;
    // Ordered whole-bank palette copies applied to the decoded palette
    // before rendering (the retail partial palette-load replay).
    std::vector<PaletteBankCopy> palette_copies;
    // Ordered partial palette loads applied from the decoded snapshot
    // before the bank copies.
    std::vector<G2dPaletteLoad> palette_loads;
    // Frames variant: one character set per frame sharing palette and
    // screen, published through frames_output (id binding). When set,
    // character/character_path stay empty and output stays empty.
    std::vector<RasterSourceInput> frame_characters;
    // Multi-render form: every render publishes at renders_output by
    // key (sourceIndices_output beside renders that request it);
    // dedupe_renders shares the first path among pixel-identical
    // renders. Mutually exclusive with the single-image outputs.
    std::vector<G2dScreenRender> renders;
    FileOutput output;
    std::optional<PaletteDim> palette_dim;
    // When set, the layer's per-pixel tile-index plane is also published
    // at this path beside the resolved surface.
    std::optional<FileOutput> indices_output;
    std::optional<FileOutput> source_index_output;
    std::optional<FileOutput> mask_output;
    // Optional entry-plane composition (the BgCellManager mechanic):
    // a blank or base screen plane with ordered overlay screens blitted
    // at tile offsets, before edits/region. Absent = single-screen.
    std::optional<G2dScreenCompose> compose;
    std::optional<G2dOverlayPaletteScan> overlay_palette_scan;
    std::optional<G2dSourceReference> character_path;
    std::optional<G2dSourceReference> palette_path;
    std::optional<G2dSourceReference> screen_path;
    std::optional<G2dSourceReference> palette_overlay_path;
    // Content-keyed form: output.path stays empty and the published
    // path is sha1_output.directory + sha1(encoded bytes) + suffix.
    std::optional<Sha1FileOutput> sha1_output;
    std::optional<SelectorIdOutput> renders_output;
    std::optional<SelectorIdOutput> source_indices_output;
    // Pixel-content-keyed form: output.path stays empty and the
    // published path derives from the decoded RGBA pixels.
    std::optional<PixelsFileOutput> pixels_output;
    std::optional<IdOutput> frames_output;
    // Screen-map entry width: two bytes for text maps, one for the
    // 256-colour affine form whose entries are bare tile indices.
    std::uint32_t entry_bytes = 2U;
    // Optional identity-palette source-index sidecar (single-image mode
    // only): the layer re-renders with every decoded palette entry
    // replaced by its identity color (red channel = paletteBase +
    // absolute entry index) and publishes raw RGBA8 beside the image.
    std::optional<std::uint32_t> source_index_palette_base;
    // Optional absolute palette-entry mask (single-image mode only):
    // the layer re-renders with the mask entry white and every other
    // entry black, then publishes the white-entry pixels as an opaque
    // white image (the retail pulse-mask derivation).
    std::optional<std::uint32_t> mask_entry;
    std::optional<G2dScreenRegion> region;
    bool transparent_zero;
    bool backdrop;
    // Rewrite every tilemap entry to palette bank zero before rendering
    // (the retail whole-tilemap palette rewrite).
    bool force_palette_zero = false;
    // When true, the result projects the SHA-1 of the rendered RGBA
    // pixels for a Lua finalizer reproducing a marker hash.
    bool project_pixels_sha1 = false;
    // When true, a 512-wide two-byte text screen reads its entries in
    // hardware 32x32-tile block order instead of linear row-major.
    bool hardware_blocks = false;
    // Crop every frame to the union of opaque bounds across all frames
    // (frames variant only).
    bool alpha_crop_union = false;
    // Reduce the single rendered image to one pixel per row (the most
    // frequent opaque row color); single-image mode only.
    bool gradient_reduce = false;
    bool dedupe_renders = false;
    std::optional<std::uint8_t> palette_bank;
};

// One palette entry of the render palette replaced by a color resolved
// from another palette's band: entry band_base + logical_id, wrapping
// within the band past its end, or clamped to the palette's last color
// when clamp is set (the retail loader's band fallback semantics).
struct PaletteBandRecolor final {
    std::uint32_t index = 0;
    RasterSourceInput palette;
    std::uint32_t band_base = 0;
    std::uint32_t logical_id = 0;
    bool clamp = false;
};

struct G2dTileGrid final {
    storage::ImmutableBuffer character;
    storage::ImmutableBuffer palette;
    std::uint32_t first_tile;
    std::uint32_t columns;
    std::uint32_t rows;
    std::uint32_t palette_bank;
    FileOutput output;
    std::optional<G2dSourceReference> character_path;
    std::optional<G2dSourceReference> palette_path;
    std::optional<PaletteBandRecolor> palette_recolor;
    // Byte-offset form of first_tile: resolved against the character
    // depth at execution; first_tile stays zero when set.
    std::optional<std::uint32_t> first_tile_byte_offset;
};

enum class G2dEmptyCellPolicy : std::uint8_t { error, transparent_pixel, blank };

struct G2dCellOperation final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput cells;
    std::uint32_t cell_id = 0;
    std::optional<std::uint8_t> palette_override;
    std::optional<std::uint32_t> mapping;
    G2dEmptyCellPolicy empty_cell = G2dEmptyCellPolicy::error;
    std::optional<PaletteBandRecolor> palette_recolor;
    FileOutput output;
    // Content-keyed form: output.path stays empty and the published
    // path is sha1_output.directory + sha1(encoded bytes) + suffix.
    std::optional<Sha1FileOutput> sha1_output;
};

// Whole cell-bank render: every cell of the selected bank rasterized
// through the shared cell renderer at one palette override, published
// per cell index through an id binding.
struct G2dCellBankOperation final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput cells;
    std::optional<std::uint8_t> palette_override;
    std::optional<std::uint32_t> mapping;
    SelectorIdOutput cells_output;
};

struct G2dCellBankCellResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    friend bool operator==(const G2dCellBankCellResult&, const G2dCellBankCellResult&) = default;
};

struct G2dCellBankResult final {
    std::vector<G2dCellBankCellResult> cells;
    friend bool operator==(const G2dCellBankResult&, const G2dCellBankResult&) = default;
};

// Archive member scan: every member of one NARC classified by
// container magic after LZ10 unwrap, with all expected counts supplied
// by the Lua recipe and asserted here; the op embeds no inventory of
// its own and returns facts only.
struct G2dArchiveScanOperation final {
    std::string archive_path;
    std::uint32_t member_count = 0;
    std::uint32_t expected_characters = 0;
    // Optional like the compressed/raw split: filler palette members
    // carry no config reference, so the palette total is asserted only
    // when the recipe supplies it.
    std::optional<std::uint32_t> expected_palettes;
    std::uint32_t expected_cells = 0;
    std::uint32_t expected_animations = 0;
    std::uint32_t expected_screens = 0;
    // Optional: when present, asserted against the scanned totals;
    // absent leaves the compressed/raw split unasserted (it is a
    // source fact the recipe cannot know at freeze time).
    std::optional<std::uint32_t> expected_compressed;
    std::optional<std::uint32_t> expected_raw;
};

struct G2dArchiveScanMemberResult final {
    std::uint32_t id = 0;
    std::string kind;
    bool compressed = false;
    friend bool operator==(const G2dArchiveScanMemberResult&,
                           const G2dArchiveScanMemberResult&) = default;
};

struct G2dArchiveScanResult final {
    std::vector<G2dArchiveScanMemberResult> members;
    friend bool operator==(const G2dArchiveScanResult&, const G2dArchiveScanResult&) = default;
};

struct G2dTileRemap final {
    std::uint32_t value = 0;
    std::uint32_t mapped = 0;
    friend bool operator==(const G2dTileRemap&, const G2dTileRemap&) = default;
};

struct G2dTileEntry final {
    std::uint32_t source_index = 0;
    std::uint32_t dest_x = 0;
    std::uint32_t dest_y = 0;
    std::uint32_t bank = 0;
    bool flip_h = false;
    bool flip_v = false;
    // When non-empty, only listed pixel values draw (mapped through the
    // entry bank); unlisted non-zero values stay transparent.
    std::vector<G2dTileRemap> remap;
    friend bool operator==(const G2dTileEntry&, const G2dTileEntry&) = default;
};

// One appended tile run for nitro.g2d.tiles: either a decoded
// character set's tiles (character form) or raw tile bytes appended
// verbatim after the main character tiles (rawTiles form, carrying
// config-declared synthetic tiles). An optional 16-entry nibble map
// remaps every packed nibble (the recolored-digit derivation); an
// optional byte limit truncates the run to a tile multiple.
struct G2dTilesAppend final {
    RasterSourceInput source;
    bool character_form = false;
    std::vector<std::uint32_t> nibble_map;
    std::optional<std::uint32_t> byte_limit;
};

// Synthetic fill tiles appended after every append run: `bytes` copies
// of one byte value (the printer fill tile).
struct G2dTilesFill final {
    std::uint32_t byte = 0;
    std::uint32_t bytes = 0;
    friend bool operator==(const G2dTilesFill&, const G2dTilesFill&) = default;
};

struct G2dTilesRegion final {
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const G2dTilesRegion&, const G2dTilesRegion&) = default;
};

// Pokepic shadow form: the scanned character surface unscans (XOR with
// the running LCG seeded by its first word) into a packed texture,
// and the listed regions render stacked through the palette.
struct G2dTilesShadowUnscan final {
    std::uint32_t texture_width = 0;
    std::uint32_t texture_height = 0;
    std::uint32_t texture_row_bytes = 0;
    std::uint32_t source_row_bytes = 0;
    std::uint32_t source_rows = 0;
    std::uint32_t copied_row_bytes = 0;
    std::uint32_t texture_origin_byte_offset = 0;
    std::vector<G2dTilesRegion> regions;
    friend bool operator==(const G2dTilesShadowUnscan&, const G2dTilesShadowUnscan&) = default;
};

struct G2dTilesOperation final {
    RasterSourceInput character;
    RasterSourceInput palette;
    std::uint32_t width_tiles = 0;
    std::uint32_t height_tiles = 0;
    std::vector<G2dTileEntry> entries;
    // Optional identity-palette source-index sidecar: the arrangement
    // re-renders with every decoded palette entry replaced by its
    // identity color (red channel = paletteBase + absolute entry
    // index) and publishes raw RGBA8 beside the image.
    std::optional<std::uint32_t> source_index_palette_base;
    std::optional<FileOutput> source_index_output;
    // Per-tile source-index layout: each tile renders as its own 8x8
    // strip and the raws concatenate tile-major (the retail HUD
    // sidecar layout) instead of the row-major arrangement.
    bool source_index_per_tile = false;
    // When true, the result projects the SHA-1 of the rendered RGBA
    // pixels for value-equality dedupe by the Lua finalizer.
    bool project_pixels_sha1 = false;
    // Synthetic tile runs appended after the main character tiles
    // (HUD component/digit strips), plus the optional fill run.
    std::vector<G2dTilesAppend> appends;
    std::optional<G2dTilesFill> append_fill;
    // When set, the canvas is one row of every tile in the character set
    // at palette_bank; width/height/entries stay empty.
    bool all_tiles = false;
    std::uint32_t palette_bank = 0;
    // When true, the canvas fills with palette color 0 (opaque)
    // behind the placements instead of staying transparent.
    bool backdrop = false;
    // When set, the shadow-unscan form replaces the tile arrangement:
    // width/height/entries/appends stay empty and no sidecar publishes.
    std::optional<G2dTilesShadowUnscan> shadow_unscan;
    FileOutput output;
};

// One sequence's palette selection in an all-sequences animation:
// an absent palette_override keeps the cell bank's own palette
// attribution for that sequence.
struct G2dAnimationSequencePalette final {
    std::uint32_t sequence_id = 0;
    std::optional<std::uint8_t> palette_override;
    friend bool operator==(const G2dAnimationSequencePalette&,
                           const G2dAnimationSequencePalette&) = default;
};

// Optional per-frame source-index planes for an animation: each frame
// is re-rendered with every decoded palette entry replaced by its
// identity color (red channel = paletteBase + entry index), and one raw
// RGBA8 variant per first slot is published beside the color frames
// (bank form: directory + sequence + "-frame-" + frame + "-slot-" +
// firstSlot + suffix; single-sequence form drops the sequence part),
// opaque red remapped to entry + firstSlot (upload limit 223).
struct G2dAnimationSourceIndex final {
    std::uint32_t palette_base = 0;
    std::vector<std::uint32_t> first_slots;
    std::string directory;
    std::string suffix;
    friend bool operator==(const G2dAnimationSourceIndex&,
                           const G2dAnimationSourceIndex&) = default;
};

// Byte span inside one loaded overlay image, optionally reached
// through a u32 pointer table entry (the route-motif pointer table):
// the generic source form for overlay-resident payloads.
struct OverlaySpanSource final {
    std::string cpu;
    std::uint32_t overlay_id = 0;
    std::uint32_t address = 0;
    std::uint32_t length = 0;
    std::optional<std::uint32_t> pointer_table_address;
    std::optional<std::uint32_t> pointer_index;
    friend bool operator==(const OverlaySpanSource&, const OverlaySpanSource&) = default;
};

// Column-major 2bpp frame extraction: bytes are stored per 8-pixel row
// band, two bytes per column (high plane ahead of low plane, LSB top).
// Each frame shades its 0..3 indices through the caller's gray ramp;
// index 0 is transparent exactly when its shade is 0.
struct G2dColumnFramesOperation final {
    RasterSourceInput character;
    std::optional<OverlaySpanSource> overlay_span;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t frame_bytes = 0;
    std::uint32_t frame_count = 0;
    std::array<std::uint8_t, 4> shades{};
    IdOutput frames_output;
};

struct G2dAnimationOperation final {
    RasterSourceInput character;
    RasterSourceInput palette;
    RasterSourceInput cells;
    RasterSourceInput animation;
    std::uint32_t sequence_id = 0;
    // Empty means every frame of the selected sequence, in source order.
    std::vector<std::uint32_t> frame_ids;
    std::optional<std::uint8_t> palette_override;
    std::optional<std::uint32_t> mapping;
    G2dEmptyCellPolicy empty_cell = G2dEmptyCellPolicy::error;
    IdOutput frames_output;
    // Optional alpha-mask sidecar per frame (white where the rendered
    // frame is opaque), published beside frames in the single-sequence
    // id-binding form only.
    std::optional<IdOutput> mask_frames_output;
    std::optional<PaletteDim> palette_dim;
    // Whole-bank rendering: every source sequence renders in order and
    // the result carries each sequence's frames. Frame paths gain a
    // sequence component (directory + sequence + separator + frame +
    // suffix); sequence_palettes/default_sequence_palette_override
    // select each sequence's palette bank.
    bool all_sequences = false;
    // Stem frames binding: frame paths are directory + suffix for
    // sequence 0 frame 0, directory + "-frame-" + frame + suffix for later
    // sequence-0 frames, and directory + "-sequence-" + sequence +
    // "-frame-" + frame + suffix afterwards; identical encoded frames
    // share the first path. Only valid with all_sequences.
    bool frames_stem = false;
    std::optional<G2dAnimationSourceIndex> source_index;
    std::optional<std::uint8_t> default_sequence_palette_override;
    std::vector<G2dAnimationSequencePalette> sequence_palettes;
    std::string frames_sequence_separator;
    std::uint32_t frames_sequence_id_base = 0;
    std::uint8_t frames_sequence_min_digits = 0;
    // When true (and no source-index plane is published), each frame
    // result projects the SHA-1 of its decoded RGBA pixels.
    bool project_pixels_sha1 = false;
    // When true, each frame result carries its decoded RGBA pixels for
    // a Lua finalizer hashing them into a semantic appearance digest.
    bool pixels = false;
    // Optional tight-row atlas packing of the selected frames: the
    // frames are packed left to right into one G4IM at atlas_output
    // (mutually exclusive with the frames id/file binding; result
    // frame paths then name the atlas). mask_atlas_output packs the
    // same frames rendered through a marker palette where only the
    // absolute mask_entry renders white; white pixels stay opaque
    // white, everything else transparent.
    std::optional<FileOutput> atlas_output;
    std::optional<FileOutput> mask_atlas_output;
    std::optional<std::uint32_t> mask_entry;
    // Absolute palette-slot window for frameMasks: mask pixels render
    // white only where the drawn pixel's absolute palette slot lies in
    // [mask_slot_offset, mask_slot_offset + mask_slot_count). A count
    // of zero means no window is declared.
    std::uint32_t mask_slot_offset = 0;
    std::uint32_t mask_slot_count = 0;
    // Content-keyed per-frame form: frames_output stays empty and each
    // frame publishes at directory + sha1(encoded bytes) + suffix.
    std::optional<Sha1FileOutput> sha1_frames_output;
    // Pixel-content-keyed per-frame form: frames_output stays empty
    // and each frame publishes at the pixels_file path for its pixels.
    std::optional<PixelsFileOutput> pixels_frames_output;
    // Union-canvas form: every selected frame renders onto the shared
    // union canvas (see render_animation_sequence_union); frame results
    // carry the common size and origin. Single-sequence id/file forms
    // only.
    bool union_canvas = false;
};

// Metadata-only animation bank projection: selected sequences (all
// source sequences when absent) with each frame's cell selection,
// translation and duration. No raster sources are read.
struct G2dAnimationMetadataOperation final {
    RasterSourceInput animation;
    // Optional cell bank: when set, each frame projects its cell's
    // objects (source geometry) beside the animation facts.
    std::optional<RasterSourceInput> cells;
    std::vector<std::uint32_t> sequence_ids;
};

struct G2dAnimationMetadataObjectResult final {
    std::int32_t x = 0;
    std::int32_t y = 0;
    std::uint32_t tile = 0;
    std::uint32_t palette = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    bool flip_h = false;
    bool flip_v = false;
    bool affine = false;
    bool disabled = false;
    std::uint32_t mode = 0;
    bool mosaic = false;
    bool color_256 = false;
    std::uint32_t priority = 0;
    friend bool operator==(const G2dAnimationMetadataObjectResult&,
                           const G2dAnimationMetadataObjectResult&) = default;
};

struct G2dPaletteOperation final {
    RasterSourceInput palette;
    std::vector<std::uint32_t> banks;
    // Within-bank entry indices; absent means every entry of each bank.
    std::optional<std::vector<std::uint32_t>> entries;
    // When set, every decoded color of the palette is returned in order
    // (banks must be {0}); entries stay absent.
    bool all_entries = false;
};

// One explicitly selected sequence rendered from a resdat resource set.
struct ResdatSequenceSelection final {
    std::uint32_t sequence_id = 0;
    std::optional<std::uint8_t> palette_override;
    // Optional literal path component replacing the sequence id in frame
    // paths (empty keeps the numeric component).
    std::string name;
    friend bool operator==(const ResdatSequenceSelection&,
                           const ResdatSequenceSelection&) = default;
};

// Frame file names are directory + sequence id + separator + padded frame
// number (source frame id plus id_base) + suffix; every spelling part is
// supplied by the recipe binding.
struct ResdatFramesOutput final {
    std::string directory;
    std::string separator;
    std::string suffix;
    std::uint8_t min_digits = 0;
    std::uint32_t id_base = 0;
    friend bool operator==(const ResdatFramesOutput&, const ResdatFramesOutput&) = default;
};

// Absolute OBJ palette slot selection: the engine (main/sub) and
// absolute palette number whose layout owner supplies the render
// palette at its local bank. Mutually exclusive with per-sequence
// palette overrides.
struct ResdatAbsolutePaletteSelection final {
    bool main_engine = true;
    std::uint32_t palette_number = 0;
    friend bool operator==(const ResdatAbsolutePaletteSelection&,
                           const ResdatAbsolutePaletteSelection&) = default;
};

// Resdat resource-set animation: the native side parses the four resource
// lists and the header format, resolves the selected set's records against
// the archive source (decompressing LZ10 members the records flag), and
// renders the explicitly selected sequences from the resolved members.
struct G2dResdatFramesOperation final {
    RasterSourceInput character_list;
    RasterSourceInput palette_list;
    RasterSourceInput cell_list;
    RasterSourceInput animation_list;
    RasterSourceInput header;
    RasterSourceInput archive;
    // Optional second resource archive: records naming its narc id
    // resolve against it instead of the primary archive.
    std::optional<RasterSourceInput> archive_b;
    std::uint32_t set_index = 0;
    std::uint32_t expected_narc_id = 0;
    std::optional<std::uint32_t> expected_narc_id_b;
    std::vector<ResdatSequenceSelection> sequences;
    G2dEmptyCellPolicy empty_cell = G2dEmptyCellPolicy::error;
    ResdatFramesOutput frames_output;
    // Optional literal path also publishing the first selected sequence's
    // first frame (the recipe's initial-frame alias); empty when absent.
    std::string first_frame_path;
    // Project every resource list's ordered records and every header
    // row into the result (the records-projection form).
    bool project_records = false;
    // Union-canvas rendering for every selected sequence (see
    // G2dAnimationOperation::union_canvas).
    bool union_canvas = false;
    // Absolute palette owner rendering instead of the resolved palette.
    std::optional<ResdatAbsolutePaletteSelection> absolute_palette;
};
struct G2dScreenFrameResult final {
    std::string path;
    std::uint32_t width = 0U;
    std::uint32_t height = 0U;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    std::uint32_t source_width = 0U;
    std::uint32_t source_height = 0U;
    friend bool operator==(const G2dScreenFrameResult&, const G2dScreenFrameResult&) = default;
};

struct G2dScreenRenderResultEntry final {
    std::string key;
    std::string path;
    std::uint32_t width = 0U;
    std::uint32_t height = 0U;
    std::string source_index_path{};
    std::string source_index_sha1{};
    std::string pixels_sha1{};
    friend bool operator==(const G2dScreenRenderResultEntry&,
                           const G2dScreenRenderResultEntry&) = default;
};

struct G2dScreenRendersResult final {
    std::vector<G2dScreenRenderResultEntry> renders{};
    friend bool operator==(const G2dScreenRendersResult&, const G2dScreenRendersResult&) = default;
};

struct G2dScreenResult final {
    std::string path;
    std::uint32_t width = 0U;
    std::uint32_t height = 0U;
    std::string indices_path;
    // Frames variant projection: one record per published frame (empty
    // in single-image mode, where path/width/height describe the image).
    std::vector<G2dScreenFrameResult> frames{};
    // SHA-1 of the rendered RGBA pixels; populated only when the
    // operation requests the projection, empty otherwise.
    std::string pixels_sha1{};
    // SHA-1 of the encoded file bytes; populated only for the
    // content-keyed (sha1_file) output form, empty otherwise.
    std::string bytes_sha1{};
    // Source-index sidecar path and its raw-bytes SHA-1; populated only
    // when the operation requests the sidecar, empty otherwise.
    std::string source_index_path{};
    std::string source_index_sha1{};
    // Mask image path; populated only when the operation requests the
    // mask sidecar, empty otherwise.
    std::string mask_path{};
    std::string mask_sha1{};
    friend bool operator==(const G2dScreenResult&, const G2dScreenResult&) = default;
};

// Picture tracks (nitro.g2d.picture_tracks): evaluate the front-picture
// metadata records and motion programs for the recipe-selected species
// (plus egg selections at species 0) into baked per-track samples.
// The operation reads metadata member 0 of its metadata archive and
// motion programs by id from its motion archive; no files publish.
struct G2dCellResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    // SHA-1 of the encoded file bytes; populated only for the
    // content-keyed (sha1_file) output form, empty otherwise.
    std::string bytes_sha1{};
    friend bool operator==(const G2dCellResult&, const G2dCellResult&) = default;
};

struct G2dTilesResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    // Source-index sidecar path and its raw-bytes SHA-1; populated only
    // when the operation requests the sidecar, empty otherwise.
    std::string source_index_path{};
    std::string source_index_sha1{};
    // SHA-1 of the rendered RGBA pixels; populated only when the
    // operation requests the projection, empty otherwise.
    std::string pixels_sha1{};
    friend bool operator==(const G2dTilesResult&, const G2dTilesResult&) = default;
};

// One published source-index variant of an animation frame.
struct G2dAnimationSourceIndexResult final {
    std::uint32_t first_slot = 0;
    std::string path;
    std::string sha1;
    friend bool operator==(const G2dAnimationSourceIndexResult&,
                           const G2dAnimationSourceIndexResult&) = default;
};

struct G2dAnimationFrameResult final {
    std::string path;
    std::uint32_t frame_id = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    std::uint32_t duration = 0;
    // True when the frame's cell carried no objects and the published
    // image is the realized 1x1 transparent pixel.
    bool empty_cell = false;
    // SHA-1 of the frame's decoded RGBA pixels and its source-index
    // variants; populated only by source-index banks, empty otherwise.
    std::string pixels_sha1{};
    // SHA-1 of the encoded frame bytes; populated only for the
    // content-keyed (sha1_file) frames form, empty otherwise.
    std::string bytes_sha1{};
    // Alpha-mask sidecar path when the operation declared frame masks.
    std::string mask_path{};
    std::vector<G2dAnimationSourceIndexResult> source_indices{};
    // First UAAT user-attribute channel from the source animation
    // bank, 0 when the bank carries no UAAT extension.
    std::uint32_t user_attr = 0;
    friend bool operator==(const G2dAnimationFrameResult&,
                           const G2dAnimationFrameResult&) = default;
};

struct G2dAnimationResult final {
    std::string play_mode;
    std::uint32_t loop_start_frame_idx = 0;
    std::vector<G2dAnimationFrameResult> frames;
    friend bool operator==(const G2dAnimationResult&, const G2dAnimationResult&) = default;
};

struct G2dAnimationMetadataFrameResult final {
    std::uint32_t frame_id = 0;
    std::uint32_t cell = 0;
    std::int32_t translate_x = 0;
    std::int32_t translate_y = 0;
    std::uint32_t duration = 0;
    std::string element;
    double scale_x = 0;
    double scale_y = 0;
    double rotation = 0;
    std::vector<G2dAnimationMetadataObjectResult> objects;
    friend bool operator==(const G2dAnimationMetadataFrameResult&,
                           const G2dAnimationMetadataFrameResult&) = default;
};

struct G2dAnimationMetadataSequenceResult final {
    std::uint32_t sequence_id = 0;
    std::string play_mode;
    std::uint32_t loop_start_frame_idx = 0;
    std::vector<G2dAnimationMetadataFrameResult> frames;
    friend bool operator==(const G2dAnimationMetadataSequenceResult&,
                           const G2dAnimationMetadataSequenceResult&) = default;
};

struct G2dAnimationMetadataResult final {
    std::vector<G2dAnimationMetadataSequenceResult> sequences;
    friend bool operator==(const G2dAnimationMetadataResult&,
                           const G2dAnimationMetadataResult&) = default;
};

struct G2dPaletteEntryResult final {
    std::uint32_t bank = 0;
    std::uint32_t index = 0;
    std::uint8_t r = 0;
    std::uint8_t g = 0;
    std::uint8_t b = 0;
    std::uint8_t a = 0;
    friend bool operator==(const G2dPaletteEntryResult&, const G2dPaletteEntryResult&) = default;
};

struct G2dPaletteResult final {
    std::vector<G2dPaletteEntryResult> entries;
    friend bool operator==(const G2dPaletteResult&, const G2dPaletteResult&) = default;
};
struct G2dAnimationBankSequenceResult final {
    std::uint32_t sequence_id = 0;
    std::string play_mode;
    std::uint32_t loop_start_frame_idx = 0;
    std::vector<G2dAnimationFrameResult> frames;
    friend bool operator==(const G2dAnimationBankSequenceResult&,
                           const G2dAnimationBankSequenceResult&) = default;
};

struct G2dAnimationBankResult final {
    std::vector<G2dAnimationBankSequenceResult> sequences;
    friend bool operator==(const G2dAnimationBankResult&, const G2dAnimationBankResult&) = default;
};

// One fixed-layout phonebook record projection: the raw contact fields
// of tel/pmtel_book.dat entries (20-byte records after the u32 count).
// Family/message-bank joins are recipe policy over these records.
struct ResdatResourceRecordResult final {
    std::uint32_t narc_id = 0;
    std::uint32_t file_id = 0;
    bool compressed = false;
    std::string sha1;
    // The resolved record's own list fields and the SHA-1 of its
    // decompressed member bytes (populated by resdat_frames exec).
    std::uint32_t object_id = 0;
    std::uint32_t vram = 0;
    std::uint32_t bank_count = 0;
    std::string decoded_sha1{};
    friend bool operator==(const ResdatResourceRecordResult&,
                           const ResdatResourceRecordResult&) = default;
};

// One full 24-byte resource-list record as projected by the
// records-projection form, in source order.
struct ResdatRecordProjection final {
    std::uint32_t object_id = 0;
    std::uint32_t narc_id = 0;
    std::uint32_t file_id = 0;
    bool compressed = false;
    std::uint32_t vram = 0;
    std::uint32_t bank_count = 0;
    friend bool operator==(const ResdatRecordProjection&, const ResdatRecordProjection&) = default;
};

// One 32-byte header row's object ids (char/palette/cell/animation).
struct ResdatHeaderSetProjection final {
    std::uint32_t character_id = 0;
    std::uint32_t palette_id = 0;
    std::uint32_t cell_id = 0;
    std::uint32_t animation_id = 0;
    friend bool operator==(const ResdatHeaderSetProjection&,
                           const ResdatHeaderSetProjection&) = default;
};

// The absolute palette owner the exec resolved for rendering.
struct ResdatAbsolutePaletteResult final {
    std::uint32_t object_id = 0;
    std::uint32_t narc_id = 0;
    std::uint32_t file_id = 0;
    std::uint32_t local_bank = 0;
    std::string decoded_sha1;
    friend bool operator==(const ResdatAbsolutePaletteResult&,
                           const ResdatAbsolutePaletteResult&) = default;
};

struct ResdatFrameResult final {
    std::string path;
    std::uint32_t sequence_id = 0;
    std::uint32_t frame_id = 0;
    std::uint32_t cell = 0;
    std::uint32_t duration = 0;
    std::string element;
    double scale_x = 0;
    double scale_y = 0;
    double rotation = 0;
    std::int32_t translate_x = 0;
    std::int32_t translate_y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    friend bool operator==(const ResdatFrameResult&, const ResdatFrameResult&) = default;
};

struct ResdatSequenceResult final {
    std::uint32_t sequence_id = 0;
    std::string play_mode;
    std::uint32_t loop_start_frame_idx = 0;
    std::vector<ResdatFrameResult> frames;
    friend bool operator==(const ResdatSequenceResult&, const ResdatSequenceResult&) = default;
};

struct ResdatFramesResult final {
    ResdatResourceRecordResult character;
    ResdatResourceRecordResult palette;
    ResdatResourceRecordResult cell;
    ResdatResourceRecordResult animation;
    std::vector<ResdatSequenceResult> sequences;
    std::string first_frame_path;
    // Records-projection fields (empty unless project_records was set):
    // the four lists in character/palette/cell/animation order and every
    // header row in source order.
    std::vector<std::vector<ResdatRecordProjection>> lists{};
    std::vector<ResdatHeaderSetProjection> header_sets{};
    std::optional<ResdatAbsolutePaletteResult> absolute_palette{};
    friend bool operator==(const ResdatFramesResult&, const ResdatFramesResult&) = default;
};

} // namespace portemon::runtime::producer
