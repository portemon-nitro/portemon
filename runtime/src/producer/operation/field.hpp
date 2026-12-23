// Field camera/weather/emotes/message/font and field-cell result inputs.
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

struct FieldCameraOperation final {
    std::string cpu;
    std::uint32_t overlay_id;
    std::vector<std::uint32_t> pointer_file_offsets;
    std::uint32_t record_count;
    std::uint32_t record_size;
    std::uint32_t expected_table_ram_address;
    FileOutput profiles;
    FileOutput provenance;
    FileOutput marker;
};

struct FieldWeatherDate final {
    std::uint32_t month;
    std::uint32_t day;
    friend bool operator==(const FieldWeatherDate&, const FieldWeatherDate&) = default;
};

struct FieldWeatherOperation final {
    std::vector<FieldWeatherDate> diamond_dust_dates;
    std::uint32_t mt_silver_summit_map_id;
    std::uint32_t lake_of_rage_map_id;
    std::uint32_t defog_flag_id;
    std::uint32_t flash_flag_id;
    FileOutput catalog;
    FileOutput provenance;
    FileOutput marker;
};

struct FieldEmotesOperation final {
    std::string field_static_models_path;
    std::uint32_t exclamation_member_id;
    FileOutput model;
    FileOutput marker;
    SelectorIdOutput geometry;
    SelectorIdOutput textures;
};

struct FieldMessageGlyph final {
    std::uint16_t code;
    std::string text;
};

struct FieldMessageControlName final {
    std::uint16_t code;
    std::string name;
};

struct FieldMessageBankOperation final {
    std::string archive_path;
    std::string charmap_version;
    std::vector<FieldMessageGlyph> glyphs;
    std::vector<FieldMessageControlName> control_names;
    std::variant<FileOutput, IdOutput> bank_output;
};

// Selected decoded message entries from a message archive member (the
// archive carries the bank in `bank_id`, or selects the member itself via
// a `narc_member` archive source) or from a committed G4MSG dependency
// read through an explicit AssetRef. Exactly one input form is populated.
struct MessageEntriesOperation final {
    std::optional<RasterSourceInput> archive;
    std::optional<RasterAssetRef> asset_ref;
    std::optional<std::uint32_t> bank_id;
    std::vector<std::uint32_t> message_ids;
    // Bank mode: tokenize the whole bank (message_ids stays empty) and
    // project the bank member's SHA-1/size/entry-count facts beside the
    // entries; archive form only.
    bool bank_mode = false;
    // Bank payload publishing (bank mode only): the tokenized bank
    // payload writes at resources_output by resource_key.
    std::optional<SelectorIdOutput> resources_output;
    std::optional<std::string> resource_key;
    std::string charmap_version;
    std::vector<FieldMessageGlyph> glyphs;
    std::vector<FieldMessageControlName> control_names;
};

// Selected raw source facts for provenance: each selection names one ROM
// file or NARC member (or literal bytes) whose stored bytes are hashed
// natively; the result carries only role, SHA-1 and size per selection.
struct FieldFontGlyph final {
    std::uint16_t code;
    std::string text;
};

// One native field-font leaf: decode one selected font's glyph member
// and render its three images. Which fonts exist, their glyph members,
// focus palette slots and atlas packing are Lua recipe selections; the
// definition/provenance/marker assembly over the projected result is
// Lua finalizer policy (see FieldFontResult).
struct FieldFontOperation final {
    std::string archive_path;
    std::string archive_symbol;
    std::string archive_alias;
    std::uint32_t archive_narc_id;
    std::uint32_t font_id;
    std::uint32_t member_id;
    std::uint32_t focus_indicator_member_id;
    std::uint32_t palette_member_id;
    std::uint32_t atlas_glyphs_per_row;
    std::uint32_t focus_frame_width;
    std::uint32_t focus_frame_height;
    std::uint32_t focus_frame_count;
    std::uint32_t color_variant_count;
    std::uint32_t foreground_palette_index;
    std::uint32_t shadow_palette_index;
    std::vector<std::uint32_t> focus_palette_slots;
    std::vector<FieldFontGlyph> glyphs;
    FileOutput atlas;
    FileOutput mask_atlas;
    FileOutput focus_indicators;
};

struct FieldFontGlyphResult final {
    std::uint32_t code = 0;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::optional<std::uint32_t> advance = std::nullopt;
    friend bool operator==(const FieldFontGlyphResult&, const FieldFontGlyphResult&) = default;
};

struct FieldFontCharmapResult final {
    std::string text;
    std::uint32_t code = 0;
    friend bool operator==(const FieldFontCharmapResult&, const FieldFontCharmapResult&) = default;
};

struct FieldFontPaletteResult final {
    std::uint8_t r = 0;
    std::uint8_t g = 0;
    std::uint8_t b = 0;
    friend bool operator==(const FieldFontPaletteResult&, const FieldFontPaletteResult&) = default;
};

// Detached facts one field-font leaf computed that the Lua finalizer
// needs to assemble the font definition and provenance record: glyph
// definitions, single-character charmap, decoded palette, atlas
// geometry and the source member/archive hashes. The three rendered
// images are the leaf's committed files at the recorded paths.
struct FieldFontResult final {
    std::uint32_t font_id = 0;
    std::uint32_t member_id = 0;
    std::string sha1;
    std::string focus_indicator_member_sha1;
    std::string palette_member_sha1;
    std::string archive_sha1;
    std::uint32_t archive_file_id = 0;
    std::string archive_symbol;
    std::string archive_alias;
    std::uint32_t archive_narc_id = 0;
    std::string archive_path;
    std::uint32_t line_height = 0;
    std::uint32_t glyph_count = 0;
    std::uint32_t fallback_code = 0;
    std::uint32_t fixed_width = 0;
    std::uint32_t fixed_height = 0;
    std::uint32_t atlas_width = 0;
    std::uint32_t atlas_height = 0;
    std::uint32_t atlas_base_height = 0;
    std::uint32_t glyphs_per_row = 0;
    std::string atlas_path;
    std::string mask_atlas_path;
    std::string focus_indicators_path;
    std::vector<FieldFontGlyphResult> glyphs;
    std::vector<FieldFontCharmapResult> charmap;
    std::vector<FieldFontPaletteResult> palette;
    friend bool operator==(const FieldFontResult&, const FieldFontResult&) = default;
};
struct FieldCellGeometryReference final {
    std::string file;
    std::uint32_t draw_index;
    friend bool operator==(const FieldCellGeometryReference&,
                           const FieldCellGeometryReference&) = default;
};

struct FieldCellTextureReference final {
    std::string file;
    std::string texture_name;
    std::optional<std::string> palette_name;
    friend bool operator==(const FieldCellTextureReference&,
                           const FieldCellTextureReference&) = default;
};

using FieldCellTexture = std::variant<std::string, FieldCellTextureReference>;

struct FieldCellBatch final {
    FieldCellGeometryReference geometry;
    std::uint32_t material;
    std::uint32_t node;
    std::optional<std::string> transform_mode;
    std::optional<std::vector<double>> base_transform;
    std::string alpha_class;
    std::string cull_mode;
    std::string polygon_mode;
    std::uint8_t polygon_id;
    bool translucent_depth_write;
    bool depth_equal;
    std::uint8_t polygon_alpha;
    std::uint8_t light_mask;
    bool fog_enabled;
    bool far_clip_enabled;
    bool one_dot_enabled;
    friend bool operator==(const FieldCellBatch&, const FieldCellBatch&) = default;
};

struct FieldCellColor final {
    std::uint8_t r;
    std::uint8_t g;
    std::uint8_t b;
    std::uint8_t a;
    friend bool operator==(const FieldCellColor&, const FieldCellColor&) = default;
};

struct FieldCellWrap final {
    std::string x;
    std::string y;
    friend bool operator==(const FieldCellWrap&, const FieldCellWrap&) = default;
};

struct FieldCellFlip final {
    bool x;
    bool y;
    friend bool operator==(const FieldCellFlip&, const FieldCellFlip&) = default;
};

struct FieldCellAlphaUsage final {
    bool has_zero;
    bool has_partial;
    bool has_opaque;
    friend bool operator==(const FieldCellAlphaUsage&, const FieldCellAlphaUsage&) = default;
};

struct FieldCellSrtRotation final {
    std::int32_t sin;
    std::int32_t cos;
    friend bool operator==(const FieldCellSrtRotation&, const FieldCellSrtRotation&) = default;
};

struct FieldCellSrt final {
    std::int32_t trans_s;
    std::int32_t trans_t;
    std::int32_t scale_s;
    std::int32_t scale_t;
    std::optional<FieldCellSrtRotation> rot;
    bool scale_one;
    bool trans_one;
    bool rot_one;
    friend bool operator==(const FieldCellSrt&, const FieldCellSrt&) = default;
};

struct FieldCellTextureSwapStep final {
    FieldCellTexture texture;
    std::uint32_t duration_ticks;
    friend bool operator==(const FieldCellTextureSwapStep&,
                           const FieldCellTextureSwapStep&) = default;
};

struct FieldCellTextureSwap final {
    std::string name;
    std::vector<FieldCellTextureSwapStep> steps;
    friend bool operator==(const FieldCellTextureSwap&, const FieldCellTextureSwap&) = default;
};

struct FieldCellMaterial final {
    std::uint32_t id;
    std::string name;
    std::optional<FieldCellTexture> texture;
    FieldCellWrap wrap;
    FieldCellFlip flip;
    FieldCellColor diffuse;
    std::optional<std::array<std::array<std::uint8_t, 3>, 4>> colors;
    std::optional<std::uint32_t> texture_format;
    std::optional<FieldCellAlphaUsage> alpha_usage;
    std::uint32_t tex_width;
    std::uint32_t tex_height;
    std::uint32_t tex_mtx_mode;
    std::optional<FieldCellSrt> srt;
    std::optional<FieldCellTextureSwap> texture_swap;
    friend bool operator==(const FieldCellMaterial&, const FieldCellMaterial&) = default;
};

struct FieldCellCollisionReference final {
    std::uint32_t width;
    std::uint32_t height;
    std::string file;
    friend bool operator==(const FieldCellCollisionReference&,
                           const FieldCellCollisionReference&) = default;
};

struct FieldCellTerrainReference final {
    std::string schema;
    std::string file;
    friend bool operator==(const FieldCellTerrainReference&,
                           const FieldCellTerrainReference&) = default;
};

struct FieldCellBuildingInstance final {
    std::uint32_t placement_index;
    std::string model_key;
    std::vector<double> transform;
    std::optional<std::string> semantic_role;
    friend bool operator==(const FieldCellBuildingInstance&,
                           const FieldCellBuildingInstance&) = default;
};

struct FieldCellCalibration final {
    double model_extent_tiles_x;
    double model_extent_tiles_z;
    double pos_scale;
    friend bool operator==(const FieldCellCalibration&, const FieldCellCalibration&) = default;
};

struct FieldCellOrigin final {
    std::uint32_t x;
    double y;
    std::uint32_t z;
    friend bool operator==(const FieldCellOrigin&, const FieldCellOrigin&) = default;
};

struct FieldCellAnimationChannelCurve final {
    std::uint8_t rate;
    std::uint32_t limit;
    std::string storage;
    std::vector<std::int64_t> keys;
    friend bool operator==(const FieldCellAnimationChannelCurve&,
                           const FieldCellAnimationChannelCurve&) = default;
};

struct FieldCellAnimationChannel final {
    std::variant<std::int64_t, FieldCellAnimationChannelCurve> source;
    friend bool operator==(const FieldCellAnimationChannel&,
                           const FieldCellAnimationChannel&) = default;
};

struct FieldCellAnimationChannels final {
    FieldCellAnimationChannel trans_s;
    FieldCellAnimationChannel trans_t;
    FieldCellAnimationChannel rot;
    FieldCellAnimationChannel scale_s;
    FieldCellAnimationChannel scale_t;
    friend bool operator==(const FieldCellAnimationChannels&,
                           const FieldCellAnimationChannels&) = default;
};

struct FieldCellAnimationTarget final {
    std::string name;
    std::uint32_t index;
    FieldCellAnimationChannels channels;
    friend bool operator==(const FieldCellAnimationTarget&,
                           const FieldCellAnimationTarget&) = default;
};

struct FieldCellAnimationTrack final {
    std::string target;
    std::uint32_t target_index;
    friend bool operator==(const FieldCellAnimationTrack&,
                           const FieldCellAnimationTrack&) = default;
};

struct FieldCellTextureSrtClip final {
    std::string id;
    std::string name;
    std::string category;
    std::string kind;
    std::uint32_t frame_count;
    std::vector<FieldCellAnimationTrack> tracks;
    std::vector<std::string> semantic_names;
    std::vector<FieldCellAnimationTarget> targets;
    friend bool operator==(const FieldCellTextureSrtClip&,
                           const FieldCellTextureSrtClip&) = default;
};

struct FieldCellTerrainAnimations final {
    std::variant<bool, FieldCellTextureSrtClip> texture_srt;
    friend bool operator==(const FieldCellTerrainAnimations&,
                           const FieldCellTerrainAnimations&) = default;
};

struct FieldCellResult final {
    std::string schema;
    std::uint32_t matrix_member_id;
    std::uint32_t index;
    std::uint32_t x;
    std::uint32_t z;
    std::uint32_t map_header_id;
    bool headerless = false;
    FieldCellOrigin origin;
    std::uint32_t altitude;
    std::uint32_t land_data_member_id;
    std::uint32_t area_data_member_id;
    std::vector<FieldCellBatch> batches;
    std::vector<FieldCellMaterial> materials;
    FieldCellCollisionReference collision;
    FieldCellTerrainReference terrain;
    std::vector<FieldCellBuildingInstance> building_instances;
    FieldCellTerrainAnimations terrain_animations;
    FieldCellCalibration calibration;
    std::map<std::uint32_t, std::string> model_key_of;
    friend bool operator==(const FieldCellResult&, const FieldCellResult&) = default;
};
struct MessageEntryResult final {
    std::uint32_t id = 0;
    std::string text;
    std::vector<std::uint16_t> tokens;
    // Lossless oracle-shaped token records, populated in bank mode.
    bool has_token_records = false;
    LiteralValue token_records{};
    friend bool operator==(const MessageEntryResult&, const MessageEntryResult&) = default;
};

struct MessageEntriesResult final {
    std::vector<MessageEntryResult> entries;
    // Whole-bank facts, populated only in bank mode (empty/0 otherwise).
    std::string bank_sha1{};
    std::uint32_t bank_size = 0;
    std::uint32_t bank_entry_count = 0;
    friend bool operator==(const MessageEntriesResult&, const MessageEntriesResult&) = default;
};

} // namespace portemon::runtime::producer
