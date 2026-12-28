// Synthetic SPL resource projections grounded in SplResource and the
// ball-slice particle fixture: a flag-zero emitter plus one 8x8
// 256-color texture, with truncation/magic/trailing-byte rejections and
// the GX texel decode the particle compiler stages through.
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/nitro/spl.hpp"
#include "runtime/src/producer/particle.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace portemon::runtime::tests {
namespace {

void put_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>((value >> 8U) & 0xffU);
}

void put_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

std::vector<std::byte> spl_member(std::uint16_t emitters) {
    // Flag-zero base record plus one gravity field block per emitter, then
    // the single 8x8 256-color texture: mirrors the Lua acceptance fixture.
    std::vector<std::byte> bytes(32U + static_cast<std::size_t>(emitters) * 96U + 128U,
                                 std::byte{0});
    const std::string magic = " APS12_1";
    for (std::size_t index = 0; index < magic.size(); ++index)
        bytes[index] = static_cast<std::byte>(magic[index]);
    put_u16(bytes, 8, emitters);
    put_u16(bytes, 10, 1U);
    for (std::uint16_t emitter = 0; emitter < emitters; ++emitter) {
        const std::size_t base = 32U + static_cast<std::size_t>(emitter) * 96U;
        put_u32(bytes, base, 1U << 24U);
        bytes[base + 68U] = std::byte{1};
        bytes[base + 72U] = std::byte{1};
        put_u16(bytes, base + 88U, 4096U);
    }
    const std::size_t texture = 32U + static_cast<std::size_t>(emitters) * 96U;
    put_u32(bytes, texture, 0x53505420U);
    put_u32(bytes, texture + 4U, 4U);
    put_u32(bytes, texture + 8U, 64U);
    put_u32(bytes, texture + 12U, 32U);
    put_u32(bytes, texture + 16U, 32U);
    put_u32(bytes, texture + 28U, 128U);
    return bytes;
}

void spl_decode_accepts_gravity_emitter_and_format4_texture() {
    const auto member = spl_member(1U);
    const auto decoded =
        nitro::spl::decode(std::span<const std::byte>(member.data(), member.size()));
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().emitters.size() == 1U);
    PORTEMON_CHECK(decoded.value().textures.size() == 1U);
    const auto& emitter = decoded.value().emitters.front();
    PORTEMON_CHECK(emitter.id == 0U);
    PORTEMON_CHECK(emitter.flag == 0x01000000U);
    PORTEMON_CHECK(emitter.generation_interval == 1U);
    PORTEMON_CHECK(emitter.loop_frame == 1U);
    PORTEMON_CHECK(emitter.texture_index == 0U);
    PORTEMON_CHECK(!emitter.child.has_value());
    PORTEMON_CHECK(emitter.fields.size() == 1U);
    PORTEMON_CHECK(emitter.fields.front().kind == "gravity");
    const auto& texture = decoded.value().textures.front();
    PORTEMON_CHECK(texture.id == 0U);
    PORTEMON_CHECK(texture.format == 4U);
    PORTEMON_CHECK(texture.width == 8U);
    PORTEMON_CHECK(texture.height == 8U);
    PORTEMON_CHECK(texture.texel_size == 64U);
    PORTEMON_CHECK(texture.palette_size == 32U);
    PORTEMON_CHECK(!texture.color0_transparent);
    PORTEMON_CHECK(!texture.shared_texels);
}

void spl_decode_rejects_bad_magic() {
    auto member = spl_member(1U);
    member[0] = std::byte{'X'};
    const auto decoded =
        nitro::spl::decode(std::span<const std::byte>(member.data(), member.size()));
    PORTEMON_CHECK(!decoded);
}

void spl_decode_rejects_truncated_member() {
    auto member = spl_member(1U);
    member.resize(member.size() - 1U);
    const auto decoded =
        nitro::spl::decode(std::span<const std::byte>(member.data(), member.size()));
    PORTEMON_CHECK(!decoded);
}

void spl_decode_rejects_trailing_bytes() {
    auto member = spl_member(1U);
    member.push_back(std::byte{0});
    const auto decoded =
        nitro::spl::decode(std::span<const std::byte>(member.data(), member.size()));
    PORTEMON_CHECK(!decoded);
}

void gx_texture_decode_format4_matches_expected_rgba() {
    // Distinct palette entries with a non-black expected color: pixel 0
    // references entry 0 (black), every other pixel entry 1, whose
    // BGR555 word carries red 31, green 10, blue 5.
    std::vector<std::byte> texels(64U, std::byte{1});
    texels.front() = std::byte{0};
    std::vector<std::byte> palette(32U, std::byte{0});
    palette[2] = std::byte{0x5f};
    palette[3] = std::byte{0x15};
    const auto decoded = nitro::gx::decode_texture_pixels(4U, 8U, 8U, texels, palette, false);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().rgba.size() == static_cast<std::size_t>(8U * 8U * 4U));
    for (std::size_t pixel = 0; pixel < 64U; ++pixel) {
        const std::size_t index = pixel * 4U;
        if (pixel == 0U) {
            PORTEMON_CHECK(decoded.value().rgba[index] == 0U);
            PORTEMON_CHECK(decoded.value().rgba[index + 1U] == 0U);
            PORTEMON_CHECK(decoded.value().rgba[index + 2U] == 0U);
        } else {
            PORTEMON_CHECK(decoded.value().rgba[index] == 255U);
            PORTEMON_CHECK(decoded.value().rgba[index + 1U] == 82U);
            PORTEMON_CHECK(decoded.value().rgba[index + 2U] == 41U);
        }
        PORTEMON_CHECK(decoded.value().rgba[index + 3U] == 255U);
    }
    PORTEMON_CHECK(!decoded.value().has_zero_alpha);
    PORTEMON_CHECK(!decoded.value().has_partial_alpha);
    PORTEMON_CHECK(decoded.value().has_opaque_alpha);
}

void gx_texture_decode_rejects_short_texels() {
    auto member = spl_member(1U);
    const std::size_t texture_offset = 32U + 96U;
    const auto texels = std::span<const std::byte>(member.data() + texture_offset + 32U, 63U);
    const auto palette =
        std::span<const std::byte>(member.data() + texture_offset + 32U + 64U, 32U);
    const auto decoded = nitro::gx::decode_texture_pixels(4U, 8U, 8U, texels, palette, false);
    PORTEMON_CHECK(!decoded);
}

void particle_compile_texture_records_carry_the_source_format() {
    const auto member = spl_member(1U);
    const auto compiled = producer::particle::compile(
        std::span<const std::byte>(member.data(), member.size()), 1U,
        [](std::uint32_t id) { return "particle-" + std::to_string(id) + ".g4im"; });
    PORTEMON_CHECK(compiled);
    if (!compiled)
        return;
    const auto* textures =
        std::get_if<producer::LiteralValue::TableOwner>(&compiled.value().textures.value);
    PORTEMON_CHECK(textures != nullptr && *textures != nullptr &&
                   (*textures)->entries.size() == 1U);
    if (textures == nullptr || *textures == nullptr || (*textures)->entries.size() != 1U)
        return;
    const auto* record =
        std::get_if<producer::LiteralValue::TableOwner>(&(*textures)->entries.front().value.value);
    PORTEMON_CHECK(record != nullptr && *record != nullptr);
    if (record == nullptr || *record == nullptr)
        return;
    bool found = false;
    for (const producer::LiteralEntry& entry : (*record)->entries) {
        const auto* key = std::get_if<std::string>(&entry.key.value);
        if (key == nullptr || *key != "format")
            continue;
        const auto* format = std::get_if<double>(&entry.value.value);
        PORTEMON_CHECK(format != nullptr && *format == 4.0);
        found = true;
    }
    PORTEMON_CHECK(found);
}

} // namespace

void nitro_spl_tests() {
    spl_decode_accepts_gravity_emitter_and_format4_texture();
    spl_decode_rejects_bad_magic();
    spl_decode_rejects_truncated_member();
    spl_decode_rejects_trailing_bytes();
    gx_texture_decode_format4_matches_expected_rgba();
    gx_texture_decode_rejects_short_texels();
    particle_compile_texture_records_carry_the_source_format();
}

} // namespace portemon::runtime::tests
