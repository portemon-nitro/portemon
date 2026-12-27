// Reachability analysis and semantic lowering for NNS SSEQ command streams:
// only reachable commands decode, branch targets resolve to instruction
// indices, the FE track mask allocates open-track destinations, and
// unreachable bytes never fail the build.
#include "runtime/src/producer/audio/sseq.hpp"

#include <algorithm>
#include <array>
#include <limits>
#include <map>
#include <set>
#include <string>
#include <utility>

namespace portemon::runtime::producer::audio {
namespace {

Result<SseqProgram> invalid(std::string message) {
    return Result<SseqProgram>::failure(Error{ErrorCode::invalid_input, std::move(message)});
}

template <typename T> Result<T> invalid_value(std::string message) {
    return Result<T>::failure(Error{ErrorCode::invalid_input, std::move(message)});
}

Result<std::uint32_t> byte_at(std::span<const std::byte> bytes, std::size_t offset) {
    if (offset >= bytes.size())
        return invalid_value<std::uint32_t>("SSEQ command operand is truncated");
    return Result<std::uint32_t>::success(
        static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset])));
}

Result<std::uint32_t> u16_at(std::span<const std::byte> bytes, std::size_t offset) {
    auto low = byte_at(bytes, offset);
    if (!low)
        return low;
    auto high = byte_at(bytes, offset + 1U);
    if (!high)
        return high;
    return Result<std::uint32_t>::success(low.value() | (high.value() << 8U));
}

Result<std::uint32_t> u24_at(std::span<const std::byte> bytes, std::size_t offset) {
    auto low = byte_at(bytes, offset);
    if (!low)
        return low;
    auto mid = byte_at(bytes, offset + 1U);
    if (!mid)
        return mid;
    auto high = byte_at(bytes, offset + 2U);
    if (!high)
        return high;
    return Result<std::uint32_t>::success(low.value() | (mid.value() << 8U) |
                                          (high.value() << 16U));
}

std::int32_t to_s16_word(std::uint32_t value) {
    return value >= 0x8000U ? static_cast<std::int32_t>(value) - 0x10000
                            : static_cast<std::int32_t>(value);
}

enum class OperandMode : std::uint8_t { plain, random, variable };
enum class OperandWidth : std::uint8_t { varlen, u8, u16 };

Result<SseqOperand> read_varlen(std::span<const std::byte> bytes, std::size_t& position) {
    std::int64_t value = 0;
    while (position < bytes.size()) {
        auto byte = byte_at(bytes, position);
        if (!byte)
            return invalid_value<SseqOperand>("SSEQ variable-length operand is truncated");
        ++position;
        const std::int64_t part = static_cast<std::int64_t>(byte.value() % 128U);
        if (value > (std::numeric_limits<std::int64_t>::max() - part) / 128)
            return invalid_value<SseqOperand>("SSEQ variable-length operand is out of range");
        value = value * 128 + part;
        if (byte.value() < 128U) {
            SseqOperand operand;
            operand.plain = value;
            return Result<SseqOperand>::success(operand);
        }
    }
    return invalid_value<SseqOperand>("SSEQ variable-length operand is unterminated");
}

Result<SseqOperand> parse_value(std::span<const std::byte> bytes, std::size_t& position,
                                OperandMode mode, OperandWidth width) {
    if (mode == OperandMode::random) {
        auto lo = u16_at(bytes, position);
        if (!lo)
            return invalid_value<SseqOperand>("SSEQ random operand is truncated");
        auto hi = u16_at(bytes, position + 2U);
        if (!hi)
            return invalid_value<SseqOperand>("SSEQ random operand is truncated");
        position += 4U;
        SseqOperand operand;
        operand.kind = SseqOperand::Kind::random;
        operand.lo = static_cast<std::int32_t>(lo.value());
        operand.hi = to_s16_word(hi.value());
        return Result<SseqOperand>::success(operand);
    }
    if (mode == OperandMode::variable) {
        auto var = byte_at(bytes, position);
        if (!var)
            return invalid_value<SseqOperand>("SSEQ variable operand is truncated");
        ++position;
        SseqOperand operand;
        operand.kind = SseqOperand::Kind::variable;
        operand.var = var.value();
        return Result<SseqOperand>::success(operand);
    }
    if (width == OperandWidth::varlen)
        return read_varlen(bytes, position);
    if (width == OperandWidth::u8) {
        auto value = byte_at(bytes, position);
        if (!value)
            return invalid_value<SseqOperand>("SSEQ byte operand is truncated");
        ++position;
        SseqOperand operand;
        operand.plain = static_cast<std::int64_t>(value.value());
        return Result<SseqOperand>::success(operand);
    }
    auto value = u16_at(bytes, position);
    if (!value)
        return invalid_value<SseqOperand>("SSEQ word operand is truncated");
    position += 2U;
    SseqOperand operand;
    operand.plain = static_cast<std::int64_t>(value.value());
    return Result<SseqOperand>::success(operand);
}

struct Command final {
    std::size_t offset{};
    std::uint32_t opcode{};
    bool conditional{};
    std::size_t next{};
    std::uint32_t velocity{};
    std::optional<std::uint32_t> track;
    std::optional<std::uint32_t> target;
    std::optional<std::uint32_t> var;
    SseqOperand value;
};

Result<Command> decode_command(std::span<const std::byte> bytes, std::size_t offset) {
    auto fail = [](std::string message) { return invalid_value<Command>(std::move(message)); };
    OperandMode mode = OperandMode::plain;
    Command command;
    command.offset = offset;
    std::size_t position = offset;
    auto opcode = byte_at(bytes, position);
    if (!opcode)
        return fail("SSEQ command is truncated");
    ++position;
    std::uint32_t cmd = opcode.value();
    if (cmd == 0xA2U) {
        command.conditional = true;
        auto next_byte = byte_at(bytes, position);
        if (!next_byte)
            return fail("SSEQ conditional command is truncated");
        ++position;
        cmd = next_byte.value();
    }
    if (cmd == 0xA0U) {
        mode = OperandMode::random;
        auto next_byte = byte_at(bytes, position);
        if (!next_byte)
            return fail("SSEQ random command is truncated");
        ++position;
        cmd = next_byte.value();
    } else if (cmd == 0xA1U) {
        mode = OperandMode::variable;
        auto next_byte = byte_at(bytes, position);
        if (!next_byte)
            return fail("SSEQ variable command is truncated");
        ++position;
        cmd = next_byte.value();
    }
    command.opcode = cmd;
    if (cmd < 0x80U) {
        auto velocity = byte_at(bytes, position);
        if (!velocity)
            return fail("SSEQ note velocity is truncated");
        ++position;
        command.velocity = velocity.value();
        auto duration = parse_value(bytes, position, mode, OperandWidth::varlen);
        if (!duration)
            return fail(duration.error().context);
        command.value = duration.value();
    } else if (cmd <= 0x8FU) {
        auto value = parse_value(bytes, position, mode, OperandWidth::varlen);
        if (!value)
            return fail(value.error().context);
        command.value = value.value();
    } else if (cmd <= 0x9FU) {
        if (cmd == 0x93U) {
            auto track = byte_at(bytes, position);
            if (!track)
                return fail("SSEQ open-track operand is truncated");
            auto target = u24_at(bytes, position + 1U);
            if (!target)
                return fail("SSEQ open-track target is truncated");
            command.track = track.value();
            command.target = target.value();
            position += 4U;
        } else if (cmd == 0x94U || cmd == 0x95U) {
            auto target = u24_at(bytes, position);
            if (!target)
                return fail("SSEQ branch target is truncated");
            command.target = target.value();
            position += 3U;
        }
    } else if (cmd <= 0xAFU) {
        // Reserved zero-operand forms consume nothing.
    } else if (cmd <= 0xBFU) {
        auto var = byte_at(bytes, position);
        if (!var)
            return fail("SSEQ variable-operation number is truncated");
        ++position;
        command.var = var.value();
        auto value = parse_value(bytes, position, mode, OperandWidth::u16);
        if (!value)
            return fail(value.error().context);
        command.value = value.value();
    } else if (cmd <= 0xDFU) {
        auto value = parse_value(bytes, position, mode, OperandWidth::u8);
        if (!value)
            return fail(value.error().context);
        command.value = value.value();
    } else if (cmd <= 0xEFU) {
        auto value = parse_value(bytes, position, mode, OperandWidth::u16);
        if (!value)
            return fail(value.error().context);
        command.value = value.value();
    }
    command.next = position;
    return Result<Command>::success(command);
}

struct Frame final {
    bool loop{};
    std::size_t return_offset{};
    std::string count_class;
};

using Stack = std::vector<Frame>;

std::string stack_key(const Stack& stack) {
    std::string key;
    for (const Frame& frame : stack) {
        if (!key.empty())
            key += ";";
        key += frame.loop ? "loop" : "call";
        key += ":";
        key += std::to_string(frame.return_offset);
        key += ":";
        key += frame.count_class;
    }
    return key;
}

std::string classify_loop_count(const SseqOperand& value) {
    if (value.kind != SseqOperand::Kind::plain)
        return "unknown";
    const std::int64_t count = value.plain % 256;
    if (count == 0)
        return "zero";
    if (count == 1)
        return "one";
    return "many";
}

struct State final {
    std::size_t offset{};
    Stack stack;
    std::uint32_t track_slot{};
};

Stack popped(const Stack& stack) {
    Stack result = stack;
    result.pop_back();
    return result;
}

Stack pushed(const Stack& stack, Frame frame) {
    Stack result = stack;
    result.push_back(std::move(frame));
    return result;
}

struct Analysis final {
    std::size_t data_offset{};
    std::size_t entry_offset{};
    std::optional<std::uint32_t> track_mask;
    std::map<std::size_t, Command> commands;
    std::set<std::size_t> branch_targets;
};

struct AnalysisWorkspace final {
    std::span<const std::byte> bytes;
    std::size_t data_offset = 0;
    Analysis analysis;
    std::vector<State> queue;
    std::map<std::uint32_t, bool> track_started{{0U, true}};
    std::map<std::uint32_t, std::map<std::string, Stack>> track_stacks{
        {0U, std::map<std::string, Stack>{{"", Stack{}}}}};
    std::map<std::uint32_t, std::vector<std::size_t>> reopen_targets;
    std::set<std::string> seen_states;

    void add_successor(std::size_t offset, Stack stack, std::uint32_t slot) {
        queue.push_back(State{offset, std::move(stack), slot});
    }

    std::optional<Error> process(State state) {
        if (state.offset >= bytes.size())
            return std::nullopt;
        const std::string key = std::to_string(state.offset) + "|" +
                                std::to_string(state.track_slot) + "|" + stack_key(state.stack);
        if (!seen_states.insert(key).second)
            return std::nullopt;
        if (seen_states.size() > bytes.size() * 32U + 4096U ||
            queue.size() > bytes.size() * 64U + 8192U)
            return Error{ErrorCode::invalid_input, "SSEQ analysis state count exceeds its bound"};
        register_stack(state);
        const auto found = analysis.commands.find(state.offset);
        Command command;
        if (found == analysis.commands.end()) {
            auto decoded = decode_command(bytes, state.offset);
            if (!decoded)
                return decoded.error();
            command = decoded.value();
            analysis.commands.emplace(state.offset, command);
        } else {
            command = found->second;
        }
        return dispatch(state, command);
    }

    void register_stack(const State& state) {
        auto& stacks = track_stacks[state.track_slot];
        const std::string frame_key = stack_key(state.stack);
        if (stacks.contains(frame_key))
            return;
        stacks.emplace(frame_key, state.stack);
        const auto reopen = reopen_targets.find(state.track_slot);
        if (reopen != reopen_targets.end())
            for (const std::size_t target : reopen->second)
                add_successor(target, state.stack, state.track_slot);
    }

    void skipped(const State& state, const Command& command) {
        add_successor(command.next, state.stack, state.track_slot);
    }

    std::optional<Error> dispatch(const State& state, const Command& command) {
        const std::uint32_t opcode = command.opcode;
        if (opcode == 0x93U)
            handle_open_track(state, command);
        else if (opcode == 0x94U || opcode == 0x95U || opcode == 0xFDU)
            handle_branch(state, command);
        else if (opcode == 0xD4U || opcode == 0xFCU)
            handle_loop(state, command);
        else if (opcode != 0xFFU)
            add_successor(command.next, state.stack, state.track_slot);
        else if (command.conditional)
            skipped(state, command);
        return std::nullopt;
    }

    void handle_open_track(const State& state, const Command& command) {
        add_successor(command.next, state.stack, state.track_slot);
        const std::uint32_t track = command.track.value_or(0U);
        if (track == state.track_slot)
            return;
        analysis.branch_targets.insert(command.offset);
        const bool retained = track_started[track];
        track_started[track] = true;
        const std::size_t absolute = data_offset + command.target.value_or(0U);
        if (retained) {
            const auto stacks = track_stacks.find(track);
            if (stacks != track_stacks.end())
                for (const auto& [frame_key, destination] : stacks->second)
                    add_successor(absolute, destination, track);
            reopen_targets[track].push_back(absolute);
        } else {
            add_successor(absolute, {}, track);
        }
    }

    void handle_branch(const State& state, const Command& command) {
        const std::uint32_t opcode = command.opcode;
        if (command.conditional)
            skipped(state, command);
        if (opcode == 0x94U) {
            analysis.branch_targets.insert(command.offset);
            add_successor(data_offset + command.target.value_or(0U), state.stack, state.track_slot);
        } else if (opcode == 0x95U) {
            if (state.stack.size() < 3U) {
                analysis.branch_targets.insert(command.offset);
                add_successor(data_offset + command.target.value_or(0U),
                              pushed(state.stack, Frame{false, command.next, ""}),
                              state.track_slot);
            } else {
                skipped(state, command);
            }
        } else { // 0xFD return
            if (state.stack.empty())
                add_successor(command.next, state.stack, state.track_slot);
            else
                add_successor(state.stack.back().return_offset, popped(state.stack),
                              state.track_slot);
        }
    }

    void handle_loop(const State& state, const Command& command) {
        if (command.conditional)
            skipped(state, command);
        if (command.opcode == 0xD4U) {
            if (state.stack.size() < 3U)
                add_successor(command.next,
                              pushed(state.stack,
                                     Frame{true, command.next, classify_loop_count(command.value)}),
                              state.track_slot);
            else
                skipped(state, command);
            return;
        }
        // 0xFC loop end
        if (state.stack.empty()) {
            add_successor(command.next, state.stack, state.track_slot);
        } else if (!state.stack.back().loop) {
            add_successor(command.next, state.stack, state.track_slot);
            add_successor(state.stack.back().return_offset, state.stack, state.track_slot);
        } else if (state.stack.back().count_class == "zero") {
            add_successor(state.stack.back().return_offset, state.stack, state.track_slot);
        } else if (state.stack.back().count_class == "one") {
            add_successor(command.next, popped(state.stack), state.track_slot);
        } else {
            add_successor(state.stack.back().return_offset, state.stack, state.track_slot);
            add_successor(command.next, popped(state.stack), state.track_slot);
        }
    }
};

Result<Analysis> analyze(std::span<const std::byte> bytes) {
    if (bytes.size() < 0x1CU)
        return invalid_value<Analysis>("SSEQ is shorter than its data offset field");
    const auto byte_value = [&bytes](std::size_t offset) {
        return static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(bytes[offset]));
    };
    const std::size_t data_offset = byte_value(0x18U) | (byte_value(0x19U) << 8U) |
                                    (byte_value(0x1AU) << 16U) | (byte_value(0x1BU) << 24U);
    if (data_offset < 0x1CU || data_offset > bytes.size())
        return invalid_value<Analysis>("SSEQ data offset lies outside the file");
    AnalysisWorkspace workspace;
    workspace.bytes = bytes;
    workspace.data_offset = data_offset;
    workspace.analysis.data_offset = data_offset;
    std::size_t position = data_offset;
    if (position < bytes.size() && byte_value(position) == 0xFEU) {
        if (position + 3U > bytes.size())
            return invalid_value<Analysis>("SSEQ track mask is truncated");
        workspace.analysis.track_mask =
            byte_value(position + 1U) | (byte_value(position + 2U) << 8U);
        position += 3U;
    }
    workspace.analysis.entry_offset = position;
    if (position >= bytes.size())
        return invalid_value<Analysis>("SSEQ contains no commands");

    workspace.queue.push_back(State{position, {}, 0U});
    while (!workspace.queue.empty()) {
        State state = std::move(workspace.queue.back());
        workspace.queue.pop_back();
        if (auto failed = workspace.process(std::move(state)))
            return invalid_value<Analysis>(failed->context);
    }
    return Result<Analysis>::success(std::move(workspace.analysis));
}

bool is_reserved_nop(std::uint32_t opcode) {
    static constexpr std::array<std::pair<std::uint32_t, std::uint32_t>, 11> ranges{{
        {0x82U, 0x8FU},
        {0x90U, 0x92U},
        {0x96U, 0x9FU},
        {0xA3U, 0xAFU},
        {0xB7U, 0xB7U},
        {0xBEU, 0xBFU},
        {0xD8U, 0xDFU},
        {0xE2U, 0xE2U},
        {0xE4U, 0xEFU},
        {0xF0U, 0xFBU},
        {0xFEU, 0xFEU},
    }};
    return std::any_of(ranges.begin(), ranges.end(), [opcode](const auto& range) {
        return opcode >= range.first && opcode <= range.second;
    });
}

std::optional<std::string_view> semantic_op(std::uint32_t opcode) {
    switch (opcode) {
    case 0xB0U:
        return std::string_view{"setvar"};
    case 0xB1U:
        return std::string_view{"addvar"};
    case 0xB2U:
        return std::string_view{"subvar"};
    case 0xB3U:
        return std::string_view{"mulvar"};
    case 0xB4U:
        return std::string_view{"divvar"};
    case 0xB5U:
        return std::string_view{"shiftvar"};
    case 0xB6U:
        return std::string_view{"randomvar"};
    case 0xB8U:
    case 0xB9U:
    case 0xBAU:
    case 0xBBU:
    case 0xBCU:
    case 0xBDU:
        return std::string_view{"compare"};
    case 0xC0U:
        return std::string_view{"pan"};
    case 0xC1U:
        return std::string_view{"volume"};
    case 0xC2U:
        return std::string_view{"master_volume"};
    case 0xC3U:
        return std::string_view{"transpose"};
    case 0xC4U:
        return std::string_view{"pitch_bend"};
    case 0xC5U:
        return std::string_view{"pitch_bend_range"};
    case 0xC6U:
        return std::string_view{"priority"};
    case 0xC7U:
        return std::string_view{"note_wait"};
    case 0xC8U:
        return std::string_view{"tie"};
    case 0xC9U:
        return std::string_view{"portamento_key"};
    case 0xCAU:
        return std::string_view{"mod_depth"};
    case 0xCBU:
        return std::string_view{"mod_speed"};
    case 0xCCU:
        return std::string_view{"mod_type"};
    case 0xCDU:
        return std::string_view{"mod_range"};
    case 0xCEU:
        return std::string_view{"portamento"};
    case 0xCFU:
        return std::string_view{"portamento_time"};
    case 0xD0U:
        return std::string_view{"attack"};
    case 0xD1U:
        return std::string_view{"decay"};
    case 0xD2U:
        return std::string_view{"sustain"};
    case 0xD3U:
        return std::string_view{"release"};
    case 0xD4U:
        return std::string_view{"loop_begin"};
    case 0xD5U:
        return std::string_view{"expression"};
    case 0xD7U:
        return std::string_view{"mute"};
    case 0xE0U:
        return std::string_view{"mod_delay"};
    case 0xE1U:
        return std::string_view{"tempo"};
    case 0xE3U:
        return std::string_view{"sweep"};
    case 0xFCU:
        return std::string_view{"loop_end"};
    case 0xFDU:
        return std::string_view{"return"};
    case 0xFFU:
        return std::string_view{"end"};
    default:
        return std::nullopt;
    }
}

bool plain_amount_op(std::string_view op) {
    static constexpr std::array<std::string_view, 22> ops{
        "pan",       "volume",    "master_volume",  "pitch_bend_range", "priority",
        "note_wait", "tie",       "portamento_key", "mod_depth",        "mod_speed",
        "mod_type",  "mod_range", "portamento",     "portamento_time",  "attack",
        "decay",     "sustain",   "release",        "expression",       "mute",
        "mod_delay", "tempo"};
    return std::find(ops.begin(), ops.end(), op) != ops.end();
}

SseqOperand normalize_value(SseqOperand value) {
    if (value.kind == SseqOperand::Kind::random) {
        // lo keeps the raw unsigned word from the decoder and narrows here;
        // hi was already decoded as a signed word.
        value.lo = to_s16_word(static_cast<std::uint32_t>(value.lo));
    }
    return value;
}

SseqOperand narrowed_s16(SseqOperand value) {
    value = normalize_value(value);
    if (value.kind == SseqOperand::Kind::plain && value.plain >= 0x8000)
        value.plain -= 0x10000;
    return value;
}

SseqOperand narrowed_s8(SseqOperand value) {
    value = normalize_value(value);
    if (value.kind == SseqOperand::Kind::plain && value.plain >= 0x80)
        value.plain -= 0x100;
    return value;
}

bool track_allocated(std::uint32_t mask, std::uint32_t track) {
    if (track >= 16U)
        return false;
    return ((mask >> track) & 1U) == 1U;
}

} // namespace

namespace {

Result<std::uint32_t> resolve_sseq_target(const Analysis& analysis,
                                          const std::map<std::size_t, std::uint32_t>& index_of,
                                          const Command& command) {
    const std::size_t absolute = analysis.data_offset + command.target.value_or(0U);
    const auto found = index_of.find(absolute);
    if (found == index_of.end())
        return invalid_value<std::uint32_t>("SSEQ branch target at offset " +
                                            std::to_string(absolute) +
                                            " is not an instruction boundary");
    return Result<std::uint32_t>::success(found->second);
}

std::optional<std::string> sseq_op_name(std::uint32_t opcode) {
    if (const auto semantic = semantic_op(opcode))
        return std::string(*semantic);
    if (opcode < 0x80U)
        return "note";
    if (opcode == 0x80U)
        return "wait";
    if (opcode == 0x81U)
        return "program";
    if (opcode == 0x93U)
        return "open_track";
    if (opcode == 0x94U)
        return "jump";
    if (opcode == 0x95U)
        return "call";
    if (is_reserved_nop(opcode))
        return "nop";
    return std::nullopt;
}

Result<SseqInstruction> lower_sseq_command(const Command& command, std::size_t offset,
                                           const Analysis& analysis,
                                           const std::map<std::size_t, std::uint32_t>& index_of) {
    const std::uint32_t opcode = command.opcode;
    auto name = sseq_op_name(opcode);
    if (!name)
        return invalid_value<SseqInstruction>("SSEQ uses an unsupported command at offset " +
                                              std::to_string(offset) + " (opcode " +
                                              std::to_string(opcode) + ")");
    std::string op = *name;
    SseqInstruction instruction;
    instruction.conditional = command.conditional;
    const bool target_executable = analysis.branch_targets.contains(offset);
    if (op == "note") {
        instruction.key = opcode;
        instruction.velocity = std::min(command.velocity, 0x7FU);
        instruction.duration = normalize_value(command.value);
    } else if (op == "wait") {
        instruction.duration = normalize_value(command.value);
    } else if (op == "program") {
        instruction.program = normalize_value(command.value);
    } else if (op == "open_track") {
        if (target_executable) {
            if (!analysis.track_mask ||
                !track_allocated(*analysis.track_mask, command.track.value_or(0U)))
                return invalid_value<SseqInstruction>(
                    "SSEQ open-track destination is not allocated by the track mask");
            auto target = resolve_sseq_target(analysis, index_of, command);
            if (!target)
                return invalid_value<SseqInstruction>(target.error().context);
            instruction.target = target.value();
            instruction.track = command.track;
        } else {
            op = "nop";
        }
    } else if (op == "jump" || op == "call") {
        if (target_executable) {
            auto target = resolve_sseq_target(analysis, index_of, command);
            if (!target)
                return invalid_value<SseqInstruction>(target.error().context);
            instruction.target = target.value();
        } else if (op == "call") {
            op = "nop";
        }
    } else if (op != "nop" && opcode >= 0xB0U && opcode <= 0xBFU) {
        instruction.var = command.var;
        instruction.amount = narrowed_s16(command.value);
        if (op == "compare") {
            switch (opcode) {
            case 0xB8U:
                instruction.condition = "eq";
                break;
            case 0xB9U:
                instruction.condition = "ge";
                break;
            case 0xBAU:
                instruction.condition = "gt";
                break;
            case 0xBBU:
                instruction.condition = "le";
                break;
            case 0xBCU:
                instruction.condition = "lt";
                break;
            default:
                instruction.condition = "ne";
                break;
            }
        }
    } else if (op != "nop" && opcode >= 0xC0U && opcode <= 0xEFU) {
        if (op == "loop_begin") {
            instruction.count = normalize_value(command.value);
        } else if (op == "transpose" || op == "pitch_bend") {
            instruction.amount = narrowed_s8(command.value);
        } else if (op == "sweep") {
            instruction.amount = narrowed_s16(command.value);
        } else if (plain_amount_op(op)) {
            instruction.amount = normalize_value(command.value);
        }
    }
    instruction.op = std::move(op);
    return Result<SseqInstruction>::success(std::move(instruction));
}

} // namespace

Result<SseqProgram> lower_sseq(std::span<const std::byte> bytes) {
    auto analyzed = analyze(bytes);
    if (!analyzed)
        return invalid(analyzed.error().context);
    const Analysis& analysis = analyzed.value();

    std::map<std::size_t, std::uint32_t> index_of;
    std::vector<std::size_t> emitted;
    for (const auto& [offset, command] : analysis.commands) {
        if (command.opcode == 0xD6U)
            continue;
        index_of.emplace(offset, static_cast<std::uint32_t>(emitted.size() + 1U));
        emitted.push_back(offset);
    }

    SseqProgram program;
    program.instructions.reserve(emitted.size());
    for (const std::size_t offset : emitted) {
        auto instruction =
            lower_sseq_command(analysis.commands.at(offset), offset, analysis, index_of);
        if (!instruction)
            return invalid(instruction.error().context);
        program.instructions.push_back(std::move(instruction).value());
    }

    const auto entry = index_of.find(analysis.entry_offset);
    if (entry == index_of.end())
        return invalid("SSEQ entry lands on a dropped instruction");
    program.entry = entry->second;
    program.initial_track_mask = 1U + (analysis.track_mask ? (*analysis.track_mask & ~1U) : 0U);
    return Result<SseqProgram>::success(std::move(program));
}

} // namespace portemon::runtime::producer::audio
