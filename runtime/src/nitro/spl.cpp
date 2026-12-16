// Strict byte decoder for the retail SPL particle resource file.
// Mirrors libs/nds/src/nitro/spl/SplResource.lua (SplFileHeader, SPLResBase
// and its optional scale/color/alpha/texture/child and field blocks, then
// the texture blocks): only structural decoding happens here; emitter
// assignment and the runtime vocabulary stay with the particle compiler.
#include "runtime/src/nitro/spl.hpp"

#include "runtime/src/codec/reader.hpp"

#include <array>
#include <utility>

namespace portemon::runtime::nitro::spl {
namespace {

constexpr std::size_t header_size = 0x20U;
constexpr std::size_t base_size = 88U;
constexpr std::size_t scale_size = 12U;
constexpr std::size_t color_size = 12U;
constexpr std::size_t alpha_size = 8U;
constexpr std::size_t texture_anim_size = 12U;
constexpr std::size_t child_size = 20U;

constexpr std::size_t field_size_gravity = 8U;
constexpr std::size_t field_size_random = 8U;
constexpr std::size_t field_size_magnet = 16U;
constexpr std::size_t field_size_spin = 4U;
constexpr std::size_t field_size_collision = 8U;
constexpr std::size_t field_size_convergence = 16U;

constexpr std::string_view magic = " APS12_1";
constexpr std::uint32_t texture_magic = 0x53505420U;

Result<SplFile> failure(std::string_view message) {
    return Result<SplFile>::failure(Error{ErrorCode::invalid_input, std::string(message)});
}

bool has_bit(std::uint32_t flag, unsigned bit) { return ((flag >> bit) & 1U) != 0U; }

std::int16_t to_s16(std::uint16_t value) {
    // C++20 two's-complement conversion: modular and exact.
    return static_cast<std::int16_t>(value);
}

std::int32_t to_s32(std::uint32_t value) { return static_cast<std::int32_t>(value); }

Result<ChildRecord> decode_child(const codec::Reader& reader, std::size_t offset,
                                 std::uint32_t emitter_id) {
    if (!reader.bytes(offset, child_size))
        return Result<ChildRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL emitter child block exceeds its resource"});
    ChildRecord child{};
    child.offset = offset;
    child.flag = reader.u16le(offset).value();
    if ((child.flag / 4096U) % 16U != 0U)
        return Result<ChildRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL emitter uses an unsupported child feature"});
    child.init_vel_random = static_cast<double>(to_s16(reader.u16le(offset + 2U).value())) / 4096.0;
    child.scale_end = static_cast<double>(to_s16(reader.u16le(offset + 4U).value())) / 4096.0;
    child.life = reader.u16le(offset + 6U).value();
    child.vel_ratio = reader.u8(offset + 8U).value();
    child.scl_ratio = reader.u8(offset + 9U).value();
    const std::uint16_t color = reader.u16le(offset + 10U).value();
    child.color_rgb = {static_cast<std::uint8_t>(color % 32U),
                       static_cast<std::uint8_t>((color / 32U) % 32U),
                       static_cast<std::uint8_t>((color / 1024U) % 32U)};
    const std::uint32_t gen = reader.u32le(offset + 12U).value();
    child.gen_num = static_cast<std::uint8_t>(gen % 256U);
    child.gen_start = static_cast<std::uint8_t>((gen / 256U) % 256U);
    child.gen_interval = static_cast<std::uint8_t>((gen / 65536U) % 256U);
    child.tex_no = static_cast<std::uint8_t>((gen / 16777216U) % 256U);
    const std::uint32_t tex = reader.u32le(offset + 16U).value();
    child.tex_repeat_s = static_cast<std::uint8_t>(tex % 4U);
    child.tex_repeat_t = static_cast<std::uint8_t>((tex / 4U) % 4U);
    child.reverse_s = ((tex / 16U) % 2U) == 1U;
    child.reverse_t = ((tex / 32U) % 2U) == 1U;
    child.dpol_center = ((tex / 64U) % 2U) == 1U;
    child.affect_fields = has_bit(child.flag, 0);
    child.polygon_rotation_axis = (child.flag / 512U) % 4U;
    child.polygon_plane = (child.flag / 2048U) % 2U;
    (void)emitter_id;
    return Result<ChildRecord>::success(child);
}

struct FieldWalk final {
    std::string kind;
    std::size_t size;
    unsigned bit;
};

constexpr std::array<FieldWalk, 6> field_walk{{
    {"gravity", field_size_gravity, 24U},
    {"random", field_size_random, 25U},
    {"magnet", field_size_magnet, 26U},
    {"spin", field_size_spin, 27U},
    {"collision", field_size_collision, 28U},
    {"convergence", field_size_convergence, 29U},
}};

Result<EmitterRecord> decode_emitter(const codec::Reader& reader, std::size_t& cursor,
                                     std::uint32_t emitter_id, std::size_t length) {
    const std::size_t base_offset = cursor;
    if (base_offset > length || length - base_offset < base_size)
        return Result<EmitterRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL emitter record exceeds its resource"});
    EmitterRecord emitter{};
    emitter.id = emitter_id;
    emitter.flag = reader.u32le(base_offset).value();
    for (unsigned index = 0; index < 3U; ++index)
        emitter.position[index] = to_s32(reader.u32le(base_offset + 4U + index * 4U).value());
    emitter.generation_count = to_s32(reader.u32le(base_offset + 16U).value());
    emitter.radius = to_s32(reader.u32le(base_offset + 20U).value());
    emitter.length = to_s32(reader.u32le(base_offset + 24U).value());
    emitter.axis = {to_s16(reader.u16le(base_offset + 28U).value()),
                    to_s16(reader.u16le(base_offset + 30U).value()),
                    to_s16(reader.u16le(base_offset + 32U).value())};
    emitter.base_color = reader.u16le(base_offset + 34U).value();
    emitter.initial_velocity = to_s32(reader.u32le(base_offset + 36U).value());
    emitter.initial_axis_velocity = to_s32(reader.u32le(base_offset + 40U).value());
    emitter.base_scale = to_s32(reader.u32le(base_offset + 44U).value());
    emitter.aspect = to_s16(reader.u16le(base_offset + 48U).value());
    emitter.start_offset = reader.u16le(base_offset + 50U).value();
    emitter.rotation_min = to_s16(reader.u16le(base_offset + 52U).value());
    emitter.rotation_max = to_s16(reader.u16le(base_offset + 54U).value());
    emitter.init_rotation = reader.u16le(base_offset + 56U).value();
    emitter.emitter_life = reader.u16le(base_offset + 60U).value();
    emitter.particle_life = reader.u16le(base_offset + 62U).value();
    emitter.random_base_scale = reader.u8(base_offset + 64U).value();
    emitter.random_particle_life = reader.u8(base_offset + 65U).value();
    emitter.random_init_velocity = reader.u8(base_offset + 66U).value();
    emitter.generation_interval = reader.u8(base_offset + 68U).value();
    emitter.base_alpha = reader.u8(base_offset + 69U).value();
    emitter.air_resist = reader.u8(base_offset + 70U).value();
    emitter.texture_index = reader.u8(base_offset + 71U).value();
    const std::uint32_t word1 = reader.u32le(base_offset + 72U).value();
    const std::uint32_t word2 = reader.u32le(base_offset + 76U).value();
    emitter.loop_frame = static_cast<std::uint8_t>(word1 % 256U);
    emitter.dbb_scale = static_cast<std::uint16_t>((word1 / 256U) % 65536U);
    emitter.tex_repeat_s = static_cast<std::uint8_t>((word1 / 16777216U) % 4U);
    emitter.tex_repeat_t = static_cast<std::uint8_t>((word1 / 67108864U) % 4U);
    emitter.scl_anm_direct = static_cast<std::uint8_t>((word1 / 268435456U) % 8U);
    emitter.reverse_s = (word2 % 2U) == 1U;
    emitter.reverse_t = ((word2 / 2U) % 2U) == 1U;
    emitter.random_loop_phase = has_bit(emitter.flag, 20);
    emitter.camera_offset = has_bit(emitter.flag, 23);
    emitter.fixed_polygon_id = has_bit(emitter.flag, 30);
    emitter.child_fixed_polygon_id = has_bit(emitter.flag, 31);
    emitter.polygon_rotation_axis = (emitter.flag / 131072U) % 4U;
    emitter.polygon_plane_xz = has_bit(emitter.flag, 19);
    emitter.direction_from_center = ((word1 / 2147483648U) % 2U) == 1U;
    emitter.offset_pos = (word2 / 4U) % 8U;
    emitter.offset_x = to_s16(reader.u16le(base_offset + 80U).value());
    emitter.offset_y = to_s16(reader.u16le(base_offset + 82U).value());
    cursor = base_offset + base_size;
    const auto take = [&](std::size_t size) -> std::optional<std::size_t> {
        if (cursor > length || length - cursor < size)
            return std::nullopt;
        const std::size_t offset = cursor;
        cursor += size;
        return offset;
    };
    if (has_bit(emitter.flag, 8)) {
        auto offset = take(scale_size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input, "SPL emitter scale block exceeds its resource"});
        emitter.scale_offset = *offset;
    }
    if (has_bit(emitter.flag, 9)) {
        auto offset = take(color_size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input, "SPL emitter color block exceeds its resource"});
        emitter.color_offset = *offset;
    }
    if (has_bit(emitter.flag, 10)) {
        auto offset = take(alpha_size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input, "SPL emitter alpha block exceeds its resource"});
        emitter.alpha_offset = *offset;
    }
    if (has_bit(emitter.flag, 11)) {
        auto offset = take(texture_anim_size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input,
                      "SPL emitter texture animation block exceeds its resource"});
        emitter.texture_anim_offset = *offset;
    }
    if (has_bit(emitter.flag, 16)) {
        auto offset = take(child_size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input, "SPL emitter child block exceeds its resource"});
        auto child = decode_child(reader, *offset, emitter_id);
        if (!child)
            return Result<EmitterRecord>::failure(child.error());
        emitter.child = std::move(child).value();
    }
    for (const auto& walk : field_walk) {
        if (!has_bit(emitter.flag, walk.bit))
            continue;
        auto offset = take(walk.size);
        if (!offset)
            return Result<EmitterRecord>::failure(
                Error{ErrorCode::invalid_input, "SPL emitter field block exceeds its resource"});
        emitter.fields.push_back(FieldRecord{walk.kind, *offset});
    }
    return Result<EmitterRecord>::success(std::move(emitter));
}

Result<TextureRecord> decode_texture(const codec::Reader& reader, std::size_t offset,
                                     std::uint32_t texture_id,
                                     const std::vector<TextureRecord>& earlier, std::size_t length,
                                     std::size_t& cursor) {
    if (offset > length || length - offset < 32U)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture block exceeds its resource"});
    TextureRecord texture{};
    texture.id = texture_id;
    if (reader.u32le(offset).value() != texture_magic)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture block has an unexpected magic"});
    const std::uint32_t param = reader.u32le(offset + 4U).value();
    texture.format = static_cast<std::uint8_t>(param & 15U);
    if (texture.format < 1U || texture.format > 7U)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture has an unsupported texel format"});
    texture.width = static_cast<std::uint32_t>(8ULL << ((param >> 4U) & 15U));
    texture.height = static_cast<std::uint32_t>(8ULL << ((param >> 8U) & 15U));
    const bool repeat_s = ((param >> 12U) & 1U) != 0U;
    const bool repeat_t = ((param >> 13U) & 1U) != 0U;
    const bool flip_s = ((param >> 14U) & 1U) != 0U;
    const bool flip_t = ((param >> 15U) & 1U) != 0U;
    texture.color0_transparent = ((param >> 16U) & 1U) != 0U;
    texture.shared_texels = ((param >> 17U) & 1U) != 0U;
    const std::uint32_t reference = (param >> 18U) & 255U;
    const std::uint32_t tex_size = reader.u32le(offset + 8U).value();
    const std::uint32_t palette_offset = reader.u32le(offset + 12U).value();
    const std::uint32_t palette_size = reader.u32le(offset + 16U).value();
    const std::uint32_t block_size = reader.u32le(offset + 28U).value();
    if (block_size < 32U || block_size > length - offset)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture block size exceeds its resource"});
    if (palette_offset > block_size || palette_size > block_size - palette_offset)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture palette exceeds its texture block"});
    const auto wrap = [](bool repeat, bool flip) {
        if (flip)
            return std::string("mirroredrepeat");
        if (repeat)
            return std::string("repeat");
        return std::string("clamp");
    };
    texture.sampler = Sampler{"nearest", "nearest", wrap(repeat_s, flip_s), wrap(repeat_t, flip_t)};
    texture.texel_offset = offset + 32U;
    texture.texel_size = tex_size;
    if (texture.shared_texels) {
        if (reference >= earlier.size())
            return Result<TextureRecord>::failure(Error{
                ErrorCode::invalid_input, "SPL texture references a missing earlier texture"});
        texture.texel_offset = earlier[reference].texel_offset;
        texture.texel_size = earlier[reference].texel_size;
    }
    if (texture.texel_offset > length || texture.texel_size > length - texture.texel_offset)
        return Result<TextureRecord>::failure(
            Error{ErrorCode::invalid_input, "SPL texture texels exceed their resource"});
    texture.palette_offset = offset + palette_offset;
    texture.palette_size = palette_size;
    cursor = offset + block_size;
    return Result<TextureRecord>::success(std::move(texture));
}

} // namespace

Result<SplFile> decode(std::span<const std::byte> bytes) {
    if (bytes.size() < header_size)
        return failure("SPL resource is shorter than its header");
    const codec::Reader reader(bytes);
    const auto magic_read = reader.ascii(0, 8);
    if (!magic_read || magic_read.value() != magic)
        return failure("SPL resource has an unexpected magic");
    const auto emitter_read = reader.u16le(8);
    const auto texture_read = reader.u16le(10);
    if (!emitter_read || !texture_read)
        return failure("SPL resource is shorter than its header");
    const std::uint16_t emitter_count = emitter_read.value();
    const std::uint16_t texture_count = texture_read.value();
    if (emitter_count == 0U || emitter_count > 64U || texture_count > 64U)
        return failure("SPL resource carries an implausible emitter or texture count");
    SplFile file{};
    std::size_t cursor = header_size;
    for (std::uint32_t emitter_id = 0; emitter_id < emitter_count; ++emitter_id) {
        auto emitter = decode_emitter(reader, cursor, emitter_id, bytes.size());
        if (!emitter)
            return Result<SplFile>::failure(emitter.error());
        file.emitters.push_back(std::move(emitter).value());
    }
    for (std::uint32_t texture_id = 0; texture_id < texture_count; ++texture_id) {
        auto texture =
            decode_texture(reader, cursor, texture_id, file.textures, bytes.size(), cursor);
        if (!texture)
            return Result<SplFile>::failure(texture.error());
        file.textures.push_back(std::move(texture).value());
    }
    if (cursor != bytes.size())
        return failure("SPL resource carries trailing bytes past its texture blocks");
    return Result<SplFile>::success(std::move(file));
}

} // namespace portemon::runtime::nitro::spl
