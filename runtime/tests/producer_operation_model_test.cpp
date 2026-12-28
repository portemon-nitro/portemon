// Model operation decoding.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/battle/effect_detail.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <numbers>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {

namespace {

std::vector<std::byte> s1_lz11_literals(std::span<const std::byte> source) {
    std::vector<std::byte> bytes(4);
    bytes[0] = std::byte{0x11};
    const auto size = static_cast<std::uint32_t>(source.size());
    bytes[1] = static_cast<std::byte>(size & 0xffU);
    bytes[2] = static_cast<std::byte>((size >> 8U) & 0xffU);
    bytes[3] = static_cast<std::byte>((size >> 16U) & 0xffU);
    for (std::size_t offset = 0; offset < source.size();) {
        bytes.push_back(std::byte{0});
        const std::size_t count = std::min<std::size_t>(8, source.size() - offset);
        bytes.insert(bytes.end(), source.begin() + static_cast<std::ptrdiff_t>(offset),
                     source.begin() + static_cast<std::ptrdiff_t>(offset + count));
        offset += count;
    }
    return bytes;
}

std::vector<std::byte> s1_nsbca_identity_fixture() {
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

std::vector<std::byte> s1_mdl0_fixture(std::uint32_t model_offset = 48, bool include_mdl0 = true) {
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
    put_u32(bytes, section + 48 + 0x20, 0x1000);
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

std::vector<std::byte> s1_tex0_fixture() {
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

std::vector<std::byte> s1_nsbmd_with_embedded_texture_fixture() {
    const auto model = s1_mdl0_fixture();
    const auto textures = s1_tex0_fixture();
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

void s1_lz11_codec_tests() {
    // codec LZ11 strict decode: literal round-trip, header/truncation rejects.
    {
        const std::vector<std::byte> plain{std::byte{1}, std::byte{2}, std::byte{3}, std::byte{4},
                                           std::byte{5}};
        const auto encoded = s1_lz11_literals(plain);
        const auto decoded = codec::decode_lz11(encoded);
        PORTEMON_CHECK(decoded && decoded.value() == plain);
        PORTEMON_CHECK(!codec::decode_lz11(plain));
        std::vector<std::byte> truncated = encoded;
        truncated.pop_back();
        PORTEMON_CHECK(!codec::decode_lz11(truncated));
    }
}

void s1_dynamic_material_defaults_tests() {
    // Untextured dynamic materials keep clamp/no-flip defaults even
    // when their stored texture parameter word carries repeat/flip
    // bits (MaterialCompiler rule); textured materials honor the bits.
    {
        auto untextured = s1_mdl0_fixture();
        const std::size_t material_base = 20 + 48 + 168;
        untextured[material_base + 44 + 1] = std::byte{0};       // tex0 binding count
        put_u32(untextured, material_base + 126 + 20, 0xF0000U); // repeat+flip bits set
        const auto materials = producer::model::compile_dynamic_materials(untextured);
        PORTEMON_CHECK(materials && materials.value().size() == 1);
        if (materials && !materials.value().empty()) {
            PORTEMON_CHECK(!materials.value()[0].texture_name.has_value());
            PORTEMON_CHECK(materials.value()[0].wrap ==
                           (std::array<std::string, 2>{"clamp", "clamp"}));
            PORTEMON_CHECK(materials.value()[0].flip == (std::array<bool, 2>{false, false}));
        }
        const auto textured = producer::model::compile_dynamic_materials(s1_mdl0_fixture());
        PORTEMON_CHECK(textured && textured.value().size() == 1);
        if (textured && !textured.value().empty()) {
            PORTEMON_CHECK(textured.value()[0].texture_name.has_value());
            PORTEMON_CHECK(textured.value()[0].wrap ==
                           (std::array<std::string, 2>{"repeat", "repeat"}));
        }
    }
}

template <typename BaseOperation, typename ByteBuffer, typename ClipField, typename DescriptorClips,
          typename ExecuteModel>
void s1_model_clip_override_tests(const std::vector<std::byte>& clip_bytes,
                                  const BaseOperation& base_operation,
                                  const ByteBuffer& byte_buffer, const ClipField& clip_field,
                                  const DescriptorClips& descriptor_clips,
                                  const ExecuteModel& execute_model) {
    // Clip name override + source strip: compiled clip carries the
    // decoded name and no source record (oracle legend shape); the
    // default form stamps name=id and a nitro source record.
    {
        auto operation = base_operation();
        producer::G3dModelClip clip;
        clip.id = "test.clip";
        clip.semantic_name = "test.clip";
        clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        clip.member_id = 1U;
        clip.name = "decoded_name";
        clip.strip_source = true;
        operation.clips = {clip};
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G3dModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.empty());
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            if (clips != nullptr && clips->entries.size() == 1U) {
                const auto& compiled = clips->entries.front().value;
                const auto* name = clip_field(compiled, "name");
                PORTEMON_CHECK(name != nullptr &&
                               std::get<std::string>(name->value) == "decoded_name");
                PORTEMON_CHECK(clip_field(compiled, "source") == nullptr);
                const auto* semantic = clip_field(compiled, "semanticNames");
                PORTEMON_CHECK(semantic != nullptr &&
                               std::get_if<producer::LiteralValue::TableOwner>(&semantic->value) !=
                                   nullptr);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        producer::G3dModelClip plain_clip = clip;
        plain_clip.name.reset();
        plain_clip.strip_source = false;
        operation.clips = {plain_clip};
        auto plain = execute_model(operation);
        PORTEMON_CHECK(plain);
        if (plain) {
            const auto* result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            if (clips != nullptr && clips->entries.size() == 1U) {
                const auto& compiled = clips->entries.front().value;
                const auto* name = clip_field(compiled, "name");
                const auto* source = clip_field(compiled, "source");
                PORTEMON_CHECK(name != nullptr &&
                               std::get<std::string>(name->value) == "test.clip" &&
                               source != nullptr);
            }
        }
    }
}

template <typename BaseOperation, typename ByteBuffer, typename ExecuteModel>
void s1_model_compressed_sources_tests(const std::vector<std::byte>& clip_bytes,
                                       const std::vector<std::byte>& model_bytes,
                                       const BaseOperation& base_operation,
                                       const ByteBuffer& byte_buffer,
                                       const ExecuteModel& execute_model) {
    // Compressed whole-member sources decode to the identical
    // descriptor; raw bytes under the compressed flag fail cleanly.
    {
        auto operation = base_operation();
        producer::G3dModelClip clip;
        clip.id = "test.clip";
        clip.semantic_name = "test.clip";
        clip.source =
            producer::RasterSourceInput{byte_buffer(s1_lz11_literals(clip_bytes)), std::nullopt};
        clip.member_id = 1U;
        operation.clips = {clip};
        operation.model =
            producer::RasterSourceInput{byte_buffer(s1_lz11_literals(model_bytes)), std::nullopt};
        operation.compressed = true;
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        operation.compressed = false;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        operation.clips = {clip};
        auto plain = execute_model(operation);
        PORTEMON_CHECK(artifact && plain);
        if (artifact && plain) {
            const auto* compressed_result =
                std::get_if<producer::G3dModelResult>(&artifact.value().result);
            const auto* plain_result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            PORTEMON_CHECK(compressed_result != nullptr && plain_result != nullptr);
            if (compressed_result != nullptr && plain_result != nullptr) {
                const auto encoded_compressed =
                    codec::encode_lua_data(compressed_result->descriptor);
                const auto encoded_plain = codec::encode_lua_data(plain_result->descriptor);
                PORTEMON_CHECK(encoded_compressed && encoded_plain &&
                               encoded_compressed.value() == encoded_plain.value());
                PORTEMON_CHECK(compressed_result->geometry_paths == plain_result->geometry_paths &&
                               compressed_result->texture_paths == plain_result->texture_paths);
            }
        }
        operation.compressed = true;
        PORTEMON_CHECK(!execute_model(operation));
    }
}

template <typename BaseOperation, typename ByteBuffer, typename DescriptorClips,
          typename ExecuteModel>
void s1_model_drop_empty_tests(const std::vector<std::byte>& clip_bytes,
                               const std::vector<std::byte>& empty_clip_bytes,
                               const BaseOperation& base_operation, const ByteBuffer& byte_buffer,
                               const DescriptorClips& descriptor_clips,
                               const ExecuteModel& execute_model) {
    // dropEmpty: targetless clips are skipped and projected; the
    // default form compiles them with an empty dropped list.
    {
        auto operation = base_operation();
        producer::G3dModelClip empty_clip;
        empty_clip.id = "test.empty";
        empty_clip.semantic_name = "test.empty";
        empty_clip.source =
            producer::RasterSourceInput{byte_buffer(empty_clip_bytes), std::nullopt};
        empty_clip.member_id = 2U;
        empty_clip.name = "empty_name";
        empty_clip.drop_empty = true;
        producer::G3dModelClip bound_clip;
        bound_clip.id = "test.clip";
        bound_clip.semantic_name = "test.clip";
        bound_clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        bound_clip.member_id = 1U;
        bound_clip.drop_empty = true;
        operation.clips = {empty_clip, bound_clip};
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G3dModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.size() == 1U &&
                           result->dropped_clips.front().id == "test.empty" &&
                           result->dropped_clips.front().name == "empty_name");
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            producer::G3dModelResult tampered = *result;
            tampered.dropped_clips.front().name = "wrong";
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation}, producer::OperationResult{std::move(tampered)}));
        }
        operation.clips = {empty_clip};
        empty_clip.drop_empty = false;
        operation.clips.front() = empty_clip;
        auto plain = execute_model(operation);
        PORTEMON_CHECK(plain);
        if (plain) {
            const auto* result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.empty());
        }
    }
}

void s1_model_extension_operation_tests() {
    s1_lz11_codec_tests();
    s1_dynamic_material_defaults_tests();
    const auto byte_buffer = [](const std::vector<std::byte>& body) {
        return bytes(std::string_view(
            static_cast<const char*>(static_cast<const void*>(body.data())), body.size()));
    };
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    const auto clip_bytes = s1_nsbca_identity_fixture();
    auto empty_clip_bytes = clip_bytes;
    put_u16(empty_clip_bytes, 20U + 48U + 6U, 0U);
    const auto execute_model = [](const producer::G3dModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.model", ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto base_operation = [&]() {
        producer::G3dModelOperation operation;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        operation.key = "field-effect:test";
        operation.archive_alias = "fixture";
        operation.member_id = 0U;
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    const auto clip_field = [](const producer::LiteralValue& clip,
                               std::string_view name) -> const producer::LiteralValue* {
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&clip.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const auto& entry : (*table)->entries) {
            const auto* key = std::get_if<std::string>(&entry.key.value);
            if (key != nullptr && *key == name)
                return &entry.value;
        }
        return nullptr;
    };
    const auto descriptor_clips =
        [](const producer::LiteralValue& descriptor) -> const producer::LiteralValue::Table* {
        const auto* animations = literal_field(descriptor, "animations");
        if (animations == nullptr)
            return nullptr;
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&animations->value);
        return table != nullptr && *table ? table->get() : nullptr;
    };
    s1_model_clip_override_tests(clip_bytes, base_operation, byte_buffer, clip_field,
                                 descriptor_clips, execute_model);
    s1_model_compressed_sources_tests(clip_bytes, model_bytes, base_operation, byte_buffer,
                                      execute_model);
    s1_model_drop_empty_tests(clip_bytes, empty_clip_bytes, base_operation, byte_buffer,
                              descriptor_clips, execute_model);
}

std::vector<std::byte> s1_btx0_fixture() {
    const auto tex0 = s1_tex0_fixture();
    const std::size_t section_offset = 20;
    std::vector<std::byte> bytes(section_offset + tex0.size());
    put_magic(bytes, 0, "BTX0");
    put_u16(bytes, 4, 0xfeffU);
    put_u16(bytes, 6, 1);
    put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    put_u16(bytes, 12, 0x10);
    put_u16(bytes, 14, 1);
    put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    std::copy(tex0.begin(), tex0.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(section_offset));
    return bytes;
}

template <typename BasePatternOperation, typename ByteBuffer, typename ExecutePattern,
          typename PatternBytes>
void s2_pattern_embedded_form_tests(const std::vector<std::byte>& tall_pattern,
                                    const std::string& tall_sha1,
                                    const BasePatternOperation& base_pattern_operation,
                                    const ByteBuffer& byte_buffer,
                                    const ExecutePattern& execute_pattern,
                                    const PatternBytes& pattern_bytes) {
    // Embedded form: decoded rows, numFrame and clip identity land in the
    // compiled pattern clip (oracle compileDynamicEffect shape); the clip
    // source sha1 is computed natively from the pattern member bytes.
    {
        auto operation = base_pattern_operation();
        auto artifact = execute_pattern(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::PatternModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->clip_frame_count == 4U);
                const auto* animations = literal_field(result->descriptor, "animations");
                const auto* rows =
                    animations == nullptr
                        ? nullptr
                        : std::get_if<producer::LiteralValue::TableOwner>(&animations->value);
                PORTEMON_CHECK(rows != nullptr && *rows && (*rows)->entries.size() == 1U);
                if (rows != nullptr && *rows && (*rows)->entries.size() == 1U) {
                    const auto& clip = (*rows)->entries.front().value;
                    const auto* name = literal_field(clip, "name");
                    const auto* frames = literal_field(clip, "frameCount");
                    const auto* source = literal_field(clip, "source");
                    PORTEMON_CHECK(name != nullptr &&
                                   std::get<std::string>(name->value) == "field-effect-pattern" &&
                                   frames != nullptr && std::get<double>(frames->value) == 4.0 &&
                                   source != nullptr);
                    if (source != nullptr) {
                        const auto* sha1 = literal_field(*source, "sha1");
                        const auto* member = literal_field(*source, "memberId");
                        PORTEMON_CHECK(sha1 != nullptr &&
                                       std::get<std::string>(sha1->value) == tall_sha1 &&
                                       member != nullptr && std::get<double>(member->value) == 0.0);
                    }
                    const auto* compiled = literal_field(clip, "compiled");
                    const auto* targets =
                        compiled == nullptr ? nullptr : literal_field(*compiled, "targets");
                    const auto* target_rows =
                        targets == nullptr
                            ? nullptr
                            : std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
                    PORTEMON_CHECK(target_rows != nullptr && *target_rows &&
                                   (*target_rows)->entries.size() == 1U);
                    if (target_rows != nullptr && *target_rows &&
                        (*target_rows)->entries.size() == 1U) {
                        const auto* keys =
                            literal_field((*target_rows)->entries.front().value, "keys");
                        const auto* key_rows =
                            keys == nullptr
                                ? nullptr
                                : std::get_if<producer::LiteralValue::TableOwner>(&keys->value);
                        PORTEMON_CHECK(key_rows != nullptr && *key_rows &&
                                       (*key_rows)->entries.size() == 2U);
                        if (key_rows != nullptr && *key_rows && (*key_rows)->entries.size() == 2U) {
                            const auto* frame =
                                literal_field((*key_rows)->entries[1].value, "frame");
                            const auto* tex =
                                literal_field((*key_rows)->entries[1].value, "texIdx");
                            PORTEMON_CHECK(frame != nullptr &&
                                           std::get<double>(frame->value) == 3.0 &&
                                           tex != nullptr && std::get<double>(tex->value) == 0.0);
                        }
                    }
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        // Hold mode derives numFrame from the decoded last frame.
        operation.num_frame_mode = "hold";
        operation.hold_frame = 12U;
        operation.num_frame = 0U;
        auto held = execute_pattern(operation);
        PORTEMON_CHECK(held);
        if (held) {
            const auto* result = std::get_if<producer::PatternModelResult>(&held.value().result);
            PORTEMON_CHECK(result != nullptr && result->clip_frame_count == 13U);
        }
        operation.num_frame_mode = "fixed";
        operation.num_frame = 9U;
        PORTEMON_CHECK(!execute_pattern(operation));
        operation.num_frame = 4U;
        operation.pattern = producer::RasterSourceInput{
            byte_buffer(pattern_bytes({0U, 3U}, {5U, 0U}, {0U, 0U})), std::nullopt};
        PORTEMON_CHECK(!execute_pattern(operation));
        operation.pattern = producer::RasterSourceInput{byte_buffer(tall_pattern), std::nullopt};
        operation.material_index = 9U;
        PORTEMON_CHECK(!execute_pattern(operation));
    }
}

template <typename BasePatternOperation, typename ByteBuffer, typename ExecutePattern,
          typename PatternBytes>
void s2_pattern_reaction_form_tests(const std::vector<std::byte>& pack_bytes,
                                    const BasePatternOperation& base_pattern_operation,
                                    const ByteBuffer& byte_buffer,
                                    const ExecutePattern& execute_pattern,
                                    const PatternBytes& pattern_bytes) {
    // Reaction form: base+descriptor pattern members synthesize the
    // cumulative clip; frame count derives natively (1 + 2 = 3).
    {
        auto operation = base_pattern_operation();
        operation.key = "field-effect:follower-reaction-1";
        operation.clip_id = "follower_reaction_1:animation";
        operation.clip_name = "follower-reaction-pattern";
        operation.texture_pack = producer::RasterSourceInput{byte_buffer(pack_bytes), std::nullopt};
        operation.selector_pack =
            producer::RasterSourceInput{byte_buffer(pack_bytes), std::nullopt};
        operation.pattern = producer::RasterSourceInput{
            byte_buffer(pattern_bytes({0U, 2U}, {0U, 0U}, {0U, 0U})), std::nullopt};
        operation.base_pattern =
            producer::RasterSourceInput{byte_buffer(pattern_bytes({0U}, {0U}, {0U})), std::nullopt};
        operation.num_frame = 0U;
        auto artifact = execute_pattern(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::PatternModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->clip_frame_count == 3U);
            if (result != nullptr) {
                const auto* materials = literal_field(result->descriptor, "materials");
                const auto* material_rows =
                    materials == nullptr
                        ? nullptr
                        : std::get_if<producer::LiteralValue::TableOwner>(&materials->value);
                PORTEMON_CHECK(material_rows != nullptr && *material_rows &&
                               (*material_rows)->entries.size() == 1U);
                if (material_rows != nullptr && *material_rows &&
                    (*material_rows)->entries.size() == 1U) {
                    const auto* variants =
                        literal_field((*material_rows)->entries.front().value, "variants");
                    const auto* variant_rows =
                        variants == nullptr
                            ? nullptr
                            : std::get_if<producer::LiteralValue::TableOwner>(&variants->value);
                    PORTEMON_CHECK(variant_rows != nullptr && *variant_rows &&
                                   (*variant_rows)->entries.size() == 1U);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
    }
}

void s2_pattern_decode_tests() {
    // Decode: rom member sources required; frame-mode scalars strict.
    {
        const auto checked_number = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto narc_member = [&](const char* path, std::uint32_t member_id) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("narc_member"));
            fields.push_back(InputValue::string(path));
            fields.push_back(checked_number(static_cast<double>(member_id)));
            return table({std::string("kind"), std::string("path"), std::string("memberId")},
                         std::move(fields));
        };
        std::vector<InputValue> source_fields;
        source_fields.push_back(narc_member("fixture.narc", 0U));
        source_fields.push_back(narc_member("fixture.narc", 7U));
        auto sources =
            table({std::string("model"), std::string("pattern")}, std::move(source_fields));
        const auto make_parameters = [&](bool hold_mode) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("field-effect:tall-grass"));
            fields.push_back(InputValue::string("fixture"));
            fields.push_back(checked_number(0.0));
            fields.push_back(InputValue::string(hold_mode ? "hold" : "fixed"));
            if (hold_mode) {
                fields.push_back(checked_number(12.0));
            } else {
                fields.push_back(checked_number(4.0));
            }
            fields.push_back(InputValue::string("tall-grass:animation"));
            fields.push_back(InputValue::string("field-effect-pattern"));
            fields.push_back(InputValue::string("field-effect"));
            fields.push_back(InputValue::string("FIELD_EFFECT_PATTERN"));
            fields.push_back(InputValue::string("fixture"));
            return table({std::string("key"), std::string("archiveAlias"), std::string("memberId"),
                          std::string("numFrameMode"),
                          std::string(hold_mode ? "holdFrame" : "numFrame"), std::string("clipId"),
                          std::string("clipName"), std::string("clipSourceType"),
                          std::string("clipSourceFormat"), std::string("clipSourceArchive")},
                         std::move(fields));
        };
        const auto bank_output = [](const char* directory, const char* suffix) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("key"));
            fields.push_back(InputValue::string(directory));
            fields.push_back(InputValue::string(suffix));
            return table({std::string("kind"), std::string("directory"), std::string("suffix")},
                         std::move(fields));
        };
        std::vector<InputValue> output_fields;
        output_fields.push_back(bank_output("assets/generated/field/effects/geometry/", ".g4gx"));
        output_fields.push_back(bank_output("assets/generated/field/effects/textures/", ".g4tx"));
        auto outputs = table({std::string("geometryBanks"), std::string("textureBanks")},
                             std::move(output_fields));
        auto decoded = producer::decode_operation("nitro.g3d.pattern_model", sources,
                                                  make_parameters(false), outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::PatternModelOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->num_frame == 4U &&
                           operation->num_frame_mode == "fixed" && !operation->base_pattern &&
                           !operation->texture_pack && !operation->selector_pack);
        }
        auto held = producer::decode_operation("nitro.g3d.pattern_model", sources,
                                               make_parameters(true), outputs);
        PORTEMON_CHECK(held);
        if (held) {
            const auto* operation = std::get_if<producer::PatternModelOperation>(&held.value());
            PORTEMON_CHECK(operation != nullptr && operation->hold_frame == 12U &&
                           operation->num_frame_mode == "hold");
        }
        // Fixed mode without numFrame rejects at decode.
        {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("field-effect:tall-grass"));
            fields.push_back(InputValue::string("fixture"));
            fields.push_back(checked_number(0.0));
            fields.push_back(InputValue::string("tall-grass:animation"));
            fields.push_back(InputValue::string("field-effect-pattern"));
            fields.push_back(InputValue::string("field-effect"));
            fields.push_back(InputValue::string("FIELD_EFFECT_PATTERN"));
            fields.push_back(InputValue::string("fixture"));
            auto parameters = table(
                {std::string("key"), std::string("archiveAlias"), std::string("memberId"),
                 std::string("clipId"), std::string("clipName"), std::string("clipSourceType"),
                 std::string("clipSourceFormat"), std::string("clipSourceArchive")},
                std::move(fields));
            PORTEMON_CHECK(!producer::decode_operation("nitro.g3d.pattern_model", sources,
                                                       parameters, outputs));
        }
    }
}

void s2_pattern_model_operation_tests() {
    const auto byte_buffer = [](const std::vector<std::byte>& body) {
        return bytes(std::string_view(
            static_cast<const char*>(static_cast<const void*>(body.data())), body.size()));
    };
    const auto pattern_bytes = [](const std::vector<std::uint16_t>& frames,
                                  const std::vector<std::uint8_t>& tex,
                                  const std::vector<std::uint8_t>& pal) {
        std::vector<std::byte> body(4U + frames.size() * 2U + tex.size() + pal.size());
        const auto put16 = [&body](std::size_t offset, std::uint16_t value) {
            body[offset] = static_cast<std::byte>(value & 0xffU);
            body[offset + 1U] = static_cast<std::byte>(value >> 8U);
        };
        const auto put32 = [&body](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4; ++index)
                body[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
        };
        put32(0, static_cast<std::uint32_t>(frames.size()));
        for (std::size_t index = 0; index < frames.size(); ++index)
            put16(4U + index * 2U, frames[index]);
        for (std::size_t index = 0; index < tex.size(); ++index) {
            body[4U + frames.size() * 2U + index] = static_cast<std::byte>(tex[index]);
            body[4U + frames.size() * 2U + tex.size() + index] = static_cast<std::byte>(pal[index]);
        }
        return body;
    };
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    const auto pack_bytes = s1_btx0_fixture();
    const auto tall_pattern = pattern_bytes({0U, 3U}, {0U, 0U}, {0U, 0U});
    const std::string tall_sha1 = codec::sha1_hex(
        std::as_bytes(std::span<const std::byte>(tall_pattern.data(), tall_pattern.size())));
    const auto execute_pattern = [](const producer::PatternModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.pattern", ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto base_pattern_operation = [&]() {
        producer::PatternModelOperation operation;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        operation.pattern = producer::RasterSourceInput{byte_buffer(tall_pattern), std::nullopt};
        operation.key = "field-effect:tall-grass";
        operation.archive_alias = "fixture";
        operation.member_id = 0U;
        operation.num_frame_mode = "fixed";
        operation.num_frame = 4U;
        operation.material_index = 0U;
        operation.clip_id = "tall-grass:animation";
        operation.clip_name = "field-effect-pattern";
        operation.clip_source_type = "field-effect";
        operation.clip_source_format = "FIELD_EFFECT_PATTERN";
        operation.clip_source_archive = "fixture";
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    s2_pattern_embedded_form_tests(tall_pattern, tall_sha1, base_pattern_operation, byte_buffer,
                                   execute_pattern, pattern_bytes);
    s2_pattern_reaction_form_tests(pack_bytes, base_pattern_operation, byte_buffer, execute_pattern,
                                   pattern_bytes);
    s2_pattern_decode_tests();
}

template <typename BaseBuildingOperation, typename ExecuteBuilding>
void s2_building_model_exec_tests(const BaseBuildingOperation& base_building_operation,
                                  const ExecuteBuilding& execute_building) {
    {
        auto operation = base_building_operation();
        operation.selections = {producer::BuildingModelSelection{
                                    17U, true, std::string{"field-effect:test_prop"}, false},
                                producer::BuildingModelSelection{18U, false, std::nullopt, false}};
        auto artifact = execute_building(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::BuildingModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->selections.size() == 2U);
            if (result != nullptr && result->selections.size() == 2U) {
                const auto& prop = result->selections[0];
                const auto* prop_key = literal_field(prop.descriptor, "key");
                PORTEMON_CHECK(prop.identity_key.starts_with("indoor:17:") && prop_key != nullptr &&
                               std::get<std::string>(prop_key->value) == "field-effect:test_prop" &&
                               prop.placement_indices == std::vector<std::int64_t>{0} &&
                               prop.clip_frame_counts.empty());
                const auto& dynamic = result->selections[1];
                const auto* dynamic_key = literal_field(dynamic.descriptor, "key");
                PORTEMON_CHECK(dynamic_key != nullptr &&
                               std::get<std::string>(dynamic_key->value) == dynamic.identity_key &&
                               dynamic.identity_key.starts_with("indoor:18:") &&
                               dynamic.placement_indices.empty());
                PORTEMON_CHECK(dynamic.clip_frame_counts.size() == 1U &&
                               dynamic.clip_frame_counts.front().name == "field_clip" &&
                               dynamic.clip_frame_counts.front().frame_count == 7U);
                PORTEMON_CHECK(result->texture_pack_member_id == 0U);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            std::vector<std::string> paths;
            for (const auto& output : artifact.value().outputs)
                paths.push_back(output.path);
            PORTEMON_CHECK(
                producer::validate_operation_result_paths(artifact.value().result, paths));
        }
        operation.selections = {producer::BuildingModelSelection{19U, false, std::nullopt, true}};
        PORTEMON_CHECK(!execute_building(operation));
    }
}

void s2_building_decode_rejects_tests() {
    // Decode strictness: duplicate members and empty selections reject.
    {
        const auto checked_number = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto rom_source = [](const char* path) {
            std::vector<InputValue> values;
            values.push_back(InputValue::string("rom_file"));
            values.push_back(InputValue::string(path));
            return table({std::string("kind"), std::string("path")}, std::move(values));
        };
        std::vector<InputKey> source_keys;
        std::vector<InputValue> source_values;
        for (const char* role : {"mapMatrices", "areaData", "landData", "areaBuildConfig",
                                 "buildingTextures", "interiorBuildModels", "interiorBuildAnimList",
                                 "exteriorBuildModels", "exteriorBuildAnimList", "buildAnim"}) {
            source_keys.push_back(InputKey{std::string(role)});
            source_values.push_back(rom_source("fixture.bin"));
        }
        auto sources = table(std::move(source_keys), std::move(source_values));
        const auto selection_table = [&](std::uint32_t member_id) {
            std::vector<InputValue> fields;
            fields.push_back(checked_number(static_cast<double>(member_id)));
            fields.push_back(InputValue::boolean(false));
            return table({std::string("modelMemberId"), std::string("placed")}, std::move(fields));
        };
        const auto make_parameters = [&](std::vector<InputValue> selections) {
            std::vector<InputValue> record_fields;
            record_fields.push_back(checked_number(7.0));
            record_fields.push_back(InputValue::string("MAP_FIXTURE"));
            record_fields.push_back(InputValue::string("m7"));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(InputValue::string("fixture"));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(InputValue::string("none"));
            auto record = table({std::string("id"), std::string("symbol"), std::string("mapCode"),
                                 std::string("matrixMemberId"), std::string("areaDataMemberId"),
                                 std::string("mapSection"), std::string("mapSectionNativeId"),
                                 std::string("followMode")},
                                std::move(record_fields));
            std::vector<InputKey> selection_keys;
            selection_keys.reserve(selections.size());
            for (std::size_t index = 0; index < selections.size(); ++index)
                selection_keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            auto selections_value = table(std::move(selection_keys), std::move(selections));
            std::vector<InputValue> fields;
            fields.push_back(std::move(record));
            fields.push_back(std::move(selections_value));
            return table({std::string("mapRecord"), std::string("selections")}, std::move(fields));
        };
        const auto bank_output = [](const char* directory, const char* suffix) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("key"));
            fields.push_back(InputValue::string(directory));
            fields.push_back(InputValue::string(suffix));
            return table({std::string("kind"), std::string("directory"), std::string("suffix")},
                         std::move(fields));
        };
        std::vector<InputValue> output_fields;
        output_fields.push_back(bank_output("assets/generated/field/effects/geometry/", ".g4gx"));
        output_fields.push_back(bank_output("assets/generated/field/effects/textures/", ".g4tx"));
        auto outputs = table({std::string("geometryBanks"), std::string("textureBanks")},
                             std::move(output_fields));
        std::vector<InputValue> good;
        good.push_back(selection_table(17U));
        auto decoded = producer::decode_operation("hgss.building_model", sources,
                                                  make_parameters(std::move(good)), outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::BuildingModelOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 1U &&
                           operation->map_record.id == 7U);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{*operation})));
        }
        std::vector<InputValue> duplicate;
        duplicate.push_back(selection_table(17U));
        duplicate.push_back(selection_table(17U));
        PORTEMON_CHECK(!producer::decode_operation("hgss.building_model", sources,
                                                   make_parameters(std::move(duplicate)), outputs));
        PORTEMON_CHECK(!producer::decode_operation("hgss.building_model", sources,
                                                   make_parameters({}), outputs));
    }
}

std::vector<std::byte> s2_building_make_narc(const std::vector<std::vector<std::byte>>& members) {
    std::size_t data_size = 0;
    for (const auto& member : members)
        data_size += member.size();
    const std::size_t btaf_size = 12U + members.size() * 8U;
    const std::size_t gmif_offset = 16U + btaf_size;
    std::vector<std::byte> narc(gmif_offset + 8U + data_size);
    const auto put_magic = [&](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            narc[offset + index] = static_cast<std::byte>(value[index]);
    };
    put_magic(0, "NARC");
    put_u16(narc, 4, 0xfffeU);
    put_u16(narc, 6, 0x0100U);
    put_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
    put_u16(narc, 12, 16);
    put_u16(narc, 14, 2);
    put_magic(16, "BTAF");
    put_u32(narc, 20, static_cast<std::uint32_t>(btaf_size));
    put_u16(narc, 24, static_cast<std::uint16_t>(members.size()));
    std::uint32_t member_offset = 0;
    for (std::size_t index = 0; index < members.size(); ++index) {
        put_u32(narc, 28 + index * 8, member_offset);
        member_offset += static_cast<std::uint32_t>(members[index].size());
        put_u32(narc, 32 + index * 8, member_offset);
    }
    put_magic(gmif_offset, "GMIF");
    put_u32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + member_offset));
    std::size_t data_offset = gmif_offset + 8U;
    for (const auto& member : members) {
        std::copy(member.begin(), member.end(),
                  narc.begin() + static_cast<std::ptrdiff_t>(data_offset));
        data_offset += member.size();
    }
    return narc;
}

struct S2BuildingFixture {
    Result<rom::VerifiedCartridge> verified;
};

std::optional<S2BuildingFixture> s2_building_fixture() {
    const auto filler =
        std::vector<std::byte>{std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}};
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    std::vector<std::vector<std::byte>> models(20, filler);
    models[17] = model_bytes;
    models[18] = model_bytes;
    models[19] = model_bytes;
    std::vector<std::byte> static_list(0x18U);
    put_u16(static_list, 0, 0xffffU);
    std::vector<std::byte> dynamic_list(0x18U);
    put_u16(dynamic_list, 0, 1U);
    put_u32(dynamic_list, 8, 0U);
    put_u32(dynamic_list, 12, 0xffffffffU);
    std::vector<std::vector<std::byte>> anim_lists(20, filler);
    anim_lists[17] = static_list;
    anim_lists[18] = dynamic_list;
    anim_lists[19] = static_list;
    std::vector<std::byte> land(16U + 4U + 3U + 0x800U + 0x30U + 16U + 4U);
    put_u32(land, 0, 0x800U);
    put_u32(land, 4, 0x30U);
    put_u32(land, 8, 16U);
    put_u32(land, 12, 4U);
    put_u16(land, 16, 0x1234U);
    put_u16(land, 18, 3U);
    land[23] = std::byte{6};
    land[24] = std::byte{0x84};
    const std::size_t building_offset = 23U + 0x800U;
    put_u32(land, building_offset, 17U);
    put_u16(land, building_offset + 4U, 0x8000U);
    put_u16(land, building_offset + 6U, 0xfffeU);
    put_u16(land, building_offset + 8U, 0x4000U);
    put_u16(land, building_offset + 10U, 3U);
    put_u16(land, building_offset + 12U, 0xc000U);
    put_u16(land, building_offset + 14U, 0U);
    put_u32(land, building_offset + 16U, 0x00004000U);
    put_u32(land, building_offset + 20U, 0x00008000U);
    put_u32(land, building_offset + 24U, 0x0000c000U);
    put_u32(land, building_offset + 28U, 0x00001000U);
    put_u32(land, building_offset + 32U, 0xfffff800U);
    put_u32(land, building_offset + 36U, 0x00000800U);
    const std::size_t land_model_offset = building_offset + 0x30U;
    land[land_model_offset] = std::byte{'B'};
    land[land_model_offset + 1U] = std::byte{'M'};
    land[land_model_offset + 2U] = std::byte{'D'};
    land[land_model_offset + 3U] = std::byte{'0'};
    const std::size_t land_bdhc_offset = land_model_offset + 16U;
    land[land_bdhc_offset] = std::byte{'B'};
    land[land_bdhc_offset + 1U] = std::byte{'D'};
    land[land_bdhc_offset + 2U] = std::byte{'H'};
    land[land_bdhc_offset + 3U] = std::byte{'C'};
    const std::vector<std::pair<std::string, std::vector<std::byte>>> files{
        {"mat.bin", s2_building_make_narc(
                        {{std::byte{1}, std::byte{1}, std::byte{1}, std::byte{0}, std::byte{0},
                          std::byte{7}, std::byte{0}, std::byte{0}, std::byte{0}}})},
        {"area.bin",
         s2_building_make_narc({{std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0},
                                 std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}}})},
        {"land.bin", s2_building_make_narc({land})},
        {"cfg.bin", s2_building_make_narc({{std::byte{2}, std::byte{0}, std::byte{17}, std::byte{0},
                                            std::byte{18}, std::byte{0}}})},
        {"tex.bin", s2_building_make_narc({s1_btx0_fixture()})},
        {"imod.bin", s2_building_make_narc(models)},
        {"ianim.bin", s2_building_make_narc(anim_lists)},
        {"emod.bin", s2_building_make_narc({filler})},
        {"eanim.bin", s2_building_make_narc({filler})},
        {"banim.bin", s2_building_make_narc({s1_nsbca_identity_fixture()})},
    };
    constexpr std::size_t fnt_offset = 0x200;
    constexpr std::size_t fat_offset = 0x300;
    std::size_t data_offset = 0x400;
    std::size_t fnt_size = 8;
    for (const auto& [name, content] : files)
        fnt_size += 1U + name.size();
    fnt_size += 1U;
    std::size_t rom_size = data_offset;
    for (const auto& [name, content] : files)
        rom_size += content.size();
    std::vector<std::byte> rom(rom_size);
    for (std::size_t index = 0; index < 4; ++index)
        rom[0x0c + index] = static_cast<std::byte>("HNIJ"[index]);
    put_u32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
    put_u32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
    put_u32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
    put_u32(rom, 0x4c, static_cast<std::uint32_t>(files.size() * 8U));
    put_u32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
    put_u32(rom, fnt_offset, 8U);
    put_u16(rom, fnt_offset + 4U, 0U);
    put_u16(rom, fnt_offset + 6U, 1U);
    std::size_t cursor = fnt_offset + 8U;
    std::size_t data_cursor = data_offset;
    for (std::size_t index = 0; index < files.size(); ++index) {
        const auto& [name, content] = files[index];
        rom[cursor++] = static_cast<std::byte>(name.size());
        for (const char character : name)
            rom[cursor++] = static_cast<std::byte>(character);
        put_u32(rom, fat_offset + index * 8U, static_cast<std::uint32_t>(data_cursor));
        data_cursor += content.size();
        put_u32(rom, fat_offset + index * 8U + 4U, static_cast<std::uint32_t>(data_cursor));
        std::copy(content.begin(), content.end(),
                  rom.begin() + static_cast<std::ptrdiff_t>(data_offset));
        data_offset += content.size();
    }
    rom[cursor] = std::byte{0};
    auto source_buffer = storage::BufferBuilder::create(rom.size());
    PORTEMON_CHECK(source_buffer);
    if (!source_buffer)
        return std::nullopt;
    PORTEMON_CHECK(source_buffer.value().append(std::as_bytes(std::span(rom))));
    auto sealed_source = std::move(source_buffer).value().seal();
    PORTEMON_CHECK(sealed_source);
    if (!sealed_source)
        return std::nullopt;
    const std::string rom_sha1 = codec::sha1_hex(sealed_source.value()->bytes());
    const rom::CartridgeVersion version{"building-fixture", rom_sha1,  "HNIJ",
                                        rom.size(),         "Fixture", "Building fixture"};
    auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version}, version.id,
                                          "building-fixture.nds");
    PORTEMON_CHECK(verified);
    if (!verified)
        return std::nullopt;
    return S2BuildingFixture{std::move(verified)};
}

void s2_building_model_operation_tests() {
    auto fixture = s2_building_fixture();
    if (!fixture)
        return;
    auto& verified = fixture->verified;
    const auto execute_building = [&](const producer::BuildingModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.building", ""}, {},
                                           verified.value().source, {}, nullptr, {}, {}, "");
    };
    const auto base_building_operation = [&]() {
        producer::BuildingModelOperation operation;
        operation.source_paths = {"mat.bin",  "area.bin",  "land.bin", "cfg.bin",   "tex.bin",
                                  "imod.bin", "ianim.bin", "emod.bin", "eanim.bin", "banim.bin"};
        operation.map_record =
            producer::SourceMapRecord{7U, "MAP_FIXTURE", "m7", 0U, 0U, "fixture", 0U, "none"};
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    s2_building_model_exec_tests(base_building_operation, execute_building);
    s2_building_decode_rejects_tests();
}

void building_model_key_matches_map_identity_for_static_descriptors() {
    const auto descriptor = literal_table(
        {{producer::LiteralKey{std::string("schema")},
          producer::LiteralValue{std::string("g4-model-v7")}},
         {producer::LiteralKey{std::string("key")},
          producer::LiteralValue{std::string("field-effect:temporary")}},
         {producer::LiteralKey{std::string("memberId")}, producer::LiteralValue{37.0}},
         {producer::LiteralKey{std::string("kind")}, producer::LiteralValue{std::string("static")}},
         {producer::LiteralKey{std::string("batches")}, literal_table({})},
         {producer::LiteralKey{std::string("materials")}, literal_table({})}});
    const auto key = producer::model::building_model_key("indoor", 37, descriptor);
    PORTEMON_CHECK(key);
    if (!key)
        return;
    const auto identity = literal_table(
        {{producer::LiteralKey{std::string("schema")},
          producer::LiteralValue{std::string("g4-model-v7")}},
         {producer::LiteralKey{std::string("memberId")}, producer::LiteralValue{37.0}},
         {producer::LiteralKey{std::string("kind")}, producer::LiteralValue{std::string("static")}},
         {producer::LiteralKey{std::string("batches")}, literal_table({})},
         {producer::LiteralKey{std::string("materials")}, literal_table({})}});
    auto encoded = codec::encode_lua_data(identity);
    PORTEMON_CHECK(encoded);
    if (encoded) {
        const auto bytes = std::as_bytes(std::span(encoded.value().data(), encoded.value().size()));
        const std::string expected = "indoor:37:" + codec::sha1_hex(bytes).substr(0, 12);
        PORTEMON_CHECK(key.value() == expected);
        const auto key_without_descriptor_key =
            producer::model::building_model_key("indoor", 37, identity);
        PORTEMON_CHECK(key_without_descriptor_key &&
                       key_without_descriptor_key.value() == key.value());
    }
    PORTEMON_CHECK(!producer::model::building_model_key("indoor", 65536, descriptor));
}

void building_animation_list_preserves_header_and_resource_order() {
    std::array<std::byte, 0x18> bytes{};
    bytes[0] = std::byte{1};
    bytes[1] = std::byte{8};
    bytes[2] = std::byte{2};
    bytes[3] = std::byte{3};
    bytes[4] = std::byte{4};
    const auto u32le = [&bytes](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    u32le(8, 13);
    u32le(12, 0);
    u32le(16, 0xffffffffU);
    u32le(20, 99);
    auto decoded = producer::model::decode_build_model_animation_list(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        const std::vector<std::uint32_t> expected_ids{13, 0};
        PORTEMON_CHECK(decoded.value().resource_ids == expected_ids);
        PORTEMON_CHECK(decoded.value().registration == 1);
        PORTEMON_CHECK(decoded.value().policy == 8);
        PORTEMON_CHECK(decoded.value().control == 2);
        PORTEMON_CHECK(decoded.value().area_gate == 3);
        PORTEMON_CHECK(decoded.value().door_sound_type == 4);
        PORTEMON_CHECK(decoded.value().banded);
    }
    bytes[0] = std::byte{0xff};
    bytes[1] = std::byte{0xff};
    decoded = producer::model::decode_build_model_animation_list(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded)
        PORTEMON_CHECK(decoded.value().resource_ids.empty());
    PORTEMON_CHECK(!producer::model::decode_build_model_animation_list(
        std::span<const std::byte>(bytes).first(0x17)));
}

using producer::InputKey;
using producer::InputValue;

void building_transform_places_scale_on_the_diagonal() {
    const auto transform = producer::map::building_transform(producer::map::BuildingPlacement{
        0, 17, {8.5, 1.03125, -5.0}, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0}});
    const std::array<double, 16> expected{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 8.5, 1.03125, -5, 1};
    PORTEMON_CHECK(transform == expected);
    const auto scaled = producer::map::building_transform(
        producer::map::BuildingPlacement{0, 17, {0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, {2.0, 3.0, 4.0}});
    PORTEMON_CHECK(scaled[0] == 2.0 && scaled[5] == 3.0 && scaled[10] == 4.0);
    PORTEMON_CHECK(scaled[1] == 0.0 && scaled[2] == 0.0 && scaled[4] == 0.0 && scaled[8] == 0.0);
}

void texture_swap_pack_uses_base_palette_range_shifted_by_replacement() {
    nitro::g3d::TexturePack replacement{};
    replacement.texture_data_offset = 0;
    replacement.compressed_texture_data_offset = 0;
    replacement.compressed_palette_index_offset = 0;
    replacement.palette_data_offset = 2844;
    replacement.palette_data_end = 2860;
    const std::vector<std::byte> replacement_source(100, std::byte{1});
    replacement.source = replacement_source;
    nitro::g3d::TexturePack base{};
    base.texture_data_offset = 0;
    base.compressed_texture_data_offset = 0;
    base.compressed_palette_index_offset = 0;
    base.palette_data_offset = 35552;
    base.palette_data_end = 37072;
    const std::vector<std::byte> base_source(50, std::byte{2});
    base.source = base_source;
    const nitro::g3d::PaletteRecord base_palette{0, "pal0", 35552, 0, 35552};
    auto swap =
        producer::operation_detail::synthetic_texture_swap_pack(replacement, base, base_palette);
    PORTEMON_CHECK(swap.pack.palette_data_offset == 35552U + 100U);
    PORTEMON_CHECK(swap.pack.palette_data_end == 37072U + 100U);
    PORTEMON_CHECK(swap.pack.palettes.size() == 1U);
    if (swap.pack.palettes.size() == 1U)
        PORTEMON_CHECK(swap.pack.palettes[0].data_absolute == 35552U + 100U);
    PORTEMON_CHECK(swap.source_bytes.size() == 150U);
}

void field_cell_building_instances_follow_placement_order_and_mark_terminals() {
    const std::array<producer::map::BuildingPlacement, 3> placements{{
        {0, 58, {1, 0, 2}, {0, 0, 0}, {1, 1, 1}},
        {1, 33, {3, 0, 4}, {0, 0, 0}, {1, 1, 1}},
        {2, 12, {5, 0, 6}, {0, 0, 0}, {1, 1, 1}},
    }};
    // Member 33 is not loaded by the area, so its placement draws the dummy box (member 0).
    const std::map<std::uint32_t, std::string> keys{{0, "k0"}, {12, "k12"}, {58, "k58"}};
    const std::array<std::uint32_t, 2> loaded{12, 58};
    const std::array<std::uint32_t, 1> terminals{33};
    const auto instances = producer::operation_detail::field_cell_building_instances(
        placements, loaded, keys, terminals);
    PORTEMON_CHECK(instances.size() == 3U);
    if (instances.size() == 3U) {
        PORTEMON_CHECK(instances[0].placement_index == 0U && instances[0].model_key == "k58");
        PORTEMON_CHECK(instances[1].placement_index == 1U && instances[1].model_key == "k0");
        PORTEMON_CHECK(instances[2].placement_index == 2U && instances[2].model_key == "k12");
        PORTEMON_CHECK(!instances[0].semantic_role);
        PORTEMON_CHECK(instances[1].semantic_role == std::optional<std::string>("pc_terminal"));
        PORTEMON_CHECK(!instances[2].semantic_role);
        PORTEMON_CHECK(instances[1].transform.size() == 16U && instances[1].transform[12] == 3.0 &&
                       instances[1].transform[14] == 4.0);
    }
}

void indoor_scenes_gather_the_buildings_of_the_maps_other_cells() {
    namespace detail = producer::operation_detail;
    const auto building = [](std::uint32_t index, std::string key, double x) {
        std::vector<double> transform(16U, 0.0);
        transform[0] = 2.0;
        transform[12] = x;
        transform[13] = 1.0;
        transform[14] = 5.0;
        transform[15] = 1.0;
        return producer::FieldCellBuildingInstance{index, std::move(key), std::move(transform),
                                                   std::nullopt};
    };
    const std::vector<producer::FieldCellBuildingInstance> central{building(0, "hall", 3.0),
                                                                   building(1, "lamp", 4.0)};
    std::vector<producer::FieldCellBuildingInstance> second{building(0, "candle", 6.0)};
    second[0].semantic_role = "pc_terminal";
    const std::vector<producer::FieldCellBuildingInstance> foreign{building(0, "tree", 1.0)};
    const std::vector<detail::SceneCellBuildings> cells{
        {80U, central, {}}, {81U, foreign, {32.0, 0.0, 0.0}}, {80U, second, {0.0, -0.5, 32.0}}};

    const auto scene = detail::map_scene_buildings(80U, false, cells);
    PORTEMON_CHECK(scene.size() == 3U);
    if (scene.size() == 3U) {
        PORTEMON_CHECK(scene[0] == central[0] && scene[1] == central[1]);
        PORTEMON_CHECK(scene[2].placement_index == 2U && scene[2].model_key == "candle");
        PORTEMON_CHECK(scene[2].semantic_role == std::optional<std::string>("pc_terminal"));
        PORTEMON_CHECK(scene[2].transform[0] == 2.0 && scene[2].transform[12] == 6.0 &&
                       scene[2].transform[13] == 0.5 && scene[2].transform[14] == 37.0 &&
                       scene[2].transform[15] == 1.0);
    }
    // Outdoor cells are streamed with their own buildings.
    PORTEMON_CHECK(detail::map_scene_buildings(80U, true, cells) == central);
}

void map_edge_colors_are_keyed_from_zero_by_the_light_pattern() {
    const auto colors = [](std::uint32_t light_type_raw) {
        std::vector<std::pair<std::int64_t, double>> out;
        const producer::LiteralValue table =
            producer::operation_detail::map_edge_colors(light_type_raw);
        const auto* owner = std::get_if<producer::LiteralValue::TableOwner>(&table.value);
        PORTEMON_CHECK(owner != nullptr && *owner);
        if (owner == nullptr || !*owner)
            return out;
        for (const producer::LiteralEntry& entry : (*owner)->entries) {
            const auto* key = std::get_if<std::int64_t>(&entry.key.value);
            const auto* number = std::get_if<double>(&entry.value.value);
            PORTEMON_CHECK(key != nullptr && number != nullptr);
            if (key != nullptr && number != nullptr)
                out.emplace_back(*key, *number);
        }
        return out;
    };
    const auto first = colors(0);
    const auto second = colors(3);
    PORTEMON_CHECK(first.size() == 8U && second.size() == 8U);
    if (first.size() == 8U && second.size() == 8U) {
        for (std::int64_t index = 0; index < 8; ++index) {
            PORTEMON_CHECK(first[static_cast<std::size_t>(index)].first == index);
            PORTEMON_CHECK(first[static_cast<std::size_t>(index)].second ==
                           (index == 0 ? 0.0 : 4228.0));
            PORTEMON_CHECK(second[static_cast<std::size_t>(index)].first == index);
            PORTEMON_CHECK(second[static_cast<std::size_t>(index)].second == 4228.0);
        }
    }
}

void pattern_animation_compiles_to_runtime_clip_shape() {
    const nitro::g3d::PatternAnimation animation{
        "ev_effect", 12, {"tex0"}, {"pal0"}, {{0, "mat0", 0x1000, {{0, 0, 0xff}, {4, 0, 0}}}}};
    const producer::model::AnimationClipSource source{"field-effect", "FIELD_EFFECT_PATTERN",
                                                      "field-effects", 17, std::string(40, 'a')};
    const std::array<std::string, 1> semantic_names{"effect.ev_effect"};
    const producer::LiteralValue clip = producer::model::compile_pattern_clip(
        animation, "effect.ev_effect", source, semantic_names);
    const auto* id = literal_field(clip, "id");
    const auto* kind = literal_field(clip, "kind");
    const auto* compiled = literal_field(clip, "compiled");
    const auto* semantics = literal_field(clip, "semanticNames");
    const auto* clip_source = literal_field(clip, "source");
    PORTEMON_CHECK(id != nullptr && std::get<std::string>(id->value) == "effect.ev_effect");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "pattern");
    PORTEMON_CHECK(compiled != nullptr);
    PORTEMON_CHECK(semantics != nullptr);
    PORTEMON_CHECK(clip_source != nullptr);
    if (clip_source != nullptr) {
        const auto* format = literal_field(*clip_source, "format");
        PORTEMON_CHECK(format != nullptr &&
                       std::get<std::string>(format->value) == "FIELD_EFFECT_PATTERN");
    }
    if (compiled == nullptr)
        return;
    const auto* texture_names = literal_field(*compiled, "textureNames");
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(texture_names != nullptr);
    PORTEMON_CHECK(targets != nullptr);
    if (targets != nullptr) {
        const auto* target_table = std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
        PORTEMON_CHECK(target_table != nullptr && *target_table &&
                       (*target_table)->entries.size() == 1);
        if (target_table != nullptr && *target_table && (*target_table)->entries.size() == 1) {
            const auto* name = literal_field((*target_table)->entries.front().value, "name");
            PORTEMON_CHECK(name != nullptr && std::get<std::string>(name->value) == "mat0");
        }
    }
}

void srt_animation_compiles_to_runtime_clip_shape() {
    const nitro::g3d::SrtAnimation animation{
        "terrain_srt",
        2,
        {{0, "terrain_tex", std::uint32_t{0}, nitro::g3d::SrtCurve{1, 2, "fx16", {-1, 1}},
          std::uint32_t{0x1000}, std::uint32_t{0x1000}, std::uint32_t{0x1000}}}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBTA", "field-effects", 29,
                                                      std::string(40, 'b')};
    const auto projected = producer::model::compile_srt_clip(animation, "terrain.texture", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(targets != nullptr);
    if (targets == nullptr)
        return;
    const auto* target_array = std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
    PORTEMON_CHECK(target_array != nullptr && *target_array &&
                   (*target_array)->entries.size() == 1);
    if (target_array == nullptr || !*target_array || (*target_array)->entries.empty())
        return;
    const auto* channels = literal_field((*target_array)->entries.front().value, "channels");
    PORTEMON_CHECK(channels != nullptr);
    if (channels != nullptr) {
        const auto* trans_t = literal_field(*channels, "transT");
        const auto* keys = trans_t == nullptr ? nullptr : literal_field(*trans_t, "keys");
        PORTEMON_CHECK(keys != nullptr);
    }
}

void joint_animation_compiles_to_runtime_clip_shape() {
    nitro::g3d::JointTarget target{};
    target.index = 0;
    target.node_index = 3;
    target.flags = 1;
    target.trans[0].source = nitro::g3d::JointChannelSource::identity;
    target.trans[1].source = nitro::g3d::JointChannelSource::identity;
    target.trans[2].source = nitro::g3d::JointChannelSource::identity;
    target.rot.source = nitro::g3d::JointChannelSource::identity;
    target.scale[0].source = nitro::g3d::JointChannelSource::identity;
    target.scale[1].source = nitro::g3d::JointChannelSource::identity;
    target.scale[2].source = nitro::g3d::JointChannelSource::identity;
    const nitro::g3d::JointAnimation animation{"pose", 4, 3, {target}, {{0x21U, 3, -4}}, {}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBCA", "field-effects", 31,
                                                      std::string(40, 'c')};
    const auto projected = producer::model::compile_joint_clip(animation, "effect.pose", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* kind = literal_field(projected.value(), "kind");
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "trs");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* flags = literal_field(*compiled, "anmFlags");
    const auto* rot_data = literal_field(*compiled, "rotData");
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(flags != nullptr);
    const auto* rot_rows = rot_data == nullptr
                               ? nullptr
                               : std::get_if<producer::LiteralValue::TableOwner>(&rot_data->value);
    PORTEMON_CHECK(rot_rows != nullptr && *rot_rows && (*rot_rows)->entries.size() == 1);
    if (rot_rows != nullptr && *rot_rows && !(*rot_rows)->entries.empty()) {
        const auto& row = (*rot_rows)->entries.front().value;
        for (const std::string_view field : {"control", "a", "b"})
            PORTEMON_CHECK(literal_field(row, field) != nullptr);
    }
    PORTEMON_CHECK(targets != nullptr);
}

void material_animation_compiles_to_runtime_clip_shape() {
    using nitro::g3d::MaterialChannelSource;
    const nitro::g3d::MaterialTarget target{
        0,
        "mat0",
        {nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x7fff, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::curve, 0x60, 2, 2, false, {1, 2}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x1234, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x2345, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::curve, 0x70, 1, 1, true, {31}}}};
    const nitro::g3d::MaterialAnimation animation{"color", 4, {target}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBMA", "field-effects", 32,
                                                      std::string(40, 'd')};
    const auto projected =
        producer::model::compile_material_clip(animation, "effect.color", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* kind = literal_field(projected.value(), "kind");
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "color");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(targets != nullptr);
}

} // namespace

void producer_operation_model_tests() {
    s1_model_extension_operation_tests();
    s2_pattern_model_operation_tests();
    s2_building_model_operation_tests();
    building_model_key_matches_map_identity_for_static_descriptors();
    building_animation_list_preserves_header_and_resource_order();
    building_transform_places_scale_on_the_diagonal();
    texture_swap_pack_uses_base_palette_range_shifted_by_replacement();
    field_cell_building_instances_follow_placement_order_and_mark_terminals();
    indoor_scenes_gather_the_buildings_of_the_maps_other_cells();
    map_edge_colors_are_keyed_from_zero_by_the_light_pattern();
    pattern_animation_compiles_to_runtime_clip_shape();
    srt_animation_compiles_to_runtime_clip_shape();
    joint_animation_compiles_to_runtime_clip_shape();
    material_animation_compiles_to_runtime_clip_shape();
}

} // namespace portemon::runtime::tests
