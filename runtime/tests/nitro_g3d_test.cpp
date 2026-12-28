// Synthetic Nitro G3D container semantics grounded in libs/nds NitroFile tests.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/map/terrain_conformer.hpp"
#include "runtime/src/producer/model/building.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

std::uint32_t read_u32(const std::vector<std::byte>& bytes, std::size_t offset) {
    std::uint32_t value = 0;
    for (std::size_t index = 0; index < 4; ++index)
        value |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset + index]))
                 << (index * 8U);
    return value;
}

std::vector<std::byte> fixture() {
    constexpr std::size_t first_offset = 0x18;
    constexpr std::size_t first_size = 12;
    constexpr std::size_t second_offset = first_offset + first_size;
    constexpr std::size_t total_size = second_offset + 8;
    std::vector<std::byte> bytes(total_size);
    put_magic(bytes, 0, "BMD0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(total_size));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 2);
    put_u32(bytes, 16, first_offset);
    put_u32(bytes, 20, second_offset);
    put_magic(bytes, first_offset, "MDL0");
    put_u32(bytes, first_offset + 4, static_cast<std::uint32_t>(first_size));
    put_magic(bytes, second_offset, "ZZZ0");
    put_u32(bytes, second_offset + 4, 8);
    return bytes;
}

std::vector<std::byte> dictionary_fixture(bool duplicate_names = false) {
    constexpr std::uint8_t count = 3;
    constexpr std::uint16_t unit_size = 4;
    constexpr std::uint16_t entry_offset = 24;
    constexpr std::uint16_t name_offset = 16;
    constexpr std::size_t dictionary_size = entry_offset + 4 + count * unit_size + count * 16;
    std::vector<std::byte> bytes(dictionary_size);
    bytes[0] = std::byte{0};
    bytes[1] = static_cast<std::byte>(count);
    put_u16(bytes, 2, static_cast<std::uint16_t>(dictionary_size));
    put_u16(bytes, 6, entry_offset);
    put_u16(bytes, entry_offset, unit_size);
    put_u16(bytes, entry_offset + 2, name_offset);
    put_u32(bytes, entry_offset + 4, 0x11);
    put_u32(bytes, entry_offset + 8, 0x22);
    put_u32(bytes, entry_offset + 12, 0x33);
    const std::array<std::string_view, 3> names{"alpha", duplicate_names ? "alpha" : "beta",
                                                "gamma"};
    const std::size_t names_start = entry_offset + name_offset;
    for (std::size_t index = 0; index < names.size(); ++index)
        put_magic(bytes, names_start + index * 16, names[index]);
    return bytes;
}

std::vector<std::byte> nsbta_fixture(bool curve = false, std::uint16_t frame_count = 2,
                                     std::uint8_t rate = 1, bool fx16 = true,
                                     bool rotation = false) {
    constexpr std::size_t section_offset = 20;
    const std::size_t key_count =
        curve ? static_cast<std::size_t>((frame_count - 1U) / rate + 1U +
                                         ((frame_count - 1U) % rate == 0 ? 0U : 1U))
              : 0U;
    const std::size_t key_stride = rotation || !fx16 ? 4U : 2U;
    const std::size_t section_size = curve ? 132U + key_count * key_stride : 140U;
    const std::size_t file_size = section_offset + section_size;
    std::vector<std::byte> bytes(file_size);
    put_magic(bytes, 0, "BTA0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(file_size));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    put_magic(bytes, section_offset, "SRT0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t section = section_offset;
    const std::size_t dictionary = section + 8;
    bytes[dictionary + 1] = std::byte{1};
    put_u16(bytes, dictionary + 2, 40);
    put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, 48);
    put_magic(bytes, entry + 8, "area_clip");
    const std::size_t record = section + 48;
    put_u16(bytes, record + 4, frame_count);
    bytes[record + 9] = std::byte{1};
    put_u16(bytes, record + 14, 16);
    const std::size_t table = record + 24;
    put_u16(bytes, table, 40);
    put_u16(bytes, table + 2, 44);
    const std::size_t target = record + 28;
    const std::array<std::uint32_t, 5> constants{0x1000, 0x1000, 0x10000000, 0, 0};
    for (std::size_t channel = 0; channel < constants.size(); ++channel) {
        const std::size_t at = target + channel * 8;
        const bool curve_channel = curve && channel == (rotation ? 2U : 4U);
        const std::uint32_t flag = static_cast<std::uint32_t>(frame_count) |
                                   (fx16 ? 0x10000000U : 0U) |
                                   (rate == 2   ? 0x40000000U
                                    : rate == 4 ? 0x80000000U
                                                : 0U);
        put_u32(bytes, at, curve_channel ? flag : 0x20000000U);
        put_u32(bytes, at + 4, curve_channel ? 84U : constants[channel]);
    }
    put_magic(bytes, record + 68, "map_tex");
    if (curve) {
        for (std::size_t index = 0; index < key_count; ++index) {
            const std::size_t at = record + 84U + index * key_stride;
            if (rotation) {
                const std::array<std::uint32_t, 3> words{0xf0008000U, 0x80007fffU, 0x7fff0001U};
                put_u32(bytes, at, words[index % words.size()]);
            } else if (fx16) {
                put_u16(bytes, at, static_cast<std::uint16_t>(index == 0 ? 0xffffU : index));
            } else {
                const std::array<std::uint32_t, 3> words{0xf0000000U, 0x80000000U, 0x7fffffffU};
                put_u32(bytes, at, words[index % words.size()]);
            }
        }
    }
    return bytes;
}

std::vector<std::byte> nsbca_identity_fixture() {
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 76;
    constexpr std::size_t record_offset = section_offset + 48;
    std::vector<std::byte> bytes(section_offset + section_size);
    put_magic(bytes, 0, "BCA0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    put_magic(bytes, section_offset, "JNT0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t dictionary = section_offset + 8;
    bytes[dictionary + 1] = std::byte{1};
    put_u16(bytes, dictionary + 2, 40);
    put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, 48);
    put_magic(bytes, entry + 8, "field_clip");
    put_magic(bytes, record_offset, std::string_view("J\0AC", 4));
    put_u16(bytes, record_offset + 4, 7);
    put_u16(bytes, record_offset + 6, 1);
    put_u32(bytes, record_offset + 8, 3);
    put_u32(bytes, record_offset + 12, 0x18);
    put_u32(bytes, record_offset + 16, 0x18);
    put_u16(bytes, record_offset + 20, 0x18);
    put_u32(bytes, record_offset + 0x18, 0x01000001U);
    return bytes;
}

std::vector<std::byte> nsbca_curve_fixture() {
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 48 + 0x56;
    constexpr std::size_t record_offset = section_offset + 48;
    std::vector<std::byte> bytes(section_offset + section_size);
    put_magic(bytes, 0, "BCA0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    put_magic(bytes, section_offset, "JNT0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t dictionary = section_offset + 8;
    bytes[dictionary + 1] = std::byte{1};
    put_u16(bytes, dictionary + 2, 40);
    put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, 48);
    put_magic(bytes, entry + 8, "field_curve");
    put_magic(bytes, record_offset, std::string_view("J\0AC", 4));
    put_u16(bytes, record_offset + 4, 2);
    put_u16(bytes, record_offset + 6, 1);
    put_u32(bytes, record_offset + 8, 3);
    put_u32(bytes, record_offset + 12, 0x40);
    put_u32(bytes, record_offset + 16, 0x18);
    put_u16(bytes, record_offset + 20, 0x18);
    const std::size_t target = record_offset + 0x18;
    put_u32(bytes, target, 0x00000430U);
    put_u32(bytes, target + 4, 0x20020000U);
    put_u32(bytes, target + 8, 0x4c);
    put_u32(bytes, target + 12, 0x1000);
    put_u32(bytes, target + 16, 0x2000);
    put_u32(bytes, target + 20, 0x20020000U);
    put_u32(bytes, target + 24, 0x50);
    put_u16(bytes, record_offset + 0x40, 0x2000U);
    put_u16(bytes, record_offset + 0x42, 0x1000U);
    put_u16(bytes, record_offset + 0x44, 0);
    put_u16(bytes, record_offset + 0x46, 0x2000U);
    put_u16(bytes, record_offset + 0x48, 0);
    put_u16(bytes, record_offset + 0x4a, 0x1000U);
    // Key arrays follow the tables; the last one also holds a trailing pad word.
    put_u16(bytes, record_offset + 0x4c, 0xffffU);
    put_u16(bytes, record_offset + 0x4e, 1);
    put_u16(bytes, record_offset + 0x50, 0x8000U);
    put_u16(bytes, record_offset + 0x52, 0x8001U);
    put_u16(bytes, record_offset + 0x54, 0);
    return bytes;
}

std::vector<std::byte> nsbtp_fixture() {
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 48 + 0x70;
    constexpr std::size_t record = section_offset + 48;
    std::vector<std::byte> bytes(section_offset + section_size);
    put_magic(bytes, 0, "BTP0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    put_magic(bytes, section_offset, "PAT0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t dictionary = section_offset + 8;
    bytes[dictionary + 1] = std::byte{1};
    put_u16(bytes, dictionary + 2, 40);
    put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, 48);
    put_magic(bytes, entry + 8, "field_pat");
    put_u32(bytes, record, 0x70);
    put_u16(bytes, record + 4, 12);
    bytes[record + 6] = std::byte{1};
    bytes[record + 7] = std::byte{1};
    put_u16(bytes, record + 8, 0x50);
    put_u16(bytes, record + 10, 0x60);
    bytes[record + 13] = std::byte{1};
    put_u16(bytes, record + 18, 0x10);
    put_u32(bytes, record + 20, 0x17f);
    const std::size_t table = record + 0x1c;
    put_u16(bytes, table, 8);
    put_u16(bytes, table + 2, 12);
    const std::size_t target = table + 4;
    put_u32(bytes, target, 1);
    put_u16(bytes, target + 4, 0x1000);
    put_u16(bytes, target + 6, 0x40);
    put_magic(bytes, table + 12, "tex0");
    put_u16(bytes, record + 0x40, 0);
    bytes[record + 0x43] = std::byte{0xff};
    put_magic(bytes, record + 0x50, "tex0");
    put_magic(bytes, record + 0x60, "pal0");
    return bytes;
}

std::vector<std::byte> nsbma_fixture() {
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 48 + 0x90;
    constexpr std::size_t record = section_offset + 48;
    std::vector<std::byte> bytes(section_offset + section_size);
    put_magic(bytes, 0, "BMA0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    put_magic(bytes, section_offset, "MAT0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t dictionary = section_offset + 8;
    bytes[dictionary + 1] = std::byte{1};
    put_u16(bytes, dictionary + 2, 40);
    put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, 48);
    put_magic(bytes, entry + 8, "material_anim");
    put_u32(bytes, record, 0x90);
    put_u16(bytes, record + 4, 8);
    bytes[record + 9] = std::byte{1};
    put_u16(bytes, record + 14, 0x20);
    const std::size_t table = record + 0x28;
    put_u16(bytes, table, 20);
    put_u16(bytes, table + 2, 24);
    const std::size_t target = record + 0x2c;
    put_u32(bytes, target, 0x20001234U);
    put_u32(bytes, target + 4, 0x00020060U);
    put_u32(bytes, target + 8, 0x20005678U);
    put_u32(bytes, target + 12, 0x20009abcU);
    put_u32(bytes, target + 16, 0x00010070U);
    put_magic(bytes, table + 24, "mat0");
    put_u16(bytes, record + 0x60, 0x7c1fU);
    put_u16(bytes, record + 0x62, 0x03e0U);
    bytes[record + 0x70] = std::byte{31};
    return bytes;
}

void nsbca_projects_named_whole_identity_targets() {
    const auto decoded = nitro::g3d::decode_nsbca(nsbca_identity_fixture());
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 1);
    if (decoded.value().size() != 1)
        return;
    const auto& animation = decoded.value().front();
    PORTEMON_CHECK(animation.name == "field_clip");
    PORTEMON_CHECK(animation.frame_count == 7);
    PORTEMON_CHECK(animation.targets.size() == 1);
    if (animation.targets.size() == 1) {
        const auto& target = animation.targets.front();
        PORTEMON_CHECK(target.node_index == 1);
        PORTEMON_CHECK(target.trans[0].source == nitro::g3d::JointChannelSource::identity);
        PORTEMON_CHECK(target.rot.source == nitro::g3d::JointChannelSource::identity);
        PORTEMON_CHECK(target.scale[2].source == nitro::g3d::JointChannelSource::identity);
    }
}

void nsbca_projects_curve_storage_and_rejects_out_of_bounds_keys() {
    auto bytes = nsbca_curve_fixture();
    const auto decoded = nitro::g3d::decode_nsbca(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto& animation = decoded.value().front();
    PORTEMON_CHECK(animation.name == "field_curve");
    PORTEMON_CHECK(animation.targets.size() == 1);
    if (animation.targets.size() == 1) {
        const auto& target = animation.targets.front();
        PORTEMON_CHECK(target.trans[0].source == nitro::g3d::JointChannelSource::curve);
        PORTEMON_CHECK(target.trans[0].curve.has_value());
        const auto& trans_curve = target.trans[0].curve;
        if (trans_curve) {
            PORTEMON_CHECK(trans_curve->storage == "fx16");
            PORTEMON_CHECK(trans_curve->keys ==
                           std::vector<std::vector<std::int64_t>>({{-1}, {1}}));
        }
        PORTEMON_CHECK(target.rot.source == nitro::g3d::JointChannelSource::curve);
        PORTEMON_CHECK(target.rot.curve &&
                       target.rot.curve->keys ==
                           std::vector<std::vector<std::int64_t>>({{0x8000}, {0x8001}, {0}}));
        // The last curve's keys run to the end of the section, past its frame count.
        PORTEMON_CHECK(target.rot.curve && target.rot.curve->limit == 2U);
        PORTEMON_CHECK(target.trans[1].value == 0x1000U);
        PORTEMON_CHECK(target.scale[0].source == nitro::g3d::JointChannelSource::model);
    }
    PORTEMON_CHECK(animation.rot_data.size() == 2);
    PORTEMON_CHECK(animation.pivot_data.size() == 1);

    put_u32(bytes, 20 + 48 + 0x18 + 8, 0xffffU);
    PORTEMON_CHECK(!nitro::g3d::decode_nsbca(bytes));
}

void nsbtp_projects_target_keys_and_texture_palette_names() {
    const auto decoded = nitro::g3d::decode_nsbtp(nsbtp_fixture());
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 1);
    if (decoded.value().size() != 1)
        return;
    const auto& animation = decoded.value().front();
    PORTEMON_CHECK(animation.name == "field_pat");
    PORTEMON_CHECK(animation.frame_count == 12);
    PORTEMON_CHECK(animation.texture_names == std::vector<std::string>({"tex0"}));
    PORTEMON_CHECK(animation.palette_names == std::vector<std::string>({"pal0"}));
    PORTEMON_CHECK(animation.targets.size() == 1);
    if (animation.targets.size() == 1) {
        const auto& target = animation.targets.front();
        PORTEMON_CHECK(target.name == "tex0");
        PORTEMON_CHECK(target.rate == 0x1000);
        PORTEMON_CHECK(target.keys.size() == 1);
        if (target.keys.size() == 1) {
            PORTEMON_CHECK(target.keys[0].frame == 0);
            PORTEMON_CHECK(target.keys[0].texture_index == 0);
            PORTEMON_CHECK(target.keys[0].palette_index == 0xff);
        }
    }
    auto malformed = nsbtp_fixture();
    put_u16(malformed, 20 + 48 + 0x1c + 4 + 6, 0xffffU);
    PORTEMON_CHECK(!nitro::g3d::decode_nsbtp(malformed));
}

void nsbma_projects_material_channel_constants_and_curve_keys() {
    const auto decoded = nitro::g3d::decode_nsbma(nsbma_fixture());
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 1);
    const auto& animation = decoded.value()[0];
    PORTEMON_CHECK(animation.name == "material_anim");
    PORTEMON_CHECK(animation.frame_count == 8);
    PORTEMON_CHECK(animation.targets.size() == 1);
    const auto& target = animation.targets[0];
    PORTEMON_CHECK(target.name == "mat0");
    PORTEMON_CHECK(target.channels[0].source == nitro::g3d::MaterialChannelSource::constant);
    PORTEMON_CHECK(target.channels[0].value == 0x1234U);
    PORTEMON_CHECK(target.channels[1].source == nitro::g3d::MaterialChannelSource::curve);
    PORTEMON_CHECK(target.channels[1].rate == 1);
    PORTEMON_CHECK(target.channels[1].limit == 2);
    PORTEMON_CHECK(target.channels[1].keys == std::vector<std::uint16_t>({0x7c1fU, 0x03e0U}));
    PORTEMON_CHECK(target.channels[4].alpha);
    PORTEMON_CHECK(target.channels[4].keys == std::vector<std::uint16_t>({31U}));
    auto malformed = nsbma_fixture();
    put_u32(malformed, 20 + 48 + 0x2c + 4, 0x0002ffffU);
    PORTEMON_CHECK(!nitro::g3d::decode_nsbma(malformed));
    // A zero frame count is malformed, as in the sibling decoders.
    auto zero_frames = nsbma_fixture();
    put_u16(zero_frames, 20 + 48 + 4, 0);
    PORTEMON_CHECK(!nitro::g3d::decode_nsbma(zero_frames));
    // A curve channel with a zero key offset is an absent channel.
    auto absent_channel = nsbma_fixture();
    put_u32(absent_channel, 20 + 48 + 0x2c + 4, 0x00020000U);
    PORTEMON_CHECK(!nitro::g3d::decode_nsbma(absent_channel));
}

void nsbca_rejects_aliased_targets_beyond_the_node_limit() {
    // Every target offset aliases the one curve target record; the
    // decoded element count is capped at the format's node limit.
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t record_offset = section_offset + 48;
    constexpr std::uint16_t target_count = 300;
    auto bytes = nsbca_curve_fixture();
    // Preserve the one curve target record, then rebuild the section
    // with a 300-entry target table whose entries all alias that copy.
    const std::vector<std::byte> target_record(
        bytes.begin() + static_cast<std::ptrdiff_t>(record_offset + 0x18),
        bytes.begin() + static_cast<std::ptrdiff_t>(record_offset + 0x40));
    const std::size_t table_end = record_offset + 20U + static_cast<std::size_t>(target_count) * 2U;
    bytes.resize(table_end + target_record.size() + 0x40);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(bytes.size() - section_offset));
    put_u16(bytes, record_offset + 6, target_count);
    const auto alias_offset = static_cast<std::uint16_t>(table_end - record_offset);
    for (std::size_t index = 0; index < target_count; ++index)
        put_u16(bytes, record_offset + 20U + index * 2U, alias_offset);
    std::copy(target_record.begin(), target_record.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(table_end));
    PORTEMON_CHECK(!nitro::g3d::decode_nsbca(bytes));
}

void nsbta_srt0_projects_typed_constant_and_curve_channels() {
    const auto decoded = nitro::g3d::decode_nsbta(nsbta_fixture(true));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 1);
    if (decoded.value().size() != 1)
        return;
    const auto& clip = decoded.value().front();
    PORTEMON_CHECK(clip.name == "area_clip");
    PORTEMON_CHECK(clip.frame_count == 2);
    PORTEMON_CHECK(clip.targets.size() == 1);
    if (clip.targets.size() == 1) {
        const auto& target = clip.targets.front();
        PORTEMON_CHECK(target.name == "map_tex");
        PORTEMON_CHECK(std::get<std::uint32_t>(target.scale_s) == 0x1000U);
        const auto& translation = std::get<nitro::g3d::SrtCurve>(target.trans_t);
        PORTEMON_CHECK(translation.rate == 1);
        PORTEMON_CHECK(translation.limit == 2);
        PORTEMON_CHECK(translation.storage == "fx16");
        PORTEMON_CHECK(translation.keys == std::vector<std::int64_t>({-1, 1}));
    }
    constexpr std::size_t section_offset = 20;
    auto malformed = nsbta_fixture();
    malformed[section_offset + 48 + 28 + 16] = std::byte{0};
    malformed[section_offset + 48 + 28 + 17] = std::byte{0};
    malformed[section_offset + 48 + 28 + 18] = std::byte{0};
    malformed[section_offset + 48 + 28 + 19] = std::byte{0};
    PORTEMON_CHECK(!nitro::g3d::decode_nsbta(malformed));
}

void nsbta_srt0_preserves_rate_storage_and_packed_rotation_keys() {
    const auto half = nitro::g3d::decode_nsbta(nsbta_fixture(true, 8, 2, true));
    PORTEMON_CHECK(half);
    if (half) {
        const auto& curve =
            std::get<nitro::g3d::SrtCurve>(half.value().front().targets.front().trans_t);
        PORTEMON_CHECK(curve.rate == 2);
        PORTEMON_CHECK(curve.keys == std::vector<std::int64_t>({-1, 1, 2, 3, 4}));
    }

    const auto quarter = nitro::g3d::decode_nsbta(nsbta_fixture(true, 8, 4, false));
    PORTEMON_CHECK(quarter);
    if (quarter) {
        const auto& curve =
            std::get<nitro::g3d::SrtCurve>(quarter.value().front().targets.front().trans_t);
        PORTEMON_CHECK(curve.rate == 4);
        PORTEMON_CHECK(curve.storage == "fx32");
        PORTEMON_CHECK(curve.keys ==
                       std::vector<std::int64_t>({0xf0000000U, 0x80000000U, 0x7fffffffU}));
    }

    const auto rotation = nitro::g3d::decode_nsbta(nsbta_fixture(true, 8, 4, true, true));
    PORTEMON_CHECK(rotation);
    if (rotation) {
        const auto& curve =
            std::get<nitro::g3d::SrtCurve>(rotation.value().front().targets.front().rot);
        PORTEMON_CHECK(curve.storage == "fx16");
        PORTEMON_CHECK(curve.keys ==
                       std::vector<std::int64_t>({0xf0008000U, 0x80007fffU, 0x7fff0001U}));
    }
}

void nsbta_srt0_bounds_each_curve_at_the_next_channel_key_base() {
    auto bytes = nsbta_fixture(true, 2, 1, true);
    constexpr std::size_t record = 20 + 48;
    constexpr std::uint32_t curve_fx16 = 0x10000002U;
    put_u32(bytes, record + 28, curve_fx16);
    put_u32(bytes, record + 32, 84);
    put_u32(bytes, record + 60, curve_fx16);
    put_u32(bytes, record + 64, 86);

    const auto decoded = nitro::g3d::decode_nsbta(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto& target = decoded.value().front().targets.front();
    const auto& scale_s = std::get<nitro::g3d::SrtCurve>(target.scale_s);
    const auto& trans_t = std::get<nitro::g3d::SrtCurve>(target.trans_t);
    PORTEMON_CHECK(scale_s.limit == 2);
    PORTEMON_CHECK(scale_s.keys == std::vector<std::int64_t>({-1}));
    PORTEMON_CHECK(trans_t.limit == 2);
    PORTEMON_CHECK(trans_t.keys == std::vector<std::int64_t>({1}));
}

std::vector<std::byte> mdl0_fixture(std::uint32_t model_offset = 48, bool include_mdl0 = true) {
    constexpr std::size_t file_header_size = 16;
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 478;
    constexpr std::size_t file_size = section_offset + section_size;
    std::vector<std::byte> bytes(file_size);
    put_magic(bytes, 0, "BMD0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(file_size));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, file_header_size, section_offset);
    put_magic(bytes, section_offset, include_mdl0 ? "MDL0" : "ZZZ0");
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));

    const std::size_t section = section_offset;
    const std::size_t dict = section + 8;
    bytes[dict + 1] = std::byte{1};
    put_u16(bytes, dict + 2, 36);
    put_u16(bytes, dict + 6, 16);
    const std::size_t entry = dict + 16;
    put_u16(bytes, entry, 4);
    put_u16(bytes, entry + 2, 8);
    put_u32(bytes, entry + 4, model_offset);
    put_magic(bytes, entry + 8, "model0");
    put_u32(bytes, section + 48, 430);
    put_u32(bytes, section + 48 + 4, 108);
    put_u32(bytes, section + 48 + 8, 168);
    put_u32(bytes, section + 48 + 12, 338);
    bytes[section + 48 + 0x14] = std::byte{0};
    bytes[section + 48 + 0x15] = std::byte{0};
    bytes[section + 48 + 0x16] = std::byte{1};
    bytes[section + 48 + 0x17] = std::byte{1};
    bytes[section + 48 + 0x18] = std::byte{1};
    bytes[section + 48 + 0x19] = std::byte{1};
    put_u32(bytes, section + 48 + 0x1c, 0x2000);
    put_u32(bytes, section + 48 + 0x20, 0x800);
    put_u16(bytes, section + 48 + 0x24, 3);
    put_u16(bytes, section + 48 + 0x26, 1);
    put_u16(bytes, section + 48 + 0x28, 1);
    put_u16(bytes, section + 48 + 0x2a, 0);
    put_u16(bytes, section + 48 + 0x2c, 0x1000);
    put_u16(bytes, section + 48 + 0x2e, 0x2000);
    put_u16(bytes, section + 48 + 0x30, 0x3000);
    put_u16(bytes, section + 48 + 0x32, 0x4000);
    put_u16(bytes, section + 48 + 0x34, 0x5000);
    put_u16(bytes, section + 48 + 0x36, 0x6000);
    put_u32(bytes, section + 48 + 0x38, 0x800);
    put_u32(bytes, section + 48 + 0x3c, 0x400);
    const std::size_t node_dict = section + 48 + 0x40;
    bytes[node_dict + 1] = std::byte{1};
    put_u16(bytes, node_dict + 2, 36);
    put_u16(bytes, node_dict + 6, 16);
    put_u16(bytes, node_dict + 16, 4);
    put_u16(bytes, node_dict + 18, 8);
    put_u32(bytes, node_dict + 20, 40);
    put_magic(bytes, node_dict + 24, "root");
    put_u16(bytes, node_dict + 40, 0x0007);
    const std::array<std::byte, 18> sbc_bytes{
        std::byte{0x06}, std::byte{0}, std::byte{0},    std::byte{0},    std::byte{0x02},
        std::byte{0},    std::byte{1}, std::byte{0x0b}, std::byte{0x04}, std::byte{0},
        std::byte{0x05}, std::byte{0}, std::byte{0x2b}, std::byte{0x04}, std::byte{0},
        std::byte{0x05}, std::byte{0}, std::byte{0x01},
    };
    std::copy(sbc_bytes.begin(), sbc_bytes.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(section + 48 + 108));
    const std::size_t shape_dict = section + 48 + 338;
    bytes[shape_dict + 1] = std::byte{1};
    put_u16(bytes, shape_dict + 2, 36);
    put_u16(bytes, shape_dict + 6, 16);
    put_u16(bytes, shape_dict + 16, 4);
    put_u16(bytes, shape_dict + 18, 8);
    put_u32(bytes, shape_dict + 20, 40);
    put_magic(bytes, shape_dict + 24, "shp0");
    const std::size_t shape_data = shape_dict + 40;
    put_u32(bytes, shape_data + 8, 16);
    put_u32(bytes, shape_data + 12, 36);
    bytes[shape_data + 16] = std::byte{0x40};
    bytes[shape_data + 17] = std::byte{0x23};
    bytes[shape_data + 18] = std::byte{0x23};
    bytes[shape_data + 19] = std::byte{0x23};
    put_u32(bytes, shape_data + 20, 0);
    put_u32(bytes, shape_data + 24, 0);
    put_u32(bytes, shape_data + 28, 0);
    put_u32(bytes, shape_data + 32, 0x2000);
    put_u32(bytes, shape_data + 36, 0);
    put_u32(bytes, shape_data + 40, 0x30000000);
    put_u32(bytes, shape_data + 44, 0);
    put_u32(bytes, shape_data + 48, 0);
    bytes[shape_data + 48] = std::byte{0x41};
    bytes[shape_data + 49] = std::byte{0};
    bytes[shape_data + 50] = std::byte{0};
    bytes[shape_data + 51] = std::byte{0};
    const std::size_t material_base = section + 48 + 168;
    put_u16(bytes, material_base, 44);
    put_u16(bytes, material_base + 2, 84);
    const std::size_t material_dict = material_base + 4;
    bytes[material_dict + 1] = std::byte{1};
    put_u16(bytes, material_dict + 2, 40);
    put_u16(bytes, material_dict + 6, 16);
    put_u16(bytes, material_dict + 16, 4);
    put_u16(bytes, material_dict + 18, 8);
    put_u16(bytes, material_dict + 20, 126);
    put_magic(bytes, material_dict + 24, "mat0");
    for (const auto [dict_offset, name] :
         {std::pair<std::size_t, std::string_view>{44, "tex0"}, {84, "pal0"}}) {
        const std::size_t binding_dict = material_base + dict_offset;
        bytes[binding_dict + 1] = std::byte{1};
        put_u16(bytes, binding_dict + 2, 40);
        put_u16(bytes, binding_dict + 6, 16);
        put_u16(bytes, binding_dict + 16, 4);
        put_u16(bytes, binding_dict + 18, 8);
        put_u16(bytes, binding_dict + 20, 126);
        bytes[binding_dict + 22] = std::byte{1};
        put_magic(bytes, binding_dict + 24, name);
    }
    const std::size_t material = material_base + 126;
    put_u16(bytes, material + 2, 0x2c);
    put_u32(bytes, material + 4, 0x03e0801f);
    put_u32(bytes, material + 8, 0x3def7c00);
    put_u32(bytes, material + 12, 0x001f00c1);
    put_u32(bytes, material + 16, 0xffffffff);
    put_u32(bytes, material + 20, 0x30000);
    put_u32(bytes, material + 24, 0xffffffff);
    put_u16(bytes, material + 30, 0x140);
    put_u16(bytes, material + 32, 8);
    put_u16(bytes, material + 34, 8);
    put_u32(bytes, material + 36, 0x1000);
    put_u32(bytes, material + 40, 0x1000);
    return bytes;
}

std::vector<std::byte> mdl0_nodemix_fixture() {
    auto bytes = mdl0_fixture();
    constexpr std::size_t model_base = 20 + 48;
    put_u32(bytes, model_base + 16, 338);
    const std::array<std::uint8_t, 26> commands{0x26, 0,    0, 0,    1, 0x26, 0,   0,   0,
                                                2,    0x09, 0, 2,    1, 0,    128, 2,   0,
                                                128,  0x03, 0, 0x04, 0, 0x05, 0,   0x01};
    for (std::size_t index = 0; index < commands.size(); ++index)
        bytes[model_base + 108U + index] = static_cast<std::byte>(commands[index]);
    // Rigid bind pose: the inverse normal matrix is the linear part of the
    // inverse position matrix, while the inverse position translation is
    // nonzero (the inverse normal matrix carries no translation).
    const std::array<std::uint32_t, 21> words{0x1000, 0,      0,      0,      0x1000, 0, 0, 0,
                                              0x1000, 0x2000, 0x3000, 0x4000, 0x1000, 0, 0, 0,
                                              0x1000, 0,      0,      0,      0x1000};
    for (std::size_t index = 0; index < words.size(); ++index)
        put_u32(bytes, model_base + 338U + index * 4U, words[index]);
    return bytes;
}

struct GxCommand final {
    std::uint8_t opcode;
    std::vector<std::uint32_t> parameters;
};

std::vector<std::byte> packed_gx(std::span<const GxCommand> commands) {
    std::vector<std::byte> bytes;
    for (std::size_t group = 0; group < commands.size(); group += 4U) {
        const std::size_t group_start = bytes.size();
        bytes.resize(group_start + 4U);
        for (std::size_t slot = 0; slot < 4U && group + slot < commands.size(); ++slot)
            bytes[group_start + slot] = static_cast<std::byte>(commands[group + slot].opcode);
        for (std::size_t slot = 0; slot < 4U && group + slot < commands.size(); ++slot)
            for (const std::uint32_t parameter : commands[group + slot].parameters) {
                const std::size_t offset = bytes.size();
                bytes.resize(offset + 4U);
                put_u32(bytes, offset, parameter);
            }
    }
    return bytes;
}

// Decodes under a literal colour state and the identity matrix.
nitro::gx::DecodeStart literal_start() {
    nitro::gx::DecodeStart start;
    start.state.color_source = 0;
    return start;
}

Result<nitro::gx::Geometry> decode_literal(std::span<const std::byte> bytes) {
    auto decoded = nitro::gx::decode_display_list(bytes, literal_start());
    if (!decoded)
        return Result<nitro::gx::Geometry>::failure(decoded.error());
    return Result<nitro::gx::Geometry>::success(std::move(decoded.value().geometry));
}

Result<std::vector<nitro::gx::DynamicSegment>>
decode_dynamic_literal(std::span<const std::byte> bytes) {
    auto decoded = nitro::gx::decode_dynamic_display_list(bytes, literal_start());
    if (!decoded)
        return Result<std::vector<nitro::gx::DynamicSegment>>::failure(decoded.error());
    return Result<std::vector<nitro::gx::DynamicSegment>>::success(
        std::move(decoded.value().segments));
}

std::vector<std::byte> mdl0_dynamic_restore_fixture() {
    auto bytes = mdl0_fixture();
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 526;
    constexpr std::size_t shape_data = section_offset + 48 + 338 + 40;
    constexpr std::size_t display_list_size = 40;
    bytes.resize(section_offset + section_size);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u32(bytes, section_offset + 4, section_size);
    put_u32(bytes, section_offset + 48, 450);
    put_u32(bytes, shape_data + 12, display_list_size);
    const std::array<GxCommand, 6> commands{{{0x40, {0}},
                                             {0x23, {0, 0}},
                                             {0x23, {1U << 12U, 0}},
                                             {0x14, {3}},
                                             {0x23, {1U << 28U, 0}},
                                             {0x41, {}}}};
    const auto display_list = packed_gx(commands);
    PORTEMON_CHECK(display_list.size() == display_list_size);
    std::copy(display_list.begin(), display_list.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(shape_data + 16));
    return bytes;
}

std::vector<std::byte> mdl0_dynamic_billboard_fixture() {
    auto bytes = mdl0_fixture();
    constexpr std::size_t model_base = 20 + 48;
    const std::array<std::uint8_t, 14> commands{0x06, 0, 0,    0, 0x02, 0, 1,
                                                0x07, 0, 0x04, 0, 0x05, 0, 0x01};
    for (std::size_t index = 0; index < commands.size(); ++index)
        bytes[model_base + 108U + index] = static_cast<std::byte>(commands[index]);
    return bytes;
}

std::vector<std::byte> tex0_fixture() {
    std::vector<std::byte> bytes(184);
    put_magic(bytes, 0, "TEX0");
    put_u32(bytes, 4, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 4);
    put_u16(bytes, 14, 60);
    put_u32(bytes, 20, 144);
    put_u32(bytes, 36, 176);
    put_u32(bytes, 40, 176);
    put_u16(bytes, 48, 1);
    put_u16(bytes, 52, 104);
    put_u32(bytes, 56, 176);
    bytes[61] = std::byte{1};
    put_u16(bytes, 62, 44);
    put_u16(bytes, 66, 16);
    put_u16(bytes, 76, 8);
    put_u16(bytes, 78, 12);
    put_u32(bytes, 80, (3U << 26U) | (1U << 16U) | (1U << 19U) | (1U << 29U));
    put_magic(bytes, 88, "tex0");
    bytes[105] = std::byte{1};
    put_u16(bytes, 106, 40);
    put_u16(bytes, 110, 16);
    put_u16(bytes, 120, 4);
    put_u16(bytes, 122, 8);
    put_u16(bytes, 124, 0);
    put_u16(bytes, 126, 7);
    put_magic(bytes, 128, "pal0");
    return bytes;
}

std::vector<std::byte> nsbmd_with_embedded_texture_fixture() {
    const auto model = mdl0_fixture();
    const auto textures = tex0_fixture();
    constexpr std::size_t model_section_offset = 24;
    constexpr std::size_t model_section_size = 478;
    const std::size_t texture_section_offset = model_section_offset + model_section_size;
    std::vector<std::byte> bytes(texture_section_offset + textures.size());
    std::copy_n(model.begin(), 16, bytes.begin());
    put_u16(bytes, 14, 2);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u32(bytes, 16, static_cast<std::uint32_t>(model_section_offset));
    put_u32(bytes, 20, static_cast<std::uint32_t>(texture_section_offset));
    std::copy_n(model.begin() + 20, model_section_size,
                bytes.begin() + static_cast<std::ptrdiff_t>(model_section_offset));
    std::copy(textures.begin(), textures.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(texture_section_offset));
    bytes[model_section_offset + 48U + 0x16U] = std::byte{0};
    return bytes;
}

void dynamic_transform_program_projects_source_sbc_and_node_records() {
    using producer::LiteralValue;
    const auto result = producer::model::compile_transform_program(mdl0_fixture());
    PORTEMON_CHECK(result);
    if (!result)
        return;
    const auto field = [](const LiteralValue& value, std::string_view name) -> const LiteralValue* {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const auto& entry : (*table)->entries) {
            const auto* key = std::get_if<std::string>(&entry.key.value);
            if (key != nullptr && *key == name)
                return &entry.value;
        }
        return nullptr;
    };
    const auto* name = field(result.value(), "name");
    const auto* scaling_rule = field(result.value(), "scalingRule");
    const auto* tile_scale = field(result.value(), "tileScale");
    const auto* nodes = field(result.value(), "nodes");
    const auto* commands = field(result.value(), "commands");
    PORTEMON_CHECK(name != nullptr && std::get<std::string>(name->value) == "model0");
    PORTEMON_CHECK(scaling_rule != nullptr && std::get<double>(scaling_rule->value) == 0.0);
    PORTEMON_CHECK(tile_scale != nullptr && std::get<double>(tile_scale->value) == 1.0 / 16.0);
    PORTEMON_CHECK(nodes != nullptr &&
                   std::get<LiteralValue::TableOwner>(nodes->value)->entries.size() == 1);
    PORTEMON_CHECK(commands != nullptr &&
                   std::get<LiteralValue::TableOwner>(commands->value)->entries.size() == 9);
    if (commands != nullptr) {
        const auto* command_array = std::get_if<LiteralValue::TableOwner>(&commands->value);
        if (command_array != nullptr && *command_array) {
            const LiteralValue& command = (*command_array)->entries.front().value;
            const auto* opcode = field(command, "opcode");
            const auto* node_index = field(command, "nodeIndex");
            PORTEMON_CHECK(opcode != nullptr && std::get<double>(opcode->value) == 6.0);
            PORTEMON_CHECK(node_index != nullptr && std::get<double>(node_index->value) == 0.0);
        }
    }
}

void dynamic_transform_program_keeps_nodemix_terms_and_inverse_bind_matrices() {
    using producer::LiteralValue;
    const auto result = producer::model::compile_transform_program(mdl0_nodemix_fixture());
    PORTEMON_CHECK(result);
    if (!result)
        return;
    const auto field = [](const LiteralValue& value, std::string_view name) -> const LiteralValue* {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const auto& entry : (*table)->entries) {
            const auto* key = std::get_if<std::string>(&entry.key.value);
            if (key != nullptr && *key == name)
                return &entry.value;
        }
        return nullptr;
    };
    const auto* evp = field(result.value(), "evpMatrices");
    const auto* commands = field(result.value(), "commands");
    PORTEMON_CHECK(evp != nullptr);
    PORTEMON_CHECK(commands != nullptr);
    if (commands == nullptr)
        return;
    const auto* list = std::get_if<LiteralValue::TableOwner>(&commands->value);
    PORTEMON_CHECK(list != nullptr && *list && (*list)->entries.size() == 7);
    if (list == nullptr || !*list || (*list)->entries.size() < 3)
        return;
    const LiteralValue& mix = (*list)->entries[2].value;
    const auto* terms = field(mix, "terms");
    PORTEMON_CHECK(terms != nullptr);
    if (terms != nullptr) {
        const auto* term_list = std::get_if<LiteralValue::TableOwner>(&terms->value);
        PORTEMON_CHECK(term_list != nullptr && *term_list && (*term_list)->entries.size() == 2);
    }
}

void dynamic_model_projection_keeps_sbc_draws_in_local_space() {
    const auto batches = producer::model::compile_dynamic_draw_batches(mdl0_fixture());
    PORTEMON_CHECK(batches);
    if (!batches)
        return;
    PORTEMON_CHECK(batches.value().size() == 2);
    if (batches.value().empty())
        return;
    const auto& batch = batches.value().front();
    PORTEMON_CHECK(batch.draw_index == 0);
    PORTEMON_CHECK(batch.shape_index == 0);
    PORTEMON_CHECK(batch.node_index == 0);
    PORTEMON_CHECK(batch.material_index == 0);
    PORTEMON_CHECK(!batch.restore_slot.has_value());
    PORTEMON_CHECK(batch.geometry.vertices.size() == 3);
    PORTEMON_CHECK(batch.geometry.indices == std::vector<std::uint32_t>({0, 1, 2}));
    if (batch.geometry.vertices.size() == 3) {
        PORTEMON_CHECK(batch.geometry.vertices[1].position[0] == 2.0F);
        PORTEMON_CHECK(batch.geometry.vertices[2].position[1] == 3.0F);
    }
}

void dynamic_model_projection_preserves_gx_straddle_per_sbc_draw() {
    const auto batches =
        producer::model::compile_dynamic_draw_batches(mdl0_dynamic_restore_fixture());
    PORTEMON_CHECK(batches);
    if (!batches)
        return;
    PORTEMON_CHECK(batches.value().size() == 2);
    for (std::size_t draw = 0; draw < batches.value().size(); ++draw) {
        const auto& batch = batches.value()[draw];
        PORTEMON_CHECK(batch.draw_index == draw);
        // The vertices before the restore form segment 0, which has no
        // triangle and so no batch; the numbering still counts it.
        PORTEMON_CHECK(batch.segment_index == 1);
        PORTEMON_CHECK(batch.restore_slot == 3);
        PORTEMON_CHECK(batch.geometry.indices == std::vector<std::uint32_t>({0, 1, 2}));
        PORTEMON_CHECK(batch.straddle_sources.size() == 2);
        if (batch.straddle_sources.size() == 2) {
            PORTEMON_CHECK(!batch.straddle_sources[0].has_value());
            PORTEMON_CHECK(!batch.straddle_sources[1].has_value());
        }
    }
}

void dynamic_model_projection_preserves_billboard_base_transform() {
    const auto batches =
        producer::model::compile_dynamic_draw_batches(mdl0_dynamic_billboard_fixture());
    PORTEMON_CHECK(batches);
    if (!batches)
        return;
    PORTEMON_CHECK(batches.value().size() == 1);
    if (batches.value().empty())
        return;
    PORTEMON_CHECK(batches.value()[0].billboard);
    PORTEMON_CHECK(batches.value()[0].base_transform.has_value());
    PORTEMON_CHECK(batches.value()[0].geometry.vertices.size() == 3);
}

void dynamic_model_material_projection_preserves_ds_registers_and_sampler_state() {
    const auto materials = producer::model::compile_dynamic_materials(mdl0_fixture());
    PORTEMON_CHECK(materials);
    if (!materials)
        return;
    PORTEMON_CHECK(materials.value().size() == 1);
    if (materials.value().empty())
        return;
    const auto& material = materials.value()[0];
    const std::array<std::uint8_t, 4> expected_base{255, 0, 0, 255};
    const std::array<std::uint8_t, 3> expected_ambient{0, 255, 0};
    const std::array<std::string, 2> expected_wrap{"repeat", "repeat"};
    const std::array<bool, 2> expected_flip{false, false};
    PORTEMON_CHECK(material.id == 0);
    PORTEMON_CHECK(material.name == "mat0");
    PORTEMON_CHECK(material.base_color == expected_base);
    PORTEMON_CHECK(material.colors[1] == expected_ambient);
    PORTEMON_CHECK(material.alpha_mode == "opaque");
    PORTEMON_CHECK(material.polygon_mode == "modulation");
    PORTEMON_CHECK(material.double_sided);
    PORTEMON_CHECK(material.polygon_alpha == 31);
    PORTEMON_CHECK(material.texture_matrix_mode == 1);
    PORTEMON_CHECK(material.texture_width == 8 && material.texture_height == 8);
    PORTEMON_CHECK(material.wrap == expected_wrap);
    PORTEMON_CHECK(material.flip == expected_flip);
    PORTEMON_CHECK(material.texture_name == "tex0");
    PORTEMON_CHECK(material.palette_name == "pal0");
}

void dynamic_material_with_a_texture_matrix_also_carries_the_identity_srt_state() {
    auto bytes = mdl0_fixture();
    constexpr std::size_t material = 20 + 48 + 168 + 126;
    put_u16(bytes, material + 2, 0x2c + 64);
    put_u16(bytes, material + 30, 0x140 | 0x2000);
    for (std::uint32_t word = 0; word < 16; ++word)
        put_u32(bytes, material + 0x2c + std::size_t{word} * 4U, 100U + word);
    const auto materials = producer::model::compile_dynamic_materials(bytes);
    PORTEMON_CHECK(materials && materials.value().size() == 1U);
    if (!materials || materials.value().size() != 1U)
        return;
    const auto& compiled = materials.value()[0];
    PORTEMON_CHECK(compiled.srt_matrix && (*compiled.srt_matrix)[0] == 100U &&
                   (*compiled.srt_matrix)[15] == 115U);
    PORTEMON_CHECK(compiled.srt.has_value());
    if (!compiled.srt)
        return;
    PORTEMON_CHECK(compiled.srt->trans_s == 0.0 && compiled.srt->trans_t == 0.0 &&
                   compiled.srt->scale_s == 4096.0 && compiled.srt->scale_t == 4096.0);
    PORTEMON_CHECK(!compiled.srt->has_rotation && compiled.srt->trans_one &&
                   compiled.srt->rot_one && compiled.srt->scale_one);
}

void dynamic_model_geometry_bank_uses_g4gx_draw_records() {
    auto texture_bytes = tex0_fixture();
    texture_bytes[83] |= std::byte{0x20};
    texture_bytes[144] = std::byte{0x21};
    put_u16(texture_bytes, 178, 0x001f);
    put_u16(texture_bytes, 180, 0x03e0);
    const auto texture_pack = nitro::g3d::decode_tex0(texture_bytes);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;
    const auto bank = producer::model::compile_dynamic_geometry_bank(
        mdl0_dynamic_billboard_fixture(), texture_pack.value());
    PORTEMON_CHECK(bank);
    if (!bank)
        return;
    PORTEMON_CHECK(bank.value().bytes.size() > 16);
    PORTEMON_CHECK(
        std::string(static_cast<const char*>(static_cast<const void*>(bank.value().bytes.data())),
                    4) == "G4GX");
    PORTEMON_CHECK(bank.value().bytes[4] == std::byte{3});
    const std::vector<std::optional<std::uint32_t>> expected_draws{0};
    PORTEMON_CHECK(bank.value().draw_indices == expected_draws);
}

void dynamic_model_projection_emits_model_asset_descriptor_and_owned_banks() {
    auto texture_bytes = tex0_fixture();
    texture_bytes[83] |= std::byte{0x20};
    texture_bytes[144] = std::byte{0x21};
    put_u16(texture_bytes, 178, 0x001f);
    put_u16(texture_bytes, 180, 0x03e0);
    const auto texture_pack = nitro::g3d::decode_tex0(texture_bytes);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;
    const auto projection = producer::model::compile_dynamic_model_projection(
        mdl0_dynamic_billboard_fixture(), "field-effect:tall-grass", 126, texture_pack.value(),
        "assets/generated/field/effects/geometry/", "assets/generated/field/effects/textures/",
        ".g4gx", ".g4tx", {}, nullptr);
    PORTEMON_CHECK(projection);
    if (!projection)
        return;
    const auto field = [](const producer::LiteralValue& value,
                          std::string_view key) -> const producer::LiteralValue* {
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const auto& entry : (*table)->entries) {
            const auto* name = std::get_if<std::string>(&entry.key.value);
            if (name != nullptr && *name == key)
                return &entry.value;
        }
        return nullptr;
    };
    const auto* kind = field(projection.value().descriptor, "kind");
    const auto* schema = field(projection.value().descriptor, "schema");
    const auto* key = field(projection.value().descriptor, "key");
    const auto* member_id = field(projection.value().descriptor, "memberId");
    const auto* dynamic = field(projection.value().descriptor, "dynamic");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "nitro-dynamic");
    PORTEMON_CHECK(schema != nullptr && std::get<std::string>(schema->value) == "g4-model-v7");
    PORTEMON_CHECK(key != nullptr &&
                   std::get<std::string>(key->value) == "field-effect:tall-grass");
    PORTEMON_CHECK(member_id != nullptr && std::get<double>(member_id->value) == 126.0);
    PORTEMON_CHECK(dynamic != nullptr);
    if (dynamic == nullptr)
        return;
    const auto* batches = field(*dynamic, "batches");
    const auto* nodes = field(*dynamic, "nodes");
    const auto* program = field(*dynamic, "transformProgram");
    PORTEMON_CHECK(batches != nullptr);
    PORTEMON_CHECK(nodes != nullptr && program != nullptr);
    if (batches == nullptr)
        return;
    const auto* batch_array = std::get_if<producer::LiteralValue::TableOwner>(&batches->value);
    PORTEMON_CHECK(batch_array != nullptr && *batch_array && (*batch_array)->entries.size() == 1);
    if (batch_array != nullptr && *batch_array && !(*batch_array)->entries.empty()) {
        const auto& batch = (*batch_array)->entries[0].value;
        const auto* transform = field(batch, "transformMode");
        const auto* position = field(batch, "positionSource");
        const auto* geometry = field(batch, "geometry");
        PORTEMON_CHECK(transform != nullptr &&
                       std::get<std::string>(transform->value) == "billboard");
        PORTEMON_CHECK(position == nullptr);
        PORTEMON_CHECK(geometry != nullptr);
        if (geometry != nullptr) {
            const auto* bank_path = field(*geometry, "file");
            const auto* draw_index = field(*geometry, "drawIndex");
            PORTEMON_CHECK(bank_path != nullptr &&
                           std::holds_alternative<std::string>(bank_path->value));
            PORTEMON_CHECK(draw_index != nullptr && std::get<double>(draw_index->value) == 0.0);
            if (bank_path != nullptr && std::holds_alternative<std::string>(bank_path->value))
                PORTEMON_CHECK(projection.value().geometry_banks.contains(
                    std::get<std::string>(bank_path->value)));
        }
    }
    PORTEMON_CHECK(projection.value().geometry_banks.size() == 1);
    PORTEMON_CHECK(projection.value().texture_banks.size() == 1);
    const auto* materials = field(projection.value().descriptor, "materials");
    PORTEMON_CHECK(materials != nullptr);
    if (materials != nullptr) {
        const auto* material_array =
            std::get_if<producer::LiteralValue::TableOwner>(&materials->value);
        PORTEMON_CHECK(material_array != nullptr && *material_array &&
                       (*material_array)->entries.size() == 1);
        if (material_array != nullptr && *material_array && !(*material_array)->entries.empty()) {
            const auto& material = (*material_array)->entries[0].value;
            const auto* texture = field(material, "texture");
            const auto* texture_format = field(material, "textureFormat");
            const auto* alpha = field(material, "alphaUsage");
            PORTEMON_CHECK(texture != nullptr && texture_format != nullptr && alpha != nullptr);
            if (texture != nullptr) {
                const auto* texture_path = field(*texture, "file");
                PORTEMON_CHECK(texture_path != nullptr &&
                               std::holds_alternative<std::string>(texture_path->value));
                if (texture_path != nullptr &&
                    std::holds_alternative<std::string>(texture_path->value)) {
                    const auto found = projection.value().texture_banks.find(
                        std::get<std::string>(texture_path->value));
                    PORTEMON_CHECK(found != projection.value().texture_banks.end());
                    if (found != projection.value().texture_banks.end())
                        PORTEMON_CHECK(found->second.starts_with("G4TX"));
                }
            }
        }
    }
}

void model_texture_pack_reads_embedded_tex0_from_bmd0() {
    const auto pack = nitro::g3d::decode_model_texture_pack(nsbmd_with_embedded_texture_fixture());
    PORTEMON_CHECK(pack);
    if (!pack)
        return;
    PORTEMON_CHECK(pack.value().has_value());
    if (!pack.value())
        return;
    PORTEMON_CHECK(pack.value()->textures.size() == 1);
    PORTEMON_CHECK(pack.value()->textures.front().name == "tex0");
    PORTEMON_CHECK(pack.value()->palettes.size() == 1);
    PORTEMON_CHECK(pack.value()->palettes.front().name == "pal0");
    // No TEX0 section is an empty pack, not an error; a malformed TEX0
    // section is an error, not an empty pack.
    const auto absent = nitro::g3d::decode_model_texture_pack(mdl0_fixture());
    PORTEMON_CHECK(absent);
    if (absent)
        PORTEMON_CHECK(!absent.value().has_value());
    auto malformed = nsbmd_with_embedded_texture_fixture();
    // Corrupt the TEX0 section size so its dictionary walk fails.
    for (std::size_t offset = 0; offset + 4 <= malformed.size(); ++offset) {
        if (malformed[offset] == std::byte{'T'} && malformed[offset + 1] == std::byte{'E'} &&
            malformed[offset + 2] == std::byte{'X'} && malformed[offset + 3] == std::byte{'0'}) {
            put_u32(malformed, offset + 4, 4);
            break;
        }
    }
    PORTEMON_CHECK(!nitro::g3d::decode_model_texture_pack(malformed));
}

void model_shape_source_view_preserves_display_list_without_gx_projection() {
    const auto fixture = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(fixture, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models || models.value().empty())
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value().front());
    PORTEMON_CHECK(header);
    if (!header)
        return;
    const auto shapes =
        nitro::g3d::decode_model_shape_sources(models.value().front(), header.value().shape_offset);
    PORTEMON_CHECK(shapes);
    if (!shapes)
        return;
    PORTEMON_CHECK(shapes.value().size() == 1);
    PORTEMON_CHECK(shapes.value().front().name == "shp0");
    PORTEMON_CHECK(shapes.value().front().display_list.size() == 36);
}

void evp_matrix_decoder_projects_position_and_normal_matrices() {
    std::vector<std::byte> bytes(84);
    const std::array<std::uint32_t, 21> words{0x1000, 0,      0,      0,      0x1000, 0, 0, 0,
                                              0x1000, 0x2000, 0x3000, 0x4000, 0x1000, 0, 0, 0,
                                              0x1000, 0,      0,      0,      0x1000};
    for (std::size_t index = 0; index < words.size(); ++index)
        put_u32(bytes, index * 4U, words[index]);
    const auto matrices = nitro::g3d::decode_inverse_bind_matrices(bytes);
    PORTEMON_CHECK(matrices);
    if (!matrices)
        return;
    PORTEMON_CHECK(matrices.value().size() == 1);
    PORTEMON_CHECK(matrices.value()[0].inverse_position[0] == 1.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_position[12] == 2.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_position[13] == 3.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_position[14] == 4.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_normal[0] == 1.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_normal[5] == 1.0F);
    PORTEMON_CHECK(matrices.value()[0].inverse_normal[10] == 1.0F);
    // fx20.12 values keep their full precision: 72172803 / 4096 needs more than 24 bits.
    put_u32(bytes, std::size_t{9} * 4U, 72172803U);
    const auto precise = nitro::g3d::decode_inverse_bind_matrices(bytes);
    PORTEMON_CHECK(precise && precise.value()[0].inverse_position[12] == 72172803.0 / 4096.0);
    PORTEMON_CHECK(
        !nitro::g3d::decode_inverse_bind_matrices(std::span<const std::byte>(bytes).first(83)));
}

void sbc_nodemix_blends_evpmatrices_into_the_destination_slot() {
    const auto fixture = mdl0_nodemix_fixture();
    const auto file = nitro::g3d::decode_file(fixture, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models || models.value().empty())
        return;
    const auto& model = models.value().front();
    const auto header = nitro::g3d::decode_model_header_info(model);
    PORTEMON_CHECK(header);
    if (!header)
        return;
    const auto nodes = nitro::g3d::decode_model_nodes(model, header.value().info.scaling_rule);
    const auto sbc = nitro::g3d::decode_model_sbc(model, header.value().sbc_offset,
                                                  header.value().material_offset);
    PORTEMON_CHECK(nodes);
    PORTEMON_CHECK(sbc);
    if (!nodes || !sbc)
        return;
    const auto evp = nitro::g3d::decode_inverse_bind_matrices(
        model.bytes.subspan(header.value().envelope_matrix_offset, 84));
    PORTEMON_CHECK(evp);
    if (!evp)
        return;
    const auto draws = nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(),
                                                         nodes.value(), evp.value());
    PORTEMON_CHECK(draws);
    if (!draws)
        return;
    PORTEMON_CHECK(draws.value().size() == 1);
    PORTEMON_CHECK(draws.value()[0].matrix[0] == 1.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[5] == 1.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[10] == 1.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[12] == 2.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[13] == 3.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[14] == 4.0F);
    PORTEMON_CHECK(
        !nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(), nodes.value()));

    // A bind pose whose inverse normal linear part differs from the inverse
    // position linear part is non-rigid: the blended normal sum would not
    // follow from the position sum, so evaluation must reject it.
    auto nonrigid_evp = evp.value();
    nonrigid_evp[0].inverse_normal[0] = 2.0F;
    const auto rejected = nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(),
                                                            nodes.value(), nonrigid_evp);
    PORTEMON_CHECK(!rejected);
    if (!rejected)
        PORTEMON_CHECK(rejected.error().context == "NSBMD_SBC_NODEMIX_NONRIGID_BIND_POSE");
}

std::vector<std::byte> btx0_fixture() {
    const auto tex0 = tex0_fixture();
    const std::size_t section_offset = 20;
    std::vector<std::byte> bytes(section_offset + tex0.size());
    put_magic(bytes, 0, "BTX0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    std::copy(tex0.begin(), tex0.end(), bytes.begin() + section_offset);
    return bytes;
}

GxCommand gx_vtx16(std::int16_t x, std::int16_t y, std::int16_t z) {
    const auto raw = [](std::int16_t value) { return static_cast<std::uint16_t>(value); };
    return GxCommand{
        0x23,
        {static_cast<std::uint32_t>(raw(x)) | (static_cast<std::uint32_t>(raw(y)) << 16U), raw(z)}};
}

void container_preserves_order_and_unknown_sections() {
    const auto source = fixture();
    const auto decoded = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().magic == "BMD0");
    PORTEMON_CHECK(decoded.value().version == 1);
    PORTEMON_CHECK(decoded.value().header_size == 0x10);
    PORTEMON_CHECK(decoded.value().sections.size() == 2);
    PORTEMON_CHECK(decoded.value().sections[0].magic == "MDL0");
    PORTEMON_CHECK(decoded.value().sections[0].bytes.size() == 12);
    PORTEMON_CHECK(decoded.value().sections[1].magic == "ZZZ0");
    PORTEMON_CHECK(nitro::g3d::find_section(decoded.value(), "MDL0") != nullptr);
    PORTEMON_CHECK(nitro::g3d::find_section(decoded.value(), "NONE") == nullptr);
}

void container_rejects_wrong_magic_and_nonincreasing_offsets() {
    auto wrong_magic = fixture();
    const auto wrong = nitro::g3d::decode_file(wrong_magic, "BTX0");
    PORTEMON_CHECK(!wrong);
    if (!wrong)
        PORTEMON_CHECK(wrong.error().code == ErrorCode::invalid_input);

    auto unordered = fixture();
    put_u32(unordered, 20, 0x18);
    const auto rejected = nitro::g3d::decode_file(unordered);
    PORTEMON_CHECK(!rejected);
}

void container_rejects_malformed_sizes() {
    auto bad_bom = fixture();
    put_u16(bad_bom, 4, 0);
    PORTEMON_CHECK(!nitro::g3d::decode_file(bad_bom));

    auto bad_size = fixture();
    put_u32(bad_size, 8, static_cast<std::uint32_t>(bad_size.size() - 1));
    PORTEMON_CHECK(!nitro::g3d::decode_file(bad_size));

    auto bad_section = fixture();
    put_u32(bad_section, 0x1c, 0xffffffffU);
    PORTEMON_CHECK(!nitro::g3d::decode_file(bad_section));
}

void btx0_decodes_its_tex0_section() {
    const auto source = btx0_fixture();
    const auto decoded = nitro::g3d::decode_btx0(source);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().textures.size() == 1);
        PORTEMON_CHECK(decoded.value().textures[0].name == "tex0");
    }
    auto missing_section = source;
    put_magic(missing_section, 20, "XXXX");
    PORTEMON_CHECK(!nitro::g3d::decode_btx0(missing_section));
}

void dictionary_recovers_ordered_names_and_borrowed_units() {
    const auto bytes = dictionary_fixture();
    const auto decoded = nitro::g3d::decode_dictionary(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().count == 3);
    PORTEMON_CHECK(decoded.value().unit_size == 4);
    PORTEMON_CHECK(decoded.value().entries[0].name == "alpha");
    PORTEMON_CHECK(decoded.value().entries[2].name == "gamma");
    PORTEMON_CHECK(decoded.value().entries[1].index == 1);
    PORTEMON_CHECK(decoded.value().entries[2].offset == 36);
    PORTEMON_CHECK(decoded.value().entries[2].bytes.data() == bytes.data() + 36);
    PORTEMON_CHECK(!nitro::g3d::decode_dictionary(bytes, 1));
    PORTEMON_CHECK(!nitro::g3d::decode_dictionary(dictionary_fixture(true)));
}

void sbc_decodes_neighbor_fixture_draw_sequence_and_scale_state() {
    const std::array<std::byte, 18> commands{
        std::byte{0x06}, std::byte{0}, std::byte{0}, std::byte{0}, // NODEDESC
        std::byte{0x02}, std::byte{0}, std::byte{1},               // NODE
        std::byte{0x0b},                                           // POSSCALE
        std::byte{0x04}, std::byte{0},                             // MAT
        std::byte{0x05}, std::byte{0},                             // SHP
        std::byte{0x2b},                                           // inverse POSSCALE
        std::byte{0x04}, std::byte{0},                             // MAT
        std::byte{0x05}, std::byte{0},                             // SHP
        std::byte{0x01},                                           // RET
    };
    const auto decoded = nitro::g3d::decode_sbc(commands);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    // Draw state is production behavior of evaluate_static_draws, not
    // of the SBC container decode: both SHP draws evaluate with the
    // POSSCALE state in effect (2.0, then identity after inverse).
    PORTEMON_CHECK(decoded.value().commands.size() == 9);
    const auto source = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value().front());
    const auto nodes = nitro::g3d::decode_model_nodes(models.value().front(), 0);
    PORTEMON_CHECK(header && nodes);
    if (!header || !nodes)
        return;
    const auto draws =
        nitro::g3d::evaluate_static_draws(header.value().info, decoded.value(), nodes.value());
    PORTEMON_CHECK(draws);
    if (!draws)
        return;
    PORTEMON_CHECK(draws.value().size() == 2);
    PORTEMON_CHECK(draws.value()[0].node_index == 0);
    PORTEMON_CHECK(draws.value()[0].material_index == 0);
    PORTEMON_CHECK(draws.value()[0].shape_index == 0);
    PORTEMON_CHECK(draws.value()[0].material_reapplied);
    PORTEMON_CHECK(draws.value()[0].matrix[0] == 2.0F);
    PORTEMON_CHECK(draws.value()[1].material_reapplied);
    PORTEMON_CHECK(draws.value()[1].matrix[0] == 1.0F);
    PORTEMON_CHECK(decoded.value().opcode_counts[0x05] == 2);
    PORTEMON_CHECK(decoded.value().opcode_counts[0x01] == 1);
}

void sbc_rejects_unknown_truncated_and_invalid_option_streams() {
    const std::array<std::byte, 1> unknown{std::byte{0x1f}};
    PORTEMON_CHECK(!nitro::g3d::decode_sbc(unknown));
    const std::array<std::byte, 1> truncated{std::byte{0x04}};
    PORTEMON_CHECK(!nitro::g3d::decode_sbc(truncated));
    const std::array<std::byte, 1> invalid_option{std::byte{0x64}};
    PORTEMON_CHECK(!nitro::g3d::decode_sbc(invalid_option));
}

void sbc_preserves_node_store_restore_operands_in_command_order() {
    const std::array<std::byte, 11> commands{
        std::byte{0x66}, std::byte{1}, std::byte{0},    std::byte{0}, std::byte{4},    std::byte{5},
        std::byte{0x04}, std::byte{0}, std::byte{0x05}, std::byte{0}, std::byte{0x01},
    };
    const auto decoded = nitro::g3d::decode_sbc(commands);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().commands.size() == 4);
    PORTEMON_CHECK(decoded.value().commands[0].opcode == 0x06);
    PORTEMON_CHECK(decoded.value().commands[0].option == 3);
    PORTEMON_CHECK(
        (decoded.value().commands[0].arguments == std::vector<std::uint8_t>{1, 0, 0, 4, 5}));
    PORTEMON_CHECK(decoded.value().commands[1].opcode == 0x04);
    PORTEMON_CHECK(decoded.value().commands[2].opcode == 0x05);
    PORTEMON_CHECK(decoded.value().commands[3].opcode == 0x01);
}

void sbc_static_evaluation_snapshots_matrix_slots_in_draw_order() {
    const std::array<std::byte, 16> commands{
        std::byte{0x26}, std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{2},                  // NODEDESC store slot 2
        std::byte{0x0b}, std::byte{0x05}, std::byte{0}, // POSSCALE, SHP 0
        std::byte{0x46}, std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{2}, // NODEDESC restore slot 2
        std::byte{0x05}, std::byte{1},    std::byte{0x01},
    };
    const auto sbc = nitro::g3d::decode_sbc(commands);
    PORTEMON_CHECK(sbc);
    if (!sbc)
        return;
    const auto source = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
    const auto nodes = nitro::g3d::decode_model_nodes(models.value()[0], 0);
    PORTEMON_CHECK(header);
    PORTEMON_CHECK(nodes);
    if (!header || !nodes)
        return;
    const auto draws =
        nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(), nodes.value());
    PORTEMON_CHECK(draws);
    if (!draws)
        return;
    PORTEMON_CHECK(draws.value().size() == 2);
    PORTEMON_CHECK(draws.value()[0].shape_index == 0);
    PORTEMON_CHECK(draws.value()[0].matrix[0] == 2.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[12] == 0.0F);
    PORTEMON_CHECK(draws.value()[1].shape_index == 1);
    PORTEMON_CHECK(draws.value()[1].matrix[0] == 1.0F);
}

void sbc_billboard_captures_base_then_submits_identity_local_matrix() {
    const std::array<std::byte, 14> commands{
        std::byte{0x06}, std::byte{0}, std::byte{0},    std::byte{0}, // NODEDESC
        std::byte{0x02}, std::byte{0}, std::byte{1},                  // NODE
        std::byte{0x07}, std::byte{0},                                // BB
        std::byte{0x04}, std::byte{0},                                // MAT
        std::byte{0x05}, std::byte{0}, std::byte{0x01},               // SHP, RET
    };
    const auto sbc = nitro::g3d::decode_sbc(commands);
    PORTEMON_CHECK(sbc);
    if (!sbc)
        return;
    const auto source = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
    const auto nodes = nitro::g3d::decode_model_nodes(models.value()[0], 0);
    PORTEMON_CHECK(header);
    PORTEMON_CHECK(nodes);
    if (!header || !nodes)
        return;
    const auto draws =
        nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(), nodes.value());
    PORTEMON_CHECK(draws);
    if (!draws)
        return;
    PORTEMON_CHECK(draws.value().size() == 1);
    PORTEMON_CHECK(draws.value()[0].billboard);
    PORTEMON_CHECK(draws.value()[0].base_transform.has_value());
    const auto& draw = draws.value()[0];
    if (draw.base_transform)
        PORTEMON_CHECK(draw.base_transform->at(12) == nodes.value()[0].translation[0]);
    PORTEMON_CHECK(draws.value()[0].matrix[0] == 1.0F);
    PORTEMON_CHECK(draws.value()[0].matrix[12] == 0.0F);
}

void gx_display_list_decodes_fixture_triangle_positions_and_defaults() {
    const std::array<std::byte, 36> display_list{
        std::byte{0x40}, std::byte{0x23}, std::byte{0x23}, std::byte{0x23}, std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0}, // BEGIN_TRIANGLES
        std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0x41},
        std::byte{0},    std::byte{0},    std::byte{0},
    };
    // BEGIN(0), VTX16(0,0,0), VTX16(2,0,0), VTX16(0,3,0), END in packed GX order.
    auto bytes = std::vector<std::byte>(display_list.begin(), display_list.end());
    put_u32(bytes, 16, 2U << 12U);
    put_u32(bytes, 24, 3U << 28U);
    const auto decoded = decode_literal(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().vertices.size() == 3);
    PORTEMON_CHECK(decoded.value().indices.size() == 3);
    PORTEMON_CHECK(decoded.value().indices[0] == 0);
    PORTEMON_CHECK(decoded.value().indices[1] == 1);
    PORTEMON_CHECK(decoded.value().indices[2] == 2);
    PORTEMON_CHECK(decoded.value().vertices[1].position[0] == 2.0F);
    PORTEMON_CHECK(decoded.value().vertices[2].position[1] == 3.0F);
    PORTEMON_CHECK(decoded.value().vertices[0].normal[1] == 1.0F);
    PORTEMON_CHECK(
        (decoded.value().vertices[0].color == std::array<std::uint8_t, 4>{255, 255, 255, 255}));
    PORTEMON_CHECK(decoded.value().bounds[3] == 2.0F);
    PORTEMON_CHECK(decoded.value().bounds[4] == 3.0F);
}

void gx_static_display_list_rejects_restore_and_explicit_matrix_mode() {
    const std::array<GxCommand, 5> restore_commands{
        {{0x14, {3}}, {0x40, {0}}, {0x23, {0, 0}}, {0x23, {1U << 12U, 0}}, {0x23, {1U << 28U, 0}}}};
    PORTEMON_CHECK(!decode_literal(packed_gx(restore_commands)));
    const std::array<GxCommand, 6> mode_commands{{{0x10, {1}},
                                                  {0x1c, {8192, 0, 0}},
                                                  {0x40, {0}},
                                                  {0x23, {0, 0}},
                                                  {0x23, {1U << 12U, 0}},
                                                  {0x23, {1U << 28U, 0}}}};
    PORTEMON_CHECK(!decode_literal(packed_gx(mode_commands)));
}

void gx_dynamic_display_list_carries_straddling_triangle_across_restore_boundary() {
    const std::array<GxCommand, 6> commands{{{0x40, {0}},
                                             {0x23, {0, 0}},
                                             {0x23, {2U << 12U, 0}},
                                             {0x14, {1}},
                                             {0x23, {3U << 16U, 0}},
                                             {0x41, {}}}};
    const auto display_list = packed_gx(commands);
    const auto decoded = decode_dynamic_literal(display_list);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 2);
    if (decoded.value().size() != 2)
        return;
    PORTEMON_CHECK(decoded.value().front().geometry.indices.empty());
    const auto& segment = decoded.value().back();
    PORTEMON_CHECK(segment.restore_slot == 1);
    PORTEMON_CHECK(segment.geometry.vertices.size() == 3);
    PORTEMON_CHECK(segment.geometry.indices == std::vector<std::uint32_t>({0, 1, 2}));
    PORTEMON_CHECK(segment.straddle_sources.size() == 2);
    PORTEMON_CHECK(!segment.straddle_sources[0].has_value());
    PORTEMON_CHECK(!segment.straddle_sources[1].has_value());
}

void gx_dynamic_display_list_numbers_index_less_segments_and_carries_the_last_vertex_sources() {
    // Triangle list: V0 is submitted under the draw matrix, V1..V3 under
    // slot 1; V3 starts a second primitive that straddles the slot 2
    // boundary, so its own source (slot 1) is the one the next segment
    // records. The first segment holds one vertex and no triangle.
    const std::array<GxCommand, 11> commands{{{0x40, {0}},
                                              gx_vtx16(0, 0, 0),
                                              {0x14, {1}},
                                              gx_vtx16(1, 0, 0),
                                              gx_vtx16(2, 0, 0),
                                              gx_vtx16(3, 0, 0),
                                              {0x14, {2}},
                                              gx_vtx16(4, 0, 0),
                                              gx_vtx16(5, 0, 0),
                                              {0x41, {}},
                                              {0x00, {}}}};
    const auto decoded = decode_dynamic_literal(packed_gx(commands));
    PORTEMON_CHECK(decoded);
    if (!decoded || decoded.value().size() != 3)
        return;
    const auto& segments = decoded.value();
    PORTEMON_CHECK(segments[0].restore_slot == std::nullopt);
    PORTEMON_CHECK(segments[0].geometry.vertices.size() == 1);
    PORTEMON_CHECK(segments[0].geometry.indices.empty());
    PORTEMON_CHECK(segments[1].restore_slot == 1);
    PORTEMON_CHECK(segments[1].straddle_sources.size() == 1);
    PORTEMON_CHECK(!segments[1].straddle_sources[0].has_value());
    PORTEMON_CHECK(segments[1].geometry.indices == std::vector<std::uint32_t>({0, 1, 2}));
    PORTEMON_CHECK(segments[2].restore_slot == 2);
    PORTEMON_CHECK(segments[2].straddle_sources.size() == 1);
    PORTEMON_CHECK(segments[2].straddle_sources[0] == 1);
    PORTEMON_CHECK(segments[2].geometry.indices == std::vector<std::uint32_t>({0, 1, 2}));
}

void gx_dynamic_display_list_carries_straddling_quad_across_restore_boundary() {
    const std::array<GxCommand, 7> commands{{{0x40, {1}},
                                             {0x23, {0, 0}},
                                             {0x23, {1U << 12U, 0}},
                                             {0x14, {3}},
                                             {0x23, {(1U << 12U) | (1U << 28U), 0}},
                                             {0x23, {1U << 28U, 0}},
                                             {0x41, {}}}};
    const auto display_list = packed_gx(commands);
    const auto decoded = decode_dynamic_literal(display_list);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 2);
    if (decoded.value().size() != 2)
        return;
    PORTEMON_CHECK(decoded.value().front().geometry.indices.empty());
    const auto& segment = decoded.value().back();
    PORTEMON_CHECK(segment.restore_slot == 3);
    PORTEMON_CHECK(segment.geometry.vertices.size() == 4);
    PORTEMON_CHECK(segment.geometry.indices == std::vector<std::uint32_t>({0, 1, 2, 0, 2, 3}));
    PORTEMON_CHECK(segment.straddle_sources.size() == 2);
    PORTEMON_CHECK(!segment.straddle_sources[0].has_value());
    PORTEMON_CHECK(!segment.straddle_sources[1].has_value());
}

void gx_dynamic_display_list_replays_configured_quad_attributes_and_vertex_forms() {
    const std::array<GxCommand, 9> commands{{{0x40, {1}},
                                             {0x21, {511U << 10U}},
                                             {0x22, {(48U << 16U) | 32U}},
                                             {0x24, {0}},
                                             {0x25, {1U << 12U}},
                                             {0x24, {(64U << 10U) | (64U << 20U)}},
                                             {0x25, {1U << 28U}},
                                             {0x41, {}},
                                             {0x00, {}}}};
    const auto display_list = packed_gx(commands);
    const auto decoded = decode_dynamic_literal(display_list);
    PORTEMON_CHECK(decoded);
    if (!decoded || decoded.value().empty())
        return;
    const auto& geometry = decoded.value().front().geometry;
    PORTEMON_CHECK(decoded.value().size() == 1);
    PORTEMON_CHECK(geometry.vertices.size() == 4);
    PORTEMON_CHECK(geometry.indices == std::vector<std::uint32_t>({0, 1, 2, 0, 2, 3}));
    if (geometry.vertices.size() == 4) {
        PORTEMON_CHECK(geometry.vertices[0].normal[1] == 1.0);
        PORTEMON_CHECK(geometry.vertices[0].texture_coordinate[0] == 2.0F);
        PORTEMON_CHECK(geometry.vertices[0].texture_coordinate[1] == 3.0F);
        PORTEMON_CHECK(geometry.vertices[2].position[1] == 1.0F);
        PORTEMON_CHECK(geometry.vertices[2].position[2] == 1.0F);
        PORTEMON_CHECK(geometry.vertices[3].position[0] == 0.0F);
        PORTEMON_CHECK(geometry.vertices[3].position[1] == 1.0F);
        PORTEMON_CHECK(geometry.vertices[3].position[2] == 1.0F);
    }
}

void gx_display_list_preserves_quad_and_strip_winding() {
    const std::array quad_commands{
        GxCommand{0x40, {1}},    gx_vtx16(0, 0, 0),    gx_vtx16(4096, 0, 0),
        gx_vtx16(4096, 4096, 0), gx_vtx16(0, 4096, 0), GxCommand{0x41, {}},
    };
    const auto quad = decode_literal(packed_gx(quad_commands));
    PORTEMON_CHECK(quad);
    if (quad)
        PORTEMON_CHECK((quad.value().indices == std::vector<std::uint32_t>{0, 1, 2, 0, 2, 3}));

    const std::array strip_commands{
        GxCommand{0x40, {2}}, gx_vtx16(0, 0, 0),       gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0), gx_vtx16(4096, 4096, 0), GxCommand{0x41, {}},
    };
    const auto strip = decode_literal(packed_gx(strip_commands));
    PORTEMON_CHECK(strip);
    if (strip)
        PORTEMON_CHECK((strip.value().indices == std::vector<std::uint32_t>{0, 1, 2, 2, 1, 3}));
}

void gx_display_list_carries_texture_normal_and_color_state_to_vertices() {
    const std::array commands{
        GxCommand{0x40, {0}},
        GxCommand{0x20, {0x1f}},
        GxCommand{0x21, {256U << 10U}},
        GxCommand{0x22, {16U | (32U << 16U)}},
        gx_vtx16(0, 0, 0),
        gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0),
        GxCommand{0x41, {}},
    };
    const auto decoded = decode_literal(packed_gx(commands));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    for (const auto& vertex : decoded.value().vertices) {
        PORTEMON_CHECK(vertex.texture_coordinate[0] == 1.0F);
        PORTEMON_CHECK(vertex.texture_coordinate[1] == 2.0F);
        PORTEMON_CHECK(vertex.normal[1] == 1.0);
        PORTEMON_CHECK((vertex.color == std::array<std::uint8_t, 4>{255, 0, 0, 255}));
        PORTEMON_CHECK(vertex.color_source == 1);
    }
}

void gx_display_list_keeps_state_per_vertex_across_color_changes() {
    const std::array commands{
        GxCommand{0x40, {0}},
        GxCommand{0x20, {0x1f}},
        GxCommand{0x21, {256U << 10U}},
        GxCommand{0x22, {16U | (32U << 16U)}},
        gx_vtx16(0, 0, 0),
        GxCommand{0x20, {0x3e0}},
        gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0),
        GxCommand{0x41, {}},
    };
    const auto decoded = decode_literal(packed_gx(commands));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().vertices.size() == 3);
    PORTEMON_CHECK(decoded.value().vertices[0].color[0] == 255);
    PORTEMON_CHECK(decoded.value().vertices[0].color[1] == 0);
    PORTEMON_CHECK(decoded.value().vertices[1].color[0] == 0);
    PORTEMON_CHECK(decoded.value().vertices[1].color[1] == 255);
    PORTEMON_CHECK(decoded.value().vertices[2].color[1] == 255);
    PORTEMON_CHECK(decoded.value().vertices[1].normal[1] == 1.0);
    PORTEMON_CHECK(decoded.value().vertices[2].texture_coordinate[1] == 2.0F);
}

void gx_display_list_applies_position_matrix_translation() {
    const std::array commands{
        GxCommand{0x1c, {8192, static_cast<std::uint32_t>(-12288), 0}},
        GxCommand{0x40, {0}},
        gx_vtx16(0, 0, 0),
        gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0),
        GxCommand{0x41, {}},
    };
    const auto decoded = decode_literal(packed_gx(commands));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().vertices[0].position[0] == 2.0F);
    PORTEMON_CHECK(decoded.value().vertices[0].position[1] == -3.0F);
    PORTEMON_CHECK(decoded.value().vertices[1].position[0] == 3.0F);
}

void gx_display_list_snapshots_and_pops_matrix_stack_state() {
    const std::array commands{
        GxCommand{0x1c, {8192, 0, 0}}, GxCommand{0x11, {}}, GxCommand{0x1c, {0, 4096, 0}},
        GxCommand{0x40, {0}},          gx_vtx16(0, 0, 0),   gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0),          GxCommand{0x41, {}}, GxCommand{0x12, {1}},
        GxCommand{0x40, {0}},          gx_vtx16(0, 0, 0),   gx_vtx16(4096, 0, 0),
        gx_vtx16(0, 4096, 0),          GxCommand{0x41, {}},
    };
    const auto decoded = decode_literal(packed_gx(commands));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().vertices.size() == 6);
    if (decoded.value().vertices.size() < 6)
        return;
    PORTEMON_CHECK(decoded.value().vertices[0].position[0] == 2.0F);
    PORTEMON_CHECK(decoded.value().vertices[0].position[1] == 1.0F);
    PORTEMON_CHECK(decoded.value().vertices[3].position[0] == 2.0F);
    PORTEMON_CHECK(decoded.value().vertices[3].position[1] == 0.0F);
}

void tex0_decodes_texture_dimensions_and_palette_data_offsets() {
    const auto source = tex0_fixture();
    const auto decoded = nitro::g3d::decode_tex0(source);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().textures.size() == 1);
    PORTEMON_CHECK(decoded.value().textures[0].name == "tex0");
    PORTEMON_CHECK(decoded.value().textures[0].format == 3);
    PORTEMON_CHECK(decoded.value().textures[0].width == 8);
    PORTEMON_CHECK(decoded.value().textures[0].height == 8);
    PORTEMON_CHECK(decoded.value().textures[0].data_size == 32);
    PORTEMON_CHECK(decoded.value().textures[0].data_absolute == 144);
    PORTEMON_CHECK(decoded.value().textures[0].repeat_x);
    PORTEMON_CHECK(decoded.value().textures[0].flip_y);
    PORTEMON_CHECK(decoded.value().textures[0].color0_transparent);
    PORTEMON_CHECK(decoded.value().palettes.size() == 1);
    PORTEMON_CHECK(decoded.value().palettes[0].name == "pal0");
    PORTEMON_CHECK(decoded.value().palettes[0].data_absolute == 176);
    PORTEMON_CHECK(decoded.value().palettes[0].flag == 7);
}

void texture_decode_resolves_named_palette_and_emits_rgba8_pixels() {
    auto source = tex0_fixture();
    source[144] = std::byte{0x21};
    put_u16(source, 176, 0);
    put_u16(source, 178, 0x001f);
    put_u16(source, 180, 0x03e0);
    const auto pack = nitro::g3d::decode_tex0(source);
    PORTEMON_CHECK(pack);
    if (!pack)
        return;
    const auto decoded = nitro::g3d::decode_texture(pack.value(), "tex0", "pal0");
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().width == 8);
    PORTEMON_CHECK(decoded.value().height == 8);
    PORTEMON_CHECK(decoded.value().rgba.size() == static_cast<std::size_t>(8U * 8U * 4U));
    PORTEMON_CHECK(decoded.value().rgba[0] == std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[1] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[2] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[3] == std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[4] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[5] == std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[7] == std::byte{255});
    PORTEMON_CHECK(decoded.value().has_zero_alpha);
    PORTEMON_CHECK(decoded.value().has_opaque_alpha);
    PORTEMON_CHECK(!decoded.value().has_partial_alpha);
}

void texture_decode_replays_compressed_4x4_palette_controls() {
    std::vector<std::byte> source(160);
    for (std::size_t block = 0; block < 4; ++block) {
        source[block * 4U] = std::byte{0xe4};
        source[block * 4U + 1U] = std::byte{0xe4};
        source[block * 4U + 2U] = std::byte{0xe4};
        source[block * 4U + 3U] = std::byte{0xe4};
        put_u16(source, 16U + block * 2U, static_cast<std::uint16_t>(block << 14U));
    }
    put_u16(source, 128, 0);
    put_u16(source, 130, 0x001f);
    put_u16(source, 132, 0x03e0);
    put_u16(source, 134, 0x7c00);
    const nitro::g3d::TextureRecord texture{
        0, "tex0", 5, 8, 8, false, false, false, false, false, 0, 0, 16, 5U << 26U, 0, 16, {}};
    const nitro::g3d::PaletteRecord palette{0, "pal0", 0, 0, 128};
    const nitro::g3d::TexturePack pack{{texture}, {palette}, 0, 0, 16, 128, 160, source};
    const auto decoded = nitro::g3d::decode_texture(pack, "tex0", "pal0");
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().rgba[0] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[3] == std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[4] == std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[5] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[8] == std::byte{0});
    PORTEMON_CHECK(decoded.value().rgba[15] == std::byte{0});
    PORTEMON_CHECK(decoded.value().has_zero_alpha);
    PORTEMON_CHECK(decoded.value().has_opaque_alpha);
    PORTEMON_CHECK(decoded.value().rgba[static_cast<std::size_t>((4U * 8U + 2U) * 4U + 1U)] ==
                   std::byte{255});
    PORTEMON_CHECK(decoded.value().rgba[static_cast<std::size_t>((4U * 8U + 6U) * 4U)] ==
                   std::byte{96});
    PORTEMON_CHECK(decoded.value().rgba[static_cast<std::size_t>((4U * 8U + 7U) * 4U)] ==
                   std::byte{159});
}

void texture_decode_covers_remaining_texture_decoder_formats() {
    const auto decode_first = [](std::uint8_t format, std::uint8_t texel,
                                 std::optional<std::string_view> palette_name) {
        const std::size_t data_size = format == 2   ? 16U
                                      : format == 3 ? 32U
                                      : format == 7 ? 128U
                                                    : 64U;
        std::vector<std::byte> source(256);
        std::fill_n(source.begin(), data_size, static_cast<std::byte>(texel));
        if (format == 4)
            put_u16(source, 128, 0x001f);
        put_u16(source, 130, 0x001f);
        for (std::size_t pixel = 0; pixel < 64; ++pixel)
            if (format == 7)
                put_u16(source, pixel * 2U, 0x83e0);
        const nitro::g3d::TextureRecord texture{
            0,         "tex0",
            format,    8,
            8,         format == 4,
            false,     false,
            false,     false,
            0,         0,
            data_size, static_cast<std::uint32_t>(format) << 26U,
            0,         std::nullopt,
            {}};
        const nitro::g3d::PaletteRecord palette{0, "pal0", 0, 0, 128};
        const nitro::g3d::TexturePack pack{{texture}, {palette}, 0, 0, 0, 128, 256, source};
        return nitro::g3d::decode_texture(pack, "tex0", palette_name);
    };
    for (const std::uint8_t format :
         {std::uint8_t{1}, std::uint8_t{2}, std::uint8_t{4}, std::uint8_t{6}}) {
        const std::uint8_t texel = format == 1   ? 0xe1
                                   : format == 6 ? 0xf9
                                   : format == 2 ? 0x01
                                   : format == 4 ? 0
                                                 : 0x01;
        const auto decoded = decode_first(format, texel, "pal0");
        PORTEMON_CHECK(decoded);
        if (!decoded)
            continue;
        PORTEMON_CHECK(decoded.value().rgba[0] == std::byte{255});
        PORTEMON_CHECK(decoded.value().rgba[3] == (format == 4 ? std::byte{0} : std::byte{255}));
    }
    const auto direct = decode_first(7, 0, std::nullopt);
    PORTEMON_CHECK(direct);
    if (direct) {
        PORTEMON_CHECK(direct.value().rgba[0] == std::byte{0});
        PORTEMON_CHECK(direct.value().rgba[1] == std::byte{255});
        PORTEMON_CHECK(direct.value().rgba[3] == std::byte{255});
    }
}

void texture_decode_rejects_missing_names_and_out_of_bounds_payloads() {
    const auto source = tex0_fixture();
    const auto decoded = nitro::g3d::decode_tex0(source);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(!nitro::g3d::decode_texture(decoded.value(), "missing", "pal0"));
    PORTEMON_CHECK(!nitro::g3d::decode_texture(decoded.value(), "tex0", "missing"));
    auto invalid = decoded.value();
    invalid.textures[0].data_absolute = invalid.source.size();
    PORTEMON_CHECK(!nitro::g3d::decode_texture(invalid, "tex0", "pal0"));
}

void model_material_names_resolve_to_the_named_texture_and_palette() {
    const auto model_bytes = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(model_bytes, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
    PORTEMON_CHECK(header);
    if (!header)
        return;
    const auto materials =
        nitro::g3d::decode_model_materials(models.value()[0], header.value().material_offset);
    PORTEMON_CHECK(materials);
    if (!materials)
        return;
    PORTEMON_CHECK(materials.value()[0].texture_name == std::optional<std::string>{"tex0"});
    PORTEMON_CHECK(materials.value()[0].palette_name == std::optional<std::string>{"pal0"});
    const auto texture_associations = nitro::g3d::decode_model_material_associations(
        models.value()[0], header.value().material_offset, true);
    const auto palette_associations = nitro::g3d::decode_model_material_associations(
        models.value()[0], header.value().material_offset, false);
    PORTEMON_CHECK(texture_associations);
    PORTEMON_CHECK(palette_associations);
    if (texture_associations && palette_associations) {
        PORTEMON_CHECK(texture_associations.value().size() == 1);
        PORTEMON_CHECK(texture_associations.value()[0].name == "tex0");
        PORTEMON_CHECK(texture_associations.value()[0].materials == std::vector<std::uint32_t>{0});
        PORTEMON_CHECK(palette_associations.value().size() == 1);
        PORTEMON_CHECK(palette_associations.value()[0].name == "pal0");
        PORTEMON_CHECK(palette_associations.value()[0].materials == std::vector<std::uint32_t>{0});
    }
    auto texture_source = tex0_fixture();
    texture_source[83] |= std::byte{0x20};
    texture_source[144] = std::byte{0x21};
    put_u16(texture_source, 178, 0x001f);
    put_u16(texture_source, 180, 0x03e0);
    const auto pack = nitro::g3d::decode_tex0(texture_source);
    PORTEMON_CHECK(pack);
    if (!pack)
        return;
    const auto resolved = nitro::g3d::decode_material_textures(materials.value(), pack.value());
    PORTEMON_CHECK(resolved);
    if (!resolved)
        return;
    PORTEMON_CHECK(resolved.value().size() == 1);
    PORTEMON_CHECK(resolved.value()[0].has_value());
    const auto& texture = resolved.value()[0];
    if (texture) {
        PORTEMON_CHECK(texture->width == 8);
        PORTEMON_CHECK(texture->height == 8);
        PORTEMON_CHECK(texture->rgba.size() == 256);
        const auto bank = producer::model::encode_texture_bank("tex0", "pal0", *texture);
        PORTEMON_CHECK(bank);
        if (bank) {
            PORTEMON_CHECK(bank.value().bytes.substr(0, 4) == "G4TX");
            PORTEMON_CHECK(bank.value().bytes.substr(24, 4) == "G4IM");
            PORTEMON_CHECK(bank.value().bytes[4] == 2);
            PORTEMON_CHECK(bank.value().bytes.substr(16, 8) == "tex0pal0");
            PORTEMON_CHECK(bank.value().bytes[30] == 1); // Indexed raster payload.
            PORTEMON_CHECK(bank.value().bytes[32] == 8);
            PORTEMON_CHECK(bank.value().bytes[36] == 8);
            PORTEMON_CHECK(bank.value().bytes[40] == 3); // First-seen RGBA colors.
            PORTEMON_CHECK(bank.value().key.size() == 40);
        }
    }
}

void static_model_bank_compiles_sbc_draws_and_material_seed_to_g4gx() {
    const auto source = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
    PORTEMON_CHECK(header);
    if (!header)
        return;
    const auto nodes =
        nitro::g3d::decode_model_nodes(models.value()[0], header.value().info.scaling_rule);
    const auto shapes =
        nitro::g3d::decode_model_shape_sources(models.value()[0], header.value().shape_offset);
    const auto materials =
        nitro::g3d::decode_model_materials(models.value()[0], header.value().material_offset);
    const auto sbc = nitro::g3d::decode_model_sbc(models.value()[0], header.value().sbc_offset,
                                                  header.value().material_offset);
    PORTEMON_CHECK(nodes);
    PORTEMON_CHECK(shapes);
    PORTEMON_CHECK(materials);
    PORTEMON_CHECK(sbc);
    if (!nodes || !shapes || !materials || !sbc)
        return;
    const auto draws =
        nitro::g3d::evaluate_static_draws(header.value().info, sbc.value(), nodes.value());
    PORTEMON_CHECK(draws);
    if (!draws)
        return;
    const auto source_texture = tex0_fixture();
    const auto texture_pack = nitro::g3d::decode_tex0(source_texture);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;
    const auto textures =
        nitro::g3d::decode_material_textures(materials.value(), texture_pack.value());
    PORTEMON_CHECK(textures);
    if (!textures)
        return;
    const auto decoded_draws =
        producer::model::decode_static_draws(shapes.value(), draws.value(), materials.value());
    PORTEMON_CHECK(decoded_draws);
    if (!decoded_draws)
        return;
    const auto bank = producer::model::compile_static_model_bank(
        decoded_draws.value(), materials.value(), textures.value());
    PORTEMON_CHECK(bank);
    if (!bank)
        return;
    PORTEMON_CHECK(draws.value().size() == 2);
    PORTEMON_CHECK(bank.value().size() > 16U + 92U);
    PORTEMON_CHECK(
        std::string(static_cast<const char*>(static_cast<const void*>(bank.value().data())), 4) ==
        "G4GX");
    PORTEMON_CHECK(std::to_integer<std::uint8_t>(bank.value()[4]) == 3);
    PORTEMON_CHECK(std::to_integer<std::uint8_t>(bank.value()[12]) == draws.value().size());
}

void model_projection_emits_reader_bound_geometry_and_texture_banks() {
    auto model_bytes = mdl0_fixture();
    model_bytes[20U + 48U + 0x16U] = std::byte{0};
    const auto texture_bytes = tex0_fixture();
    const auto texture_pack = nitro::g3d::decode_tex0(texture_bytes);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;

    const auto projection = producer::model::compile_static_model_projection(
        model_bytes, texture_pack.value(), "assets/generated/field/effects/geometry/", ".g4gx",
        "assets/generated/field/effects/textures/", ".g4tx");
    PORTEMON_CHECK(projection);
    if (!projection)
        return;
    PORTEMON_CHECK(!projection.value().batches.empty());
    PORTEMON_CHECK(!projection.value().materials.empty());
    for (const auto& material : projection.value().materials)
        PORTEMON_CHECK(literal_field(producer::model::static_model_material(material, true),
                                     "colors") == nullptr);
    PORTEMON_CHECK(projection.value().model_banks.size() == 1);
    PORTEMON_CHECK(!projection.value().texture_banks.empty());
    // The calibration extent comes from the display-list vertices (x 0..2, z 0..0),
    // not from the header's bounding box (3 wide, 3 deep).
    PORTEMON_CHECK(projection.value().model_extent_tiles_x == 2.0 * 2.0 / 16.0);
    const std::vector<std::array<std::uint16_t, 4>> expected_colors{
        {0x001f, 0x03e0, 0x7c00, 0x3def}};
    PORTEMON_CHECK(projection.value().material_colors == expected_colors);
    PORTEMON_CHECK(projection.value().model_extent_tiles_z == 0.0);
    for (const auto& [path, bytes] : projection.value().model_banks) {
        PORTEMON_CHECK(path.starts_with("assets/generated/field/effects/geometry/"));
        PORTEMON_CHECK(path.ends_with(".g4gx"));
        PORTEMON_CHECK(bytes.size() >= 4);
        PORTEMON_CHECK(std::string(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                                   4) == "G4GX");
    }
    for (const auto& [path, text] : projection.value().texture_banks) {
        PORTEMON_CHECK(path.starts_with("assets/generated/field/effects/textures/"));
        PORTEMON_CHECK(path.ends_with(".g4tx"));
        PORTEMON_CHECK(!text.empty());
    }
}

void static_g4gx_draw_scales_positions_and_uvs_and_keeps_vertex_state() {
    const producer::model::DecodedDraw draw{
        nitro::gx::Geometry{{{{32, 64, 96}, {8, 4}, {0, 1, 0}, {255, 0, 0, 255}, 2},
                             {{33, 64, 96}, {0, 0}, {0, 1, 0}, {255, 0, 0, 255}, 2},
                             {{32, 65, 96}, {0, 0}, {0, 1, 0}, {255, 0, 0, 255}, 2}},
                            {0, 1, 2},
                            {32, 64, 96, 33, 65, 96}},
        0};
    const nitro::g3d::MaterialRecord material{0,
                                              "material",
                                              0,
                                              0,
                                              0x0000801fU,
                                              0,
                                              0,
                                              0,
                                              0,
                                              0,
                                              0,
                                              0,
                                              8,
                                              4,
                                              1,
                                              1,
                                              std::nullopt,
                                              std::nullopt,
                                              {}};
    const auto texture = nitro::g3d::DecodedTexture{
        8, 4, std::vector<std::byte>(static_cast<std::size_t>(8U * 4U * 4U)), false, false, true};
    const std::array<std::optional<nitro::g3d::DecodedTexture>, 1> textures{texture};
    const std::array draws{draw};
    const std::array materials{material};
    const auto bank = producer::model::compile_static_model_bank(draws, materials, textures);
    PORTEMON_CHECK(bank);
    if (!bank)
        return;
    const std::size_t vertex_offset = read_u32(bank.value(), 16U + 12U);
    const float first_x = std::bit_cast<float>(read_u32(bank.value(), vertex_offset));
    const float first_y = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 4U));
    const float first_z = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 8U));
    const float first_u = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 12U));
    const float first_v = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 16U));
    const float seed_r = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 32U));
    const float color_source = std::bit_cast<float>(read_u32(bank.value(), vertex_offset + 48U));
    PORTEMON_CHECK(first_x == 2.0F);
    PORTEMON_CHECK(first_y == 4.0F);
    PORTEMON_CHECK(first_z == 6.0F);
    PORTEMON_CHECK(first_u == 1.0F);
    PORTEMON_CHECK(first_v == 1.0F);
    PORTEMON_CHECK(seed_r == 1.0F);
    PORTEMON_CHECK(color_source == 2.0F);
    PORTEMON_CHECK(std::bit_cast<double>(
                       static_cast<std::uint64_t>(read_u32(bank.value(), 16U + 20U)) |
                       (static_cast<std::uint64_t>(read_u32(bank.value(), 16U + 24U)) << 32U)) ==
                   2.0);
}

void static_draws_start_from_the_material_seed_or_the_previous_lists_final_state() {
    const auto triangle = [](std::span<const GxCommand> leading) {
        std::vector<GxCommand> commands(leading.begin(), leading.end());
        commands.push_back(GxCommand{0x40, {0}});
        commands.push_back(gx_vtx16(0, 0, 0));
        commands.push_back(gx_vtx16(4096, 0, 0));
        commands.push_back(gx_vtx16(0, 4096, 0));
        commands.push_back(GxCommand{0x41, {}});
        return packed_gx(commands);
    };
    // Shape 0 colours red, shape 1 draws with whatever it inherits.
    const std::array<GxCommand, 1> red{{{0x20, {0x1f}}}};
    const auto red_list = triangle(red);
    const auto plain_list = triangle({});
    const std::array<nitro::g3d::ShapeSource, 2> shapes{
        nitro::g3d::ShapeSource{0, "red", 0, red_list},
        nitro::g3d::ShapeSource{1, "plain", 0, plain_list}};
    const auto material = [](std::uint32_t index, std::uint32_t diffuse_ambient) {
        return nitro::g3d::MaterialRecord{
            index,        "material",   0, 0, diffuse_ambient, 0, 0, 0, 0, 0, 0, 0, 8, 4, 1, 1,
            std::nullopt, std::nullopt, {}};
    };
    // Material 0 seeds the field diffuse (0x03e0, green); material 1 seeds nothing.
    const std::array materials{material(0, 0x83e0U), material(1, 0)};
    const auto draw = [](std::uint8_t material_index, std::uint32_t shape_index, bool reapplied) {
        nitro::g3d::EvaluatedDraw evaluated{};
        evaluated.material_index = material_index;
        evaluated.shape_index = shape_index;
        evaluated.material_reapplied = reapplied;
        evaluated.matrix = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 16, 0, 0, 1};
        return evaluated;
    };
    // red, then plain carrying red, then plain re-seeded from material 0.
    const std::array draws{draw(1, 0, true), draw(1, 1, false), draw(0, 1, true)};
    const auto decoded = producer::model::decode_static_draws(shapes, draws, materials);
    PORTEMON_CHECK(decoded);
    if (!decoded || decoded.value().size() != 3)
        return;
    const auto& first = decoded.value()[0].geometry.vertices[0];
    const auto& carried = decoded.value()[1].geometry.vertices[0];
    const auto& seeded = decoded.value()[2].geometry.vertices[0];
    PORTEMON_CHECK((first.color == std::array<std::uint8_t, 4>{255, 0, 0, 255}));
    PORTEMON_CHECK(first.color_source == 0);
    PORTEMON_CHECK((carried.color == std::array<std::uint8_t, 4>{255, 0, 0, 255}));
    PORTEMON_CHECK(carried.color_source == 0);
    PORTEMON_CHECK((seeded.color == std::array<std::uint8_t, 4>{0, 255, 0, 255}));
    PORTEMON_CHECK(seeded.color_source == 2);
    // The SBC matrix is baked into the decoded positions.
    PORTEMON_CHECK(first.position[0] == 16.0);

    // A draw that neither seeds nor inherits a colour source cannot resolve its vertices.
    const std::array unseeded{draw(1, 1, true)};
    PORTEMON_CHECK(!producer::model::decode_static_draws(shapes, unseeded, materials));
}

void mdl0_directory_preserves_named_model_order_and_borrowed_ranges() {
    const auto source = mdl0_fixture();
    const auto file = nitro::g3d::decode_file(source, "BMD0");
    PORTEMON_CHECK(file);
    if (!file)
        return;
    const auto models = nitro::g3d::decode_mdl0_models(file.value());
    PORTEMON_CHECK(models);
    if (!models)
        return;
    PORTEMON_CHECK(models.value().size() == 1);
    PORTEMON_CHECK(models.value()[0].index == 0);
    PORTEMON_CHECK(models.value()[0].name == "model0");
    PORTEMON_CHECK(models.value()[0].offset == 48);
    PORTEMON_CHECK(models.value()[0].bytes.size() == 430);
    PORTEMON_CHECK(models.value()[0].bytes.data() == source.data() + 68);
    const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
    PORTEMON_CHECK(header);
    if (header) {
        PORTEMON_CHECK(header.value().info.node_count == 1);
        PORTEMON_CHECK(header.value().info.material_count == 1);
        PORTEMON_CHECK(header.value().info.shape_count == 1);
        PORTEMON_CHECK(header.value().info.position_scale == 2.0F);
        PORTEMON_CHECK(header.value().info.inverse_position_scale == 0.5F);
        PORTEMON_CHECK(header.value().info.box[5] == 6.0F);
        const auto sbc = nitro::g3d::decode_model_sbc(models.value()[0], header.value().sbc_offset,
                                                      header.value().material_offset);
        PORTEMON_CHECK(sbc);
        if (sbc)
            PORTEMON_CHECK(sbc.value().commands.size() == 9);
    }
    if (header) {
        const auto materials =
            nitro::g3d::decode_model_materials(models.value()[0], header.value().material_offset);
        PORTEMON_CHECK(materials);
        if (materials) {
            PORTEMON_CHECK(materials.value().size() == 1);
            PORTEMON_CHECK(materials.value()[0].name == "mat0");
            PORTEMON_CHECK(materials.value()[0].texture_name == "tex0");
            PORTEMON_CHECK(materials.value()[0].palette_name == "pal0");
            PORTEMON_CHECK(materials.value()[0].polygon_attribute_raw == 0x001f00c1);
            PORTEMON_CHECK(materials.value()[0].texture_image_parameter_raw == 0x30000);
            PORTEMON_CHECK(materials.value()[0].flags == 0x140);
            PORTEMON_CHECK(materials.value()[0].magnification_width == 1.0F);
            PORTEMON_CHECK(materials.value()[0].extra.size() == 0);
        }
    }
    const auto nodes = nitro::g3d::decode_model_nodes(models.value()[0], 0);
    PORTEMON_CHECK(nodes);
    if (nodes) {
        PORTEMON_CHECK(nodes.value().size() == 1);
        PORTEMON_CHECK(nodes.value()[0].name == "root");
        PORTEMON_CHECK(nodes.value()[0].flags == 0x0007);
        PORTEMON_CHECK(nodes.value()[0].translation[0] == 0.0F);
        PORTEMON_CHECK(nodes.value()[0].rotation[8] == 1.0F);
        PORTEMON_CHECK(nodes.value()[0].scale[0] == 1.0F);
        PORTEMON_CHECK(!nodes.value()[0].inverse_scale.has_value());
    }
    if (header) {
        const auto shapes =
            nitro::g3d::decode_model_shape_sources(models.value()[0], header.value().shape_offset);
        PORTEMON_CHECK(shapes);
        if (shapes) {
            PORTEMON_CHECK(shapes.value().size() == 1);
            PORTEMON_CHECK(shapes.value()[0].name == "shp0");
            PORTEMON_CHECK(shapes.value()[0].display_list_offset == 442);
            PORTEMON_CHECK(shapes.value()[0].display_list.size() == 36);
            PORTEMON_CHECK(shapes.value()[0].display_list.data() == source.data() + 462);
            const auto geometry = decode_literal(shapes.value()[0].display_list);
            PORTEMON_CHECK(geometry);
            if (geometry) {
                PORTEMON_CHECK(geometry.value().vertices.size() == 3);
                PORTEMON_CHECK(geometry.value().indices.size() == 3);
                PORTEMON_CHECK(geometry.value().bounds[3] == 2.0F);
                PORTEMON_CHECK(geometry.value().bounds[4] == 3.0F);
            }
        }
    }
}

void mdl0_directory_rejects_missing_section_and_invalid_model_ranges() {
    const auto missing_fixture = mdl0_fixture(48, false);
    const auto missing_file = nitro::g3d::decode_file(missing_fixture, "BMD0");
    PORTEMON_CHECK(missing_file);
    if (missing_file)
        PORTEMON_CHECK(!nitro::g3d::decode_mdl0_models(missing_file.value()));

    const auto invalid_fixture = mdl0_fixture(0xffff);
    const auto invalid_file = nitro::g3d::decode_file(invalid_fixture, "BMD0");
    PORTEMON_CHECK(invalid_file);
    if (invalid_file)
        PORTEMON_CHECK(!nitro::g3d::decode_mdl0_models(invalid_file.value()));

    auto zero_node_offset = mdl0_fixture();
    put_u32(zero_node_offset, 152, 0);
    const auto zero_node_file = nitro::g3d::decode_file(zero_node_offset, "BMD0");
    PORTEMON_CHECK(zero_node_file);
    if (zero_node_file) {
        const auto models = nitro::g3d::decode_mdl0_models(zero_node_file.value());
        PORTEMON_CHECK(models);
        if (models)
            PORTEMON_CHECK(!nitro::g3d::decode_model_nodes(models.value()[0], 0));
    }

    auto out_of_range_node_offset = mdl0_fixture();
    put_u32(out_of_range_node_offset, 152, 0xffff);
    const auto out_of_range_file = nitro::g3d::decode_file(out_of_range_node_offset, "BMD0");
    PORTEMON_CHECK(out_of_range_file);
    if (out_of_range_file) {
        const auto models = nitro::g3d::decode_mdl0_models(out_of_range_file.value());
        PORTEMON_CHECK(models);
        if (models)
            PORTEMON_CHECK(!nitro::g3d::decode_model_nodes(models.value()[0], 0));
    }

    auto invalid_shape_display_list = mdl0_fixture();
    put_u32(invalid_shape_display_list, 454, 0xffffffffU);
    const auto invalid_shape_file = nitro::g3d::decode_file(invalid_shape_display_list, "BMD0");
    PORTEMON_CHECK(invalid_shape_file);
    if (invalid_shape_file) {
        const auto models = nitro::g3d::decode_mdl0_models(invalid_shape_file.value());
        PORTEMON_CHECK(models);
        if (models) {
            const auto header = nitro::g3d::decode_model_header_info(models.value()[0]);
            PORTEMON_CHECK(header);
            if (header)
                PORTEMON_CHECK(!nitro::g3d::decode_model_shape_sources(
                    models.value()[0], header.value().shape_offset));
        }
    }

    auto bad_material_size = mdl0_fixture();
    put_u16(bad_material_size, 364, 4);
    const auto bad_material_file = nitro::g3d::decode_file(bad_material_size, "BMD0");
    PORTEMON_CHECK(bad_material_file);
    if (bad_material_file) {
        const auto models = nitro::g3d::decode_mdl0_models(bad_material_file.value());
        PORTEMON_CHECK(models);
        if (models)
            PORTEMON_CHECK(!nitro::g3d::decode_model_materials(models.value()[0], 168));
    }
}

void terrain_conformer_splits_t_junction_and_leaves_matched_edges_alone() {
    const auto vertex = [](double x, double z, double u) {
        return nitro::gx::Vertex{{x, 0, z}, {u, 0}, {0, 1, 0}, {255, 255, 255, 255}, 0};
    };
    nitro::gx::Geometry coarse{{vertex(0, 0, 0), vertex(2, 0, 2), vertex(0, 2, 0)}, {0, 1, 2}, {}};
    nitro::gx::Geometry fine{{vertex(0, 0, 0), vertex(1, 0, 1), vertex(2, 0, 2), vertex(1, 2, 1)},
                             {0, 1, 3, 1, 2, 3},
                             {}};
    std::array<nitro::gx::Geometry*, 2> batches{&coarse, &fine};
    const auto conformed = producer::map::conform_terrain_boundaries(batches);
    PORTEMON_CHECK(conformed);
    PORTEMON_CHECK(coarse.vertices.size() == 4U);
    PORTEMON_CHECK(coarse.indices.size() == 6U);
    PORTEMON_CHECK(fine.vertices.size() == 4U);
    bool found_split = false;
    for (const nitro::gx::Vertex& split : coarse.vertices) {
        if (split.position[0] == 1.0F && split.position[2] == 0.0F) {
            found_split = true;
            PORTEMON_CHECK(split.texture_coordinate[0] == 1.0F);
        }
    }
    PORTEMON_CHECK(found_split);

    nitro::gx::Geometry left{{vertex(0, 0, 0), vertex(1, 0, 1), vertex(0, 1, 0)}, {0, 1, 2}, {}};
    nitro::gx::Geometry right{{vertex(1, 0, 1), vertex(2, 0, 2), vertex(1, 1, 1)}, {0, 1, 2}, {}};
    std::array<nitro::gx::Geometry*, 2> matched{&left, &right};
    const auto unchanged = producer::map::conform_terrain_boundaries(matched);
    PORTEMON_CHECK(unchanged);
    PORTEMON_CHECK(left.vertices.size() == 3U && right.vertices.size() == 3U);
    PORTEMON_CHECK(left.indices.size() == 3U && right.indices.size() == 3U);
}

void terrain_conformer_places_the_second_half_right_after_the_split_triangle() {
    const auto vertex = [](double x, double z, double u) {
        return nitro::gx::Vertex{{x, 0, z}, {u, 0}, {0, 1, 0}, {255, 255, 255, 255}, 0};
    };
    nitro::gx::Geometry coarse{{vertex(0, 0, 0), vertex(2, 0, 2), vertex(0, 2, 0), vertex(3, 1, 3)},
                               {0, 1, 2, 2, 1, 3},
                               {}};
    nitro::gx::Geometry fine{{vertex(0, 0, 0), vertex(1, 0, 1), vertex(2, 0, 2), vertex(1, 2, 1)},
                             {0, 1, 3, 1, 2, 3},
                             {}};
    std::array<nitro::gx::Geometry*, 2> batches{&coarse, &fine};
    PORTEMON_CHECK(producer::map::conform_terrain_boundaries(batches));
    PORTEMON_CHECK(coarse.indices.size() == 9U);
    if (coarse.indices.size() == 9U) {
        PORTEMON_CHECK(coarse.indices[0] == 0U && coarse.indices[1] == 4U &&
                       coarse.indices[2] == 2U);
        PORTEMON_CHECK(coarse.indices[3] == 4U && coarse.indices[4] == 1U &&
                       coarse.indices[5] == 2U);
        PORTEMON_CHECK(coarse.indices[6] == 2U && coarse.indices[7] == 1U &&
                       coarse.indices[8] == 3U);
    }
}

void building_door_clip_roles_cover_master_clip_names() {
    const auto role = [](std::string_view name) {
        const auto found = producer::model::building_clip_role(name);
        return found ? std::string(*found) : std::string{};
    };
    PORTEMON_CHECK(role("ele_door1_op") == "door.open");
    PORTEMON_CHECK(role("ele_door1_cl") == "door.close");
    PORTEMON_CHECK(role("kn_door2_op") == "door.open");
    PORTEMON_CHECK(role("kn_door2_cl") == "door.close");
    PORTEMON_CHECK(role("poke_c_op") == "door.open");
    PORTEMON_CHECK(role("poke_c_cl") == "door.close");
    PORTEMON_CHECK(role("psentry_d_op") == "door.open");
    PORTEMON_CHECK(role("psentry_d_cl") == "door.close");
    PORTEMON_CHECK(role("door_op") == "door.open");
    PORTEMON_CHECK(role("door_cl") == "door.close");
    PORTEMON_CHECK(role("pc04_op") == "door.open");
    PORTEMON_CHECK(role("stair_pc_u01u") == "escalator");
    PORTEMON_CHECK(role("stair_pc_u01d") == "escalator");
    PORTEMON_CHECK(role("unrelated") == "");
}

// mdl0_fixture with room after the node record for authored SRT data:
// inserts 80 bytes at the SBC stream and retargets the model header.
std::vector<std::byte> mdl0_node_srt_fixture() {
    auto bytes = mdl0_fixture();
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t model_base = section_offset + 48;
    constexpr std::size_t insert_at = model_base + 108;
    constexpr std::size_t grow = 80;
    bytes.insert(bytes.begin() + static_cast<std::ptrdiff_t>(insert_at), grow, std::byte{0});
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(bytes.size() - section_offset));
    put_u32(bytes, model_base, 430U + grow);
    put_u32(bytes, model_base + 4, 108U + grow);
    put_u32(bytes, model_base + 8, 168U + grow);
    put_u32(bytes, model_base + 12, 338U + grow);
    return bytes;
}

void node_transform_table_covers_trs_pivot_and_maya_inverse_scale() {
    constexpr std::size_t node_base = 20 + 48 + 104;
    const auto decode_nodes = [](const std::vector<std::byte>& bytes, std::uint8_t rule) {
        const auto file = nitro::g3d::decode_file(bytes, "BMD0");
        if (!file)
            return Result<std::vector<nitro::g3d::Node>>::failure(file.error());
        const auto models = nitro::g3d::decode_mdl0_models(file.value());
        if (!models)
            return Result<std::vector<nitro::g3d::Node>>::failure(models.error());
        return nitro::g3d::decode_model_nodes(models.value().front(), rule);
    };
    { // Full SRT: translation, plain rotation, scale (rule 0).
        auto bytes = mdl0_node_srt_fixture();
        put_u16(bytes, node_base, 0);
        put_u16(bytes, node_base + 2, 0x1000);   // rotation[0] = 1.0 fx16
        put_u32(bytes, node_base + 4, 0x10000);  // tx = 16.0 fx32
        put_u32(bytes, node_base + 8, 0x20000);  // ty = 32.0
        put_u32(bytes, node_base + 12, 0x30000); // tz = 48.0
        put_u16(bytes, node_base + 16, 0x0800);  // rotation[1] = 0.5
        put_u32(bytes, node_base + 32, 0x2000);  // sx = 2.0
        put_u32(bytes, node_base + 36, 0x1000);  // sy = 1.0
        put_u32(bytes, node_base + 40, 0x4000);  // sz = 4.0
        const auto nodes = decode_nodes(bytes, 0);
        PORTEMON_CHECK(nodes);
        if (nodes && nodes.value().size() == 1) {
            const auto& node = nodes.value().front();
            PORTEMON_CHECK((node.translation == std::array<double, 3>{16.0, 32.0, 48.0}));
            PORTEMON_CHECK(node.rotation[0] == 1.0F && node.rotation[1] == 0.5F);
            PORTEMON_CHECK(node.rotation[2] == 0.0F && node.rotation[8] == 0.0F);
            PORTEMON_CHECK((node.scale == std::array<double, 3>{2.0, 1.0, 4.0}));
            PORTEMON_CHECK(!node.inverse_scale.has_value());
        }
    }
    { // Maya rule 1 appends the inverse scale block.
        auto bytes = mdl0_node_srt_fixture();
        put_u16(bytes, node_base, 0);
        put_u32(bytes, node_base + 44, 0x0800); // inverse sx = 0.5
        put_u32(bytes, node_base + 48, 0x1000); // inverse sy = 1.0
        put_u32(bytes, node_base + 52, 0x0400); // inverse sz = 0.25
        const auto nodes = decode_nodes(bytes, 1);
        PORTEMON_CHECK(nodes);
        if (nodes && nodes.value().size() == 1)
            PORTEMON_CHECK(
                (nodes.value().front().inverse_scale == std::array<double, 3>{0.5, 1.0, 0.25}));
    }
    { // Pivot rotation: pivot 4 util {0,2,6,8}, negated b.
        auto bytes = mdl0_node_srt_fixture();
        put_u16(bytes, node_base, 0x0001U | 0x0004U | 0x0008U | (4U << 4U) | 0x0200U);
        put_u16(bytes, node_base + 4, 0x0800); // a = 0.5 fx16
        put_u16(bytes, node_base + 6, 0x1000); // b = 1.0 fx16
        const auto nodes = decode_nodes(bytes, 0);
        PORTEMON_CHECK(nodes);
        if (nodes && nodes.value().size() == 1) {
            const auto& rotation = nodes.value().front().rotation;
            PORTEMON_CHECK(rotation[4] == 1.0F);
            PORTEMON_CHECK(rotation[0] == 0.5F && rotation[2] == 1.0F);
            PORTEMON_CHECK(rotation[6] == -1.0F && rotation[8] == 0.5F);
            PORTEMON_CHECK(rotation[1] == 0.0F && rotation[3] == 0.0F && rotation[5] == 0.0F &&
                           rotation[7] == 0.0F);
        }
    }
}

void static_billboard_base_transform_is_in_tiles() {
    auto bytes = mdl0_node_srt_fixture();
    constexpr std::size_t node_base = 20 + 48 + 104;
    bytes[20 + 48 + 0x16] = std::byte{0};    // texture matrix mode 0
    put_u16(bytes, node_base, 0x0006);       // translation only; identity rot/scale
    put_u32(bytes, node_base + 4, 0x10000);  // tx = 16.0 model units
    put_u32(bytes, node_base + 8, 0x20000);  // ty = 32.0
    put_u32(bytes, node_base + 12, 0x30000); // tz = 48.0
    constexpr std::size_t sbc_at = 20 + 48 + 188;
    const std::array<std::uint8_t, 14> commands{0x06, 0, 0,    0, 0x02, 0, 1,
                                                0x07, 0, 0x04, 0, 0x05, 0, 0x01};
    for (std::size_t index = 0; index < commands.size(); ++index)
        bytes[sbc_at + index] = static_cast<std::byte>(commands[index]);
    const nitro::g3d::TexturePack empty_pack{};
    const auto projection = producer::model::compile_static_model_projection(
        bytes, empty_pack, "assets/generated/maps/models/", ".g4gx",
        "assets/generated/maps/texture-banks/", ".g4tx");
    PORTEMON_CHECK(projection);
    if (!projection)
        return;
    PORTEMON_CHECK(projection.value().batches.size() == 1);
    if (projection.value().batches.size() != 1)
        return;
    const auto& batch = projection.value().batches.front();
    PORTEMON_CHECK(batch.transform_mode && *batch.transform_mode == "billboard");
    PORTEMON_CHECK(batch.base_transform.has_value());
    if (batch.base_transform) {
        PORTEMON_CHECK(batch.base_transform->at(12) == 1.0);
        PORTEMON_CHECK(batch.base_transform->at(13) == 2.0);
        PORTEMON_CHECK(batch.base_transform->at(14) == 3.0);
    }
}

void dynamic_model_projection_drops_clips_that_bind_nothing_in_the_model() {
    auto texture_bytes = tex0_fixture();
    texture_bytes[83] |= std::byte{0x20};
    texture_bytes[144] = std::byte{0x21};
    put_u16(texture_bytes, 178, 0x001f);
    put_u16(texture_bytes, 180, 0x03e0);
    const auto texture_pack = nitro::g3d::decode_tex0(texture_bytes);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;
    const nitro::g3d::SrtAnimation animation{
        "unbound_srt",
        2,
        {{0, "no_such_material", std::uint32_t{0}, nitro::g3d::SrtCurve{1, 2, "fx16", {-1, 1}},
          std::uint32_t{0x1000}, std::uint32_t{0x1000}, std::uint32_t{0x1000}}}};
    const producer::model::AnimationClipSource source{"nitro", "NSBTA", "build_anim", 3, "sha"};
    const auto clip = producer::model::compile_srt_clip(animation, "clip0", source);
    PORTEMON_CHECK(clip);
    if (!clip)
        return;
    const std::array clips{clip.value()};
    const auto projection = producer::model::compile_dynamic_model_projection(
        mdl0_dynamic_billboard_fixture(), "key", 0, texture_pack.value(), "geo/", "tex/", ".g4gx",
        ".g4tx", clips, nullptr);
    PORTEMON_CHECK(projection);
    if (!projection)
        return;
    const auto* animations = literal_field(projection.value().descriptor, "animations");
    const auto* table = animations == nullptr
                            ? nullptr
                            : std::get_if<producer::LiteralValue::TableOwner>(&animations->value);
    PORTEMON_CHECK(table == nullptr || !*table || (*table)->entries.empty());
    PORTEMON_CHECK(projection.value().unbound_clips.size() == 1U);
}

void pattern_variants_resolve_from_the_bound_pack_and_missing_is_an_error() {
    auto texture_bytes = tex0_fixture();
    texture_bytes[83] |= std::byte{0x20};
    texture_bytes[144] = std::byte{0x21};
    put_u16(texture_bytes, 178, 0x001f);
    put_u16(texture_bytes, 180, 0x03e0);
    const auto texture_pack = nitro::g3d::decode_tex0(texture_bytes);
    PORTEMON_CHECK(texture_pack);
    if (!texture_pack)
        return;
    nitro::g3d::PatternAnimation animation{
        "pat", 2, {"tex0"}, {"pal0"}, {{0, "mat0", 0x1000, {{0, 0, 0}}}}};
    const producer::model::AnimationClipSource source{"nitro", "NSBTP", "build_anim", 3, "sha"};
    const auto clip = producer::model::compile_pattern_clip(animation, "clip0", source);
    const std::array clips{clip};
    const auto projection = producer::model::compile_dynamic_model_projection(
        mdl0_dynamic_billboard_fixture(), "key", 0, texture_pack.value(), "geo/", "tex/", ".g4gx",
        ".g4tx", clips, nullptr);
    PORTEMON_CHECK(projection);
    if (!projection)
        return;
    // The variant texture bank was encoded from the bound pack.
    bool has_variant_bank = false;
    for (const auto& [path, bytes] : projection.value().texture_banks)
        has_variant_bank |= path.starts_with("tex/") && bytes.starts_with("G4TX");
    PORTEMON_CHECK(has_variant_bank);
    // A key naming a texture absent from both packs is an error, not a
    // silently textureless variant.
    animation.texture_names = {"tex0", "missing_tex"};
    animation.targets.front().keys.push_back(nitro::g3d::PatternKey{0, 1, 0});
    const auto bad_clip = producer::model::compile_pattern_clip(animation, "clip0", source);
    const std::array bad_clips{bad_clip};
    const auto rejected = producer::model::compile_dynamic_model_projection(
        mdl0_dynamic_billboard_fixture(), "key", 0, texture_pack.value(), "geo/", "tex/", ".g4gx",
        ".g4tx", bad_clips, nullptr);
    PORTEMON_CHECK(!rejected);
}

} // namespace

void nitro_g3d_tests() {
    container_preserves_order_and_unknown_sections();
    nsbca_projects_named_whole_identity_targets();
    nsbca_projects_curve_storage_and_rejects_out_of_bounds_keys();
    nsbtp_projects_target_keys_and_texture_palette_names();
    nsbma_projects_material_channel_constants_and_curve_keys();
    nsbca_rejects_aliased_targets_beyond_the_node_limit();
    nsbta_srt0_projects_typed_constant_and_curve_channels();
    nsbta_srt0_preserves_rate_storage_and_packed_rotation_keys();
    nsbta_srt0_bounds_each_curve_at_the_next_channel_key_base();
    container_rejects_wrong_magic_and_nonincreasing_offsets();
    container_rejects_malformed_sizes();
    btx0_decodes_its_tex0_section();
    dictionary_recovers_ordered_names_and_borrowed_units();
    sbc_decodes_neighbor_fixture_draw_sequence_and_scale_state();
    sbc_rejects_unknown_truncated_and_invalid_option_streams();
    sbc_preserves_node_store_restore_operands_in_command_order();
    sbc_static_evaluation_snapshots_matrix_slots_in_draw_order();
    sbc_billboard_captures_base_then_submits_identity_local_matrix();
    gx_display_list_decodes_fixture_triangle_positions_and_defaults();
    gx_static_display_list_rejects_restore_and_explicit_matrix_mode();
    gx_dynamic_display_list_carries_straddling_triangle_across_restore_boundary();
    gx_dynamic_display_list_carries_straddling_quad_across_restore_boundary();
    gx_dynamic_display_list_numbers_index_less_segments_and_carries_the_last_vertex_sources();
    gx_dynamic_display_list_replays_configured_quad_attributes_and_vertex_forms();
    gx_display_list_preserves_quad_and_strip_winding();
    gx_display_list_carries_texture_normal_and_color_state_to_vertices();
    gx_display_list_keeps_state_per_vertex_across_color_changes();
    gx_display_list_applies_position_matrix_translation();
    gx_display_list_snapshots_and_pops_matrix_stack_state();
    tex0_decodes_texture_dimensions_and_palette_data_offsets();
    texture_decode_resolves_named_palette_and_emits_rgba8_pixels();
    texture_decode_replays_compressed_4x4_palette_controls();
    texture_decode_covers_remaining_texture_decoder_formats();
    texture_decode_rejects_missing_names_and_out_of_bounds_payloads();
    model_material_names_resolve_to_the_named_texture_and_palette();
    static_model_bank_compiles_sbc_draws_and_material_seed_to_g4gx();
    model_projection_emits_reader_bound_geometry_and_texture_banks();
    dynamic_transform_program_projects_source_sbc_and_node_records();
    dynamic_transform_program_keeps_nodemix_terms_and_inverse_bind_matrices();
    dynamic_model_projection_keeps_sbc_draws_in_local_space();
    dynamic_model_projection_preserves_gx_straddle_per_sbc_draw();
    dynamic_model_projection_preserves_billboard_base_transform();
    dynamic_model_material_projection_preserves_ds_registers_and_sampler_state();
    dynamic_material_with_a_texture_matrix_also_carries_the_identity_srt_state();
    dynamic_model_geometry_bank_uses_g4gx_draw_records();
    dynamic_model_projection_emits_model_asset_descriptor_and_owned_banks();
    model_texture_pack_reads_embedded_tex0_from_bmd0();
    model_shape_source_view_preserves_display_list_without_gx_projection();
    evp_matrix_decoder_projects_position_and_normal_matrices();
    sbc_nodemix_blends_evpmatrices_into_the_destination_slot();
    static_g4gx_draw_scales_positions_and_uvs_and_keeps_vertex_state();
    static_draws_start_from_the_material_seed_or_the_previous_lists_final_state();
    terrain_conformer_splits_t_junction_and_leaves_matched_edges_alone();
    terrain_conformer_places_the_second_half_right_after_the_split_triangle();
    mdl0_directory_preserves_named_model_order_and_borrowed_ranges();
    mdl0_directory_rejects_missing_section_and_invalid_model_ranges();
    building_door_clip_roles_cover_master_clip_names();
    node_transform_table_covers_trs_pivot_and_maya_inverse_scale();
    static_billboard_base_transform_is_in_tiles();
    dynamic_model_projection_drops_clips_that_bind_nothing_in_the_model();
    pattern_variants_resolve_from_the_bound_pack_and_missing_is_an_error();
}
} // namespace portemon::runtime::tests
