// Field-effect pattern-animation mechanics shared by the pattern leaves.
#pragma once

#include "runtime/src/producer/model/model.hpp"

#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::field_effects {

struct PatternAnimationKey final {
    std::uint16_t frame;
    std::uint8_t texture_index;
    std::uint8_t palette_index;
};

[[nodiscard]] Result<std::vector<PatternAnimationKey>>
decode_pattern_animation(std::span<const std::byte> bytes);

[[nodiscard]] Result<nitro::g3d::PatternAnimation> compile_follower_reaction_pattern(
    std::span<const std::byte> base_pattern, std::span<const std::byte> reaction_pattern,
    std::string_view material_name, std::span<const std::string> texture_names,
    std::span<const std::string> palette_names);

} // namespace portemon::runtime::producer::field_effects
