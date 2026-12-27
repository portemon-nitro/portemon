// Front-picture animation compilation (see picture_tracks.hpp).
//
// The recurrence below transcribes the retail ROM's picture animation
// runner: the motion task word stream (registers, accumulators,
// channels, loops), the palette fade stepper, and the frame-script
// lane, ticked together until teardown or a repeated complete state.
// Arithmetic is 32-bit two's-complement with truncating division.
#include "runtime/src/producer/ui/picture_tracks.hpp"

#include "runtime/src/codec/hash.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <optional>
#include <set>
#include <utility>

namespace portemon::runtime::producer::picture_tracks {
namespace {

using i32 = std::int32_t;
using i64 = std::int64_t;

constexpr i32 attr_x = 0;
constexpr i32 attr_y = 1;
constexpr i32 attr_zrot = 9;
constexpr i32 attr_affinew = 12;
constexpr i32 attr_affineh = 13;
constexpr i32 attr_visible = 14;
constexpr i32 attr_fade = 30;
constexpr i32 attr_fade_color = 31;
constexpr i32 attr_fade_bldy = 32;
constexpr i32 attr_fade_bldy_target = 33;
constexpr i32 attr_fade_speed = 34;

constexpr i64 affine_unit = 256;
constexpr i64 tick_budget = 65536;
constexpr std::size_t record_count = 494;
constexpr std::size_t record_size = 89;
constexpr std::size_t entry_size = 43;
constexpr std::size_t script_count = 10;
constexpr i32 program_fallback_limit = 143;

[[nodiscard]] Error malformed(const char* context) {
    return Error{ErrorCode::invalid_input, context};
}

template <typename T> [[nodiscard]] Result<T> failure(const char* context) {
    return Result<T>::failure(malformed(context));
}

[[nodiscard]] i32 to_s32(i64 value) { return static_cast<i32>(static_cast<std::uint32_t>(value)); }

[[nodiscard]] i32 add32(i64 left, i64 right) { return to_s32(left + right); }

[[nodiscard]] i32 mul32(i64 left, i64 right) {
    const std::uint64_t product = static_cast<std::uint64_t>(static_cast<std::uint32_t>(left)) *
                                  static_cast<std::uint64_t>(static_cast<std::uint32_t>(right));
    return static_cast<i32>(static_cast<std::uint32_t>(product));
}

[[nodiscard]] Result<i64> div32(i64 left, i64 right) {
    if (right == 0)
        return failure<i64>("picture motion division by zero");
    return Result<i64>::success(left / right);
}

[[nodiscard]] i32 asr32(i32 value, int shift) { return value >> shift; }

[[nodiscard]] i32 wrap_u16(i64 value) {
    return static_cast<i32>(static_cast<std::uint32_t>(value) & 0xFFFFU);
}

[[nodiscard]] i32 low_byte(i64 value) {
    return static_cast<i32>(static_cast<std::uint32_t>(value) & 0xFFU);
}

[[nodiscard]] i32 sin_table(i32 index) {
    return static_cast<i32>(std::floor(
        std::sin((static_cast<double>(index) * 2.0 * 3.14159265358979323846) / 4096.0) * 4096.0 +
        0.5));
}

[[nodiscard]] i32 cos_table(i32 index) {
    return static_cast<i32>(std::floor(
        std::cos((static_cast<double>(index) * 2.0 * 3.14159265358979323846) / 4096.0) * 4096.0 +
        0.5));
}

struct Record final {
    std::uint8_t cry_delay = 0;
    std::uint8_t program = 0;
    i32 motion_delay = 0;
    struct Step final {
        i32 next = 0;
        i32 duration = 0;
        i32 x_offset = 0;
        i32 auxiliary = 0;
    };
    std::array<Step, script_count> script{};
    i32 placement_x = 0;
    i32 placement_y = 0;
    std::uint8_t shadow_size = 0;
};

[[nodiscard]] i32 s8(std::uint8_t byte) {
    return byte >= 128 ? static_cast<i32>(byte) - 256 : static_cast<i32>(byte);
}

[[nodiscard]] Result<Record> decode_record_at(std::span<const std::byte> member,
                                              std::uint32_t species, std::size_t entry_index) {
    if (member.size() != record_count * record_size)
        return failure<Record>("picture metadata has an unexpected size");
    if (species >= record_count)
        return failure<Record>("the species selects no metadata record");
    if (entry_index > 1U)
        return failure<Record>("the entry selects no metadata record");
    const std::size_t species_base = static_cast<std::size_t>(species) * record_size;
    const std::size_t base = species_base + entry_index * entry_size;
    const auto byte_at = [&member](std::size_t at) -> std::uint8_t {
        return static_cast<std::uint8_t>(member[at]);
    };
    Record record;
    record.cry_delay = byte_at(base);
    record.program = byte_at(base + 1U);
    record.motion_delay = byte_at(base + 2U);
    for (std::size_t index = 0; index < script_count; ++index) {
        const std::size_t offset = base + 3U + index * 4U;
        record.script[index] = Record::Step{s8(byte_at(offset)), byte_at(offset + 1U),
                                            s8(byte_at(offset + 2U)), s8(byte_at(offset + 3U))};
    }
    const std::size_t tail = species_base + entry_size * 2U;
    record.placement_x = s8(byte_at(tail));
    record.placement_y = s8(byte_at(tail + 1U));
    record.shadow_size = byte_at(tail + 2U);
    return Result<Record>::success(record);
}

[[nodiscard]] Result<Record> decode_record(std::span<const std::byte> member,
                                           std::uint32_t species) {
    return decode_record_at(member, species, 0U);
}

[[nodiscard]] ScriptRecord script_record_of(const Record& record) {
    ScriptRecord script;
    script.cry_delay = record.cry_delay;
    for (std::size_t index = 0; index < script_count; ++index) {
        script.steps[index] =
            ScriptStep{record.script[index].next, record.script[index].duration,
                       record.script[index].x_offset, record.script[index].auxiliary};
    }
    return script;
}

[[nodiscard]] Result<std::vector<i32>> read_words(std::span<const std::byte> member) {
    if (member.size() % 4U != 0U)
        return failure<std::vector<i32>>("the motion program is not a word stream");
    std::vector<i32> words;
    words.reserve(member.size() / 4U);
    for (std::size_t offset = 0; offset < member.size(); offset += 4U) {
        const std::uint32_t word = static_cast<std::uint32_t>(member[offset]) |
                                   (static_cast<std::uint32_t>(member[offset + 1U]) << 8U) |
                                   (static_cast<std::uint32_t>(member[offset + 2U]) << 16U) |
                                   (static_cast<std::uint32_t>(member[offset + 3U]) << 24U);
        words.push_back(static_cast<i32>(word));
    }
    return Result<std::vector<i32>>::success(std::move(words));
}

struct Fade final {
    bool active = false;
    i32 cur = 0;
    i32 end_value = 0;
    i32 counter = 0;
    i32 length = 0;
    i32 target = 0;
    friend auto operator<=>(const Fade&, const Fade&) = default;
};

struct Channel final {
    bool present = false;
    bool active = false;
    i32 kind = 0;
    i32 mode = 0;
    i32 acc_addr = 0;
    i64 snap = 0;
    i64 output = 0;
    i64 count = 0;
    i32 wave = 0;
    i64 delay = 0;
    std::vector<i32> params;
};

struct Machine final {
    // The program words are owned by the caller (one read per program
    // id); the machine only borrows them for the simulation.
    std::span<const i32> words;
    i64 pc = 0;
    std::array<i32, 8> regs{0, 0, 0, 0, 0, 0, 0, 0};
    std::array<i64, 7> acc{0, 0, 0, 0, 0, 0, 0};
    std::optional<i64> loop_start;
    i64 loop_total = 0;
    i64 loop_count = 0;
    i64 delay = 0;
    std::map<i32, i32> attrs;
    i32 saved_x = 208;
    i32 saved_y = 104;
    i32 sign = 0;
    Fade fade;
    std::optional<Blend> last_blend;
    std::array<Channel, 4> channels;
    bool restore_flag = false;
    i32 fade_mode = 0x1C;
    bool fade_wait = false;
    bool done = false;
    bool finished = false;
    bool destroyed = false;
};

[[nodiscard]] std::size_t acc_index(i32 addr) {
    return static_cast<std::size_t>((addr - 0x60) / 4);
}

[[nodiscard]] Result<i32> fetch_word(Machine& machine) {
    if (machine.pc + 1 >= static_cast<i64>(machine.words.size()))
        return failure<i32>("the motion program escapes its member");
    const i32 word = machine.words[static_cast<std::size_t>(machine.pc + 1)];
    machine.pc += 1;
    return Result<i32>::success(word);
}

[[nodiscard]] Result<i32> peek_word(const Machine& machine) {
    if (machine.pc < 0 || machine.pc >= static_cast<i64>(machine.words.size()))
        return failure<i32>("the motion program escapes its member");
    return Result<i32>::success(machine.words[static_cast<std::size_t>(machine.pc)]);
}

[[nodiscard]] Result<std::size_t> fetch_reg(Machine& machine) {
    auto word = fetch_word(machine);
    if (!word)
        return Result<std::size_t>::failure(word.error());
    const i32 index = low_byte(word.value());
    if (index > 7)
        return failure<std::size_t>("picture motion register operand is out of range");
    return Result<std::size_t>::success(static_cast<std::size_t>(index));
}

[[nodiscard]] Result<i32> fetch_operand(Machine& machine) {
    auto kind = fetch_word(machine);
    if (!kind)
        return Result<i32>::failure(kind.error());
    if (low_byte(kind.value()) == 0x14)
        return fetch_word(machine);
    if (low_byte(kind.value()) == 0x15) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<i32>::failure(index.error());
        return Result<i32>::success(machine.regs[index.value()]);
    }
    return failure<i32>("picture motion operand kind is unknown");
}

void set_attr(Machine& machine, i32 attr, i64 value) {
    if (attr == attr_fade)
        machine.fade.active = value != 0;
    else if (attr == attr_fade_color)
        machine.fade.target = to_s32(value);
    else if (attr == attr_fade_bldy)
        machine.fade.cur = to_s32(value);
    else if (attr == attr_fade_bldy_target)
        machine.fade.end_value = to_s32(value);
    else if (attr == attr_fade_speed)
        machine.fade.counter = to_s32(value);
    else
        machine.attrs[attr] = to_s32(value);
}

void add_attr(Machine& machine, i32 attr, i64 value) {
    if (attr == attr_fade)
        machine.fade.active = ((machine.fade.active ? 1 : 0) + value) != 0;
    else if (attr == attr_fade_color)
        machine.fade.target = add32(machine.fade.target, value);
    else if (attr == attr_fade_bldy)
        machine.fade.cur = add32(machine.fade.cur, value);
    else if (attr == attr_fade_bldy_target)
        machine.fade.end_value = add32(machine.fade.end_value, value);
    else if (attr == attr_fade_speed)
        machine.fade.counter = add32(machine.fade.counter, value);
    else {
        const auto found = machine.attrs.find(attr);
        machine.attrs[attr] = add32(found == machine.attrs.end() ? 0 : found->second, value);
    }
}

[[nodiscard]] Result<std::monostate> apply_restore(Machine& machine) {
    const i64 acc60 = machine.acc[acc_index(0x60)];
    const i64 acc64 = machine.acc[acc_index(0x64)];
    const i64 acc68 = machine.acc[acc_index(0x68)];
    const i64 acc6c = machine.acc[acc_index(0x6C)];
    const i64 acc70 = machine.acc[acc_index(0x70)];
    const i64 acc74 = machine.acc[acc_index(0x74)];
    const i64 acc78 = machine.acc[acc_index(0x78)];
    if (machine.sign != 0)
        machine.attrs[attr_x] = to_s32(machine.saved_x - (acc60 + acc68));
    else
        machine.attrs[attr_x] = to_s32(machine.saved_x + (acc60 + acc68));
    machine.attrs[attr_y] = to_s32(machine.saved_y + (acc64 + acc6c));
    machine.attrs[attr_affinew] = to_s32(affine_unit + acc70);
    machine.attrs[attr_affineh] = to_s32(affine_unit + acc74);
    machine.attrs[attr_zrot] = wrap_u16(acc78);
    if (machine.fade_mode == 0x1B) {
        if (acc74 < 0) {
            const i32 step = to_s32(acc74);
            const i32 adjust =
                asr32(add32(step, add32(asr32(step, 31), asr32(asr32(step, 31), 29))), 3);
            add_attr(machine, attr_y, -adjust);
        }
    } else if (machine.fade_mode == 0x1D) {
        if (acc74 != 0) {
            const i32 step = to_s32(acc74);
            const i32 adjust =
                asr32(add32(step, add32(asr32(step, 31), asr32(asr32(step, 31), 29))), 3);
            add_attr(machine, attr_y, -adjust);
        }
    } else if (machine.fade_mode != 0x1C) {
        return failure<std::monostate>("picture motion fade state escapes its vocabulary");
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> combine_channel(Machine& machine, const Channel& channel) {
    i64& slot = machine.acc[acc_index(channel.acc_addr)];
    if (channel.mode == 0x18)
        slot = to_s32(channel.output);
    else if (channel.mode == 0x19)
        slot = to_s32(channel.snap + channel.output);
    else if (channel.mode == 0x1A)
        slot = add32(slot, channel.output);
    else
        return failure<std::monostate>(
            "picture motion channel combine mode escapes its vocabulary");
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<i32> wave_output(const Channel& channel, i32 angle) {
    const i32 amplitude = channel.params[2];
    if (channel.wave == 0)
        return Result<i32>::success(asr32(mul32(sin_table(angle), amplitude), 12));
    if (channel.wave == 1)
        return Result<i32>::success(asr32(mul32(cos_table(angle), amplitude), 12));
    if (channel.wave == 2)
        return Result<i32>::success(-asr32(mul32(sin_table(angle), amplitude), 12));
    if (channel.wave == 3)
        return Result<i32>::success(-asr32(mul32(cos_table(angle), amplitude), 12));
    return failure<i32>("picture motion wave selects no sine variant");
}

[[nodiscard]] Result<std::monostate> run_channel_worker(Machine& machine, Channel& channel) {
    if (channel.kind == 0) {
        const i32 value =
            wrap_u16(add32(mul32(channel.count + 1, channel.params[3]), channel.params[4]));
        auto output = wave_output(channel, asr32(value, 4));
        if (!output)
            return Result<std::monostate>::failure(output.error());
        channel.output = output.value();
        auto combined = combine_channel(machine, channel);
        if (!combined)
            return combined;
        channel.count += 1;
        if (channel.count >= channel.params[5])
            channel.active = false;
        return Result<std::monostate>::success();
    }
    if (channel.kind == 1) {
        auto progress = div32(mul32(channel.count + 1, channel.params[3]), channel.params[5]);
        if (!progress)
            return Result<std::monostate>::failure(progress.error());
        const i32 value = wrap_u16(add32(progress.value(), channel.params[4]));
        auto output = wave_output(channel, asr32(value, 4));
        if (!output)
            return Result<std::monostate>::failure(output.error());
        channel.output = output.value();
        auto combined = combine_channel(machine, channel);
        if (!combined)
            return combined;
        channel.count += 1;
        if (channel.count >= channel.params[5])
            channel.active = false;
        return Result<std::monostate>::success();
    }
    if (channel.kind == 2) {
        channel.output = add32(channel.output,
                               add32(channel.params[1], mul32(channel.count, channel.params[2])));
        auto combined = combine_channel(machine, channel);
        if (!combined)
            return combined;
        channel.count += 1;
        if (channel.count >= channel.params[3])
            channel.active = false;
        return Result<std::monostate>::success();
    }
    if (channel.kind == 3) {
        auto quotient = div32(mul32(channel.count + 1, channel.params[1]), channel.params[2]);
        if (!quotient)
            return Result<std::monostate>::failure(quotient.error());
        channel.output = quotient.value();
        auto combined = combine_channel(machine, channel);
        if (!combined)
            return combined;
        channel.count += 1;
        if (channel.count >= channel.params[2])
            channel.active = false;
        return Result<std::monostate>::success();
    }
    if (channel.kind == 4) {
        const i32 delta = add32(channel.params[1], mul32(channel.count, channel.params[2]));
        i64 current = add32(channel.output, delta);
        channel.output = current;
        const i32 limit = channel.params[3];
        if (channel.mode == 0x18 || channel.mode == 0x1A) {
            if ((delta < 0 && current > limit) || (delta >= 0 && current >= limit)) {
                channel.output = limit;
                channel.active = false;
            }
        } else if (channel.mode == 0x19) {
            const i64 reached = channel.snap + current;
            if ((delta < 0 && reached > limit) || (delta >= 0 && reached >= limit)) {
                channel.output = add32(current, to_s32(static_cast<i64>(limit) - reached));
                channel.active = false;
            }
        } else {
            return failure<std::monostate>(
                "picture motion channel combine mode escapes its vocabulary");
        }
        auto combined = combine_channel(machine, channel);
        if (!combined)
            return combined;
        channel.count += 1;
        return Result<std::monostate>::success();
    }
    return failure<std::monostate>("picture motion channel kind escapes its vocabulary");
}

constexpr std::array<int, 5> channel_params{6, 6, 4, 3, 4};
constexpr std::array<bool, 5> channel_target_second{true, true, false, false, false};

[[nodiscard]] Result<std::monostate> init_channel(Machine& machine, i32 kind) {
    std::optional<std::size_t> slot;
    for (std::size_t index = 0; index < machine.channels.size(); ++index) {
        if (!machine.channels[index].present || !machine.channels[index].active) {
            slot = index;
            break;
        }
    }
    if (!slot)
        return failure<std::monostate>("the motion program exceeds its four channels");
    auto mode_word = fetch_word(machine);
    if (!mode_word)
        return Result<std::monostate>::failure(mode_word.error());
    auto delay_word = fetch_word(machine);
    if (!delay_word)
        return Result<std::monostate>::failure(delay_word.error());
    const i32 mode = low_byte(mode_word.value());
    const i32 start_delay = low_byte(delay_word.value());
    Channel channel;
    channel.present = true;
    channel.active = true;
    channel.kind = kind;
    channel.mode = mode;
    channel.delay = start_delay;
    for (int index = 0; index < channel_params[static_cast<std::size_t>(kind)]; ++index) {
        auto param = fetch_word(machine);
        if (!param)
            return Result<std::monostate>::failure(param.error());
        channel.params.push_back(param.value());
    }
    const i32 selector =
        channel.params[channel_target_second[static_cast<std::size_t>(kind)] ? 1U : 0U];
    if (selector < 0x23 || selector > 0x27)
        return failure<std::monostate>("picture motion channel target escapes its vocabulary");
    channel.acc_addr = 0x60 + (selector - 0x23 + 2) * 4;
    if (mode != 0x18 && mode != 0x19 && mode != 0x1A)
        return failure<std::monostate>(
            "picture motion channel combine mode escapes its vocabulary");
    channel.snap = machine.acc[acc_index(channel.acc_addr)];
    if (kind == 0 || kind == 1) {
        channel.wave = channel.params[0] - 0x1E;
        if (channel.wave < 0 || channel.wave > 3)
            return failure<std::monostate>("picture motion wave selects no sine variant");
    }
    machine.channels[*slot] = channel;
    if (start_delay == 0)
        return run_channel_worker(machine, machine.channels[*slot]);
    machine.channels[*slot].delay = start_delay - 1;
    return Result<std::monostate>::success();
}

struct ArithPair final {
    i32 left = 0;
    i32 right = 0;
    i32 kind = 0;
};

[[nodiscard]] Result<ArithPair> fetch_arith_pair(Machine& machine) {
    auto kind_word = fetch_word(machine);
    if (!kind_word)
        return Result<ArithPair>::failure(kind_word.error());
    const i32 kind = low_byte(kind_word.value());
    ArithPair pair;
    pair.kind = kind;
    if (kind == 0x12) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<ArithPair>::failure(index.error());
        pair.left = machine.regs[index.value()];
        auto right = fetch_word(machine);
        if (!right)
            return Result<ArithPair>::failure(right.error());
        pair.right = right.value();
        return Result<ArithPair>::success(pair);
    }
    if (kind == 0x13) {
        auto left_index = fetch_reg(machine);
        if (!left_index)
            return Result<ArithPair>::failure(left_index.error());
        pair.left = machine.regs[left_index.value()];
        auto right_index = fetch_reg(machine);
        if (!right_index)
            return Result<ArithPair>::failure(right_index.error());
        pair.right = machine.regs[right_index.value()];
        return Result<ArithPair>::success(pair);
    }
    return failure<ArithPair>("picture motion arithmetic kind is unknown");
}

struct ArithDual final {
    i32 left = 0;
    i32 right = 0;
    i32 kind_b = 0;
};

[[nodiscard]] Result<i32> fetch_arith_side(Machine& machine, bool immediate) {
    if (immediate)
        return fetch_word(machine);
    auto index = fetch_reg(machine);
    if (!index)
        return Result<i32>::failure(index.error());
    return Result<i32>::success(machine.regs[index.value()]);
}

[[nodiscard]] Result<ArithDual> fetch_arith_dual(Machine& machine) {
    // Both kind words precede the operands (the retired decoder's read
    // order): kindA selects the left shape, kindB the right shape.
    auto kind_a_word = fetch_word(machine);
    if (!kind_a_word)
        return Result<ArithDual>::failure(kind_a_word.error());
    const i32 kind_a = low_byte(kind_a_word.value());
    if (kind_a != 0x12 && kind_a != 0x13)
        return failure<ArithDual>("picture motion arithmetic kind is unknown");
    auto kind_b_word = fetch_word(machine);
    if (!kind_b_word)
        return Result<ArithDual>::failure(kind_b_word.error());
    const i32 kind_b = low_byte(kind_b_word.value());
    if (kind_b != 0x12 && kind_b != 0x13)
        return failure<ArithDual>("picture motion arithmetic kind is unknown");
    auto left = fetch_arith_side(machine, kind_a == 0x12);
    if (!left)
        return Result<ArithDual>::failure(left.error());
    auto right = fetch_arith_side(machine, kind_b == 0x12);
    if (!right)
        return Result<ArithDual>::failure(right.error());
    ArithDual dual;
    dual.left = left.value();
    dual.right = right.value();
    dual.kind_b = kind_b;
    return Result<ArithDual>::success(dual);
}

[[nodiscard]] Result<std::monostate> execute_opcode(Machine& machine, i32 opcode);

[[nodiscard]] static Result<std::monostate> execute_opcode_0(Machine& machine) {
    set_attr(machine, attr_x, machine.saved_x);
    set_attr(machine, attr_y, machine.saved_y);
    set_attr(machine, attr_zrot, 0);
    set_attr(machine, 10, 0);
    set_attr(machine, attr_affinew, affine_unit);
    set_attr(machine, attr_affineh, affine_unit);
    machine.done = true;
    machine.finished = true;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_1(Machine& machine) {
    machine.done = true;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_2(Machine& machine) {
    set_attr(machine, attr_x, machine.saved_x);
    set_attr(machine, attr_y, machine.saved_y);
    set_attr(machine, attr_zrot, 0);
    set_attr(machine, 10, 0);
    set_attr(machine, attr_affinew, affine_unit);
    set_attr(machine, attr_affineh, affine_unit);
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_3(Machine& machine) {
    auto kind_a_word = fetch_word(machine);
    if (!kind_a_word)
        return Result<std::monostate>::failure(kind_a_word.error());
    const i32 kind_a = low_byte(kind_a_word.value());
    i32 lhs = 0;
    i32 rhs = 0;
    if (kind_a == 0x14) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<std::monostate>::failure(index.error());
        lhs = machine.regs[index.value()];
        auto rhs_word = fetch_word(machine);
        if (!rhs_word)
            return Result<std::monostate>::failure(rhs_word.error());
        rhs = rhs_word.value();
    } else if (kind_a == 0x15) {
        auto left_index = fetch_reg(machine);
        if (!left_index)
            return Result<std::monostate>::failure(left_index.error());
        lhs = machine.regs[left_index.value()];
        auto right_index = fetch_reg(machine);
        if (!right_index)
            return Result<std::monostate>::failure(right_index.error());
        rhs = machine.regs[right_index.value()];
    } else {
        return failure<std::monostate>("picture motion conditional kind is unknown");
    }
    auto cond_word = fetch_word(machine);
    if (!cond_word)
        return Result<std::monostate>::failure(cond_word.error());
    const i32 cond = low_byte(cond_word.value());
    if (cond != 0x0F && cond != 0x10 && cond != 0x11)
        return failure<std::monostate>("picture motion conditional escapes its vocabulary");
    auto kind_b_word = fetch_word(machine);
    if (!kind_b_word)
        return Result<std::monostate>::failure(kind_b_word.error());
    const i32 kind_b = low_byte(kind_b_word.value());
    std::size_t dst = 0;
    i32 value = 0;
    if (kind_b == 0x14) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<std::monostate>::failure(index.error());
        dst = index.value();
        auto value_word = fetch_word(machine);
        if (!value_word)
            return Result<std::monostate>::failure(value_word.error());
        value = value_word.value();
    } else if (kind_b == 0x15) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<std::monostate>::failure(index.error());
        dst = index.value();
        auto value_index = fetch_reg(machine);
        if (!value_index)
            return Result<std::monostate>::failure(value_index.error());
        value = machine.regs[value_index.value()];
    } else {
        return failure<std::monostate>("picture motion conditional kind is unknown");
    }
    i32 outcome = 0x11;
    if (lhs < rhs)
        outcome = 0x0F;
    else if (lhs > rhs)
        outcome = 0x10;
    if (cond == outcome)
        machine.regs[dst] = to_s32(value);
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_4(Machine& machine) {
    auto index = fetch_reg(machine);
    if (!index)
        return Result<std::monostate>::failure(index.error());
    machine.pc += 1;
    if (machine.pc >= static_cast<i64>(machine.words.size()))
        return failure<std::monostate>("the motion program escapes its member");
    machine.regs[index.value()] = machine.words[static_cast<std::size_t>(machine.pc)];
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_5(Machine& machine) {
    auto src = fetch_reg(machine);
    if (!src)
        return Result<std::monostate>::failure(src.error());
    auto dst = fetch_reg(machine);
    if (!dst)
        return Result<std::monostate>::failure(dst.error());
    machine.regs[dst.value()] = machine.regs[src.value()];
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_6(Machine& machine, i32 opcode) {
    auto discarded = fetch_reg(machine);
    if (!discarded)
        return Result<std::monostate>::failure(discarded.error());
    auto pair = fetch_arith_pair(machine);
    if (!pair)
        return Result<std::monostate>::failure(pair.error());
    const i32 value = opcode == 6 ? add32(pair.value().left, pair.value().right)
                                  : mul32(pair.value().left, pair.value().right);
    machine.acc[acc_index(pair.value().kind == 0x12 ? 0x6C : 0x70)] = value;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_8(Machine& machine) {
    auto discarded = fetch_reg(machine);
    if (!discarded)
        return Result<std::monostate>::failure(discarded.error());
    auto dual = fetch_arith_dual(machine);
    if (!dual)
        return Result<std::monostate>::failure(dual.error());
    machine.acc[acc_index(dual.value().kind_b == 0x12 ? 0x6C : 0x70)] =
        to_s32(static_cast<i64>(dual.value().left) - dual.value().right);
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_9(Machine& machine, i32 opcode) {
    auto discarded = fetch_reg(machine);
    if (!discarded)
        return Result<std::monostate>::failure(discarded.error());
    auto dual = fetch_arith_dual(machine);
    if (!dual)
        return Result<std::monostate>::failure(dual.error());
    auto quotient = div32(dual.value().left, dual.value().right);
    if (!quotient)
        return Result<std::monostate>::failure(quotient.error());
    i64 value = quotient.value();
    if (opcode == 10)
        value = to_s32(static_cast<i64>(dual.value().left) -
                       mul32(quotient.value(), dual.value().right));
    machine.acc[acc_index(dual.value().kind_b == 0x12 ? 0x6C : 0x70)] = value;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_11(Machine& machine) {
    if (machine.loop_start)
        return failure<std::monostate>("the motion program nests its loops");
    auto count = fetch_word(machine);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    machine.loop_start = machine.pc;
    machine.loop_total = count.value();
    machine.loop_count = 0;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_12(Machine& machine) {
    if (!machine.loop_start)
        return failure<std::monostate>("the motion program continues no loop");
    machine.loop_count += 1;
    if (machine.loop_count >= machine.loop_total) {
        machine.loop_start.reset();
        machine.loop_total = 0;
        machine.loop_count = 0;
    } else {
        machine.pc = *machine.loop_start;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_13(Machine& machine, i32 opcode) {
    auto attr_word = fetch_word(machine);
    if (!attr_word)
        return Result<std::monostate>::failure(attr_word.error());
    auto index = fetch_reg(machine);
    if (!index)
        return Result<std::monostate>::failure(index.error());
    if (opcode == 13)
        set_attr(machine, attr_word.value(), machine.regs[index.value()]);
    else
        add_attr(machine, attr_word.value(), machine.regs[index.value()]);
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_15(Machine& machine) {
    auto attr_word = fetch_word(machine);
    if (!attr_word)
        return Result<std::monostate>::failure(attr_word.error());
    auto value = fetch_operand(machine);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    auto mode_word = fetch_word(machine);
    if (!mode_word)
        return Result<std::monostate>::failure(mode_word.error());
    const i32 mode = low_byte(mode_word.value());
    if (mode == 0x16)
        set_attr(machine, attr_word.value(), value.value());
    else if (mode == 0x17)
        add_attr(machine, attr_word.value(), value.value());
    else
        return failure<std::monostate>("picture motion attribute mode escapes its vocabulary");
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_16(Machine& machine, i32 opcode) {
    auto discarded = fetch_reg(machine);
    if (!discarded)
        return Result<std::monostate>::failure(discarded.error());
    auto src = fetch_reg(machine);
    if (!src)
        return Result<std::monostate>::failure(src.error());
    const i32 base = machine.regs[src.value()];
    auto kind_a_word = fetch_word(machine);
    if (!kind_a_word)
        return Result<std::monostate>::failure(kind_a_word.error());
    if (low_byte(kind_a_word.value()) == 0x14) {
        auto skipped = fetch_word(machine);
        if (!skipped)
            return Result<std::monostate>::failure(skipped.error());
    } else if (low_byte(kind_a_word.value()) == 0x15) {
        auto skipped = fetch_reg(machine);
        if (!skipped)
            return Result<std::monostate>::failure(skipped.error());
    } else {
        return failure<std::monostate>("picture motion sine operand kind is unknown");
    }
    auto kind_b_word = fetch_word(machine);
    if (!kind_b_word)
        return Result<std::monostate>::failure(kind_b_word.error());
    const i32 kind_b = low_byte(kind_b_word.value());
    i32 amplitude = 0;
    if (kind_b == 0x14) {
        auto amplitude_word = fetch_word(machine);
        if (!amplitude_word)
            return Result<std::monostate>::failure(amplitude_word.error());
        amplitude = amplitude_word.value();
    } else if (kind_b == 0x15) {
        auto index = fetch_reg(machine);
        if (!index)
            return Result<std::monostate>::failure(index.error());
        amplitude = machine.regs[index.value()];
    } else {
        return failure<std::monostate>("picture motion sine operand kind is unknown");
    }
    const i32 angle = wrap_u16(add32(base, amplitude));
    const i32 output = opcode == 16 ? asr32(mul32(sin_table(asr32(angle, 4)), amplitude), 12)
                                    : asr32(mul32(cos_table(asr32(angle, 4)), amplitude), 12);
    machine.acc[acc_index(kind_b == 0x14 ? 0x74 : 0x78)] = output;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_18(Machine& machine, i32 opcode) {
    auto index = fetch_reg(machine);
    if (!index)
        return Result<std::monostate>::failure(index.error());
    auto kind_word = fetch_word(machine);
    if (!kind_word)
        return Result<std::monostate>::failure(kind_word.error());
    const i32 kind = low_byte(kind_word.value());
    if (kind == 8) {
        machine.acc[acc_index(0x60)] =
            opcode == 18 ? machine.regs[index.value()]
                         : add32(machine.acc[acc_index(0x60)], machine.regs[index.value()]);
    } else if (kind == 9) {
        machine.acc[acc_index(0x64)] =
            opcode == 18 ? machine.regs[index.value()]
                         : add32(machine.acc[acc_index(0x64)], machine.regs[index.value()]);
    } else {
        return failure<std::monostate>(
            "picture motion accumulator selector escapes its vocabulary");
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_20(Machine& machine) {
    auto selector_word = fetch_word(machine);
    if (!selector_word)
        return Result<std::monostate>::failure(selector_word.error());
    const i32 selector = low_byte(selector_word.value());
    if (selector < 8 || selector > 0x0E)
        return failure<std::monostate>(
            "picture motion accumulator selector escapes its vocabulary");
    const i32 address = 0x60 + (selector - 8) * 4;
    auto value = fetch_operand(machine);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    auto mode_word = fetch_word(machine);
    if (!mode_word)
        return Result<std::monostate>::failure(mode_word.error());
    const i32 mode = low_byte(mode_word.value());
    if (mode == 0x16)
        machine.acc[acc_index(address)] = to_s32(value.value());
    else if (mode == 0x17)
        machine.acc[acc_index(address)] = add32(machine.acc[acc_index(address)], value.value());
    else
        return failure<std::monostate>("picture motion accumulator mode escapes its vocabulary");
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_21(Machine& machine) {
    return apply_restore(machine);
}

[[nodiscard]] static Result<std::monostate> execute_opcode_23(Machine& machine) {
    auto index = fetch_reg(machine);
    if (!index)
        return Result<std::monostate>::failure(index.error());
    machine.pc += 1;
    if (machine.pc >= static_cast<i64>(machine.words.size()))
        return failure<std::monostate>("the motion program escapes its member");
    const i32 low = low_byte(machine.words[static_cast<std::size_t>(machine.pc)]);
    if (low == 8 || low == 0x0A)
        machine.acc[acc_index(0x68)] = machine.regs[index.value()];
    else if (low == 9 || low == 0x0B)
        machine.acc[acc_index(0x6C)] = machine.regs[index.value()];
    else
        return failure<std::monostate>(
            "picture motion accumulator selector escapes its vocabulary");
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_24(Machine& machine) {
    machine.restore_flag = true;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_25(Machine& machine) {
    auto mode_word = fetch_word(machine);
    if (!mode_word)
        return Result<std::monostate>::failure(mode_word.error());
    const i32 mode = low_byte(mode_word.value());
    if (mode != 0x1B && mode != 0x1C && mode != 0x1D)
        return failure<std::monostate>("picture motion fade state escapes its vocabulary");
    machine.fade_mode = mode;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_26(Machine& machine, i32 opcode) {
    return init_channel(machine, opcode - 26);
}

[[nodiscard]] static Result<std::monostate> execute_opcode_31(Machine& machine) {
    auto word = fetch_word(machine);
    if (!word)
        return Result<std::monostate>::failure(word.error());
    machine.delay = static_cast<std::uint32_t>(word.value());
    machine.done = true;
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_32(Machine& machine) {
    auto start_word = fetch_word(machine);
    if (!start_word)
        return Result<std::monostate>::failure(start_word.error());
    auto finish_word = fetch_word(machine);
    if (!finish_word)
        return Result<std::monostate>::failure(finish_word.error());
    auto frames_word = fetch_word(machine);
    if (!frames_word)
        return Result<std::monostate>::failure(frames_word.error());
    auto target_word = fetch_word(machine);
    if (!target_word)
        return Result<std::monostate>::failure(target_word.error());
    machine.fade.active = true;
    machine.fade.cur = to_s32(low_byte(start_word.value()));
    machine.fade.end_value = to_s32(low_byte(finish_word.value()));
    machine.fade.counter = 0;
    machine.fade.length = low_byte(frames_word.value());
    machine.fade.target = to_s32(target_word.value());
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_33(Machine& machine) {
    if (machine.fade.active) {
        machine.fade_wait = true;
        machine.done = true;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] static Result<std::monostate> execute_opcode_default(Machine&) {
    return failure<std::monostate>("picture motion program selects no operation");
}

[[nodiscard]] Result<std::monostate> execute_opcode(Machine& machine, i32 opcode) {
    switch (opcode) {
    case 0:
        return execute_opcode_0(machine);
    case 1:
        return execute_opcode_1(machine);
    case 2:
        return execute_opcode_2(machine);
    case 3:
        return execute_opcode_3(machine);
    case 4:
        return execute_opcode_4(machine);
    case 5:
        return execute_opcode_5(machine);
    case 6:
    case 7:
        return execute_opcode_6(machine, opcode);
    case 8:
        return execute_opcode_8(machine);
    case 9:
    case 10:
        return execute_opcode_9(machine, opcode);
    case 11:
        return execute_opcode_11(machine);
    case 12:
        return execute_opcode_12(machine);
    case 13:
    case 14:
        return execute_opcode_13(machine, opcode);
    case 15:
        return execute_opcode_15(machine);
    case 16:
    case 17:
        return execute_opcode_16(machine, opcode);
    case 18:
    case 19:
        return execute_opcode_18(machine, opcode);
    case 20:
        return execute_opcode_20(machine);
    case 21:
    case 22:
        return execute_opcode_21(machine);
    case 23:
        return execute_opcode_23(machine);
    case 24:
        return execute_opcode_24(machine);
    case 25:
        return execute_opcode_25(machine);
    case 26:
    case 27:
    case 28:
    case 29:
    case 30:
        return execute_opcode_26(machine, opcode);
    case 31:
        return execute_opcode_31(machine);
    case 32:
        return execute_opcode_32(machine);
    case 33:
        return execute_opcode_33(machine);
    default:
        return execute_opcode_default(machine);
    }
}

[[nodiscard]] static Result<std::monostate> run_motion_burst(Machine& machine) {
    for (int burst = 0; burst < 256; ++burst) {
        auto opcode = peek_word(machine);
        if (!opcode)
            return Result<std::monostate>::failure(opcode.error());
        if (opcode.value() < 0 || opcode.value() >= 34)
            return failure<std::monostate>("picture motion program selects no operation");
        auto executed = execute_opcode(machine, opcode.value());
        if (!executed)
            return executed;
        if (machine.finished)
            break;
        machine.pc += 1;
        if (machine.done)
            break;
        if (machine.restore_flag) {
            auto restored = apply_restore(machine);
            if (!restored)
                return restored;
            break;
        }
    }
    if (!machine.finished && !machine.done && !machine.restore_flag)
        machine.finished = true;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> motion_tick(Machine& machine) {
    if (machine.destroyed)
        return Result<std::monostate>::success();
    if (machine.delay > 0) {
        machine.delay -= 1;
    } else {
        machine.done = false;
        i32 idle = 0;
        for (Channel& channel : machine.channels) {
            if (!channel.present || !channel.active) {
                idle += 1;
            } else if (channel.delay > 0) {
                channel.delay -= 1;
            } else {
                auto ran = run_channel_worker(machine, channel);
                if (!ran)
                    return ran;
            }
        }
        if (idle == 4)
            machine.restore_flag = false;
        if (!machine.restore_flag) {
            if (machine.fade_wait && !machine.fade.active)
                machine.fade_wait = false;
            if (!(machine.fade_wait && machine.fade.active)) {
                if (auto step = run_motion_burst(machine); !step)
                    return step;
            }
        } else {
            auto restored = apply_restore(machine);
            if (!restored)
                return restored;
        }
    }
    if (machine.finished)
        machine.destroyed = true;
    return Result<std::monostate>::success();
}

void fade_tick(Machine& machine) {
    Fade& fade = machine.fade;
    if (!fade.active)
        return;
    if (fade.counter == 0) {
        fade.counter = fade.length;
        const i32 target = fade.target & 0x7FFF;
        machine.last_blend = Blend{target & 31, (target >> 5) & 31, (target >> 10) & 31, fade.cur};
        if (fade.cur == fade.end_value)
            fade.active = false;
        else if (fade.cur > fade.end_value)
            fade.cur -= 1;
        else
            fade.cur += 1;
    } else {
        fade.counter -= 1;
    }
}

struct FrameState final {
    bool active = false;
    i32 id = 0;
    i32 step = 0;
    i32 delay = 0;
    i32 x_offset = 0;
    std::array<i32, script_count> timers{0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
};

[[nodiscard]] Result<std::monostate> frame_tick(FrameState& state, const Record& record) {
    if (!state.active)
        return Result<std::monostate>::success();
    if (state.delay == 0) {
        i32 id = state.id + 1;
        const Record::Step* current = nullptr;
        while (true) {
            if (id >= static_cast<i32>(script_count))
                break;
            if (id < 0)
                return failure<std::monostate>("the frame script escapes its records");
            current = &record.script[static_cast<std::size_t>(id)];
            if (current->next >= -1)
                break;
            state.timers[static_cast<std::size_t>(id)] += 1;
            if (current->duration == state.timers[static_cast<std::size_t>(id)] ||
                current->duration == 0) {
                state.timers[static_cast<std::size_t>(id)] = 0;
                id += 1;
            } else {
                id = -2 - current->next;
                if (id < 0)
                    return failure<std::monostate>("the frame script escapes its records");
            }
        }
        if (id >= static_cast<i32>(script_count) || current == nullptr || current->next == -1) {
            state.step = 0;
            state.active = false;
            state.x_offset = 0;
        } else {
            state.step = current->next;
            state.delay = current->duration;
            state.x_offset = current->x_offset;
        }
        state.id = id;
    } else {
        state.delay -= 1;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] std::optional<i32> attr_or(const Machine& machine, i32 attr) {
    const auto found = machine.attrs.find(attr);
    if (found == machine.attrs.end())
        return std::nullopt;
    return found->second;
}

[[nodiscard]] Sample sample_of(const Machine& machine, const FrameState& frame) {
    Sample sample;
    const i32 x = attr_or(machine, attr_x).value_or(208);
    const i32 y = attr_or(machine, attr_y).value_or(0);
    sample.frame_index = frame.step;
    sample.offset_x = add32(frame.x_offset, add32(x, -208));
    sample.offset_y = add32(y, -104);
    sample.scale_x = static_cast<double>(attr_or(machine, attr_affinew).value_or(256)) / 256.0;
    sample.scale_y = static_cast<double>(attr_or(machine, attr_affineh).value_or(256)) / 256.0;
    sample.rotation_turns = static_cast<double>(attr_or(machine, attr_zrot).value_or(0)) / 65536.0;
    sample.visible = attr_or(machine, attr_visible).value_or(0) != 0;
    if (machine.last_blend && machine.last_blend->coefficient != 0) {
        sample.has_blend = true;
        sample.blend = *machine.last_blend;
    }
    return sample;
}

[[nodiscard]] bool samples_equal(const Sample& left, const Sample& right) {
    return left.frame_index == right.frame_index && left.offset_x == right.offset_x &&
           left.offset_y == right.offset_y && left.scale_x == right.scale_x &&
           left.scale_y == right.scale_y && left.rotation_turns == right.rotation_turns &&
           left.visible == right.visible && left.has_blend == right.has_blend &&
           (!left.has_blend || left.blend == right.blend);
}

// Typed cycle-detection key: exactly the machine/frame fields the old
// string key serialized, compared memberwise instead of per-tick text.
struct ChannelKey final {
    bool live = false;
    i32 kind = 0;
    i64 count = 0;
    i64 delay = 0;
    i64 output = 0;
    std::vector<i32> params;
    friend auto operator<=>(const ChannelKey&, const ChannelKey&) = default;
};

struct StateKey final {
    i64 pc = 0;
    i64 delay = 0;
    std::optional<i64> loop_start;
    i64 loop_count = 0;
    i64 loop_total = 0;
    bool restore_flag = false;
    i32 fade_mode = 0;
    bool fade_wait = false;
    std::array<i32, 8> regs{0, 0, 0, 0, 0, 0, 0, 0};
    std::array<i64, 7> acc{0, 0, 0, 0, 0, 0, 0};
    std::array<std::optional<i32>, 6> attrs;
    Fade fade;
    bool frame_active = false;
    i32 frame_id = 0;
    i32 frame_step = 0;
    i32 frame_delay = 0;
    i32 frame_x_offset = 0;
    std::array<i32, script_count> frame_timers{0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    std::array<ChannelKey, 4> channels;
    friend auto operator<=>(const StateKey&, const StateKey&) = default;
};

[[nodiscard]] StateKey state_key(const Machine& machine, const FrameState& frame) {
    StateKey key;
    key.pc = machine.pc;
    key.delay = machine.delay;
    key.loop_start = machine.loop_start;
    key.loop_count = machine.loop_count;
    key.loop_total = machine.loop_total;
    key.restore_flag = machine.restore_flag;
    key.fade_mode = machine.fade_mode;
    key.fade_wait = machine.fade_wait;
    key.regs = machine.regs;
    key.acc = machine.acc;
    key.attrs = {attr_or(machine, attr_x),       attr_or(machine, attr_y),
                 attr_or(machine, attr_zrot),    attr_or(machine, attr_affinew),
                 attr_or(machine, attr_affineh), attr_or(machine, attr_visible)};
    key.fade = machine.fade;
    key.frame_active = frame.active;
    key.frame_id = frame.id;
    key.frame_step = frame.step;
    key.frame_delay = frame.delay;
    key.frame_x_offset = frame.x_offset;
    key.frame_timers = frame.timers;
    for (std::size_t index = 0; index < machine.channels.size(); ++index) {
        const Channel& channel = machine.channels[index];
        ChannelKey& target = key.channels[index];
        if (!channel.present || !channel.active)
            continue;
        target.live = true;
        target.kind = channel.kind;
        target.count = channel.count;
        target.delay = channel.delay;
        target.output = channel.output;
        target.params = channel.params;
    }
    return key;
}

struct SimResult final {
    std::vector<Sample> samples;
    bool terminal = false;
    i32 loop_from = 0;
};

struct MotionOnlyResult final {
    std::vector<Sample> samples;
    i32 ticks = 0;
};

// Motion+fade lanes only (no frame lane), mirroring the battle motion
// program bake: samples run-length merge equal consecutive states.
[[nodiscard]] Result<MotionOnlyResult> simulate_motion_only(std::span<const i32> words,
                                                            i32 motion_delay) {
    Machine machine;
    machine.words = words;
    machine.delay = motion_delay;
    machine.attrs = {
        {attr_x, 208}, {attr_y, 104}, {attr_affinew, 256}, {attr_affineh, 256}, {attr_visible, 1}};
    FrameState frame;
    MotionOnlyResult out;
    std::map<StateKey, std::size_t> seen;
    i64 tick = 0;
    while (true) {
        if (tick >= tick_budget)
            return failure<MotionOnlyResult>("the picture animation exceeds its tick budget");
        const StateKey key = state_key(machine, frame);
        if (seen.contains(key))
            return failure<MotionOnlyResult>("the picture motion program cycles");
        seen.emplace(key, out.samples.size());
        auto ticked = motion_tick(machine);
        if (!ticked)
            return Result<MotionOnlyResult>::failure(ticked.error());
        fade_tick(machine);
        Sample sample = sample_of(machine, frame);
        if (!out.samples.empty() && samples_equal(out.samples.back(), sample))
            out.samples.back().duration_ticks += 1;
        else
            out.samples.push_back(sample);
        tick += 1;
        if (machine.destroyed && !machine.fade.active) {
            out.ticks = static_cast<i32>(tick);
            return Result<MotionOnlyResult>::success(std::move(out));
        }
    }
}

// Frame-script lane alone to retirement: the tick count the script
// stays active before its terminal record.
[[nodiscard]] Result<i32> frame_end_ticks(const Record& record) {
    FrameState frame;
    if (record.script[0].next != -1) {
        frame.active = true;
        frame.step = record.script[0].next;
        frame.delay = record.script[0].duration;
        frame.x_offset = record.script[0].x_offset;
    }
    i32 tick = 0;
    while (frame.active) {
        if (tick >= tick_budget)
            return failure<i32>("the frame script exceeds its tick budget");
        auto ticked = frame_tick(frame, record);
        if (!ticked)
            return Result<i32>::failure(ticked.error());
        tick += 1;
    }
    return Result<i32>::success(tick);
}

[[nodiscard]] Result<SimResult> simulate(std::span<const i32> words, const Record& record) {
    Machine machine;
    machine.words = words;
    machine.delay = record.motion_delay;
    machine.attrs = {
        {attr_x, 208}, {attr_y, 104}, {attr_affinew, 256}, {attr_affineh, 256}, {attr_visible, 1}};
    FrameState frame;
    if (record.script[0].next != -1) {
        frame.active = true;
        frame.step = record.script[0].next;
        frame.delay = record.script[0].duration;
        frame.x_offset = record.script[0].x_offset;
    }
    SimResult out;
    std::map<StateKey, std::size_t> seen;
    i64 tick = 0;
    while (true) {
        if (tick >= tick_budget)
            return failure<SimResult>("the picture animation exceeds its tick budget");
        const StateKey key = state_key(machine, frame);
        const auto first = seen.find(key);
        if (first != seen.end()) {
            out.loop_from = static_cast<i32>(first->second) + 1;
            return Result<SimResult>::success(std::move(out));
        }
        seen.emplace(key, out.samples.size());
        auto ticked = motion_tick(machine);
        if (!ticked)
            return Result<SimResult>::failure(ticked.error());
        fade_tick(machine);
        auto framed = frame_tick(frame, record);
        if (!framed)
            return Result<SimResult>::failure(framed.error());
        Sample sample = sample_of(machine, frame);
        if (!out.samples.empty() && samples_equal(out.samples.back(), sample))
            out.samples.back().duration_ticks += 1;
        else
            out.samples.push_back(sample);
        tick += 1;
        if (machine.destroyed && !frame.active && !machine.fade.active) {
            out.terminal = true;
            return Result<SimResult>::success(std::move(out));
        }
    }
}

} // namespace

[[nodiscard]] static Result<Track> compile_selection_track(
    std::span<const std::byte> metadata_member, std::uint32_t motion_member_count,
    const std::function<Result<std::vector<std::byte>>(std::uint32_t)>& resolve_program,
    const Selection& selection, bool project_headers,
    std::map<std::uint32_t, std::vector<i32>>& programs,
    std::map<std::uint32_t, std::string>& program_sha1s, std::set<std::uint32_t>& used) {
    auto record = decode_record(metadata_member, selection.species);
    if (!record)
        return Result<Track>::failure(record.error());
    i32 program_id = record.value().program;
    if (program_id >= program_fallback_limit)
        program_id = 0;
    if (program_id < 0 || static_cast<std::uint32_t>(program_id) >= motion_member_count)
        return failure<Track>("the motion program is missing");
    auto cached = programs.find(static_cast<std::uint32_t>(program_id));
    if (cached == programs.end()) {
        auto member = resolve_program(static_cast<std::uint32_t>(program_id));
        if (!member)
            return Result<Track>::failure(member.error());
        program_sha1s[static_cast<std::uint32_t>(program_id)] = codec::sha1_hex(member.value());
        auto words = read_words(member.value());
        if (!words)
            return Result<Track>::failure(words.error());
        cached = programs.emplace(static_cast<std::uint32_t>(program_id), std::move(words).value())
                     .first;
    }
    used.insert(static_cast<std::uint32_t>(program_id));
    auto simulated = simulate(cached->second, record.value());
    if (!simulated)
        return Result<Track>::failure(simulated.error());
    SimResult sim = std::move(simulated).value();
    auto back_record = decode_record_at(metadata_member, selection.species, 1U);
    if (!back_record)
        return Result<Track>::failure(back_record.error());
    Track track;
    track.front_script = script_record_of(record.value());
    track.back_script = script_record_of(back_record.value());
    track.shadow_size = record.value().shadow_size;
    if (project_headers) {
        const auto make_header = [&](const Record& facing_record, i32 facing_program,
                                     const std::vector<i32>& facing_words) -> Result<Header> {
            auto motion_only = simulate_motion_only(facing_words, facing_record.motion_delay);
            if (!motion_only)
                return Result<Header>::failure(motion_only.error());
            auto frame_end = frame_end_ticks(facing_record);
            if (!frame_end)
                return Result<Header>::failure(frame_end.error());
            return Result<Header>::success(Header{
                static_cast<std::uint32_t>(facing_program), facing_record.motion_delay,
                facing_record.cry_delay, std::max(motion_only.value().ticks, frame_end.value())});
        };
        auto front_header = make_header(record.value(), program_id, cached->second);
        if (!front_header)
            return Result<Track>::failure(front_header.error());
        i32 back_program = back_record.value().program;
        if (back_program >= program_fallback_limit)
            back_program = 0;
        if (back_program < 0 || static_cast<std::uint32_t>(back_program) >= motion_member_count)
            return failure<Track>("the motion program is missing");
        auto back_cached = programs.find(static_cast<std::uint32_t>(back_program));
        if (back_cached == programs.end()) {
            auto member = resolve_program(static_cast<std::uint32_t>(back_program));
            if (!member)
                return Result<Track>::failure(member.error());
            program_sha1s[static_cast<std::uint32_t>(back_program)] =
                codec::sha1_hex(member.value());
            auto words = read_words(member.value());
            if (!words)
                return Result<Track>::failure(words.error());
            back_cached =
                programs.emplace(static_cast<std::uint32_t>(back_program), std::move(words).value())
                    .first;
        }
        used.insert(static_cast<std::uint32_t>(back_program));
        auto back_header = make_header(back_record.value(), back_program, back_cached->second);
        if (!back_header)
            return Result<Track>::failure(back_header.error());
        track.front_header = std::move(front_header).value();
        track.back_header = std::move(back_header).value();
    }
    track.key = selection.key;
    track.cry_delay_ticks = record.value().cry_delay;
    track.placement_x = record.value().placement_x;
    track.placement_y = record.value().placement_y;
    track.program_id = static_cast<std::uint32_t>(program_id);
    track.samples = std::move(sim.samples);
    track.terminal = sim.terminal;
    track.loop_from = sim.loop_from;
    return Result<Track>::success(std::move(track));
}

Result<CompileResult>
compile(std::span<const std::byte> metadata_member, std::uint32_t motion_member_count,
        const std::function<Result<std::vector<std::byte>>(std::uint32_t)>& resolve_program,
        const std::vector<Selection>& selections, bool project_headers) {
    CompileResult result;
    std::map<std::uint32_t, std::vector<i32>> programs;
    std::map<std::uint32_t, std::string> program_sha1s;
    std::set<std::uint32_t> used;
    for (const Selection& selection : selections) {
        auto track =
            compile_selection_track(metadata_member, motion_member_count, resolve_program,
                                    selection, project_headers, programs, program_sha1s, used);
        if (!track)
            return Result<CompileResult>::failure(track.error());
        result.tracks.push_back(std::move(track).value());
    }
    if (project_headers) {
        for (const std::uint32_t program_id : used) {
            auto baked = simulate_motion_only(programs.at(program_id), 0);
            if (!baked)
                return Result<CompileResult>::failure(baked.error());
            result.header_programs.push_back(
                ProgramSamples{program_id, std::move(baked).value().samples});
        }
    }
    result.programs_used.assign(used.begin(), used.end());
    for (const auto& [program_id, sha1] : program_sha1s)
        result.program_sha1s.emplace_back(program_id, sha1);
    return Result<CompileResult>::success(std::move(result));
}

} // namespace portemon::runtime::producer::picture_tracks
