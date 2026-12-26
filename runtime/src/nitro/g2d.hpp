// Native Nitro G2D source projections shared by production and inspection.
#pragma once

#include "runtime/src/error.hpp"

#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::nitro::g2d {

struct NcgrProjection final {
    std::uint32_t depth;
    std::uint32_t tile_byte_count;
    std::uint32_t tile_count;
};

struct NcgrCharacter final {
    std::uint32_t depth;
    std::span<const std::byte> tiles;
};

struct RgbColor final {
    std::uint32_t r;
    std::uint32_t g;
    std::uint32_t b;
};

struct NclrPalette final {
    std::uint32_t depth;
    std::vector<RgbColor> colors;
    std::vector<std::uint16_t> color_words;
};

struct NscrEntry final {
    std::uint32_t tile;
    std::uint32_t palette;
    bool flip_h;
    bool flip_v;
};

struct NscrScreen final {
    std::uint32_t width;
    std::uint32_t height;
    std::vector<NscrEntry> entries;
    std::uint32_t color_mode = 0;
};

struct NscrSummary final {
    std::uint32_t width;
    std::uint32_t height;
    std::uint32_t entry_count;
    std::uint32_t max_referenced_tile;
    std::uint32_t max_referenced_palette;
    std::uint32_t h_flip_count;
    std::uint32_t v_flip_count;
};

struct NcerObject final {
    std::int32_t x;
    std::int32_t y;
    std::uint32_t tile;
    std::uint32_t palette;
    std::uint32_t shape;
    std::uint32_t size;
    std::uint32_t width;
    std::uint32_t height;
    bool flip_h;
    bool flip_v;
};

struct NcerCell final {
    std::vector<NcerObject> objects;
};

struct NcerBank final {
    std::vector<NcerCell> cells;
};

struct NcerSummary final {
    std::uint32_t cell_count;
    std::uint32_t object_count;
};

struct NanrFrame final {
    std::uint32_t cell;
    std::uint32_t duration;
    std::string element;
    std::int32_t translate_x;
    std::int32_t translate_y;
    double scale_x;
    double scale_y;
    double rotation;
};

struct NanrAnimation final {
    std::string play_mode;
    std::uint32_t loop_start_frame_index;
    std::uint64_t total_duration;
    std::vector<NanrFrame> frames;
};

struct NanrBank final {
    std::vector<NanrAnimation> animations;
};

struct NanrSummary final {
    std::uint32_t animation_count;
    std::uint64_t frame_count;
    std::uint64_t total_duration;
};

// Finds one payload block in a strict Nitro container: header, block
// walk, duplicate and fill checks run here once per file kind.
[[nodiscard]] Result<std::span<const std::byte>> find_block(std::span<const std::byte> bytes,
                                                            std::string_view file_magic,
                                                            std::string_view block_magic);

[[nodiscard]] Result<NcgrCharacter> decode_ncgr(std::span<const std::byte> bytes);
[[nodiscard]] NcgrProjection project_ncgr(const NcgrCharacter& decoded);
[[nodiscard]] Result<NclrPalette> decode_nclr(std::span<const std::byte> bytes);
[[nodiscard]] Result<NscrScreen> decode_nscr(std::span<const std::byte> bytes);
[[nodiscard]] NscrSummary summarize_nscr(const NscrScreen& decoded);
[[nodiscard]] Result<NcerBank> decode_ncer(std::span<const std::byte> bytes);
[[nodiscard]] NcerSummary summarize_ncer(const NcerBank& decoded);
[[nodiscard]] Result<NanrBank> decode_nanr(std::span<const std::byte> bytes);
[[nodiscard]] NanrSummary summarize_nanr(const NanrBank& decoded);

} // namespace portemon::runtime::nitro::g2d
