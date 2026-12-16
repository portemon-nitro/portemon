// Strict byte decoder for the retail SPL particle resource file.
// Mirrors libs/nds/src/nitro/spl/SplResource.lua: 0x20-byte header with
// the emitter/texture counts, one emitter record after another with
// flag-selected optional scale/color/alpha/texture-animation/child and
// field blocks, then the texture blocks. Only structural decoding happens
// here; emitter assignment and the runtime vocabulary stay with the
// particle compiler.
#pragma once

#include "runtime/src/error.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::nitro::spl {

struct Sampler final {
    std::string min_filter = "nearest";
    std::string mag_filter = "nearest";
    std::string wrap_x = "clamp";
    std::string wrap_y = "clamp";
};

struct TextureRecord final {
    std::uint32_t id = 0;
    std::uint8_t format = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::size_t texel_offset = 0;
    std::size_t texel_size = 0;
    std::size_t palette_offset = 0;
    std::size_t palette_size = 0;
    bool color0_transparent = false;
    bool shared_texels = false;
    Sampler sampler;
};

struct FieldRecord final {
    std::string kind;
    std::size_t offset = 0;
};

struct ChildRecord final {
    std::size_t offset = 0;
    std::uint16_t flag = 0;
    double init_vel_random = 0.0;
    double scale_end = 0.0;
    std::uint16_t life = 0;
    std::uint8_t vel_ratio = 0;
    std::uint8_t scl_ratio = 0;
    std::array<std::uint8_t, 3> color_rgb{0, 0, 0};
    std::uint8_t gen_num = 0;
    std::uint8_t gen_start = 0;
    std::uint8_t gen_interval = 0;
    std::uint8_t tex_no = 0;
    std::uint8_t tex_repeat_s = 0;
    std::uint8_t tex_repeat_t = 0;
    bool reverse_s = false;
    bool reverse_t = false;
    bool dpol_center = false;
    bool affect_fields = false;
    std::uint16_t polygon_rotation_axis = 0;
    std::uint16_t polygon_plane = 0;
};

struct EmitterRecord final {
    std::uint32_t id = 0;
    std::uint32_t flag = 0;
    std::array<std::int32_t, 3> position{0, 0, 0};
    std::int32_t generation_count = 0;
    std::int32_t radius = 0;
    std::int32_t length = 0;
    std::array<std::int32_t, 3> axis{0, 0, 0};
    std::uint16_t base_color = 0;
    std::int32_t initial_velocity = 0;
    std::int32_t initial_axis_velocity = 0;
    std::int32_t base_scale = 0;
    std::int16_t aspect = 0;
    std::uint16_t start_offset = 0;
    std::int16_t rotation_min = 0;
    std::int16_t rotation_max = 0;
    std::uint16_t init_rotation = 0;
    std::uint16_t emitter_life = 0;
    std::uint16_t particle_life = 0;
    std::uint8_t random_base_scale = 0;
    std::uint8_t random_particle_life = 0;
    std::uint8_t random_init_velocity = 0;
    std::uint8_t generation_interval = 0;
    std::uint8_t base_alpha = 0;
    std::uint8_t air_resist = 0;
    std::uint8_t texture_index = 0;
    std::uint8_t loop_frame = 0;
    std::uint16_t dbb_scale = 0;
    std::uint8_t tex_repeat_s = 0;
    std::uint8_t tex_repeat_t = 0;
    std::uint8_t scl_anm_direct = 0;
    bool reverse_s = false;
    bool reverse_t = false;
    bool random_loop_phase = false;
    bool camera_offset = false;
    bool fixed_polygon_id = false;
    bool child_fixed_polygon_id = false;
    std::uint32_t polygon_rotation_axis = 0;
    bool polygon_plane_xz = false;
    bool direction_from_center = false;
    std::uint32_t offset_pos = 0;
    std::int16_t offset_x = 0;
    std::int16_t offset_y = 0;
    std::optional<std::size_t> scale_offset;
    std::optional<std::size_t> color_offset;
    std::optional<std::size_t> alpha_offset;
    std::optional<std::size_t> texture_anim_offset;
    std::optional<ChildRecord> child;
    std::vector<FieldRecord> fields;
};

struct SplFile final {
    std::vector<EmitterRecord> emitters;
    std::vector<TextureRecord> textures;
};

[[nodiscard]] Result<SplFile> decode(std::span<const std::byte> bytes);

} // namespace portemon::runtime::nitro::spl
