// Synthetic Nitro G2D source projections grounded in ResourceCatalog.
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <string_view>
#include <vector>

namespace portemon::runtime::tests {
namespace {

void put_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
}

void put_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

void put_magic(std::vector<std::byte>& bytes, std::size_t offset, std::string_view magic) {
    for (std::size_t index = 0; index < magic.size(); ++index)
        bytes[offset + index] = static_cast<std::byte>(magic[index]);
}

std::vector<std::byte> ncgr_member(std::uint32_t depth, std::uint32_t tile_byte_count,
                                   std::uint32_t tile_offset, std::size_t payload_bytes) {
    const std::size_t block_size = 8U + 24U + payload_bytes;
    std::vector<std::byte> bytes(16U + block_size);
    put_magic(bytes, 0, "RGCN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0101U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "RAHC");
    put_u32(bytes, 20, static_cast<std::uint32_t>(block_size));
    put_u32(bytes, 28, depth);
    put_u32(bytes, 40, tile_byte_count);
    put_u32(bytes, 44, tile_offset);
    return bytes;
}

void ncgr_projection_matches_resource_catalog_fields() {
    const auto member = ncgr_member(3U, 32U, 24U, 32U);
    const auto decoded = nitro::g2d::decode_ncgr(member);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto projection = nitro::g2d::project_ncgr(decoded.value());
    PORTEMON_CHECK(projection.depth == 3U);
    PORTEMON_CHECK(projection.tile_byte_count == 32U);
    PORTEMON_CHECK(projection.tile_count == 1U);
}

void ncgr_projection_rejects_out_of_bounds_tile_region() {
    const auto member = ncgr_member(3U, 64U, 24U, 32U);
    const auto decoded = nitro::g2d::decode_ncgr(member);
    PORTEMON_CHECK(!decoded);
}

void nclr_projects_rgb555_palette_colors() {
    std::vector<std::byte> bytes(46U);
    put_magic(bytes, 0, "RLCN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "TTLP");
    put_u32(bytes, 20, 30U);
    put_u32(bytes, 24, 3U);
    put_u32(bytes, 32, 6U);
    put_u32(bytes, 36, 16U);
    put_u16(bytes, 40, 0x001fU);
    put_u16(bytes, 42, 0x03e0U);
    put_u16(bytes, 44, 0x7c00U);
    const auto decoded = nitro::g2d::decode_nclr(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().colors.size() == 3U);
    PORTEMON_CHECK(decoded.value().colors[0].r == 255U);
    PORTEMON_CHECK(decoded.value().colors[0].g == 0U);
    PORTEMON_CHECK(decoded.value().colors[0].b == 0U);
    PORTEMON_CHECK(decoded.value().colors[1].r == 0U);
    PORTEMON_CHECK(decoded.value().colors[1].g == 255U);
    PORTEMON_CHECK(decoded.value().colors[2].b == 255U);
}

void nclr_projects_resource_catalog_compact_palette_header() {
    std::vector<std::byte> bytes(42U);
    put_magic(bytes, 0, "NCLR");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "TTLP");
    put_u32(bytes, 20, 26U);
    bytes[24] = std::byte{3U};
    put_u16(bytes, 26, 3U);
    put_u32(bytes, 32, 12U);
    put_u16(bytes, 36, 0x001fU);
    put_u16(bytes, 38, 0x03e0U);
    put_u16(bytes, 40, 0x7c00U);
    const auto decoded = nitro::g2d::decode_nclr(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().depth == 3U);
    PORTEMON_CHECK(decoded.value().colors.size() == 3U);
    PORTEMON_CHECK(decoded.value().colors[0].r == 255U);
    PORTEMON_CHECK(decoded.value().colors[1].g == 255U);
    PORTEMON_CHECK(decoded.value().colors[2].b == 255U);
}

void nscr_projects_tile_bank_and_flip_fields() {
    std::vector<std::byte> bytes(38U);
    put_magic(bytes, 0, "RCSN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "NRCS");
    put_u32(bytes, 20, 22U);
    put_u16(bytes, 24, 8U);
    put_u16(bytes, 26, 8U);
    put_u32(bytes, 28, 0U);
    put_u32(bytes, 32, 2U);
    put_u16(bytes, 36, 0x3c07U);
    const auto decoded = nitro::g2d::decode_nscr(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto summary = nitro::g2d::summarize_nscr(decoded.value());
    PORTEMON_CHECK(summary.width == 8U && summary.height == 8U);
    PORTEMON_CHECK(summary.entry_count == 1U);
    PORTEMON_CHECK(summary.max_referenced_tile == 7U);
    PORTEMON_CHECK(summary.max_referenced_palette == 3U);
    PORTEMON_CHECK(summary.h_flip_count == 1U && summary.v_flip_count == 1U);
    PORTEMON_CHECK(decoded.value().entries.size() == 1U);
    if (!decoded.value().entries.empty()) {
        const auto& entry = decoded.value().entries[0];
        PORTEMON_CHECK(entry.tile == 7U && entry.palette == 3U);
        PORTEMON_CHECK(entry.flip_h && entry.flip_v);
    }
}

std::vector<std::byte> ncer_member(std::uint16_t attr0, std::uint16_t attr1, std::uint16_t attr2) {
    std::vector<std::byte> bytes(70U);
    put_magic(bytes, 0, "RECN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "KBEC");
    put_u32(bytes, 20, 54U);
    put_u16(bytes, 24, 1U);
    put_u16(bytes, 26, 0U);
    put_u32(bytes, 28, 0x20U);
    put_u16(bytes, 56, 1U);
    put_u32(bytes, 60, 0U);
    put_u16(bytes, 64, attr0);
    put_u16(bytes, 66, attr1);
    put_u16(bytes, 68, attr2);
    return bytes;
}

void ncer_projects_signed_oam_position_and_dimensions() {
    const auto member = ncer_member(0x00feU, 0x11fdU, 0x2009U);
    const auto decoded = nitro::g2d::decode_ncer(member);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto summary = nitro::g2d::summarize_ncer(decoded.value());
    PORTEMON_CHECK(summary.cell_count == 1U && summary.object_count == 1U);
    const auto& object = decoded.value().cells[0].objects[0];
    PORTEMON_CHECK(object.x == -3 && object.y == -2);
    PORTEMON_CHECK(object.tile == 9U && object.palette == 2U);
    PORTEMON_CHECK(object.shape == 0U && object.size == 0U);
    PORTEMON_CHECK(object.width == 8U && object.height == 8U);
    PORTEMON_CHECK(object.flip_h && !object.flip_v);
}

void ncer_projects_the_resource_catalog_shared_icon_cells() {
    std::vector<std::byte> bytes(76U);
    put_magic(bytes, 0, "RECN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "KBEC");
    put_u32(bytes, 20, 60U);
    put_u16(bytes, 24, 2U);
    put_u16(bytes, 26, 0U);
    put_u32(bytes, 28, 0x18U);
    put_u16(bytes, 48, 1U);
    put_u32(bytes, 52, 0U);
    put_u16(bytes, 56, 1U);
    put_u32(bytes, 60, 6U);
    const auto decoded = nitro::g2d::decode_ncer(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().cells.size() == 2U);
    PORTEMON_CHECK(decoded.value().cells[0].objects.size() == 1U);
    PORTEMON_CHECK(decoded.value().cells[1].objects.size() == 1U);
}

void ncer_rejects_reserved_shape_and_truncated_object_table() {
    const auto reserved_shape = ncer_member(0xc000U, 0U, 0U);
    PORTEMON_CHECK(!nitro::g2d::decode_ncer(reserved_shape));
    auto truncated = ncer_member(0U, 0U, 0U);
    put_u32(truncated, 60U, 0xfffffff0U);
    PORTEMON_CHECK(!nitro::g2d::decode_ncer(truncated));
}

std::vector<std::byte> nanr_member(std::uint32_t animation_type, std::uint32_t play_mode,
                                   std::uint16_t duration) {
    const std::size_t property_size = animation_type == 0U ? 2U : animation_type == 2U ? 8U : 16U;
    const std::size_t payload_size = 24U + 16U + 8U + property_size;
    std::vector<std::byte> bytes(16U + 8U + payload_size);
    put_magic(bytes, 0, "RNAN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "KNBA");
    put_u32(bytes, 20, static_cast<std::uint32_t>(8U + payload_size));
    put_u16(bytes, 24, 1U);
    put_u16(bytes, 26, 1U);
    put_u32(bytes, 28, 0x18U);
    put_u32(bytes, 32, 0x28U);
    put_u32(bytes, 36, 0x30U);
    put_u16(bytes, 48, 1U);
    put_u32(bytes, 52, 0x00010000U | animation_type);
    put_u32(bytes, 56, play_mode);
    put_u32(bytes, 60, 0U);
    put_u32(bytes, 64, 0U);
    put_u16(bytes, 68, duration);
    put_u16(bytes, 72, 4U);
    if (animation_type == 2U) {
        put_u16(bytes, 74, 0U);
        put_u16(bytes, 76, 0xfffeU);
        put_u16(bytes, 78, 3U);
    } else if (animation_type == 1U) {
        put_u16(bytes, 74, 0x4000U);
        put_u32(bytes, 76, 8192U);
        put_u32(bytes, 80, 2048U);
        put_u16(bytes, 84, 0xfffeU);
        put_u16(bytes, 86, 3U);
    }
    return bytes;
}

void nanr_projects_sequence_modes_and_rejects_invalid_loop() {
    const auto none = nitro::g2d::decode_nanr(nanr_member(0U, 1U, 6U));
    PORTEMON_CHECK(none);
    if (none) {
        const auto summary = nitro::g2d::summarize_nanr(none.value());
        PORTEMON_CHECK(summary.animation_count == 1U && summary.frame_count == 1U);
        PORTEMON_CHECK(summary.total_duration == 6U);
        const auto& frame = none.value().animations[0].frames[0];
        PORTEMON_CHECK(frame.cell == 4U && frame.duration == 6U);
        PORTEMON_CHECK(frame.element == "none");
    }
    const auto translate = nitro::g2d::decode_nanr(nanr_member(2U, 3U, 6U));
    PORTEMON_CHECK(translate);
    if (translate) {
        const auto& animation = translate.value().animations[0];
        const auto& frame = animation.frames[0];
        PORTEMON_CHECK(animation.play_mode == "reverse");
        PORTEMON_CHECK(frame.element == "translate");
        PORTEMON_CHECK(frame.translate_x == -2 && frame.translate_y == 3);
    }
    const auto affine = nitro::g2d::decode_nanr(nanr_member(1U, 4U, 6U));
    PORTEMON_CHECK(affine);
    if (affine) {
        const auto& animation = affine.value().animations[0];
        const auto& frame = animation.frames[0];
        PORTEMON_CHECK(animation.play_mode == "reverse_loop");
        PORTEMON_CHECK(frame.element == "affine");
        PORTEMON_CHECK(frame.translate_x == -2 && frame.translate_y == 3);
        PORTEMON_CHECK(frame.scale_x == 2.0 && frame.scale_y == 0.5);
        PORTEMON_CHECK(frame.rotation == 90.0);
    }
    PORTEMON_CHECK(!nitro::g2d::decode_nanr(nanr_member(0U, 2U, 0U)));
}

void ncer_rejects_aliased_object_lists_past_the_total_cap() {
    // Every cell aliases one shared 800-object list; the per-cell bounds
    // hold, so only a running total across cells can reject this file.
    constexpr std::size_t cell_count = 800;
    constexpr std::size_t object_count = 800;
    constexpr std::size_t table_offset = 0x20;
    constexpr std::size_t attributes_offset = table_offset + cell_count * 8U;
    constexpr std::size_t chunk_size = attributes_offset + object_count * 6U;
    std::vector<std::byte> bytes(16U + 8U + chunk_size);
    put_magic(bytes, 0, "RECN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "KBEC");
    put_u32(bytes, 20, static_cast<std::uint32_t>(8U + chunk_size));
    const std::size_t payload = 24U;
    put_u16(bytes, payload, static_cast<std::uint16_t>(cell_count));
    put_u16(bytes, payload + 2U, 0U);
    put_u32(bytes, payload + 4U, static_cast<std::uint32_t>(table_offset));
    for (std::size_t cell = 0; cell < cell_count; ++cell) {
        const std::size_t entry = payload + table_offset + cell * 8U;
        put_u16(bytes, entry, static_cast<std::uint16_t>(object_count));
        put_u32(bytes, entry + 4U, 0U);
    }
    PORTEMON_CHECK(!nitro::g2d::decode_ncer(bytes));
}

void nanr_rejects_aliased_frame_tables_past_the_total_cap() {
    // Every animation aliases the same 100-frame table; only a running
    // total across animations can reject this file.
    constexpr std::size_t animation_count = 3000;
    constexpr std::size_t frame_count = 100;
    constexpr std::size_t animations_offset = 0x18;
    constexpr std::size_t frames_offset = animations_offset + animation_count * 16U;
    constexpr std::size_t data_offset = frames_offset + frame_count * 8U;
    constexpr std::size_t chunk_size = data_offset + frame_count * 2U;
    std::vector<std::byte> bytes(16U + 8U + chunk_size);
    put_magic(bytes, 0, "RNAN");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 0x0100U);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 16U);
    put_u16(bytes, 14, 1U);
    put_magic(bytes, 16, "KNBA");
    put_u32(bytes, 20, static_cast<std::uint32_t>(8U + chunk_size));
    const std::size_t payload = 24U;
    put_u16(bytes, payload, static_cast<std::uint16_t>(animation_count));
    put_u16(bytes, payload + 2U, static_cast<std::uint16_t>(frame_count));
    put_u32(bytes, payload + 4U, static_cast<std::uint32_t>(animations_offset));
    put_u32(bytes, payload + 8U, static_cast<std::uint32_t>(frames_offset));
    put_u32(bytes, payload + 12U, static_cast<std::uint32_t>(data_offset));
    for (std::size_t frame = 0; frame < frame_count; ++frame) {
        put_u32(bytes, payload + frames_offset + frame * 8U,
                static_cast<std::uint32_t>(frame * 2U));
        put_u16(bytes, payload + frames_offset + frame * 8U + 4U, 1U);
        put_u16(bytes, payload + data_offset + frame * 2U, 0U);
    }
    for (std::size_t animation = 0; animation < animation_count; ++animation) {
        const std::size_t sequence = payload + animations_offset + animation * 16U;
        put_u16(bytes, sequence, static_cast<std::uint16_t>(frame_count));
        put_u16(bytes, sequence + 2U, 0U);
        put_u32(bytes, sequence + 4U, 0x00010000U);
        put_u32(bytes, sequence + 8U, 1U);
        put_u32(bytes, sequence + 12U, 0U);
    }
    PORTEMON_CHECK(!nitro::g2d::decode_nanr(bytes));
}

} // namespace

void nitro_g2d_tests() {
    ncgr_projection_matches_resource_catalog_fields();
    ncgr_projection_rejects_out_of_bounds_tile_region();
    nclr_projects_rgb555_palette_colors();
    nclr_projects_resource_catalog_compact_palette_header();
    nscr_projects_tile_bank_and_flip_fields();
    ncer_projects_signed_oam_position_and_dimensions();
    ncer_projects_the_resource_catalog_shared_icon_cells();
    ncer_rejects_reserved_shape_and_truncated_object_table();
    nanr_projects_sequence_modes_and_rejects_invalid_loop();
    ncer_rejects_aliased_object_lists_past_the_total_cap();
    nanr_rejects_aliased_frame_tables_past_the_total_cap();
}
} // namespace portemon::runtime::tests
