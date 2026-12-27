// Shared types and cross-file declarations for the script operation split:
// bytecode decoding, lowering, and Lua emission.
#pragma once

#include "runtime/src/producer/script/script_operation.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

// One lowered script step: op name, ordered fields, provenance offsets/opcodes.
struct ScriptStep final {
    std::string_view op;
    std::vector<std::pair<std::string_view, LiteralValue>> fields;
    std::vector<std::uint32_t> offsets;
    std::vector<std::uint32_t> opcodes;
};

// Opcodes the decoder and reachability pass treat specially.
enum class Opcode : std::uint8_t {
    End = 2,
    RestartCurrentScript = 21,
    GoTo = 22,
    ObjectGoTo = 23,
    BGGoTo = 24,
    DirectionGoTo = 25,
    Call = 26,
    Return = 27,
    GoToIf = 28,
    CallIf = 29,
    ApplyMovement = 94,
};

inline bool is_variable(std::uint32_t value) {
    return (value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U);
}

enum class ScriptOperandKind : std::uint8_t {
    variable,
    actor,
    direction,
    message,
    literal,
    raw,
    boolean,
    external_message
};

struct ScriptFieldSpec final {
    std::string_view name;
    std::int32_t operand = -1;
    ScriptOperandKind kind = ScriptOperandKind::raw;
    std::string_view raw;
};

struct ScriptSimpleArm final {
    std::string_view command;
    std::size_t operand_count;
    std::string_view op;
    std::array<ScriptFieldSpec, 8> fields;
};

// One decoded script instruction with its resolved branch, audio, and
// movement facts (see script_bytecode.cpp).
struct ScriptInstruction final {
    std::uint32_t opcode;
    std::uint32_t offset;
    std::vector<std::uint32_t> operands;
    std::optional<std::uint32_t> branch_target;
    std::optional<std::string> call_target;
    std::optional<std::string> audio_sequence;
    std::optional<std::uint32_t> wait_ticks;
    std::optional<std::string> countdown_variable;
    // Absolute CFG successor target for relative branch/call opcodes
    // (22/23/24/25/26/28/29), and the movement-block target for opcode
    // 94. Branch/call operands keep their raw stored values except the
    // GoTo/GoToIf label rewrite in the decoder.
    std::optional<std::int64_t> cfg_target;
    std::optional<std::int64_t> movement_target;
    std::string movement_actor;
    std::vector<std::string> movement_fragments;
    bool movement_complete = false;
};

// Sorted decoded instructions for one script entry, with its labels and
// CFG reachability facts.
struct DecodedScript final {
    std::uint32_t source_offset = 0;
    std::size_t entry_index = 0;
    std::vector<ScriptInstruction> instructions;
    std::map<std::uint32_t, std::string> labels;
    std::vector<bool> reachable;
    std::vector<std::string> audio_sequences;
    std::vector<std::string> script_targets;
};

// Lowered Lua step text for one script, plus per-instruction unsupported
// attribution in decoded instruction order.
struct LoweredScript final {
    std::string steps;
    std::vector<bool> emitted_unsupported;
    // Asset needs that depend on a step's operands rather than its op name.
    std::vector<std::string> step_asset_needs;
};

// One compiled script: aggregate result facts plus its lowered step text.
// The emitter assembles file text from this struct; nothing parses emitted
// text back apart.
struct CompiledScript final {
    ScriptMemberResult result;
    std::string steps;
};

[[nodiscard]] Result<std::string> lua_string_literal(std::string_view value);
[[nodiscard]] Result<std::string> serialize_script_step(const ScriptStep& step);

[[nodiscard]] Result<DecodedScript> decode_script_member_instructions(
    const SourceInventory& inventory, const SourceScriptResource& planned_resource,
    const ScriptMemberOperation& operation, std::uint32_t member_id,
    std::size_t member_script_count, std::span<const std::byte> bytes);

[[nodiscard]] Result<LoweredScript>
lower_script_member_steps(const ScriptMemberOperation& operation, std::uint32_t member_id,
                          const DecodedScript& decoded);

[[nodiscard]] Result<std::string> emit_script_member_file(std::string_view schema,
                                                          const ScriptMemberResult& result,
                                                          std::string_view steps,
                                                          std::string_view rom_sha1);
[[nodiscard]] Result<std::string>
emit_script_members_file(std::string_view schema, const ScriptMemberResult& result,
                         const std::vector<CompiledScript>& scripts, std::string_view rom_sha1);

} // namespace portemon::runtime::producer::operation_detail
