// Bounded SWAR/SWAV sample decoding for the native audio-bank producer.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::producer::audio {

struct SwarSample final {
    std::uint32_t sample_rate;
    std::uint16_t base_timer;
    std::uint32_t frames;
    bool loop_enabled;
    std::uint32_t loop_start_frame;
    std::uint32_t loop_end_frame;
    std::vector<std::byte> pcm16le;
};

[[nodiscard]] Result<SwarSample> decode_swar_sample(std::span<const std::byte> bytes,
                                                    std::uint32_t member_id);

} // namespace portemon::runtime::producer::audio
