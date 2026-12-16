// Field-effect pattern-animation mechanics shared by the pattern leaves.
#include "runtime/src/producer/field/effects.hpp"

#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <limits>

namespace portemon::runtime::producer::field_effects {

Result<std::vector<PatternAnimationKey>>
decode_pattern_animation(std::span<const std::byte> bytes) {
    const codec::Reader reader(bytes);
    const auto key_count = reader.u32le(0);
    if (!key_count || key_count.value() == 0U)
        return Result<std::vector<PatternAnimationKey>>::failure(
            Error{ErrorCode::invalid_input, "field-effect pattern has no keys"});
    const std::size_t count = key_count.value();
    if (count > (bytes.size() - std::min<std::size_t>(bytes.size(), 4U)) / 3U)
        return Result<std::vector<PatternAnimationKey>>::failure(
            Error{ErrorCode::invalid_input, "field-effect pattern is truncated"});
    const std::size_t frame_offset = 4U;
    const std::size_t texture_offset = frame_offset + count * 2U;
    const std::size_t palette_offset = texture_offset + count;
    if (frame_offset > bytes.size() || count * 2U > bytes.size() - frame_offset ||
        texture_offset > bytes.size() || count > bytes.size() - texture_offset ||
        palette_offset > bytes.size() || count > bytes.size() - palette_offset)
        return Result<std::vector<PatternAnimationKey>>::failure(
            Error{ErrorCode::invalid_input, "field-effect pattern is truncated"});
    std::vector<PatternAnimationKey> keys;
    keys.reserve(count);
    std::uint16_t previous = 0;
    for (std::size_t index = 0; index < count; ++index) {
        const auto frame = reader.u16le(frame_offset + index * 2U);
        const auto texture = reader.u8(texture_offset + index);
        const auto palette = reader.u8(palette_offset + index);
        if (!frame || !texture || !palette || (index != 0U && frame.value() <= previous))
            return Result<std::vector<PatternAnimationKey>>::failure(
                Error{ErrorCode::invalid_input, "field-effect pattern keys are invalid"});
        previous = frame.value();
        keys.push_back({frame.value(), texture.value(), palette.value()});
    }
    return Result<std::vector<PatternAnimationKey>>::success(std::move(keys));
}

Result<nitro::g3d::PatternAnimation> compile_follower_reaction_pattern(
    std::span<const std::byte> base_pattern, std::span<const std::byte> reaction_pattern,
    std::string_view material_name, std::span<const std::string> texture_names,
    std::span<const std::string> palette_names) {
    if (material_name.empty() || texture_names.empty() || palette_names.empty())
        return Result<nitro::g3d::PatternAnimation>::failure(
            Error{ErrorCode::invalid_input, "follower-reaction source binding is incomplete"});
    auto base = decode_pattern_animation(base_pattern);
    if (!base)
        return Result<nitro::g3d::PatternAnimation>::failure(base.error());
    if (base.value().front().frame != 0U || base.value().front().texture_index != 0U ||
        base.value().front().palette_index != 0U)
        return Result<nitro::g3d::PatternAnimation>::failure(
            Error{ErrorCode::invalid_input,
                  "follower-reaction base binding is not frame-zero selector zero"});
    auto source = decode_pattern_animation(reaction_pattern);
    if (!source)
        return Result<nitro::g3d::PatternAnimation>::failure(source.error());
    std::vector<nitro::g3d::PatternKey> keys;
    keys.reserve(source.value().size());
    std::uint32_t frame_count = 0;
    for (const PatternAnimationKey& key : source.value()) {
        if (key.texture_index >= texture_names.size())
            return Result<nitro::g3d::PatternAnimation>::failure(Error{
                ErrorCode::invalid_input, "follower-reaction texture selector is out of range"});
        if (frame_count > std::numeric_limits<std::uint16_t>::max())
            return Result<nitro::g3d::PatternAnimation>::failure(
                Error{ErrorCode::invalid_input,
                      "follower-reaction timeline exceeds pattern frame range"});
        keys.push_back({static_cast<std::uint16_t>(frame_count), key.texture_index, 0U});
        const std::uint32_t duration = std::max<std::uint32_t>(key.frame, 1U);
        if (duration > std::numeric_limits<std::uint32_t>::max() - frame_count)
            return Result<nitro::g3d::PatternAnimation>::failure(
                Error{ErrorCode::invalid_input, "follower-reaction timeline overflows"});
        frame_count += duration;
    }
    return Result<nitro::g3d::PatternAnimation>::success(nitro::g3d::PatternAnimation{
        "follower-reaction-pattern",
        frame_count,
        std::vector<std::string>(texture_names.begin(), texture_names.end()),
        std::vector<std::string>(palette_names.begin(), palette_names.end()),
        {{0U, std::string(material_name), 1, std::move(keys)}}});
}

} // namespace portemon::runtime::producer::field_effects
