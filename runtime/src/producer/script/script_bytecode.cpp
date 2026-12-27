// Script bytecode decoding: one member entry to sorted instructions, labels,
// reachability, and movement blocks.
#include "runtime/src/producer/script/script_internal.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

struct TrajectorySegment final {
    std::int32_t delta_x;
    std::int32_t surface_band_delta;
    std::int32_t delta_z;
    std::string_view direction;
    std::uint32_t ticks;
};
static constexpr std::array<TrajectorySegment, 5> trajectory_105{{{0, 1, 5, "south", 15},
                                                                  {4, 0, 0, "east", 12},
                                                                  {0, 0, -5, "north", 15},
                                                                  {-2, 0, -3, "north", 9},
                                                                  {-4, 1, -4, "west", 12}}};
static constexpr std::array<TrajectorySegment, 4> trajectory_106{
    {{2, 1, 0, "east", 6}, {-1, 0, 5, "south", 12}, {-3, 0, 0, "west", 6}, {-3, 0, 0, "west", 9}}};
static constexpr std::array<TrajectorySegment, 7> trajectory_107{{{3, 1, -1, "east", 6},
                                                                  {0, 0, 4, "south", 9},
                                                                  {-4, 0, 0, "west", 12},
                                                                  {0, -1, -4, "north", 6},
                                                                  {1, 1, -3, "north", 9},
                                                                  {3, 0, 0, "east", 9},
                                                                  {0, 0, 4, "south", 12}}};
static constexpr std::array<TrajectorySegment, 7> trajectory_109{{{3, 1, -1, "east", 6},
                                                                  {0, 0, 4, "south", 9},
                                                                  {-4, 0, 0, "west", 12},
                                                                  {0, -1, -4, "north", 6},
                                                                  {1, 1, -3, "north", 9},
                                                                  {3, 0, 0, "east", 9},
                                                                  {0, 0, 5, "south", 12}}};
static constexpr std::array<TrajectorySegment, 2> trajectory_108{
    {{2, 1, 5, "south", 9}, {1, 0, 5, "south", 12}}};
static constexpr std::array<TrajectorySegment, 2> trajectory_110{
    {{2, 1, 4, "south", 9}, {1, 0, 5, "south", 12}}};
static constexpr std::array<TrajectorySegment, 10> trajectory_111{{{0, 0, 2, "south", 6},
                                                                   {2, 0, 0, "east", 6},
                                                                   {3, 0, 0, "east", 9},
                                                                   {0, 0, 2, "south", 6},
                                                                   {0, 0, 2, "south", 6},
                                                                   {-3, 0, 0, "west", 9},
                                                                   {-3, 0, 0, "west", 9},
                                                                   {0, 0, -2, "north", 6},
                                                                   {0, 0, -3, "north", 9},
                                                                   {3, 0, 1, "south", 9}}};
static constexpr std::array<TrajectorySegment, 3> trajectory_112{
    {{4, 0, 0, "east", 9}, {4, 0, 0, "east", 9}, {4, 0, 0, "east", 9}}};

std::string movement_unsupported_fragment(std::uint32_t code, std::uint32_t count,
                                          const std::string& original) {
    return std::string("{ action = \"unsupported\", code = ") + std::to_string(code) +
           ", count = " + std::to_string(count) + ", originalName = \"" + original + "\" }";
}

template <typename SegmentRange>
bool append_trajectory_fragments(const SegmentRange& segments, std::uint32_t count,
                                 std::vector<std::string>& fragments, std::size_t max_fragments) {
    for (std::uint32_t repeat = 0; repeat < count; ++repeat) {
        if (fragments.size() + segments.size() > max_fragments)
            return false;
        for (const TrajectorySegment& segment : segments) {
            fragments.push_back(
                "{ action = \"trajectory_segment\", deltaX = " + std::to_string(segment.delta_x) +
                ", surfaceBandDelta = " + std::to_string(segment.surface_band_delta) +
                ", deltaZ = " + std::to_string(segment.delta_z) + ", direction = \"" +
                std::string(segment.direction) + "\", ticks = " + std::to_string(segment.ticks) +
                " }");
        }
    }
    return true;
}

struct OperandReader final {
    std::span<const std::byte> bytes;
    std::size_t& cursor;
    ScriptInstruction& instruction;
    std::uint32_t command;
    const ScriptCommandRecord* spec;
    std::optional<std::size_t> relative_index;
    std::optional<std::uint32_t>& first_raw;
    std::size_t operand_index = 0;

    std::optional<Error> read_operand(std::uint8_t operand_width) {
        const std::size_t width = operand_width;
        ++operand_index;
        if (cursor > bytes.size() || bytes.size() - cursor < width)
            return invalid("script-member command operand is truncated");
        std::uint32_t raw = 0;
        if (width == 1U) {
            raw = std::to_integer<std::uint32_t>(bytes[cursor]);
        } else if (width == 2U) {
            raw = u16(bytes, cursor);
        } else {
            raw = u32(bytes, cursor);
        }
        if (operand_index == 1U)
            first_raw = raw;
        if (relative_index && operand_index == *relative_index && width == 4U) {
            const std::int64_t signed_relative =
                raw <= 0x7fffffffU ? static_cast<std::int64_t>(raw)
                                   : static_cast<std::int64_t>(raw) - 0x100000000LL;
            const std::int64_t target = static_cast<std::int64_t>(cursor + width) + signed_relative;
            if (command == 94U) {
                instruction.movement_target = target;
                instruction.operands.push_back(raw);
            } else if (spec->name == "ScrCmd_GoTo" || spec->name == "ScrCmd_GoToIf" ||
                       spec->name == "ScrCmd_CallIf") {
                if (target < 0 || target > std::numeric_limits<std::uint32_t>::max())
                    return invalid("script-member branch target is outside the source member");
                instruction.branch_target = static_cast<std::uint32_t>(target);
                instruction.cfg_target = target;
                instruction.operands.push_back(static_cast<std::uint32_t>(target));
            } else {
                instruction.cfg_target = target;
                instruction.operands.push_back(raw);
            }
        } else {
            instruction.operands.push_back(raw);
        }
        cursor += width;
        return std::nullopt;
    }
};

class ScriptDecoder final {
  public:
    ScriptDecoder(const SourceInventory& inventory_in, const ScriptMemberOperation& operation_in,
                  std::span<const std::byte> bytes_in, std::uint32_t member_id_in)
        : inventory(inventory_in), operation(operation_in), bytes(bytes_in),
          member_id(member_id_in) {}

    const SourceInventory& inventory;
    const ScriptMemberOperation& operation;
    std::span<const std::byte> bytes;
    std::uint32_t member_id;
    std::vector<ScriptInstruction> instructions;
    std::set<std::uint32_t> known_offsets;
    std::map<std::int64_t, std::pair<std::vector<std::string>, bool>> movement_cache;
    std::size_t total_movement_fragments = 0;
    std::vector<std::string> audio_sequences;
    std::vector<std::string> script_targets;
    std::map<std::uint32_t, std::string> labels;
    std::vector<bool> reachable;
    std::size_t entry_index = 0;
    static constexpr std::size_t max_movement_fragments = 10000;

    Result<bool> decode_segment(std::size_t segment_start, bool continuation);
    Result<std::monostate> read_operands(OperandReader& reader, const ScriptCommandRecord* spec,
                                         std::optional<std::uint32_t>& first_raw);
    Result<std::monostate> resolve_instruction(const ScriptCommandRecord* spec, bool deferred,
                                               ScriptInstruction& instruction);
    Result<std::monostate> resolve_audio_instruction(const ScriptCommandRecord* spec, bool deferred,
                                                     ScriptInstruction& instruction);
    Result<std::monostate> resolve_sound_family_instruction(const ScriptCommandRecord* spec,
                                                            bool deferred,
                                                            ScriptInstruction& instruction);
    Result<std::monostate> resolve_wait_or_call_instruction(const ScriptCommandRecord* spec,
                                                            bool deferred,
                                                            ScriptInstruction& instruction);
    Result<std::monostate> resolve_apply_movement(ScriptInstruction& instruction);
    Result<std::monostate> decode_movement_block(ScriptInstruction& instruction,
                                                 std::int64_t block_target);
    Result<bool> append_movement_code(std::uint32_t code, std::uint32_t count,
                                      ScriptInstruction& instruction);
    Result<bool> append_trajectory_movement(std::uint32_t code, std::uint32_t count,
                                            ScriptInstruction& instruction);
    Result<std::monostate> decode_continuations();
    Result<std::monostate> compute_labels(std::uint32_t source_offset);
    void compute_reachability();
};

Result<bool> ScriptDecoder::decode_segment(std::size_t segment_start, bool continuation) {
    std::size_t cursor = segment_start;
    bool terminated = false;
    while (cursor <= bytes.size() && bytes.size() - cursor >= 2U) {
        const std::uint32_t command = u16(bytes, cursor);
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), command,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        if (spec == operation.command_catalog.end() || spec->opcode != command) {
            // Continuation segments stop at the first undecodable word:
            // past the justified target the bytes may be movement data
            // or another entry's dead zone, never this script's code.
            if (continuation)
                return Result<bool>::success(terminated);
            return Result<bool>::failure(
                Error{ErrorCode::invalid_input,
                      "script-member command catalog has no width for opcode " +
                          std::to_string(command) + " at source offset " + std::to_string(cursor)});
        }
        const bool deferred = spec->disposition && *spec->disposition == "deferred";
        // Branch/call/movement opcodes carry their relative operand at a
        // fixed position; require the catalog width there to be 4 bytes
        // so branch_target is always set when the lowering dereferences it.
        std::optional<std::size_t> required_relative;
        switch (command) {
        case static_cast<std::uint16_t>(Opcode::GoTo):
        case static_cast<std::uint16_t>(Opcode::Call):
            required_relative = 1U;
            break;
        case static_cast<std::uint16_t>(Opcode::ObjectGoTo):
        case static_cast<std::uint16_t>(Opcode::BGGoTo):
        case static_cast<std::uint16_t>(Opcode::DirectionGoTo):
        case static_cast<std::uint16_t>(Opcode::GoToIf):
        case static_cast<std::uint16_t>(Opcode::CallIf):
        case static_cast<std::uint16_t>(Opcode::ApplyMovement):
            required_relative = 2U;
            break;
        default:
            break;
        }
        if (required_relative && (spec->widths.size() < *required_relative ||
                                  spec->widths[*required_relative - 1U] != 4U))
            return Result<bool>::failure(invalid("script-member branch operand width is invalid"));
        cursor += 2U;
        ScriptInstruction instruction{command, static_cast<std::uint32_t>(cursor - 2U),
                                      {},      {},
                                      {},      {},
                                      {},      {},
                                      {},      {},
                                      {},      {},
                                      false};
        // Relative-target operand positions follow the pinned binary format
        // (GoTo/Call operand 1; ObjectGoTo/BGGoTo/DirectionGoTo/GoToIf/
        // CallIf/ApplyMovement operand 2); the GoTo/GoToIf label rewrite of
        // the stored operand is unchanged, every other relative operand
        // keeps its raw stored value for unsupported-node arguments.
        std::optional<std::size_t> relative_index;
        switch (command) {
        case 22U:
        case 26U:
            relative_index = 1U;
            break;
        case 23U:
        case 24U:
        case 25U:
        case 28U:
        case 29U:
        case 94U:
            relative_index = 2U;
            break;
        default:
            break;
        }
        std::optional<std::uint32_t> first_raw;
        OperandReader reader{bytes,  cursor,         instruction, command,
                             &*spec, relative_index, first_raw};
        if (const auto operands_read = read_operands(reader, &*spec, first_raw); !operands_read)
            return Result<bool>::failure(operands_read.error());
        if (const auto resolved = resolve_instruction(&*spec, deferred, instruction); !resolved)
            return Result<bool>::failure(resolved.error());
        total_movement_fragments += instruction.movement_fragments.size();
        if (!continuation || !known_offsets.contains(instruction.offset)) {
            known_offsets.insert(instruction.offset);
            instructions.push_back(std::move(instruction));
        }
        if (total_movement_fragments > max_movement_fragments)
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
        if (command == static_cast<std::uint32_t>(Opcode::RestartCurrentScript) &&
            bytes.size() - cursor >= 2U && u16(bytes, cursor) == 2U)
            continue;
        // A block ends at End, RestartCurrentScript, GoTo or Return;
        // bytes past those opcodes are justified only as branch targets.
        if (command == 2U || command == static_cast<std::uint32_t>(Opcode::RestartCurrentScript) ||
            command == 22U || command == 27U) {
            terminated = true;
            break;
        }
    }
    // Discovery ends at the member bound too: loop scripts whose last
    // real instruction is an unconditional branch fall through into
    // padding with no End (the member bound ends the block).
    return Result<bool>::success(terminated || bytes.size() - cursor < 2U);
    return Result<bool>::success(terminated || bytes.size() - cursor < 2U);
}

Result<std::monostate> ScriptDecoder::read_operands(OperandReader& reader,
                                                    const ScriptCommandRecord* spec,
                                                    std::optional<std::uint32_t>& first_raw) {
    for (const std::uint8_t operand_width : spec->widths) {
        if (const auto error = reader.read_operand(operand_width))
            return Result<std::monostate>::failure(*error);
    }
    // Width variants append in catalog order against the first decoded
    // operand; the first matching variant wins, no match keeps the base
    // widths; the first matching variant wins.
    if (!spec->variants.empty() && first_raw) {
        for (const ScriptCommandVariant& variant : spec->variants) {
            const std::uint32_t value = *first_raw;
            bool matched = true;
            if (matched && variant.equal)
                matched = value == *variant.equal;
            if (matched && variant.not_equal)
                matched = value != *variant.not_equal;
            if (matched && variant.min)
                matched = value >= *variant.min;
            if (matched && variant.max)
                matched = value <= *variant.max;
            if (matched && variant.has_values)
                matched = std::find(variant.values.begin(), variant.values.end(), value) !=
                          variant.values.end();
            if (!matched)
                continue;
            for (const std::uint8_t operand_width : variant.extra_widths) {
                if (const auto error = reader.read_operand(operand_width))
                    return Result<std::monostate>::failure(*error);
            }
            break;
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> ScriptDecoder::resolve_instruction(const ScriptCommandRecord* spec,
                                                          bool deferred,
                                                          ScriptInstruction& instruction) {
    if (const auto audio = resolve_audio_instruction(spec, deferred, instruction); !audio)
        return audio;
    if (const auto wait_call = resolve_wait_or_call_instruction(spec, deferred, instruction);
        !wait_call)
        return wait_call;
    if (!deferred && spec->name == "ScrCmd_ApplyMovement") {
        if (const auto applied = resolve_apply_movement(instruction); !applied)
            return applied;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> ScriptDecoder::resolve_audio_instruction(const ScriptCommandRecord* spec,
                                                                bool deferred,
                                                                ScriptInstruction& instruction) {
    if (!deferred && spec->name == "ScrCmd_PlayBGM") {
        if (instruction.operands.size() != 1U)
            return Result<std::monostate>::failure(
                invalid("script-member PlayBGM operands are invalid"));
        const auto sequence =
            std::lower_bound(inventory.audio_sequences.begin(), inventory.audio_sequences.end(),
                             instruction.operands.front(),
                             [](const SourceAudioSequence& candidate, std::uint32_t value) {
                                 return candidate.sequence_id < value;
                             });
        if (sequence == inventory.audio_sequences.end() ||
            sequence->sequence_id != instruction.operands.front())
            return Result<std::monostate>::failure(
                invalid("script-member music sequence is not source selected"));
        const std::optional<std::string>& symbol_opt = sequence->symbol;
        if (!symbol_opt)
            return Result<std::monostate>::failure(
                invalid("script-member music sequence is not source selected"));
        const std::string& symbol = *symbol_opt;
        instruction.audio_sequence = symbol;
        audio_sequences.push_back(symbol);
    }
    if (!deferred && spec->name == "ScrCmd_TempBGM") {
        if (instruction.operands.size() != 1U)
            return Result<std::monostate>::failure(
                invalid("script-member TempBGM operands are invalid"));
        const auto sequence =
            std::lower_bound(inventory.audio_sequences.begin(), inventory.audio_sequences.end(),
                             instruction.operands.front(),
                             [](const SourceAudioSequence& candidate, std::uint32_t value) {
                                 return candidate.sequence_id < value;
                             });
        if (sequence == inventory.audio_sequences.end() ||
            sequence->sequence_id != instruction.operands.front())
            return Result<std::monostate>::failure(
                invalid("script-member temporary music sequence is not source selected"));
        const std::optional<std::string>& symbol_opt = sequence->symbol;
        if (!symbol_opt)
            return Result<std::monostate>::failure(
                invalid("script-member temporary music sequence is not source selected"));
        const std::string& symbol = *symbol_opt;
        instruction.audio_sequence = symbol;
        audio_sequences.push_back(symbol);
    }
    if (!deferred && spec->name == "ScrCmd_PlaySE") {
        if (instruction.operands.size() != 1U)
            return Result<std::monostate>::failure(
                invalid("script-member PlaySE operands are invalid"));
        const std::uint32_t sequence_id = instruction.operands.front();
        if ((sequence_id >= 0x4000U && sequence_id < 0x4400U) ||
            (sequence_id >= 0x8000U && sequence_id < 0x8100U))
            return Result<std::monostate>::failure(
                invalid("script-member variable-valued PlaySE dependency is unsupported"));
        const auto sequence = std::lower_bound(
            inventory.audio_sequences.begin(), inventory.audio_sequences.end(), sequence_id,
            [](const SourceAudioSequence& candidate, std::uint32_t value) {
                return candidate.sequence_id < value;
            });
        if (sequence == inventory.audio_sequences.end() || sequence->sequence_id != sequence_id)
            return Result<std::monostate>::failure(
                invalid("script-member sound sequence is not source selected"));
        const std::optional<std::string>& symbol_opt = sequence->symbol;
        if (!symbol_opt)
            return Result<std::monostate>::failure(
                invalid("script-member sound sequence is not source selected"));
        const std::string& symbol = *symbol_opt;
        instruction.audio_sequence = symbol;
        audio_sequences.push_back(symbol);
    }
    if (const auto family = resolve_sound_family_instruction(spec, deferred, instruction); !family)
        return family;
    return Result<std::monostate>::success();
}

Result<std::monostate>
ScriptDecoder::resolve_sound_family_instruction(const ScriptCommandRecord* spec, bool deferred,
                                                ScriptInstruction& instruction) {
    if (!deferred &&
        (spec->name == "ScrCmd_PlayFanfare" || spec->name == "ScrCmd_StopSE" ||
         spec->name == "ScrCmd_WaitSE") &&
        instruction.operands.size() == 1U) {
        // Sound-sequence operands canonicalize to their SEQ symbol
        // sound-operand rule); var-range operands stay
        // variable references, and unresolved immediates keep their
        // numeric form.
        const std::uint32_t sequence_id = instruction.operands.front();
        const bool var_range = (sequence_id >= 0x4000U && sequence_id < 0x4400U) ||
                               (sequence_id >= 0x8000U && sequence_id < 0x8100U);
        if (var_range && spec->name == "ScrCmd_PlayFanfare") {
            // A variable fanfare operand resolves dynamically; the
            // pinned retail pair (member 148) is the only source-
            // selected closure for it.
            if (member_id != 148U)
                return Result<std::monostate>::failure(
                    invalid("script-member dynamic fanfare source is unsupported"));
            audio_sequences.push_back("SEQ_ME_HYOUKA1");
            audio_sequences.push_back("SEQ_ME_HYOUKA6");
        }
        if (!var_range) {
            const auto sequence = std::lower_bound(
                inventory.audio_sequences.begin(), inventory.audio_sequences.end(), sequence_id,
                [](const SourceAudioSequence& candidate, std::uint32_t value) {
                    return candidate.sequence_id < value;
                });
            if (sequence != inventory.audio_sequences.end() &&
                sequence->sequence_id == sequence_id) {
                const std::optional<std::string>& symbol_opt = sequence->symbol;
                if (symbol_opt) {
                    const std::string& symbol = *symbol_opt;
                    instruction.audio_sequence = symbol;
                    audio_sequences.push_back(symbol);
                }
            }
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
ScriptDecoder::resolve_wait_or_call_instruction(const ScriptCommandRecord* spec, bool deferred,
                                                ScriptInstruction& instruction) {
    if (!deferred && spec->name == "ScrCmd_Wait") {
        if (instruction.operands.size() != 2U)
            return Result<std::monostate>::failure(
                invalid("script-member Wait operands are invalid"));
        const std::uint32_t ticks = instruction.operands[0];
        if (ticks == 0U || (ticks >= 0x4000U && ticks < 0x4400U) ||
            (ticks >= 0x8000U && ticks < 0x8100U))
            return Result<std::monostate>::failure(
                invalid("script-member Wait tick count must be a positive literal"));
        instruction.wait_ticks = ticks;
        const std::uint32_t countdown = instruction.operands[1];
        if ((countdown >= 0x4000U && countdown < 0x4400U) ||
            (countdown >= 0x8000U && countdown < 0x8100U)) {
            const auto variable = std::lower_bound(
                operation.variable_names.begin(), operation.variable_names.end(), countdown,
                [](const SourceScriptName& candidate, std::uint32_t value) {
                    return candidate.id < value;
                });
            if (variable != operation.variable_names.end() && variable->id == countdown) {
                instruction.countdown_variable = variable->value;
            } else {
                constexpr std::string_view digits = "0123456789ABCDEF";
                std::string name = "VAR_0x";
                for (int shift = 12; shift >= 0; shift -= 4)
                    name.push_back(digits[(countdown >> shift) & 0x0fU]);
                instruction.countdown_variable = std::move(name);
            }
        }
    }
    if (!deferred && spec->name == "ScrCmd_CallStd") {
        if (instruction.operands.size() != 1U)
            return Result<std::monostate>::failure(
                invalid("script-member standard call operands are invalid"));
        const std::uint32_t standard_id = instruction.operands.front();
        const auto name = std::lower_bound(
            operation.std_script_names.begin(), operation.std_script_names.end(), standard_id,
            [](const SourceScriptName& candidate, std::uint32_t value) {
                return candidate.id < value;
            });
        if (name == operation.std_script_names.end() || name->id != standard_id)
            return Result<std::monostate>::failure(
                invalid("script-member standard call is absent from the source catalog"));
        instruction.call_target = "common." + name->value;
        const bool selected_target = std::any_of(
            inventory.script_members.begin(), inventory.script_members.end(),
            [&](const SourceScriptMember& candidate) {
                return std::any_of(candidate.resources.begin(), candidate.resources.end(),
                                   [&](const SourceScriptResource& resource) {
                                       return resource.resource_id == *instruction.call_target;
                                   });
            });
        if (!selected_target)
            return Result<std::monostate>::failure(
                invalid("script-member standard call target is not source selected"));
        script_targets.push_back(*instruction.call_target);
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> ScriptDecoder::resolve_apply_movement(ScriptInstruction& instruction) {
    if (instruction.operands.size() != 2U || !instruction.movement_target)
        return Result<std::monostate>::failure(
            invalid("script-member ApplyMovement operands are invalid"));
    // Actor reference normalization over
    // the decoded numeric operand: pinned specials stay symbolic,
    // variable-range operands resolve through the supplied variable
    // catalog, everything else is a literal map index.
    const std::uint32_t actor = instruction.operands.front();
    if (actor == 255U || actor == 253U || actor == 241U || actor == 0x800dU) {
        const auto special = actor == 255U   ? "player"
                             : actor == 253U ? "partner"
                             : actor == 241U ? "camera_target"
                                             : "last_talked";
        instruction.movement_actor =
            std::string("{ ref = \"actor\", special = \"") + special + "\" }";
    } else if ((actor >= 0x4000U && actor < 0x4400U) || (actor >= 0x8000U && actor < 0x8100U)) {
        const auto variable =
            std::lower_bound(operation.variable_names.begin(), operation.variable_names.end(),
                             actor, [](const SourceScriptName& candidate, std::uint32_t value) {
                                 return candidate.id < value;
                             });
        std::string name;
        if (variable != operation.variable_names.end() && variable->id == actor &&
            variable->value != "VAR_SPECIAL_LAST_TALKED") {
            name = variable->value;
        } else if (variable != operation.variable_names.end() && variable->id == actor) {
            instruction.movement_actor = "{ ref = \"actor\", special = \"last_talked\" }";
            name.clear();
        } else {
            constexpr std::string_view digits = "0123456789ABCDEF";
            name = "VAR_0x";
            for (int shift = 12; shift >= 0; shift -= 4)
                name.push_back(digits[(actor >> shift) & 0x0fU]);
        }
        if (!name.empty()) {
            const auto id = lua_string_literal(name);
            if (!id)
                return Result<std::monostate>::failure(id.error());
            instruction.movement_actor =
                "{ ref = \"actor\", mapIndex = { id = " + id.value() + ", value = \"var\" } }";
        }
    } else {
        instruction.movement_actor =
            "{ ref = \"actor\", mapIndex = " + std::to_string(actor) + " }";
    }
    const std::int64_t block_target = *instruction.movement_target;
    if (block_target < 0 || block_target > static_cast<std::int64_t>(bytes.size())) {
        instruction.movement_fragments.push_back(movement_unsupported_fragment(
            0, 0, "_" + [&] {
                std::string label{"_"};
                const auto value = static_cast<std::uint32_t>(block_target);
                constexpr std::string_view digits = "0123456789ABCDEF";
                for (int shift = 28; shift >= 0; shift -= 4)
                    label.push_back(digits[(value >> shift) & 0x0fU]);
                return label;
            }()));
    } else if (const auto cached = movement_cache.find(block_target);
               cached != movement_cache.end()) {
        instruction.movement_fragments = cached->second.first;
        instruction.movement_complete = cached->second.second;
    } else {
        if (const auto decoded = decode_movement_block(instruction, block_target); !decoded)
            return decoded;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> ScriptDecoder::decode_movement_block(ScriptInstruction& instruction,
                                                            std::int64_t block_target) {
    std::size_t block_cursor = static_cast<std::size_t>(block_target);
    bool block_terminated = false;
    while (block_cursor + 1U < bytes.size()) {
        const std::uint32_t code = u16(bytes, block_cursor);
        if (code == 254U) {
            if (block_cursor + 4U <= bytes.size())
                block_terminated = true;
            break;
        }
        const auto movement =
            std::lower_bound(operation.movement_catalog.begin(), operation.movement_catalog.end(),
                             code, [](const ScriptMovementRecord& candidate, std::uint32_t value) {
                                 return candidate.code < value;
                             });
        if (movement == operation.movement_catalog.end() || movement->code != code ||
            block_cursor + 2U + 2U * static_cast<std::size_t>(movement->args) > bytes.size())
            break;
        const std::uint32_t count = movement->args >= 1U ? u16(bytes, block_cursor + 2U) : 1U;
        block_cursor += 2U + 2U * static_cast<std::size_t>(movement->args);
        // Semantic action table for the movement format:
        // family ranges by code with mod-4 direction,
        // singles, and trajectory expansions cloned per count.
        // The supplied catalog above drives only the block walk
        // (names/arg counts).
        const auto appended = append_movement_code(code, count, instruction);
        if (!appended)
            return Result<std::monostate>::failure(appended.error());
        if (!appended.value()) {
            const auto original = lua_string_literal(movement->name);
            if (!original)
                return Result<std::monostate>::failure(original.error());
            std::string body = original.value();
            if (body.size() >= 2U && body.front() == '"' && body.back() == '"')
                body = body.substr(1U, body.size() - 2U);
            instruction.movement_fragments.push_back(
                movement_unsupported_fragment(code, count, body));
        }
    }
    instruction.movement_complete = block_terminated;
    if (!block_terminated)
        instruction.movement_fragments.push_back(
            movement_unsupported_fragment(254U, 0U, "EndMovement"));
    movement_cache.emplace(block_target,
                           std::pair{instruction.movement_fragments, block_terminated});
    return Result<std::monostate>::success();
}

Result<bool> ScriptDecoder::append_trajectory_movement(std::uint32_t code, std::uint32_t count,
                                                       ScriptInstruction& instruction) {
    if (code < 105U || code > 112U)
        return Result<bool>::success(false);
    if (code == 105U) {
        if (!append_trajectory_fragments(trajectory_105, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 106U) {
        if (!append_trajectory_fragments(trajectory_106, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 107U) {
        if (!append_trajectory_fragments(trajectory_107, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 108U) {
        if (!append_trajectory_fragments(trajectory_108, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 109U) {
        if (!append_trajectory_fragments(trajectory_109, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 110U) {
        if (!append_trajectory_fragments(trajectory_110, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 111U) {
        if (!append_trajectory_fragments(trajectory_111, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    } else if (code == 112U) {
        if (!append_trajectory_fragments(trajectory_112, count, instruction.movement_fragments,
                                         max_movement_fragments))
            return Result<bool>::failure(
                invalid("script-member movement expansion exceeds the fragment limit"));
    }
    return Result<bool>::success(true);
}

[[nodiscard]] Result<bool> append_named_movement_code(std::uint32_t code, std::uint32_t count,
                                                      ScriptInstruction& instruction) {
    const auto quoted = [](std::string_view value) { return lua_string_literal(value); };
    if (code == 67U || code == 68U || code == 75U || code == 100U || code == 102U || code == 103U ||
        code == 104U || code == 153U) {
        const auto single_name = [&]() -> Result<std::string> {
            switch (code) {
            case 67U:
                return quoted("warp_out");
            case 68U:
                return quoted("warp_in");
            case 75U:
                return quoted("exclamation");
            case 100U:
                return quoted("nurse_bow");
            case 102U:
                return quoted("give");
            case 103U:
                return quoted("question");
            case 104U:
                return quoted("receive");
            default:
                return quoted("exclamation_alt");
            }
        }();
        if (!single_name)
            return Result<bool>::failure(single_name.error());
        const std::string action =
            (code == 67U || code == 68U || code == 100U || code == 102U || code == 104U) ? "gesture"
                                                                                         : "emote";
        instruction.movement_fragments.push_back("{ action = \"" + action +
                                                 "\", name = " + single_name.value() +
                                                 ", count = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    if (code == 69U || code == 70U) {
        instruction.movement_fragments.push_back(
            std::string("{ action = \"set_visible\", visible = ") +
            (code == 70U ? "true" : "false") + " }");
        return Result<bool>::success(true);
    }
    if (code == 71U) {
        instruction.movement_fragments.push_back("{ action = \"lock_facing\" }");
        return Result<bool>::success(true);
    }
    if (code == 72U) {
        instruction.movement_fragments.push_back("{ action = \"unlock_facing\" }");
        return Result<bool>::success(true);
    }
    if (code == 73U) {
        instruction.movement_fragments.push_back("{ action = \"pause_animation\" }");
        return Result<bool>::success(true);
    }
    if (code == 74U || code == 101U) {
        instruction.movement_fragments.push_back(code == 74U ? "{ action = \"resume_animation\" }"
                                                             : "{ action = \"reveal_trainer\" }");
        return Result<bool>::success(true);
    }
    return Result<bool>::success(false);
}

[[nodiscard]] Result<bool> append_family_movement_code(std::uint32_t code, std::uint32_t count,
                                                       ScriptInstruction& instruction) {
    const auto direction = [&]() -> std::string_view {
        constexpr std::array<std::string_view, 4> directions{"north", "south", "west", "east"};
        return directions[code % 4U];
    };
    if (code == 94U || code == 95U) {
        instruction.movement_fragments.push_back(
            "{ action = \"jump\", direction = \"" + std::string(direction()) +
            "\", distance = \"farther\", speed = \"fast\", count = " + std::to_string(count) +
            " }");
        return Result<bool>::success(true);
    }
    if (code <= 3U) {
        instruction.movement_fragments.push_back("{ action = \"face\", direction = \"" +
                                                 std::string(direction()) +
                                                 "\", count = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    if (code >= 60U && code <= 66U) {
        constexpr std::array<std::uint32_t, 7> delay_ticks{1, 2, 4, 8, 15, 16, 32};
        instruction.movement_fragments.push_back(
            "{ action = \"delay\", ticks = " + std::to_string(delay_ticks[code - 60U]) +
            ", count = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    if (code >= 44U && code <= 59U) {
        const auto distance = [&]() -> std::string_view {
            return code <= 51U ? "zero" : (code <= 55U ? "near" : "far");
        }();
        const std::string speed = code >= 48U ? "fast" : "slow";
        instruction.movement_fragments.push_back("{ action = \"jump\", direction = \"" +
                                                 std::string(direction()) + "\", distance = \"" +
                                                 std::string(distance) + "\", speed = \"" + speed +
                                                 "\", count = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    if (code >= 24U && code <= 43U) {
        constexpr std::array<std::string_view, 5> speeds{"slower", "slow", "normal", "fast",
                                                         "faster"};
        instruction.movement_fragments.push_back("{ action = \"walk_in_place\", direction = \"" +
                                                 std::string(direction()) + "\", speed = \"" +
                                                 std::string(speeds[(code - 24U) / 4U]) +
                                                 "\", count = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    if ((code >= 4U && code <= 23U) || (code >= 76U && code <= 83U) ||
        (code >= 88U && code <= 91U)) {
        const auto speed = [&]() -> std::string_view {
            if (code >= 88U)
                return "run";
            if (code >= 80U)
                return "slightly_faster";
            if (code >= 76U)
                return "slightly_fast";
            switch ((code - 4U) / 4U) {
            case 0U:
                return "slower";
            case 1U:
                return "slow";
            case 2U:
                return "normal";
            case 3U:
                return "fast";
            default:
                return "faster";
            }
        }();
        instruction.movement_fragments.push_back(
            "{ action = \"walk\", direction = \"" + std::string(direction()) + "\", speed = \"" +
            std::string(speed) + "\", tiles = " + std::to_string(count) + " }");
        return Result<bool>::success(true);
    }
    return Result<bool>::success(false);
}

Result<bool> ScriptDecoder::append_movement_code(std::uint32_t code, std::uint32_t count,
                                                 ScriptInstruction& instruction) {
    auto trajectory = append_trajectory_movement(code, count, instruction);
    if (!trajectory)
        return trajectory;
    if (trajectory.value())
        return Result<bool>::success(true);
    auto named = append_named_movement_code(code, count, instruction);
    if (!named || named.value())
        return named;
    return append_family_movement_code(code, count, instruction);
}

Result<std::monostate> ScriptDecoder::decode_continuations() {
    // Retail scripts branch past their first End into later entry bodies;
    // decode justified GoTo/GoToIf targets as continuation segments until
    // every branch target names a decoded instruction. CFG
    // reachability below still restricts emission to reachable code.
    for (std::size_t guard = 0; guard <= instructions.size(); ++guard) {
        std::vector<std::uint32_t> missing_targets;
        const auto note_missing = [&](std::optional<std::uint32_t> target) {
            if (target && !known_offsets.contains(*target) &&
                std::find(missing_targets.begin(), missing_targets.end(), *target) ==
                    missing_targets.end())
                missing_targets.push_back(*target);
        };
        for (const ScriptInstruction& decoded : instructions) {
            note_missing(decoded.branch_target);
            // Call (26) and the conditional go-to opcodes (23/24/25) keep
            // their raw stored operands, so their CFG targets are justified
            // branch targets just like Call bodies.
            if ((decoded.opcode == static_cast<std::uint32_t>(Opcode::ObjectGoTo) ||
                 decoded.opcode == static_cast<std::uint32_t>(Opcode::BGGoTo) ||
                 decoded.opcode == static_cast<std::uint32_t>(Opcode::DirectionGoTo) ||
                 decoded.opcode == static_cast<std::uint32_t>(Opcode::Call)) &&
                decoded.cfg_target && *decoded.cfg_target >= 0 &&
                *decoded.cfg_target <= std::numeric_limits<std::uint32_t>::max())
                note_missing(static_cast<std::uint32_t>(*decoded.cfg_target));
        }
        if (missing_targets.empty())
            break;
        for (const std::uint32_t target : missing_targets) {
            auto segment = decode_segment(target, true);
            if (!segment)
                return Result<std::monostate>::failure(segment.error());
        }
    }

    return Result<std::monostate>::success();
}

Result<std::monostate> ScriptDecoder::compute_labels(std::uint32_t source_offset) {
    std::sort(
        instructions.begin(), instructions.end(),
        [](const ScriptInstruction& a, const ScriptInstruction& b) { return a.offset < b.offset; });
    const std::size_t entry_position = static_cast<std::size_t>(
        std::find_if(instructions.begin(), instructions.end(),
                     [&](const ScriptInstruction& i) { return i.offset == source_offset; }) -
        instructions.begin());
    entry_index = entry_position;
    constexpr std::string_view hex_digits = "0123456789ABCDEF";
    std::vector<std::uint32_t> label_targets;
    if (entry_position != 0U)
        label_targets.push_back(static_cast<std::uint32_t>(source_offset));
    for (const ScriptInstruction& instruction : instructions) {
        if (instruction.branch_target)
            label_targets.push_back(*instruction.branch_target);
        if ((instruction.opcode == static_cast<std::uint32_t>(Opcode::ObjectGoTo) ||
             instruction.opcode == static_cast<std::uint32_t>(Opcode::BGGoTo) ||
             instruction.opcode == static_cast<std::uint32_t>(Opcode::DirectionGoTo) ||
             instruction.opcode == static_cast<std::uint32_t>(Opcode::Call)) &&
            instruction.cfg_target && *instruction.cfg_target >= 0 &&
            *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max())
            label_targets.push_back(static_cast<std::uint32_t>(*instruction.cfg_target));
    }
    for (const std::uint32_t target : label_targets) {
        const bool local_target = std::any_of(
            instructions.begin(), instructions.end(),
            [&](const ScriptInstruction& candidate) { return candidate.offset == target; });
        if (!local_target)
            return Result<std::monostate>::failure(
                invalid("script-member local branch target does not name an instruction"));
        std::string digits;
        for (int shift = 28; shift >= 0; shift -= 4)
            digits.push_back(hex_digits[(target >> shift) & 0x0fU]);
        const std::size_t first_significant = digits.find_first_not_of('0');
        const std::size_t keep_from =
            first_significant == std::string::npos || digits.size() - first_significant < 4U
                ? digits.size() - 4U
                : first_significant;
        labels.emplace(target, "_" + digits.substr(keep_from));
    }
    return Result<std::monostate>::success();
}

void ScriptDecoder::compute_reachability() {
    std::map<std::uint32_t, std::size_t> index_by_offset;
    for (std::size_t index = 0; index < instructions.size(); ++index)
        index_by_offset[instructions[index].offset] = index;
    reachable.assign(instructions.size(), false);
    std::vector<std::size_t> pending{entry_index};
    reachable[entry_index] = true;
    const auto reachable_target =
        [&](const ScriptInstruction& candidate) -> std::optional<std::size_t> {
        if (!candidate.cfg_target || *candidate.cfg_target < 0 ||
            *candidate.cfg_target > std::numeric_limits<std::uint32_t>::max())
            return std::nullopt;
        const auto found = index_by_offset.find(static_cast<std::uint32_t>(*candidate.cfg_target));
        return found == index_by_offset.end() ? std::nullopt
                                              : std::optional<std::size_t>(found->second);
    };
    while (!pending.empty()) {
        const std::size_t index = pending.back();
        pending.pop_back();
        const ScriptInstruction& candidate = instructions[index];
        const auto visit = [&](std::optional<std::size_t> target) {
            if (target && !reachable[*target]) {
                reachable[*target] = true;
                pending.push_back(*target);
            }
        };
        const std::optional<std::size_t> fallthrough = index + 1U < instructions.size()
                                                           ? std::optional<std::size_t>(index + 1U)
                                                           : std::nullopt;
        switch (candidate.opcode) {
        case static_cast<std::uint32_t>(Opcode::GoTo):
            visit(reachable_target(candidate));
            break;
        case static_cast<std::uint32_t>(Opcode::ObjectGoTo):
        case static_cast<std::uint32_t>(Opcode::BGGoTo):
        case static_cast<std::uint32_t>(Opcode::DirectionGoTo):
        case static_cast<std::uint32_t>(Opcode::Call):
        case static_cast<std::uint32_t>(Opcode::GoToIf):
        case static_cast<std::uint32_t>(Opcode::CallIf):
            visit(fallthrough);
            visit(reachable_target(candidate));
            break;
        case static_cast<std::uint32_t>(Opcode::Return):
        case static_cast<std::uint32_t>(Opcode::End):
            break;
        default:
            visit(fallthrough);
            break;
        }
    }
}

} // namespace

Result<DecodedScript> decode_script_member_instructions(
    const SourceInventory& inventory, const SourceScriptResource& planned_resource,
    const ScriptMemberOperation& operation, std::uint32_t member_id,
    std::size_t member_script_count, std::span<const std::byte> bytes) {
    if (inventory.script_generation_key.size() != 40U || inventory.script_marker.empty() ||
        inventory.script_member_schema.empty())
        return Result<DecodedScript>::failure(
            invalid("script-member requires a complete source-plan identity"));
    if (bytes.size() < 8U || member_script_count > (bytes.size() - 4U) / 4U ||
        u16(bytes, member_script_count * 4U) != 0xfd13U)
        return Result<DecodedScript>::failure(invalid("script-member entry table is malformed"));
    const std::size_t entry_offset = static_cast<std::size_t>(planned_resource.script_index) * 4U;
    if (entry_offset > bytes.size() || bytes.size() - entry_offset < 4U)
        return Result<DecodedScript>::failure(invalid("script-member entry table is truncated"));
    const std::size_t relative = u32(bytes, entry_offset);
    if (relative > bytes.size() - entry_offset - 4U)
        return Result<DecodedScript>::failure(
            invalid("script-member entry points outside its source bytes"));
    const std::size_t source_offset = entry_offset + 4U + relative;
    if (source_offset > bytes.size() || bytes.size() - source_offset < 2U)
        return Result<DecodedScript>::failure(invalid("script-member instruction is truncated"));
    ScriptDecoder decoder{inventory, operation, bytes, member_id};
    const auto first_segment = decoder.decode_segment(source_offset, false);
    if (!first_segment)
        return Result<DecodedScript>::failure(first_segment.error());
    if (!first_segment.value() || decoder.instructions.empty())
        return Result<DecodedScript>::failure(
            invalid("script-member instruction stream has no End command"));
    if (const auto continuations = decoder.decode_continuations(); !continuations)
        return Result<DecodedScript>::failure(continuations.error());
    if (const auto labels_computed =
            decoder.compute_labels(static_cast<std::uint32_t>(source_offset));
        !labels_computed)
        return Result<DecodedScript>::failure(labels_computed.error());
    decoder.compute_reachability();
    std::sort(decoder.audio_sequences.begin(), decoder.audio_sequences.end());
    decoder.audio_sequences.erase(
        std::unique(decoder.audio_sequences.begin(), decoder.audio_sequences.end()),
        decoder.audio_sequences.end());
    std::sort(decoder.script_targets.begin(), decoder.script_targets.end());
    decoder.script_targets.erase(
        std::unique(decoder.script_targets.begin(), decoder.script_targets.end()),
        decoder.script_targets.end());
    DecodedScript decoded;
    decoded.source_offset = static_cast<std::uint32_t>(source_offset);
    decoded.entry_index = decoder.entry_index;
    decoded.instructions = std::move(decoder.instructions);
    decoded.labels = std::move(decoder.labels);
    decoded.reachable = std::move(decoder.reachable);
    decoded.audio_sequences = std::move(decoder.audio_sequences);
    decoded.script_targets = std::move(decoder.script_targets);
    return Result<DecodedScript>::success(std::move(decoded));
}

} // namespace portemon::runtime::producer::operation_detail
