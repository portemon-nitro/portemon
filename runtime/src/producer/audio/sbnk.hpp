// Checked SBNK instrument records used by the native audio-bank producer.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::producer::audio {

struct SbnkParameters final {
    std::uint16_t swav_id{};
    std::uint16_t swar_slot{};
    std::uint8_t original_key{};
    std::uint8_t attack{};
    std::uint8_t decay{};
    std::uint8_t sustain{};
    std::uint8_t release{};
    std::uint8_t pan{};
};

struct SbnkLeaf final {
    std::uint8_t type{};
    SbnkParameters parameters{};
};

struct SbnkInstrument final {
    std::uint32_t program{};
    std::uint8_t type{};
    SbnkParameters parameters{};
    std::uint8_t min_key{};
    std::uint8_t max_key{};
    std::vector<std::uint8_t> keys;
    std::vector<SbnkLeaf> leaves;
};

[[nodiscard]] Result<std::vector<SbnkInstrument>> decode_sbnk(std::span<const std::byte> bytes);

} // namespace portemon::runtime::producer::audio
