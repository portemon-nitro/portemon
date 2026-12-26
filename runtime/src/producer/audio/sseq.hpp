// Checked SSEQ sequence lowering used by the native audio-bank producer:
// reachable-command analysis and semantic instruction lowering. Only
// reachable commands decode; branch targets resolve to instruction
// indices and unreachable bytes never fail the build.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::audio {

struct SseqOperand final {
    enum class Kind : std::uint8_t { plain, random, variable };
    Kind kind{Kind::plain};
    std::int64_t plain{};
    std::int32_t lo{};
    std::int32_t hi{};
    std::uint32_t var{};
};

struct SseqInstruction final {
    std::string op;
    bool conditional{};
    std::optional<std::uint32_t> key;
    std::optional<std::uint32_t> velocity;
    std::optional<SseqOperand> duration;
    std::optional<SseqOperand> program;
    std::optional<SseqOperand> amount;
    std::optional<SseqOperand> count;
    std::optional<std::uint32_t> target;
    std::optional<std::uint32_t> track;
    std::optional<std::uint32_t> var;
    std::optional<std::string> condition;
};

struct SseqProgram final {
    std::uint32_t entry{};
    std::uint32_t initial_track_mask{};
    std::vector<SseqInstruction> instructions;
};

[[nodiscard]] Result<SseqProgram> lower_sseq(std::span<const std::byte> bytes);

} // namespace portemon::runtime::producer::audio
