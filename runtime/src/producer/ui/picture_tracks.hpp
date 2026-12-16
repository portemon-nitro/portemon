// Front-picture animation compilation: the retail picture metadata
// records and motion programs evaluated into finite per-track visual
// samples. This owner transcribes the source picture/task interpreters
// (motion program machine, palette fade stepper, frame-script lane)
// exactly; application selection and manifest assembly stay in Lua.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::picture_tracks {

struct Selection final {
    std::string key;
    std::uint32_t species = 0;
};

struct Blend final {
    std::int32_t r = 0;
    std::int32_t g = 0;
    std::int32_t b = 0;
    std::int32_t coefficient = 0;
    friend bool operator==(const Blend&, const Blend&) = default;
};

struct Sample final {
    std::int32_t duration_ticks = 1;
    std::int32_t frame_index = 0;
    std::int32_t offset_x = 0;
    std::int32_t offset_y = 0;
    double scale_x = 1.0;
    double scale_y = 1.0;
    double rotation_turns = 0.0;
    bool visible = true;
    bool has_blend = false;
    Blend blend{};
    friend bool operator==(const Sample&, const Sample&) = default;
};

struct ScriptStep final {
    std::int32_t next = 0;
    std::int32_t duration = 0;
    std::int32_t x_offset = 0;
    std::int32_t auxiliary = 0;
    friend bool operator==(const ScriptStep&, const ScriptStep&) = default;
};

// One facing's send-out motion header: the fallback-applied program,
// the motion and cry delays, and the combined hold span.
struct Header final {
    std::uint32_t program_id = 0;
    std::int32_t delay = 0;
    std::int32_t cry_delay = 0;
    std::int32_t total_ticks = 0;
    friend bool operator==(const Header&, const Header&) = default;
};

struct ProgramSamples final {
    std::uint32_t program_id = 0;
    std::vector<Sample> samples;
    friend bool operator==(const ProgramSamples&, const ProgramSamples&) = default;
};

struct ScriptRecord final {
    std::int32_t cry_delay = 0;
    std::array<ScriptStep, 10> steps{};
    friend bool operator==(const ScriptRecord&, const ScriptRecord&) = default;
};

struct Track final {
    std::string key;
    std::optional<ScriptRecord> front_script;
    std::optional<ScriptRecord> back_script;
    std::int32_t cry_delay_ticks = 0;
    std::int32_t placement_x = 0;
    std::int32_t placement_y = 0;
    std::vector<Sample> samples;
    std::uint32_t program_id = 0;
    bool terminal = false;
    std::int32_t loop_from = 0;
    std::optional<Header> front_header;
    std::optional<Header> back_header;
    std::uint32_t shadow_size = 0;
    friend bool operator==(const Track&, const Track&) = default;
};

struct CompileResult final {
    std::vector<Track> tracks;
    std::vector<std::uint32_t> programs_used;
    std::vector<std::pair<std::uint32_t, std::string>> program_sha1s;
    std::vector<ProgramSamples> header_programs;
    friend bool operator==(const CompileResult&, const CompileResult&) = default;
};

// Simulates one selection's combined motion/fade/frame lanes over the
// metadata member (494 records of 89 bytes, front entry) and the motion
// program members resolved by program id. Programs are read at most
// once per id; the resolver is consulted in selection order.
[[nodiscard]] Result<CompileResult>
compile(std::span<const std::byte> metadata_member, std::uint32_t motion_member_count,
        const std::function<Result<std::vector<std::byte>>(std::uint32_t)>& resolve_program,
        const std::vector<Selection>& selections, bool project_headers);

} // namespace portemon::runtime::producer::picture_tracks
