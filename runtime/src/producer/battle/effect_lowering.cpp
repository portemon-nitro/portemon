// Closed battle-animation stream lowering: transliterates
// BattleAnimationCompiler.decodeNativeStream/decodeParticleOperands over
// literal instruction tables. Unresolvable handlers fail closed exactly
// like the oracle.
#include "runtime/src/producer/battle/effect_detail.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <set>
#include <utility>

namespace portemon::runtime::producer::operation_detail::effect_detail {
namespace {

[[nodiscard]] Error decode_error(std::int64_t offset, const std::string& message,
                                 std::int64_t cursor = -1) {
    (void)cursor;
    return Error{ErrorCode::invalid_input, message + " at byte offset " + std::to_string(offset)};
}

[[nodiscard]] Result<std::uint32_t> read_word(const std::vector<std::byte>& stream,
                                              std::int64_t offset,
                                              const char* what = "truncated 32-bit command word") {
    if (offset < 0 || offset + 4 > static_cast<std::int64_t>(stream.size()))
        return Result<std::uint32_t>::failure(decode_error(offset, what));
    const std::size_t at = static_cast<std::size_t>(offset);
    const auto byte = [&stream, at](std::size_t index) {
        return static_cast<std::uint32_t>(std::to_integer<unsigned char>(stream[at + index]));
    };
    return Result<std::uint32_t>::success(byte(0) | (byte(1) << 8U) | (byte(2) << 16U) |
                                          (byte(3) << 24U));
}

[[nodiscard]] Result<std::int64_t> read_unresolved_frame(std::uint32_t opcode,
                                                         const std::vector<std::byte>& stream,
                                                         std::int64_t start, std::int64_t offset) {
    static constexpr std::array<std::pair<std::uint32_t, std::uint32_t>, 33> fixed_words{{
        {3U, 1U},  {4U, 0U},  {11U, 1U}, {16U, 2U}, {18U, 2U}, {21U, 1U}, {22U, 2U},
        {23U, 1U}, {24U, 5U}, {25U, 4U}, {26U, 3U}, {30U, 3U}, {31U, 2U}, {33U, 1U},
        {34U, 3U}, {35U, 5U}, {36U, 5U}, {46U, 3U}, {47U, 4U}, {48U, 8U}, {49U, 6U},
        {51U, 2U}, {52U, 3U}, {53U, 1U}, {56U, 1U}, {57U, 1U}, {58U, 4U}, {61U, 1U},
        {62U, 2U}, {63U, 2U}, {65U, 3U}, {68U, 1U}, {69U, 1U},
    }};
    if (opcode == 45U) {
        auto count = read_word(stream, offset + 4);
        if (!count)
            return Result<std::int64_t>::failure(count.error());
        if (count.value() > 10U)
            return Result<std::int64_t>::failure(
                decode_error(start, "parameter count exceeds the ten-slot context"));
        return Result<std::int64_t>::success(offset + 8 +
                                             static_cast<std::int64_t>(count.value()) * 4);
    }
    if (opcode == 78U) {
        const std::int64_t count_offset = offset + 32;
        auto count = read_word(stream, count_offset);
        if (!count)
            return Result<std::int64_t>::failure(count.error());
        if (count.value() > 10U)
            return Result<std::int64_t>::failure(decode_error(
                start, "configured sprite parameter count exceeds the ten-slot context",
                count_offset));
        for (std::uint32_t index = 0; index < count.value(); ++index) {
            auto word = read_word(stream, count_offset + 4 + static_cast<std::int64_t>(index) * 4);
            if (!word)
                return Result<std::int64_t>::failure(word.error());
        }
        return Result<std::int64_t>::success(count_offset + 4 +
                                             static_cast<std::int64_t>(count.value()) * 4);
    }
    std::optional<std::uint32_t> count;
    for (const auto& [candidate, words] : fixed_words)
        if (candidate == opcode)
            count = words;
    if (opcode == 73U)
        count = 8U;
    if (opcode == 74U || opcode == 75U || opcode == 76U || opcode == 77U)
        count = opcode == 75U ? 3U : 2U;
    if (opcode == 79U)
        count = 8U;
    if (opcode == 82U || opcode == 86U)
        count = 3U;
    if (!count)
        return Result<std::int64_t>::failure(
            decode_error(start, "cursor framing depends on live interpreter state", offset));
    for (std::uint32_t index = 0; index < *count; ++index) {
        auto word = read_word(stream, offset + static_cast<std::int64_t>(index) * 4);
        if (!word)
            return Result<std::int64_t>::failure(word.error());
    }
    return Result<std::int64_t>::success(offset + static_cast<std::int64_t>(*count) * 4);
}

[[nodiscard]] Result<Literal> check_source_result(std::int64_t offset, const Literal& result,
                                                  const std::vector<std::string>& required_slots,
                                                  const std::vector<std::string>& optional_slots) {
    static constexpr std::array<const char*, 13> allowed{
        "resourceKeys",  "taskKind",      "callback", "runtimeSelection", "battlerTarget",
        "actionProfile", "callbackCases", "context",  "parameters",       "op",
        "pictureSets",   "vanished",      "args"};
    if (!lit_is_table(result))
        return Result<Literal>::failure(
            decode_error(offset, "source resolver returned an invalid selection record"));
    const auto* owner = std::get_if<Literal::TableOwner>(&result.value);
    for (const LiteralEntry& entry : (*owner)->entries) {
        const auto* name = std::get_if<std::string>(&entry.key.value);
        if (name == nullptr || std::find(allowed.begin(), allowed.end(), *name) == allowed.end())
            return Result<Literal>::failure(
                decode_error(offset, "source resolver returned an unsupported field " +
                                         (name != nullptr ? *name : std::string("?"))));
    }
    const Literal* resource_keys = lit_get(result, "resourceKeys");
    if (required_slots.empty() && resource_keys == nullptr)
        return Result<Literal>::success(literal_record({}));
    if (resource_keys == nullptr || !lit_is_table(*resource_keys))
        return Result<Literal>::failure(
            decode_error(offset, "source resolver returned no semantic resource keys"));
    std::set<std::string> expected(required_slots.begin(), required_slots.end());
    const std::set<std::string> optional(optional_slots.begin(), optional_slots.end());
    const auto* keys_owner = std::get_if<Literal::TableOwner>(&resource_keys->value);
    for (const LiteralEntry& entry : (*keys_owner)->entries) {
        const auto* slot = std::get_if<std::string>(&entry.key.value);
        const auto key = lit_string(&entry.value);
        if (slot == nullptr || (!expected.contains(*slot) && !optional.contains(*slot)) || !key ||
            key->empty())
            return Result<Literal>::failure(
                decode_error(offset, "source resolver returned an invalid semantic resource key"));
        expected.erase(*slot);
    }
    if (!expected.empty())
        return Result<Literal>::failure(decode_error(
            offset, "source resolver omitted semantic resource slot " + *expected.begin()));
    return Result<Literal>::success(*resource_keys);
}

[[nodiscard]] Result<std::string> resolve_sound(const Literal& sources, std::uint32_t sound_id,
                                                std::int64_t offset) {
    const Literal* sounds = source_table(sources, "SNDSEQ.byId");
    auto sound = lit_string(sounds != nullptr ? lit_idx(*sounds, sound_id) : nullptr);
    if (!sound || sound->empty())
        return Result<std::string>::failure(decode_error(offset, "unresolved sound selector"));
    return Result<std::string>::success(*sound);
}

using Fields = std::vector<std::pair<std::string, Literal>>;

[[nodiscard]] Literal num(std::uint32_t value) { return literal_number(value); }
[[nodiscard]] Literal num_signed(std::int64_t value) { return literal_number(value); }
[[nodiscard]] Literal str(const std::string& value) { return literal_string(value); }
[[nodiscard]] Literal words_array(const std::vector<std::uint32_t>& values) {
    std::vector<Literal> items;
    items.reserve(values.size());
    for (const std::uint32_t value : values)
        items.push_back(num(value));
    return literal_array(std::move(items));
}

struct BranchRef final {
    std::size_t instruction = 0; // 1-based index being built when recorded
    std::int64_t offset = 0;
    std::optional<std::string> field;
    std::optional<std::size_t> case_index;
};

struct LoweringState final {
    const Literal& effect_sources;
    const std::string& key;
    const std::vector<std::byte>& stream;
    const SourceResolver& resolver;
    std::vector<Literal> instructions;
    std::vector<std::int64_t> instruction_offsets;
    std::vector<BranchRef> targets;
    std::vector<std::int64_t> pending;
    std::map<std::int64_t, bool> parsed;

    [[nodiscard]] Result<std::uint32_t> word(std::int64_t offset) const {
        return read_word(stream, offset);
    }
    [[nodiscard]] std::size_t next_index() const { return instructions.size() + 1; }
    std::int64_t dispatch_offset = 0;
    Fields dispatch_fields = {};
    bool dispatch_have_instruction = true;
    std::size_t dispatch_instruction = 0;
    std::int64_t dispatch_start = 0;
    std::int64_t dispatch_stream_size = 0;
    std::uint32_t dispatch_opcode = 0;
    std::string dispatch_label{};
    std::map<std::size_t, std::vector<BranchRef>> targets_by_instruction = {};
    std::size_t targets_indexed = 0;

    void add_target(std::int64_t target, std::optional<std::string> field,
                    std::optional<std::size_t> case_index) {
        targets.push_back(BranchRef{dispatch_instruction, target, std::move(field), case_index});
    }
};

// One staged battle-background set: the resolver selection validated
// against the four screen slots, reused by every opcode that loads a
// background by id.
[[nodiscard]] Result<Literal> background_resource_keys(LoweringState& state,
                                                       const std::string& label, std::int64_t start,
                                                       std::uint32_t background_id,
                                                       std::int64_t error_offset) {
    Resolution resolved = state.resolver("battle-background", {background_id});
    if (!resolved.resolved)
        return Result<Literal>::failure(decode_error(
            start, "handler " + label + " requires unresolved battle background resource",
            error_offset));
    if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
        std::string("battle-background-screen-selection"))
        return Result<Literal>::failure(
            decode_error(start, "source resolver returned an unknown battle background selection",
                         error_offset));
    return check_source_result(error_offset, resolved.value,
                               {"character", "palette", "screenDefault", "screenAlternate"}, {});
}

// Opcodes 51/52 load a particle system into a battler slot; opcode 52
// additionally carries one skipped word before the member word.
[[nodiscard]] Result<Fields> particle_resource_fields(LoweringState& state, const std::string& role,
                                                      std::int64_t start,
                                                      std::int64_t operands_offset,
                                                      const std::vector<std::uint32_t>& operands,
                                                      std::int64_t end_offset) {
    Resolution resolved = state.resolver(role, operands);
    if (!resolved.resolved)
        return Result<Fields>::failure(
            decode_error(start, "particle source is unresolved: " + resolved.reason, end_offset));
    auto resource_keys = check_source_result(operands_offset, resolved.value, {"particle"}, {});
    if (!resource_keys)
        return Result<Fields>::failure(resource_keys.error());
    const auto resource = lit_string(lit_get(resource_keys.value(), "particle"));
    if (!resource)
        return Result<Fields>::failure(
            decode_error(start, "unresolved particle resource selector", end_offset));
    if (!operands.empty() && operands.front() > 15U)
        return Result<Fields>::failure(decode_error(
            start, "particle creation names a system outside the 16 slots", operands_offset + 4));
    return Result<Fields>::success({{"op", str("create-battler-effect")},
                                    {"systemIndex", num(operands.empty() ? 0U : operands.front())},
                                    {"resource", str(*resource)},
                                    {"taskKind", str("battle-particle-system")}});
}

[[nodiscard]] Result<std::monostate> particle_action_setup(LoweringState& state, std::int64_t start,
                                                           std::uint32_t opcode,
                                                           const std::string& label,
                                                           std::int64_t& offset, Fields& fields,
                                                           std::uint32_t& callback_index) {
    const Literal* definition = source_input(state.effect_sources, opcode);
    if (definition == nullptr)
        return Result<std::monostate>::failure(
            decode_error(start, "particle handler frame is source-declared"));
    const auto operand_count_field = lit_int(lit_get(*definition, "operandCount"));
    if (!operand_count_field || *operand_count_field < 0)
        return Result<std::monostate>::failure(
            decode_error(start, "particle handler definition has no operand count"));
    const std::int64_t operand_count = *operand_count_field;
    std::vector<std::uint32_t> operands;
    for (std::int64_t index = 0; index < operand_count; ++index) {
        auto word = state.word(offset + index * 4);
        if (!word)
            return Result<std::monostate>::failure(word.error());
        operands.push_back(word.value());
    }
    if (opcode == 47U && operands.size() > 1 && operands[1] > 70U)
        return Result<std::monostate>::failure(decode_error(
            start, "particle continuation slot is outside the source-allocated table", offset + 4));
    Resolution resolved = state.resolver("battler-particle-action", operands);
    if (!resolved.resolved || !lit_is_table(resolved.value))
        return Result<std::monostate>::failure(decode_error(
            start, "handler " + label + " requires an unresolved particle action profile",
            offset + static_cast<std::int64_t>(operands.size()) * 4));
    if (lit_string(lit_get(resolved.value, "taskKind")) !=
        std::string("battler-effect-continuation"))
        return Result<std::monostate>::failure(
            decode_error(start, "particle action resolver returned an unknown task kind",
                         offset + static_cast<std::int64_t>(operands.size()) * 4));
    if (!operands.empty() && operands[0] > 15U)
        return Result<std::monostate>::failure(
            decode_error(start, "particle handler names a system outside the 16 slots", offset));
    fields = {{"op", str("create-parameterized-battler-effect")},
              {"actionProfile", lit_get(resolved.value, "actionProfile") != nullptr
                                    ? *lit_get(resolved.value, "actionProfile")
                                    : literal_string("")},
              {"systemIndex", num(operands.empty() ? 0U : operands[0])},
              {"taskKind", str("battler-effect-continuation")}};
    const auto* emitter = lit_get(resolved.value, "emitter");
    const auto* emitter_cases = lit_get(resolved.value, "emitterCases");
    const auto* callback_cases = lit_get(resolved.value, "callbackCases");
    const auto* runtime_selection = lit_get(resolved.value, "runtimeSelection");
    const auto* action_profile = lit_get(resolved.value, "actionProfile");
    if (opcode == 46U || opcode == 47U) {
        if (action_profile == nullptr || !std::get_if<std::string>(&action_profile->value) ||
            emitter == nullptr || !std::get_if<double>(&emitter->value) ||
            emitter_cases != nullptr || callback_cases != nullptr || runtime_selection != nullptr)
            return Result<std::monostate>::failure(decode_error(
                start, "particle action resolver returned an invalid fixed emitter plan",
                offset + static_cast<std::int64_t>(operands.size()) * 4));
        fields.emplace_back("emitter", literal_number(lit_int(emitter).value_or(0)));
        if (opcode == 47U)
            fields.emplace_back("continuationSlot", num(operands.size() > 1 ? operands[1] : 0U));
    } else {
        if (lit_string(runtime_selection) != std::string("battler-particle-position-pair") ||
            emitter_cases == nullptr || !lit_is_table(*emitter_cases) ||
            action_profile == nullptr || !std::get_if<std::string>(&action_profile->value) ||
            emitter != nullptr || callback_cases != nullptr)
            return Result<std::monostate>::failure(decode_error(
                start, "particle action resolver returned an invalid position-pair emitter map",
                offset + static_cast<std::int64_t>(operands.size()) * 4));
        fields.emplace_back("runtimeSelection", str("battler-particle-position-pair"));
        fields.emplace_back("emitterCases", *emitter_cases);
    }
    offset += static_cast<std::int64_t>(operands.size()) * 4;
    const std::int64_t callback_operand =
        lit_int(lit_get(*definition, "callbackOperand")).value_or(0);
    callback_index =
        callback_operand >= 1 && static_cast<std::size_t>(callback_operand) <= operands.size()
            ? operands[static_cast<std::size_t>(callback_operand) - 1]
            : 0U;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> append_emitter_type_offsets(LoweringState& state, std::int64_t,
                                                                 std::int64_t& offset,
                                                                 Fields& fields,
                                                                 std::uint32_t position_mode) {
    if (position_mode == 100U || position_mode == 101U) {
        std::vector<Literal> type_offsets;
        for (std::uint32_t type_index = 0; type_index < 6U; ++type_index) {
            auto block_count = state.word(offset + 4);
            if (!block_count)
                return Result<std::monostate>::failure(block_count.error());
            if (block_count.value() != 4U)
                return Result<std::monostate>::failure(decode_error(
                    offset, "emitter type offset count disagrees with the source reader"));
            auto ignore_side = state.word(offset + 8);
            auto x = state.word(offset + 12);
            auto y = state.word(offset + 16);
            auto z = state.word(offset + 20);
            if (!ignore_side || !x || !y || !z)
                return Result<std::monostate>::failure(invalid("emitter type offset is truncated"));
            type_offsets.push_back(literal_record({{"ignoreSide", num(ignore_side.value())},
                                                   {"x", num_signed(signed32_of(x.value()))},
                                                   {"y", num_signed(signed32_of(y.value()))},
                                                   {"z", num_signed(signed32_of(z.value()))}}));
            offset += 8 + static_cast<std::int64_t>(block_count.value()) * 4;
        }
        fields.emplace_back("typeOffsets", literal_array(std::move(type_offsets)));
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> append_emitter_offset(LoweringState& state, std::int64_t,
                                                           std::int64_t& offset, Fields& fields,
                                                           std::uint32_t position_mode) {
    if (position_mode == 3U || position_mode == 4U || position_mode == 5U || position_mode == 12U ||
        position_mode == 13U) {
        auto offset_count = state.word(offset + 4);
        if (!offset_count)
            return Result<std::monostate>::failure(offset_count.error());
        if (offset_count.value() != 4U)
            return Result<std::monostate>::failure(
                decode_error(offset, "emitter offset count disagrees with the source reader"));
        auto ignore_side = state.word(offset + 8);
        auto x = state.word(offset + 12);
        auto y = state.word(offset + 16);
        auto z = state.word(offset + 20);
        if (!ignore_side || !x || !y || !z)
            return Result<std::monostate>::failure(invalid("emitter offset is truncated"));
        fields.emplace_back("emitterOffset",
                            literal_record({{"ignoreSide", num(ignore_side.value())},
                                            {"x", num_signed(signed32_of(x.value()))},
                                            {"y", num_signed(signed32_of(y.value()))},
                                            {"z", num_signed(signed32_of(z.value()))}}));
        offset += 8 + static_cast<std::int64_t>(offset_count.value()) * 4;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
append_emitter_field_scripts(LoweringState& state, std::int64_t, std::int64_t& offset,
                             Fields& fields, std::uint32_t flags) {
    std::vector<Literal> field_scripts;
    for (const std::uint32_t mask : {2U, 16U, 32U, 64U, 128U, 4096U, 8192U}) {
        if ((flags / mask) % 2U != 1U)
            continue;
        auto field_count = state.word(offset + 4);
        if (!field_count)
            return Result<std::monostate>::failure(field_count.error());
        if (field_count.value() != 5U)
            return Result<std::monostate>::failure(
                decode_error(offset, "emitter field count disagrees with the source reader"));
        auto mode = state.word(offset + 8);
        auto ignore_side = state.word(offset + 12);
        auto x = state.word(offset + 16);
        auto y = state.word(offset + 20);
        auto z = state.word(offset + 24);
        if (!mode || !ignore_side || !x || !y || !z)
            return Result<std::monostate>::failure(invalid("emitter field script is truncated"));
        field_scripts.push_back(literal_record({{"mask", num(mask)},
                                                {"mode", num(mode.value())},
                                                {"ignoreSide", num(ignore_side.value())},
                                                {"x", num_signed(signed32_of(x.value()))},
                                                {"y", num_signed(signed32_of(y.value()))},
                                                {"z", num_signed(signed32_of(z.value()))}}));
        offset += 8 + static_cast<std::int64_t>(field_count.value()) * 4;
    }
    if (!field_scripts.empty())
        fields.emplace_back("fieldScripts", literal_array(std::move(field_scripts)));
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> append_emitter_camera(LoweringState& state, std::int64_t,
                                                           std::int64_t& offset, Fields& fields,
                                                           std::uint32_t camera_mode) {
    if (camera_mode == 2U) {
        auto camera_count = state.word(offset + 4);
        if (!camera_count)
            return Result<std::monostate>::failure(camera_count.error());
        if (camera_count.value() != 4U)
            return Result<std::monostate>::failure(
                decode_error(offset, "emitter camera count disagrees with the source reader"));
        auto x = state.word(offset + 12);
        auto y = state.word(offset + 16);
        auto z = state.word(offset + 20);
        if (!x || !y || !z)
            return Result<std::monostate>::failure(invalid("emitter camera angles are truncated"));
        fields.emplace_back(
            "cameraAngles",
            literal_record({{"x", num(x.value())}, {"y", num(y.value())}, {"z", num(z.value())}}));
        offset += 8 + static_cast<std::int64_t>(camera_count.value()) * 4;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> append_emitter_config(LoweringState& state, std::int64_t start,
                                                           std::int64_t& offset, Fields& fields) {
    auto config_count = state.word(offset + 4);
    if (!config_count)
        return Result<std::monostate>::failure(config_count.error());
    if (config_count.value() != 6U)
        return Result<std::monostate>::failure(
            decode_error(offset, "emitter config count disagrees with the source reader"));
    std::array<std::uint32_t, 6> config{};
    for (std::size_t index = 0; index < config.size(); ++index) {
        auto word = state.word(offset + 8 + static_cast<std::int64_t>(index) * 4);
        if (!word)
            return Result<std::monostate>::failure(word.error());
        config[index] = word.value();
    }
    fields.emplace_back("emitterConfig", literal_record({{"zMode", num(config[0])},
                                                         {"battlerOrder", num(config[1])},
                                                         {"positionMode", num(config[2])},
                                                         {"axisMode", num(config[3])},
                                                         {"flags", num(config[4])},
                                                         {"cameraMode", num(config[5])}}));
    offset += 8 + static_cast<std::int64_t>(config_count.value()) * 4;
    if (auto checked = append_emitter_type_offsets(state, start, offset, fields, config[2]);
        !checked)
        return checked;
    if (auto checked = append_emitter_offset(state, start, offset, fields, config[2]); !checked)
        return checked;
    if (auto checked = append_emitter_field_scripts(state, start, offset, fields, config[4]);
        !checked)
        return checked;
    return append_emitter_camera(state, start, offset, fields, config[5]);
}

[[nodiscard]] Result<std::monostate> append_script_target(LoweringState& state, std::int64_t,
                                                          std::int64_t& offset, Fields& fields,
                                                          std::uint32_t callback_index) {
    if (callback_index == 11U || callback_index == 16U) {
        auto target_count = state.word(offset + 4);
        if (!target_count)
            return Result<std::monostate>::failure(target_count.error());
        if (target_count.value() != 4U)
            return Result<std::monostate>::failure(decode_error(
                offset, "emitter script target count disagrees with the source reader"));
        auto tx = state.word(offset + 8);
        auto ty = state.word(offset + 12);
        auto tz = state.word(offset + 16);
        auto scale_kind = state.word(offset + 20);
        if (!tx || !ty || !tz || !scale_kind)
            return Result<std::monostate>::failure(invalid("emitter script target is truncated"));
        fields.emplace_back("scriptTarget",
                            literal_record({{"x", num_signed(signed32_of(tx.value()))},
                                            {"y", num_signed(signed32_of(ty.value()))},
                                            {"z", num_signed(signed32_of(tz.value()))},
                                            {"scaleKind", num(scale_kind.value())}}));
        offset += 8 + static_cast<std::int64_t>(target_count.value()) * 4;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> append_script_vectors(LoweringState& state, std::int64_t start,
                                                           std::int64_t& offset, Fields& fields,
                                                           std::uint32_t callback_index) {
    std::vector<Literal> script_vectors;
    for (std::uint32_t vector_index = 0; vector_index < 7U; ++vector_index) {
        auto vector_count = state.word(offset + 4);
        if (!vector_count)
            return Result<std::monostate>::failure(vector_count.error());
        if (vector_count.value() != 3U)
            return Result<std::monostate>::failure(decode_error(
                offset, "emitter script vector count disagrees with the source reader"));
        auto x = state.word(offset + 8);
        auto y = state.word(offset + 12);
        auto z = state.word(offset + 16);
        if (!x || !y || !z)
            return Result<std::monostate>::failure(invalid("emitter script vector is truncated"));
        script_vectors.push_back(literal_record({{"x", num_signed(signed32_of(x.value()))},
                                                 {"y", num_signed(signed32_of(y.value()))},
                                                 {"z", num_signed(signed32_of(z.value()))}}));
        offset += 8 + static_cast<std::int64_t>(vector_count.value()) * 4;
    }
    fields.emplace_back("scriptVectors", literal_array(std::move(script_vectors)));
    auto position_count = state.word(offset + 4);
    if (!position_count)
        return Result<std::monostate>::failure(position_count.error());
    if (position_count.value() != 3U)
        return Result<std::monostate>::failure(
            decode_error(offset, "emitter script position count disagrees with the source reader"));
    auto px = state.word(offset + 8);
    auto py = state.word(offset + 12);
    auto pz = state.word(offset + 16);
    if (!px || !py || !pz)
        return Result<std::monostate>::failure(invalid("emitter script position is truncated"));
    fields.emplace_back("scriptPosition",
                        literal_record({{"x", num_signed(signed32_of(px.value()))},
                                        {"y", num_signed(signed32_of(py.value()))},
                                        {"z", num_signed(signed32_of(pz.value()))}}));
    offset += 8 + static_cast<std::int64_t>(position_count.value()) * 4;
    if (auto checked = append_script_target(state, start, offset, fields, callback_index); !checked)
        return checked;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<Literal> decode_particle_operands(LoweringState& state, std::int64_t start,
                                                       std::uint32_t opcode,
                                                       const std::string& label,
                                                       std::int64_t& offset) {
    Fields fields;
    std::uint32_t callback_index = 0;
    if (auto checked =
            particle_action_setup(state, start, opcode, label, offset, fields, callback_index);
        !checked)
        return Result<Literal>::failure(checked.error());
    if (callback_index == 17U) {
        if (auto checked = append_emitter_config(state, start, offset, fields); !checked)
            return Result<Literal>::failure(checked.error());
    }
    if (callback_index >= 5U && callback_index <= 16U) {
        if (auto checked = append_script_vectors(state, start, offset, fields, callback_index);
            !checked)
            return Result<Literal>::failure(checked.error());
    }
    return Result<Literal>::success(literal_record(std::move(fields)));
}

} // namespace

namespace {
[[nodiscard]] Result<std::monostate> lower_op_noop(LoweringState& state) {
    state.dispatch_fields = {{"op", str("noop")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_0(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("interpreter-wait")},
                             {"values", words_array({value.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_5(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    if (!sound_id)
        return Result<std::monostate>::failure(sound_id.error());
    sound_id = Result<std::uint32_t>::success(sound_id.value() % 65536U);
    if (sound_id.value() == 0U) {
        state.dispatch_fields = {{"op", str("noop")}};
    } else {
        auto sound = resolve_sound(state.effect_sources, sound_id.value(), state.dispatch_start);
        if (!sound)
            return Result<std::monostate>::failure(sound.error());
        state.dispatch_fields = {{"op", str("play-sound")}, {"sound", str(sound.value())}};
    }
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_8(LoweringState& state) {
    auto first = state.word(state.dispatch_offset);
    auto second = state.word(state.dispatch_offset + 4);
    if (!first || !second)
        return Result<std::monostate>::failure(invalid("set-blend-alpha operands are truncated"));
    state.dispatch_fields = {
        {"op", str("set-blend-alpha")},
        {"values", words_array({first.value() % 65536U, second.value() % 65536U})}};
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_9(LoweringState& state) {
    state.dispatch_fields = {{"op", str("reset-blend-alpha")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_12(LoweringState& state) {
    auto slot = state.word(state.dispatch_offset);
    auto value = state.word(state.dispatch_offset + 4);
    if (!slot || !value)
        return Result<std::monostate>::failure(invalid("set-parameter operands are truncated"));
    state.dispatch_fields = slot.value() >= 10U
                                ? Fields{{"op", str("noop")}}
                                : Fields{{"op", str("set-parameter")},
                                         {"values", words_array({slot.value(), value.value()})}};
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_17(LoweringState& state) {
    auto component = state.word(state.dispatch_offset);
    auto value = state.word(state.dispatch_offset + 4);
    if (!component || !value)
        return Result<std::monostate>::failure(
            invalid("set-background-component operands are truncated"));
    state.dispatch_fields = {{"op", str("set-background-component")},
                             {"values", literal_array({num(component.value()),
                                                       num_signed(signed16_of(value.value()))})}};
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_15(LoweringState& state) {
    auto skip = state.word(state.dispatch_offset);
    if (!skip)
        return Result<std::monostate>::failure(skip.error());
    state.dispatch_offset = state.dispatch_offset + static_cast<std::int64_t>(skip.value()) * 4;
    if (state.dispatch_offset > state.dispatch_stream_size)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start, "word-count skip leaves the program"));
    state.dispatch_fields = {{"op", str("skip-words")}};
    state.add_target(state.dispatch_offset, std::nullopt, std::nullopt);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_32(LoweringState& state) {
    auto operand = state.word(state.dispatch_offset);
    if (!operand)
        return Result<std::monostate>::failure(operand.error());
    state.dispatch_fields = {{"op", str("clear-background-plane")}, {"values", words_array({2U})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_4(LoweringState& state) {
    state.dispatch_fields = {{"op", str("reset-battle-presentation")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_56(LoweringState& state) {
    state.dispatch_fields = {{"op", str("create-managed-sprite-manager")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_59(LoweringState& state) {
    state.dispatch_fields = {{"op", str("dispose-shared-sprite-manager")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_1(LoweringState& state) {
    state.dispatch_fields = {
        {"op", str("wait-interpreter-counter")},
        {"cursorRule",
         str("pending-redispatch-current-opcode; zero-advances-past-current-opcode")}};
    state.add_target(state.dispatch_start, std::string("branchTarget"), std::nullopt);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_19_20(LoweringState& state) {
    state.dispatch_fields = {{"op", str("wait-for-battle-phase")},
                             {"values", words_array({state.dispatch_opcode == 19U ? 2U : 0U})},
                             {"cursorRule", str("advance-when-phase-matches")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_29(LoweringState& state) {
    state.dispatch_fields = {{"op", str("wait-for-sound")},
                             {"values", words_array({90U})},
                             {"cursorRule", str("advance-when-sound-finishes")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_22(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    auto pan = state.word(state.dispatch_offset + 4);
    if (!sound_id || !pan)
        return Result<std::monostate>::failure(invalid("positioned sound operands are truncated"));
    if (sound_id.value() % 65536U == 0U) {
        state.dispatch_fields = {{"op", str("noop")}};
    } else {
        auto sound =
            resolve_sound(state.effect_sources, sound_id.value() % 65536U, state.dispatch_start);
        if (!sound)
            return Result<std::monostate>::failure(sound.error());
        state.dispatch_fields = {{"op", str("play-positioned-sound")},
                                 {"sound", str(sound.value())},
                                 {"values", literal_array({num_signed(signed8_of(pan.value()))})}};
    }
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_23(LoweringState& state) {
    auto pan = state.word(state.dispatch_offset);
    if (!pan)
        return Result<std::monostate>::failure(pan.error());
    state.dispatch_fields = {{"op", str("set-effect-pan")},
                             {"values", literal_array({num_signed(signed8_of(pan.value()))})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_24_35_36(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    if (!sound_id)
        return Result<std::monostate>::failure(sound_id.error());
    auto sound =
        resolve_sound(state.effect_sources, sound_id.value() % 65536U, state.dispatch_start);
    if (!sound)
        return Result<std::monostate>::failure(sound.error());
    auto v1 = state.word(state.dispatch_offset + 4);
    auto v2 = state.word(state.dispatch_offset + 8);
    auto v3 = state.word(state.dispatch_offset + 12);
    auto v4 = state.word(state.dispatch_offset + 16);
    if (!v1 || !v2 || !v3 || !v4)
        return Result<std::monostate>::failure(invalid("sound action operands are truncated"));
    state.dispatch_fields = {
        {"op", str("submit-sound-action")},
        {"sound", str(sound.value())},
        {"taskKind", str("positioned-sound-motion")},
        {"panConversion",
         str(state.dispatch_opcode == 24U ? "converted-step"
                                          : (state.dispatch_opcode == 35U ? "raw" : "converted"))},
        {"values",
         literal_array({num_signed(signed8_of(v1.value())), num_signed(signed8_of(v2.value())),
                        num_signed(signed8_of(v3.value())), num(v4.value() % 256U)})}};
    state.dispatch_offset = state.dispatch_offset + 20;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_25(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    if (!sound_id)
        return Result<std::monostate>::failure(sound_id.error());
    auto sound =
        resolve_sound(state.effect_sources, sound_id.value() % 65536U, state.dispatch_start);
    if (!sound)
        return Result<std::monostate>::failure(sound.error());
    auto v1 = state.word(state.dispatch_offset + 4);
    auto v2 = state.word(state.dispatch_offset + 8);
    auto v3 = state.word(state.dispatch_offset + 12);
    if (!v1 || !v2 || !v3)
        return Result<std::monostate>::failure(invalid("sound action operands are truncated"));
    state.dispatch_fields = {
        {"op", str("submit-sound-action")},
        {"sound", str(sound.value())},
        {"taskKind", str("repeated-sound-playback")},
        {"values", literal_array({num_signed(signed8_of(v1.value())), num(v2.value() % 256U),
                                  num(v3.value() % 256U)})}};
    state.dispatch_offset = state.dispatch_offset + 16;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_26(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    if (!sound_id)
        return Result<std::monostate>::failure(sound_id.error());
    auto sound =
        resolve_sound(state.effect_sources, sound_id.value() % 65536U, state.dispatch_start);
    if (!sound)
        return Result<std::monostate>::failure(sound.error());
    auto v1 = state.word(state.dispatch_offset + 4);
    auto v2 = state.word(state.dispatch_offset + 8);
    if (!v1 || !v2)
        return Result<std::monostate>::failure(invalid("sound action operands are truncated"));
    state.dispatch_fields = {
        {"op", str("submit-sound-action")},
        {"sound", str(sound.value())},
        {"taskKind", str("delayed-sound-playback")},
        {"values", literal_array({num_signed(signed8_of(v1.value())), num(v2.value() % 256U)})}};
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_46_49(LoweringState& state) {
    auto instruction = decode_particle_operands(state, state.dispatch_start, state.dispatch_opcode,
                                                state.dispatch_label, state.dispatch_offset);
    if (!instruction)
        return Result<std::monostate>::failure(instruction.error());
    state.instructions.push_back(instruction.value());
    state.dispatch_have_instruction = false;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_50(LoweringState& state) {
    state.dispatch_fields = {{"op", str("wait-for-battler-effects")},
                             {"cursorRule", str("advance-when-effects-finish")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_51_52(LoweringState& state) {
    std::vector<std::uint32_t> operands;
    const std::int64_t word_count = state.dispatch_opcode == 51U ? 2 : 3;
    for (std::int64_t index = 0; index < word_count; ++index) {
        auto operand = state.word(state.dispatch_offset + index * 4);
        if (!operand)
            return Result<std::monostate>::failure(
                invalid("particle resource operands are truncated"));
        operands.push_back(operand.value());
    }
    auto created = particle_resource_fields(
        state,
        state.dispatch_opcode == 51U ? "battler-particle-resource" : "battler-particle-resource-ex",
        state.dispatch_start, state.dispatch_offset, operands,
        state.dispatch_offset + word_count * 4);
    if (!created)
        return Result<std::monostate>::failure(created.error());
    state.dispatch_fields = created.value();
    state.dispatch_offset = state.dispatch_offset + word_count * 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_82(LoweringState& state) {
    auto mode_word = state.word(state.dispatch_offset);
    auto first = state.word(state.dispatch_offset + 4);
    auto second = state.word(state.dispatch_offset + 8);
    if (!mode_word || !first || !second)
        return Result<std::monostate>::failure(invalid("sprite effect operands are truncated"));
    state.dispatch_fields = {
        {"op", str("start-sprite-effect")},
        {"taskKind", str("managed-sprite-draw-loop")},
        {"taskStartRule", str("battle-helper-equals-one")},
        {"mode", str(resolve_sprite_effect_mode(state.effect_sources, mode_word.value()))},
        {"values", words_array({first.value(), second.value()})}};
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

// The flagged palette cycle for one background id, resolved to
// decoded steps (offsets, durations, sixteen colors each) through
// the source resolver; attached only when the switch flags carry
// the cycle-start bit.
[[nodiscard]] Result<std::monostate> append_background_palette_cycle(LoweringState& state,
                                                                     std::uint32_t background_id,
                                                                     std::uint32_t flags,
                                                                     std::int64_t error_offset) {
    if ((flags & 0x80U) == 0U)
        return Result<std::monostate>::success();
    Resolution resolved = state.resolver("battle-background-palette-cycle", {background_id});
    const Literal* cycle = resolved.resolved ? lit_get(resolved.value, "paletteCycle") : nullptr;
    if (cycle == nullptr || !lit_is_table(*cycle))
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "battle background palette cycle is unresolved", error_offset));
    state.dispatch_fields.emplace_back("paletteCycle", *cycle);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_86(LoweringState& state) {
    auto first = state.word(state.dispatch_offset);
    auto packed_task = state.word(state.dispatch_offset + 4);
    auto packed_update = state.word(state.dispatch_offset + 8);
    if (!first || !packed_task || !packed_update)
        return Result<std::monostate>::failure(invalid("visual update operands are truncated"));
    // SwitchBackgroundWithFadeWait: the same background switch as
    // opcode 16 (func is the low half of the packed word, effect
    // flags its high half), plus a fade-wait adjustment word whose
    // low s16 kind picks which waits the signed high-half amount
    // moves (1-2 switch wait, 3-4 restore wait, 5-6 both).
    const std::uint32_t func = packed_task.value() % 65536U;
    const std::uint32_t flags = packed_task.value() / 65536U;
    const std::int32_t adjust_kind = signed16_of(packed_update.value() % 65536U);
    const std::int64_t amount = signed16_of(packed_update.value() / 65536U);
    if (func > 5U || adjust_kind < 0 || adjust_kind > 6)
        return Result<std::monostate>::failure(decode_error(state.dispatch_start,
                                                            "invalid background switch selector",
                                                            state.dispatch_offset + 12));
    std::int64_t switch_wait = 0;
    std::int64_t restore_wait = 0;
    switch (adjust_kind) {
    case 1:
        switch_wait += amount;
        break;
    case 2:
        switch_wait -= amount;
        break;
    case 3:
        restore_wait += amount;
        break;
    case 4:
        restore_wait -= amount;
        break;
    case 5:
        switch_wait += amount;
        restore_wait += amount;
        break;
    case 6:
        switch_wait -= amount;
        restore_wait -= amount;
        break;
    default:
        break;
    }
    const auto wrap_wait = [](std::int64_t value) {
        return ((value + 128) % 256 + 256) % 256 - 128;
    };
    const std::string task_kind =
        func <= 2U ? "battle-background-resource-load" : "battle-presentation-resource-cleanup";
    state.dispatch_fields = {{"op", str("start-visual-task")},
                             {"taskKind", str(task_kind)},
                             {"switchFunc", num(func)},
                             {"switchFadeWait", num_signed(wrap_wait(switch_wait))},
                             {"restoreFadeWait", num_signed(wrap_wait(restore_wait))},
                             {"values", words_array({first.value(), flags})}};
    if (task_kind == "battle-background-resource-load") {
        auto resource_keys =
            background_resource_keys(state, state.dispatch_label, state.dispatch_start,
                                     first.value(), state.dispatch_offset + 12);
        if (!resource_keys)
            return Result<std::monostate>::failure(resource_keys.error());
        state.dispatch_fields.emplace_back("resourceKeys", resource_keys.value());
        state.dispatch_fields.emplace_back("runtimeSelection",
                                           str("battle-background-screen-selection"));
    }
    auto cycle =
        append_background_palette_cycle(state, first.value(), flags, state.dispatch_offset + 12);
    if (!cycle)
        return Result<std::monostate>::failure(cycle.error());
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_53(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("destroy-battler-effect")},
                             {"values", words_array({value.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_84(LoweringState& state) {
    state.dispatch_fields = {{"op", str("wait-for-confirm-input")},
                             {"values", words_array({1U})},
                             {"cursorRule", str("advance-when-confirm-input-matches")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_30(LoweringState& state) {
    auto parameter = state.word(state.dispatch_offset);
    auto expected = state.word(state.dispatch_offset + 4);
    auto target = state.word(state.dispatch_offset + 8);
    if (!parameter || !expected || !target)
        return Result<std::monostate>::failure(
            invalid("branch-on-parameter operands are truncated"));
    if (parameter.value() >= 10U)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start, "parameter index is outside the ten-slot context"));
    state.dispatch_fields = {{"op", str("branch-on-parameter")},
                             {"values", words_array({parameter.value(), expected.value()})}};
    state.add_target(static_cast<std::int64_t>(target.value()), std::string("branchTarget"),
                     std::nullopt);
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_31(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    auto mode = state.word(state.dispatch_offset + 4);
    if (!selector_word || !mode)
        return Result<std::monostate>::failure(
            invalid("show-pokemon-picture operands are truncated"));
    state.dispatch_fields = {{"op", str("show-pokemon-picture")},
                             {"values", words_array({selector_word.value(), mode.value()})}};
    if (mode.value() == 1U)
        state.dispatch_fields.emplace_back("taskKind", str("pokemon-picture-animation"));
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_33(LoweringState& state) {
    auto operand = state.word(state.dispatch_offset);
    if (!operand)
        return Result<std::monostate>::failure(operand.error());
    state.dispatch_fields = {{"op", str("branch-on-interpreter-state")},
                             {"values", literal_array({})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_14(LoweringState& state) {
    auto expected = state.word(state.dispatch_offset);
    auto count = state.word(state.dispatch_offset + 4);
    if (!expected || !count)
        return Result<std::monostate>::failure(
            invalid("branch-on-battle-field operands are truncated"));
    state.dispatch_fields = {{"op", str("branch-on-battle-field")},
                             {"values", words_array({expected.value()})}};
    state.add_target(state.dispatch_offset + 4 + static_cast<std::int64_t>(count.value()) * 4,
                     std::string("branchTarget"), std::nullopt);
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_13(LoweringState& state) {
    auto clear_count = state.word(state.dispatch_offset);
    auto set_count = state.word(state.dispatch_offset + 4);
    if (!clear_count || !set_count)
        return Result<std::monostate>::failure(
            invalid("branch-on-battle-flag operands are truncated"));
    const std::int64_t clear_target =
        state.dispatch_offset + static_cast<std::int64_t>(clear_count.value()) * 4;
    const std::int64_t set_target =
        state.dispatch_offset + 4 + static_cast<std::int64_t>(set_count.value()) * 4;
    state.dispatch_fields = {{"op", str("branch-on-battle-flag")}, {"values", words_array({1U})}};
    state.add_target(set_target, std::string("branchTarget"), std::nullopt);
    state.add_target(clear_target, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = std::min(clear_target, set_target);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_16_18(LoweringState& state) {
    auto action = state.word(state.dispatch_offset);
    auto packed = state.word(state.dispatch_offset + 4);
    if (!action || !packed)
        return Result<std::monostate>::failure(invalid("visual task operands are truncated"));
    // SwitchBackground (16) always loads the background and
    // RestoreBackground (18) always cleans up; the low word picks
    // the transition func (0-5 for opcode 16, low word plus 3 for
    // restore), the high half carries the effect flags.
    const std::uint32_t source_selector = packed.value() % 65536U;
    const std::uint32_t func =
        state.dispatch_opcode == 16U ? source_selector : source_selector + 3U;
    const std::string task_kind = state.dispatch_opcode == 16U
                                      ? "battle-background-resource-load"
                                      : "battle-presentation-resource-cleanup";
    if ((state.dispatch_opcode == 16U && source_selector > 5U) ||
        (state.dispatch_opcode == 18U && source_selector > 2U))
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "invalid visual task selector", state.dispatch_offset + 8));
    state.dispatch_fields = {{"op", str("start-visual-task")},
                             {"taskKind", str(task_kind)},
                             {"switchFunc", num(func)},
                             {"values", words_array({action.value(), packed.value() / 65536U})}};
    if (task_kind == "battle-background-resource-load") {
        auto resource_keys =
            background_resource_keys(state, state.dispatch_label, state.dispatch_start,
                                     action.value(), state.dispatch_offset + 8);
        if (!resource_keys)
            return Result<std::monostate>::failure(resource_keys.error());
        state.dispatch_fields.emplace_back("resourceKeys", resource_keys.value());
        state.dispatch_fields.emplace_back("runtimeSelection",
                                           str("battle-background-screen-selection"));
    }
    auto cycle = append_background_palette_cycle(state, action.value(), packed.value() / 65536U,
                                                 state.dispatch_offset + 8);
    if (!cycle)
        return Result<std::monostate>::failure(cycle.error());
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_2(LoweringState& state) {
    auto count = state.word(state.dispatch_offset);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    const std::int64_t body_offset = state.dispatch_offset + 4;
    state.dispatch_fields = {
        {"op", str("reserve-loop-slot")},
        {"values", words_array({count.value() % 256U})},
        {"cursorRule",
         str("advance-to-body-when-loop-slot-free; otherwise-redispatch-count-word")}};
    state.add_target(body_offset, std::string("branchTarget"), std::nullopt);
    state.add_target(body_offset, std::string("resumeTarget"), std::nullopt);
    state.dispatch_offset = body_offset;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_10(LoweringState& state) {
    auto count = state.word(state.dispatch_offset);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    const std::int64_t call_target =
        state.dispatch_offset + static_cast<std::int64_t>(count.value()) * 4;
    state.dispatch_fields = {
        {"op", str("call-subprogram")},
        {"cursorRule",
         str("call-first-free-subprogram-slot; all-slots-busy-redispatch-count-word")}};
    state.add_target(call_target, std::string("branchTarget"), std::nullopt);
    state.add_target(state.dispatch_offset + 4, std::string("returnTarget"), std::nullopt);
    state.dispatch_offset = call_target;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_11(LoweringState& state) {
    state.dispatch_fields = {{"op", str("return-subprogram")},
                             {"cursorRule", str("return-to-active-subprogram-slot")}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_3(LoweringState& state) {
    state.dispatch_fields = {{"op", str("advance-loop-slot")},
                             {"cursorRule", str("rewind-to-active-loop-body-until-count")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_34(LoweringState& state) {
    // SwitchBackgroundBySide selects among three staged
    // backgrounds at runtime (defender side, opposing side,
    // contest); every set stages so the selection never goes
    // unstaged.
    std::vector<std::uint32_t> background_ids;
    for (std::int64_t index = 0; index < 3; ++index) {
        auto background_id = state.word(state.dispatch_offset + index * 4);
        if (!background_id)
            return Result<std::monostate>::failure(invalid("visual task operands are truncated"));
        background_ids.push_back(background_id.value());
    }
    // SwitchBackgroundBySide leaves the switch func at its zeroed
    // default (BlendIn) with no effect flags.
    state.dispatch_fields = {{"op", str("start-visual-task")},
                             {"taskKind", str("battle-background-resource-load")},
                             {"switchFunc", num(0U)},
                             {"values", words_array(background_ids)}};
    std::vector<std::pair<std::string, Literal>> sets;
    for (const auto& [side, background_id] :
         std::array<std::pair<const char*, std::uint32_t>, 3>{{{"player", background_ids[0]},
                                                               {"enemy", background_ids[1]},
                                                               {"contest", background_ids[2]}}}) {
        auto resource_keys =
            background_resource_keys(state, state.dispatch_label, state.dispatch_start,
                                     background_id, state.dispatch_offset + 12);
        if (!resource_keys)
            return Result<std::monostate>::failure(resource_keys.error());
        sets.emplace_back(side, resource_keys.value());
    }
    state.dispatch_fields.emplace_back("backgroundResourceSets", literal_record(std::move(sets)));
    state.dispatch_fields.emplace_back("runtimeSelection",
                                       str("battle-background-screen-selection"));
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_70(LoweringState& state) {
    static constexpr std::array<const char*, 6> conditions{"clear", "rain", "sand",
                                                           "sun",   "hail", "other"};
    std::vector<Literal> cases;
    cases.reserve(conditions.size());
    for (const char* condition : conditions)
        cases.push_back(literal_record({{"condition", str(condition)}}));
    std::int64_t next_offset = state.dispatch_stream_size;
    for (std::size_t case_index = 0; case_index < 6U; ++case_index) {
        auto count = state.word(state.dispatch_offset + static_cast<std::int64_t>(case_index) * 4);
        if (!count)
            return Result<std::monostate>::failure(count.error());
        const std::int64_t target = state.dispatch_offset +
                                    static_cast<std::int64_t>(case_index) * 4 +
                                    static_cast<std::int64_t>(count.value()) * 4;
        next_offset = std::min(next_offset, target);
        state.add_target(target, std::nullopt, case_index + 1);
    }
    state.dispatch_fields = {{"op", str("branch-on-weather-condition")},
                             {"branchCases", literal_array(std::move(cases))}};
    state.dispatch_offset = next_offset;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_71(LoweringState& state) {
    auto count = state.word(state.dispatch_offset);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    const std::int64_t match_target =
        state.dispatch_offset + static_cast<std::int64_t>(count.value()) * 4;
    const std::int64_t other_target = state.dispatch_offset + 4;
    state.dispatch_fields = {{"op", str("branch-on-interpreter-state")},
                             {"values", words_array({1U})}};
    state.add_target(match_target, std::string("branchTarget"), std::nullopt);
    state.add_target(other_target, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = std::min(match_target, other_target);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_64(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    auto ordinary_count = state.word(state.dispatch_offset + 4);
    auto special_count = state.word(state.dispatch_offset + 8);
    if (!selector_word || !ordinary_count || !special_count)
        return Result<std::monostate>::failure(
            invalid("branch-on-side-predicate operands are truncated"));
    const std::int64_t ordinary_target =
        state.dispatch_offset + 4 + static_cast<std::int64_t>(ordinary_count.value()) * 4;
    const std::int64_t special_target =
        state.dispatch_offset + 8 + static_cast<std::int64_t>(special_count.value()) * 4;
    state.dispatch_fields = {{"op", str("branch-on-side-predicate")},
                             {"values", words_array({selector_word.value()})}};
    state.add_target(special_target, std::string("branchTarget"), std::nullopt);
    state.add_target(ordinary_target, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = std::min(ordinary_target, special_target);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_66(LoweringState& state) {
    auto stop_selector = state.word(state.dispatch_offset);
    if (!stop_selector)
        return Result<std::monostate>::failure(stop_selector.error());
    state.dispatch_fields = {
        {"op", str("wait-for-cry")},
        {"values", words_array({stop_selector.value()})},
        {"cursorRule", str("leave-on-finished-cry; otherwise-consume-stop-word")}};
    state.add_target(state.dispatch_start, std::string("branchTarget"), std::nullopt);
    state.add_target(state.dispatch_offset + 4, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_72(LoweringState& state) {
    auto count = state.word(state.dispatch_offset);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    const std::int64_t equal_target =
        state.dispatch_offset + static_cast<std::int64_t>(count.value()) * 4;
    const std::int64_t unequal_target = state.dispatch_offset + 4;
    state.dispatch_fields = {{"op", str("branch-on-side-equality")}, {"values", literal_array({})}};
    state.add_target(equal_target, std::string("branchTarget"), std::nullopt);
    state.add_target(unequal_target, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = std::min(equal_target, unequal_target);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_87(LoweringState& state) {
    auto count = state.word(state.dispatch_offset);
    if (!count)
        return Result<std::monostate>::failure(count.error());
    const std::int64_t set_target =
        state.dispatch_offset + static_cast<std::int64_t>(count.value()) * 4;
    const std::int64_t clear_target = state.dispatch_offset + 4;
    state.dispatch_fields = {{"op", str("branch-on-battle-flag")}, {"values", words_array({2U})}};
    state.add_target(set_target, std::string("branchTarget"), std::nullopt);
    state.add_target(clear_target, std::string("alternateTarget"), std::nullopt);
    state.dispatch_offset = std::min(set_target, clear_target);
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_44(LoweringState& state) {
    auto sound_id = state.word(state.dispatch_offset);
    if (!sound_id)
        return Result<std::monostate>::failure(sound_id.error());
    auto sound =
        resolve_sound(state.effect_sources, sound_id.value() % 65536U, state.dispatch_start);
    if (!sound)
        return Result<std::monostate>::failure(sound.error());
    state.dispatch_fields = {{"op", str("stop-sound")}, {"sound", str(sound.value())}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
lower_semantic_callback(LoweringState& state, const Resolution& resolved,
                        const std::vector<std::uint32_t>& source_operands, std::uint32_t count) {
    const auto callback = lit_string(lit_get(resolved.value, "callback"));
    const auto task_kind = lit_string(lit_get(resolved.value, "taskKind"));
    const auto context = lit_string(lit_get(resolved.value, "context"));
    const Literal* parameters = lit_get(resolved.value, "parameters");
    if (!callback || callback->empty() || !task_kind || task_kind->empty() || !context ||
        context->empty() || parameters == nullptr || !lit_is_table(*parameters))
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_offset, "source resolver returned an invalid semantic callback"));
    std::vector<std::string> expected_slots;
    if (*task_kind == "battle-background-alpha-scroll-transition" ||
        *task_kind == "battle-background-sprite-slide-transition") {
        expected_slots = {"character", "palette", "screenDefault", "screenBattlerClassFour",
                          "screenContextFlag"};
    } else if (*task_kind == "battle-sprite-panel-slide") {
        for (std::uint32_t graphic = 0; graphic < 4U; ++graphic) {
            expected_slots.push_back("stripeGraphic" + std::to_string(graphic) + "Char");
            expected_slots.push_back("stripeGraphic" + std::to_string(graphic) + "Palette");
            expected_slots.push_back("stripeGraphic" + std::to_string(graphic) + "Screen");
        }
    }
    auto resource_keys =
        check_source_result(state.dispatch_offset, resolved.value, expected_slots, {});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    const bool has_resources = lit_entry_count(resource_keys.value()) != 0;
    if (has_resources) {
        const auto selection = lit_string(lit_get(resolved.value, "runtimeSelection"));
        if (selection != std::string("battle-background-three-way-screen-selection") &&
            selection != std::string("object-window-stripe-selection"))
            return Result<std::monostate>::failure(decode_error(
                state.dispatch_offset, "source callback resources have no runtime selection"));
    }
    state.dispatch_fields = {{"op", str("invoke-battle-animation-callback")},
                             {"callback", str(*callback)},
                             {"taskKind", str(*task_kind)},
                             {"taskContext", str(*context)}};
    if (const Literal* target = lit_get(resolved.value, "battlerTarget"))
        state.dispatch_fields.emplace_back("battlerTarget", *target);
    state.dispatch_fields.emplace_back("parameters", *parameters);
    if (has_resources)
        state.dispatch_fields.emplace_back("resourceKeys", resource_keys.value());
    if (const Literal* selection = lit_get(resolved.value, "runtimeSelection"))
        state.dispatch_fields.emplace_back("runtimeSelection", *selection);
    if (const Literal* args = lit_get(resolved.value, "args")) {
        state.dispatch_fields.emplace_back("args", *args);
    } else {
        // Native CallFunc copies every script word into the
        // scratch context before invoking.
        state.dispatch_fields.emplace_back(
            "args", words_array(std::vector<std::uint32_t>(source_operands.begin() + 2,
                                                           source_operands.end())));
    }
    state.dispatch_offset = state.dispatch_offset + 8 + static_cast<std::int64_t>(count) * 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_45(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    auto count = state.word(state.dispatch_offset + 4);
    if (!selector_word || !count)
        return Result<std::monostate>::failure(invalid("callback operands are truncated"));
    if (count.value() > 10U)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start, "parameter count exceeds the ten-slot context"));
    std::vector<std::uint32_t> source_operands{selector_word.value(), count.value()};
    for (std::uint32_t index = 0; index < count.value(); ++index) {
        auto value = state.word(state.dispatch_offset + 8 + static_cast<std::int64_t>(index) * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        source_operands.push_back(value.value());
    }
    Resolution resolved = state.resolver("battle-animation-callback", source_operands);
    if (!resolved.resolved)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start,
                         "handler " + state.dispatch_label +
                             " requires an unresolved source callback: " + resolved.reason,
                         state.dispatch_offset));
    if (lit_get(resolved.value, "op") != nullptr) {
        auto resource_keys = check_source_result(state.dispatch_offset, resolved.value, {}, {});
        if (!resource_keys)
            return Result<std::monostate>::failure(resource_keys.error());
        const std::string op_name = lit_string(lit_get(resolved.value, "op")).value_or("");
        const bool vanished =
            op_name == "set-pokemon-picture-vanished" &&
            lit_get(resolved.value, "pictureSets") != nullptr &&
            lit_is_table(*lit_get(resolved.value, "pictureSets")) &&
            std::holds_alternative<bool>(lit_get(resolved.value, "vanished")->value);
        const bool palette_op = op_name == "restore-main-background-from-grayscale" ||
                                op_name == "grayscale-main-background-fade-buffer";
        const bool noop = op_name == "noop";
        if (!vanished && !palette_op && !noop)
            return Result<std::monostate>::failure(
                decode_error(state.dispatch_start,
                             "source resolver returned an invalid direct callback operation",
                             state.dispatch_offset));
        if (lit_entry_count(resource_keys.value()) != 0)
            return Result<std::monostate>::failure(decode_error(
                state.dispatch_offset, "direct callback operation cannot return resource keys"));
        if (noop) {
            state.dispatch_fields = {{"op", str("noop")}};
        } else if (vanished) {
            state.dispatch_fields = {{"op", str(op_name)},
                                     {"pictureSets", *lit_get(resolved.value, "pictureSets")},
                                     {"vanished", *lit_get(resolved.value, "vanished")}};
        } else {
            state.dispatch_fields = {{"op", str(op_name)}};
        }
        state.dispatch_offset =
            state.dispatch_offset + 8 + static_cast<std::int64_t>(count.value()) * 4;
    } else {
        return lower_semantic_callback(state, resolved, source_operands, count.value());
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_60(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("delete-managed-sprite")},
                             {"values", words_array({value.value()})},
                             {"taskKind", str("pokemon-battler-sprite-slot")}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_61(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("destroy-effect-slot")},
                             {"values", words_array({value.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_62_63(LoweringState& state) {
    auto first = state.word(state.dispatch_offset);
    auto second = state.word(state.dispatch_offset + 4);
    if (!first || !second)
        return Result<std::monostate>::failure(invalid("battler byte operands are truncated"));
    state.dispatch_fields = {{"op", str(state.dispatch_opcode == 62U ? "set-battler-state-byte"
                                                                     : "set-battler-effect-byte")},
                             {"values", words_array({first.value(), second.value() % 256U})}};
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_65(LoweringState& state) {
    auto first = state.word(state.dispatch_offset);
    auto second = state.word(state.dispatch_offset + 4);
    auto third = state.word(state.dispatch_offset + 8);
    if (!first || !second || !third)
        return Result<std::monostate>::failure(invalid("play-cry operands are truncated"));
    state.dispatch_fields = {
        {"op", str("play-cry")},
        {"values", literal_array({num(first.value()), num_signed(signed8_of(second.value())),
                                  num(third.value())})}};
    state.dispatch_offset = state.dispatch_offset + 12;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_67(LoweringState& state) {
    state.dispatch_fields = {{"op", str("clear-parameters")}};
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_68_69(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    if (!selector_word)
        return Result<std::monostate>::failure(selector_word.error());
    if (state.dispatch_opcode == 68U && selector_word.value() > 3U)
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "presentation layout selector exceeds the source table"));
    state.dispatch_fields = {
        {"op", str(state.dispatch_opcode == 68U ? "submit-presentation-layout"
                                                : "submit-presentation-update")},
        {"values", words_array({selector_word.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_21(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    if (!selector_word)
        return Result<std::monostate>::failure(selector_word.error());
    Resolution resolved = state.resolver("battle-background", {selector_word.value()});
    if (!resolved.resolved)
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start,
            "handler " + state.dispatch_label + " requires unresolved battle background resource",
            state.dispatch_offset + 4));
    if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
        std::string("battle-background-screen-selection"))
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "source resolver returned an unknown battle background selection",
            state.dispatch_offset + 4));
    auto resource_keys =
        check_source_result(state.dispatch_offset + 4, resolved.value,
                            {"character", "palette", "screenDefault", "screenAlternate"}, {});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    state.dispatch_fields = {{"op", str("load-battle-background")},
                             {"resourceKeys", resource_keys.value()},
                             {"runtimeSelection", str("battle-background-screen-selection")}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_57(LoweringState& state) {
    auto selector_word = state.word(state.dispatch_offset);
    if (!selector_word)
        return Result<std::monostate>::failure(selector_word.error());
    Resolution resolved = state.resolver("managed-sprite-resource-set", {selector_word.value()});
    if (!resolved.resolved)
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start,
            "handler " + state.dispatch_label + " requires unresolved managed sprite resources",
            state.dispatch_offset + 4));
    if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
        std::string("battler-resource-selection"))
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "source resolver returned an unknown battler resource selection",
            state.dispatch_offset + 4));
    auto resource_keys = check_source_result(state.dispatch_offset + 4, resolved.value,
                                             {"character", "palette", "cell", "animation"}, {});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    state.dispatch_fields = {{"op", str("load-managed-sprite-resources")},
                             {"resourceKeys", resource_keys.value()},
                             {"runtimeSelection", str("battler-resource-selection")}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_58(LoweringState& state) {
    std::vector<std::uint32_t> operands;
    for (std::int64_t index = 0; index < 4; ++index) {
        auto value = state.word(state.dispatch_offset + index * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        operands.push_back(value.value());
    }
    Resolution resolved = state.resolver("battler-sprite-resource-set", operands);
    if (!resolved.resolved)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start,
                         "handler " + state.dispatch_label +
                             " requires unresolved battler Pokémon picture selection",
                         state.dispatch_offset + 16));
    if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
        std::string("battler-pokemon-picture-resource"))
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start,
                         "source resolver returned an unknown battler Pokémon picture selection",
                         state.dispatch_offset + 16));
    auto resource_keys = check_source_result(state.dispatch_offset + 16, resolved.value, {}, {});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    const auto battler_target = lit_string(lit_get(resolved.value, "battlerTarget"));
    if (!battler_target || battler_target->empty())
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "source resolver returned no semantic battler target",
            state.dispatch_offset + 16));
    state.dispatch_fields = {{"op", str("create-pokemon-sprite")},
                             {"values", words_array({operands[1]})},
                             {"battlerTarget", str(*battler_target)},
                             {"spriteSlot", num(operands[2])},
                             {"runtimeSelection", str("battler-pokemon-picture-resource")},
                             {"taskKind", str("pokemon-battler-sprite-slot")}};
    state.dispatch_offset = state.dispatch_offset + 16;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_79(LoweringState& state) {
    std::vector<std::uint32_t> operands;
    for (std::int64_t index = 0; index < 8; ++index) {
        auto value = state.word(state.dispatch_offset + index * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        operands.push_back(value.value());
    }
    Resolution resolved = state.resolver("managed-sprite-template", operands);
    if (!resolved.resolved)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start,
                         "handler " + state.dispatch_label +
                             " requires unresolved managed sprite template resources",
                         state.dispatch_offset + 32));
    auto resource_keys = check_source_result(state.dispatch_offset + 32, resolved.value,
                                             {"character", "palette", "cell", "animation"},
                                             {"multiCell", "multiAnimation"});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    for (const auto& [slot, operand_index] : std::array<std::pair<const char*, std::size_t>, 2>{
             {{"multiCell", 6U}, {"multiAnimation", 7U}}}) {
        const bool absent = operands[operand_index] == 0xffffffffU;
        if (absent && lit_get(resource_keys.value(), slot) != nullptr)
            return Result<std::monostate>::failure(
                decode_error(state.dispatch_start,
                             "managed sprite optional resource does not match its source sentinel",
                             state.dispatch_offset + 32));
    }
    state.dispatch_fields = {{"op", str("create-managed-sprite")},
                             {"values", words_array({operands[0], operands[1]})},
                             {"resourceKeys", resource_keys.value()}};
    state.dispatch_offset = state.dispatch_offset + 32;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_78(LoweringState& state) {
    std::vector<std::uint32_t> operands;
    for (std::int64_t index = 0; index < 9; ++index) {
        auto value = state.word(state.dispatch_offset + index * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        operands.push_back(value.value());
    }
    const std::uint32_t parameter_count = operands[8];
    if (parameter_count > 10U)
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "configured sprite parameter count exceeds the ten-slot context",
            state.dispatch_offset + 32));
    std::vector<std::uint32_t> source_operands = operands;
    for (std::uint32_t index = 0; index < parameter_count; ++index) {
        auto value = state.word(state.dispatch_offset + 36 + static_cast<std::int64_t>(index) * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        source_operands.push_back(value.value());
    }
    Resolution resolved = state.resolver("configured-sprite-action", source_operands);
    const std::int64_t instruction_offset =
        state.dispatch_offset + 36 + static_cast<std::int64_t>(parameter_count) * 4;
    if (!resolved.resolved) {
        const std::int64_t selector_offset =
            resolved.reason.find("callback selector") != std::string::npos
                ? state.dispatch_offset + 4
                : instruction_offset;
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start,
            "handler " + state.dispatch_label + " requires unresolved configured sprite action: " +
                (resolved.reason.empty() ? std::string("source selection is unavailable")
                                         : resolved.reason),
            selector_offset));
    }
    auto resource_keys = check_source_result(instruction_offset, resolved.value,
                                             {"character", "palette", "cell", "animation"},
                                             {"multiCell", "multiAnimation"});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    const auto task_kind = lit_string(lit_get(resolved.value, "taskKind"));
    if (!task_kind || task_kind->empty())
        return Result<std::monostate>::failure(decode_error(
            instruction_offset, "source resolver returned no configured sprite task kind"));
    const auto context = lit_string(lit_get(resolved.value, "context"));
    if (!context || context->empty())
        return Result<std::monostate>::failure(decode_error(
            instruction_offset, "source resolver returned no configured sprite context"));
    const Literal* parameters = lit_get(resolved.value, "parameters");
    if (parameters == nullptr || !lit_is_table(*parameters))
        return Result<std::monostate>::failure(decode_error(
            instruction_offset, "source resolver returned no typed configured sprite parameters"));
    state.dispatch_fields = {{"op", str("create-configured-sprite")},
                             {"parameters", *parameters},
                             {"taskKind", str(*task_kind)},
                             {"taskContext", str(*context)},
                             {"resourceKeys", resource_keys.value()},
                             {"args", words_array(std::vector<std::uint32_t>(
                                          source_operands.begin() + 9, source_operands.end()))}};
    state.dispatch_offset = instruction_offset;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_74_77(LoweringState& state) {
    auto manager_slot = state.word(state.dispatch_offset);
    auto member_selector = state.word(state.dispatch_offset + 4);
    if (!manager_slot || !member_selector)
        return Result<std::monostate>::failure(invalid("sprite resource operands are truncated"));
    std::string role;
    std::string op_name;
    std::string slot;
    switch (state.dispatch_opcode) {
    case 74U:
        role = "sprite-character";
        op_name = "load-sprite-character";
        slot = "character";
        break;
    case 75U:
        role = "sprite-palette";
        op_name = "load-sprite-palette";
        slot = "palette";
        break;
    case 76U:
        role = "sprite-cell";
        op_name = "load-sprite-cell";
        slot = "cell";
        break;
    default:
        role = "sprite-animation";
        op_name = "load-sprite-animation";
        slot = "animation";
        break;
    }
    std::vector<std::uint32_t> operands{manager_slot.value(), member_selector.value()};
    if (state.dispatch_opcode == 75U) {
        auto third = state.word(state.dispatch_offset + 8);
        if (!third)
            return Result<std::monostate>::failure(third.error());
        operands.push_back(third.value());
    }
    Resolution resolved = state.resolver(role, operands);
    if (!resolved.resolved)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start,
                         "handler " + state.dispatch_label + " requires unresolved " + role,
                         state.dispatch_offset + static_cast<std::int64_t>(operands.size()) * 4));
    auto resource_keys =
        check_source_result(state.dispatch_offset + static_cast<std::int64_t>(operands.size()) * 4,
                            resolved.value, {slot}, {});
    if (!resource_keys)
        return Result<std::monostate>::failure(resource_keys.error());
    state.dispatch_fields = {{"op", str(op_name)},
                             {"resourceKeys", resource_keys.value()},
                             {"values", state.dispatch_opcode == 75U
                                            ? words_array({manager_slot.value(), operands[2]})
                                            : words_array({manager_slot.value()})}};
    state.dispatch_offset = state.dispatch_offset + static_cast<std::int64_t>(operands.size()) * 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_73(LoweringState& state) {
    std::vector<std::uint32_t> values;
    for (std::int64_t index = 0; index < 8; ++index) {
        auto value = state.word(state.dispatch_offset + index * 4);
        if (!value)
            return Result<std::monostate>::failure(value.error());
        values.push_back(value.value());
    }
    const Resolution capacities = state.resolver("managed-sprite-manager-capacities", values);
    if (!capacities.resolved)
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, capacities.reason.empty()
                                      ? "managed sprite manager capacities are unresolved"
                                      : capacities.reason));
    state.dispatch_fields = {{"op", str("create-sprite-manager")}, {"values", words_array(values)}};
    state.dispatch_offset = state.dispatch_offset + 32;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_80(LoweringState& state) {
    auto manager_index = state.word(state.dispatch_offset);
    if (!manager_index)
        return Result<std::monostate>::failure(manager_index.error());
    const Resolution disposal =
        state.resolver("managed-sprite-manager-disposal", {manager_index.value()});
    if (!disposal.resolved)
        return Result<std::monostate>::failure(
            decode_error(state.dispatch_start, disposal.reason.empty()
                                                   ? "managed sprite manager disposal is unresolved"
                                                   : disposal.reason));
    state.dispatch_fields = {{"op", str("dispose-sprite-manager")},
                             {"values", words_array({manager_index.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_81(LoweringState& state) {
    auto first = state.word(state.dispatch_offset);
    auto second = state.word(state.dispatch_offset + 4);
    if (!first || !second)
        return Result<std::monostate>::failure(invalid("draw flag operands are truncated"));
    state.dispatch_fields = {{"op", str("set-managed-sprite-draw-flag")},
                             {"values", words_array({first.value(), second.value()})}};
    state.dispatch_offset = state.dispatch_offset + 8;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_83(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("clear-effect-slot")},
                             {"values", words_array({value.value()})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_85(LoweringState& state) {
    auto value = state.word(state.dispatch_offset);
    if (!value)
        return Result<std::monostate>::failure(value.error());
    state.dispatch_fields = {{"op", str("start-brightness-transition")},
                             {"values", words_array({value.value() % 256U})}};
    state.dispatch_offset = state.dispatch_offset + 4;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_55(LoweringState& state) {
    state.dispatch_fields = {
        {"op", str("source-assertion")},
        {"target", num(static_cast<std::uint32_t>(state.dispatch_instruction))},
        {"cursorRule", str("invoke-assert-service; redispatch-current-word-if-it-returns")}};
    state.dispatch_offset = state.dispatch_stream_size;
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> lower_op_unresolved(LoweringState& state) {
    auto next_offset = read_unresolved_frame(state.dispatch_opcode, state.stream,
                                             state.dispatch_start, state.dispatch_offset);
    if (!next_offset)
        return Result<std::monostate>::failure(next_offset.error());
    const std::int64_t resolved_offset = next_offset.value();
    static const std::map<std::uint32_t, const char*> unresolved_map{
        {21U, "battle background resource"}, {46U, "battler animation callback"},
        {47U, "battler animation callback"}, {48U, "battler animation callback"},
        {49U, "battler animation callback"}, {57U, "managed sprite resources"},
        {58U, "battler sprite resources"},   {74U, "sprite character resource"},
        {75U, "sprite palette resource"},    {76U, "sprite cell resource"},
        {77U, "sprite animation resource"},  {79U, "managed sprite template"}};
    const auto found = unresolved_map.find(state.dispatch_opcode);
    if (found == unresolved_map.end())
        return Result<std::monostate>::failure(decode_error(
            state.dispatch_start, "handler " + state.dispatch_label + " has no semantic lowering",
            resolved_offset));
    return Result<std::monostate>::failure(
        decode_error(state.dispatch_start,
                     "handler " + state.dispatch_label + " requires unresolved " + found->second,
                     resolved_offset));
    return Result<std::monostate>::success();
}
[[nodiscard]] Result<std::monostate> dispatch_lower_low(LoweringState& state);
[[nodiscard]] Result<std::monostate> dispatch_lower_mid(LoweringState& state);
[[nodiscard]] Result<std::monostate> dispatch_lower_high(LoweringState& state);

[[nodiscard]] Result<std::monostate> dispatch_lower_opcode(LoweringState& state) {
    if (is_source_noop(state.dispatch_opcode))
        return lower_op_noop(state);
    if (state.dispatch_opcode < 32U)
        return dispatch_lower_low(state);
    if (state.dispatch_opcode < 64U)
        return dispatch_lower_mid(state);
    return dispatch_lower_high(state);
}

[[nodiscard]] Result<std::monostate> dispatch_lower_low(LoweringState& state) {
    switch (state.dispatch_opcode) {
    case 0U:
        return lower_op_0(state);
    case 1U:
        return lower_op_1(state);
    case 2U:
        return lower_op_2(state);
    case 3U:
        return lower_op_3(state);
    case 4U:
        return lower_op_4(state);
    case 5U:
        return lower_op_5(state);
    case 8U:
        return lower_op_8(state);
    case 9U:
        return lower_op_9(state);
    case 10U:
        return lower_op_10(state);
    case 11U:
        return lower_op_11(state);
    case 12U:
        return lower_op_12(state);
    case 13U:
        return lower_op_13(state);
    case 14U:
        return lower_op_14(state);
    case 15U:
        return lower_op_15(state);
    case 16U:
    case 18U:
        return lower_op_16_18(state);
    case 17U:
        return lower_op_17(state);
    case 19U:
    case 20U:
        return lower_op_19_20(state);
    case 21U:
        return lower_op_21(state);
    case 22U:
        return lower_op_22(state);
    case 23U:
        return lower_op_23(state);
    case 24U:
        return lower_op_24_35_36(state);
    case 25U:
        return lower_op_25(state);
    case 26U:
        return lower_op_26(state);
    case 29U:
        return lower_op_29(state);
    case 30U:
        return lower_op_30(state);
    case 31U:
        return lower_op_31(state);
    default:
        return lower_op_unresolved(state);
    }
}

[[nodiscard]] Result<std::monostate> dispatch_lower_mid(LoweringState& state) {
    switch (state.dispatch_opcode) {
    case 32U:
        return lower_op_32(state);
    case 33U:
        return lower_op_33(state);
    case 34U:
        return lower_op_34(state);
    case 35U:
    case 36U:
        return lower_op_24_35_36(state);
    case 44U:
        return lower_op_44(state);
    case 45U:
        return lower_op_45(state);
    case 46U:
    case 47U:
    case 48U:
    case 49U:
        return lower_op_46_49(state);
    case 50U:
        return lower_op_50(state);
    case 51U:
    case 52U:
        return lower_op_51_52(state);
    case 53U:
        return lower_op_53(state);
    case 55U:
        return lower_op_55(state);
    case 56U:
        return lower_op_56(state);
    case 57U:
        return lower_op_57(state);
    case 58U:
        return lower_op_58(state);
    case 59U:
        return lower_op_59(state);
    case 60U:
        return lower_op_60(state);
    case 61U:
        return lower_op_61(state);
    case 62U:
    case 63U:
        return lower_op_62_63(state);
    default:
        return lower_op_unresolved(state);
    }
}

[[nodiscard]] Result<std::monostate> dispatch_lower_high(LoweringState& state) {
    switch (state.dispatch_opcode) {
    case 64U:
        return lower_op_64(state);
    case 65U:
        return lower_op_65(state);
    case 66U:
        return lower_op_66(state);
    case 67U:
        return lower_op_67(state);
    case 68U:
    case 69U:
        return lower_op_68_69(state);
    case 70U:
        return lower_op_70(state);
    case 71U:
        return lower_op_71(state);
    case 72U:
        return lower_op_72(state);
    case 73U:
        return lower_op_73(state);
    case 74U:
    case 75U:
    case 76U:
    case 77U:
        return lower_op_74_77(state);
    case 78U:
        return lower_op_78(state);
    case 79U:
        return lower_op_79(state);
    case 80U:
        return lower_op_80(state);
    case 81U:
        return lower_op_81(state);
    case 82U:
        return lower_op_82(state);
    case 83U:
        return lower_op_83(state);
    case 84U:
        return lower_op_84(state);
    case 85U:
        return lower_op_85(state);
    case 86U:
        return lower_op_86(state);
    case 87U:
        return lower_op_87(state);
    default:
        return lower_op_unresolved(state);
    }
}

[[nodiscard]] Result<std::monostate> index_branch_targets(LoweringState& state,
                                                          std::optional<std::int64_t>& offset) {
    while (state.targets_indexed < state.targets.size()) {
        const BranchRef& branch = state.targets[state.targets_indexed++];
        state.targets_by_instruction[branch.instruction].push_back(branch);
    }
    if (!offset)
        return Result<std::monostate>::success();
    const auto owned_targets = state.targets_by_instruction.find(state.dispatch_instruction);
    if (state.dispatch_opcode == 13U || state.dispatch_opcode == 64U ||
        state.dispatch_opcode == 66U || state.dispatch_opcode == 71U ||
        state.dispatch_opcode == 72U || state.dispatch_opcode == 87U) {
        if (owned_targets != state.targets_by_instruction.end())
            for (const BranchRef& branch : owned_targets->second)
                if (branch.offset > state.dispatch_stream_size)
                    return Result<std::monostate>::failure(decode_error(
                        state.dispatch_start, "count-derived branch target leaves the program",
                        branch.offset));
    }
    {
        std::vector<std::int64_t> branch_targets;
        if (owned_targets != state.targets_by_instruction.end())
            for (const BranchRef& branch : owned_targets->second)
                branch_targets.push_back(branch.offset);
        if (!branch_targets.empty() && state.dispatch_opcode != 1U) {
            const std::int64_t current_offset = *offset;
            for (const std::int64_t branch_offset : branch_targets)
                if (branch_offset < state.dispatch_stream_size &&
                    !state.parsed.contains(branch_offset) && branch_offset != current_offset)
                    state.pending.push_back(branch_offset);
            std::sort(state.pending.begin(), state.pending.end());
            if (!state.pending.empty() && state.pending.front() < current_offset) {
                if (current_offset < state.dispatch_stream_size &&
                    !state.parsed.contains(current_offset)) {
                    state.pending.push_back(current_offset);
                    std::sort(state.pending.begin(), state.pending.end());
                }
                offset = state.pending.front();
                state.pending.erase(state.pending.begin());
            }
        }
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<LoweredProgram> finish_lowered_program(LoweringState& state) {
    const std::int64_t stream_size = static_cast<std::int64_t>(state.stream.size());
    std::map<std::int64_t, std::size_t> instruction_at_offset;
    for (std::size_t index = 0; index < state.instruction_offsets.size(); ++index)
        instruction_at_offset[state.instruction_offsets[index]] = index + 1;
    for (const BranchRef& branch : state.targets) {
        std::optional<std::size_t> target;
        const auto found = instruction_at_offset.find(branch.offset);
        if (found != instruction_at_offset.end())
            target = found->second;
        else if (branch.offset == stream_size)
            target = state.instructions.size() + 1;
        if (!target)
            return Result<LoweredProgram>::failure(
                decode_error(branch.offset, "skip target is not an instruction boundary"));
        Literal& instruction = state.instructions[branch.instruction - 1];
        if (branch.case_index) {
            Literal cases = *lit_get(instruction, "branchCases");
            const Literal* case_record =
                lit_idx(cases, static_cast<std::int64_t>(*branch.case_index));
            Literal updated_case =
                lit_set(*case_record, "target", num(static_cast<std::uint32_t>(*target)));
            // Rebuild the cases array with the targeted case replaced.
            std::vector<Literal> rebuilt;
            const std::size_t case_count = lit_array_size(cases);
            for (std::size_t index = 1; index <= case_count; ++index) {
                const Literal* entry = lit_idx(cases, static_cast<std::int64_t>(index));
                rebuilt.push_back(index == *branch.case_index ? updated_case : *entry);
            }
            instruction = lit_set(instruction, "branchCases", literal_array(std::move(rebuilt)));
        } else {
            instruction = lit_set(instruction, branch.field.value_or("target").c_str(),
                                  num(static_cast<std::uint32_t>(*target)));
        }
    }
    for (Literal& instruction : state.instructions) {
        if (lit_string(lit_get(instruction, "op")) == std::string("source-assertion"))
            instruction = lit_set(instruction, "target",
                                  num(static_cast<std::uint32_t>(state.instructions.size() + 1)));
    }
    for (std::size_t index = 0; index < state.instructions.size(); ++index) {
        Literal& instruction = state.instructions[index];
        const auto* values = lit_get(instruction, "values");
        const auto first_value = values != nullptr ? lit_int(lit_idx(*values, 1)) : std::nullopt;
        const auto branch_target = lit_int(lit_get(instruction, "branchTarget"));
        if (lit_string(lit_get(instruction, "op")) == std::string("branch-on-interpreter-state") &&
            first_value && *first_value == 1 && branch_target) {
            const std::int64_t boundary = *branch_target;
            if (boundary > 1 &&
                boundary <= static_cast<std::int64_t>(state.instructions.size()) + 1) {
                Literal& closing = state.instructions[static_cast<std::size_t>(boundary) - 2];
                if (lit_string(lit_get(closing, "op")) == std::string("reset-battle-presentation"))
                    closing =
                        lit_set(closing, "target",
                                num(static_cast<std::uint32_t>(state.instructions.size() + 1)));
            }
        }
    }
    LoweredProgram program;
    program.instructions = state.instructions;
    for (const std::int64_t at : state.instruction_offsets)
        program.source_offsets.push_back(static_cast<std::uint32_t>(at));
    std::set<std::string> seen;
    for (const Literal& instruction : program.instructions) {
        const auto task_kind = lit_string(lit_get(instruction, "taskKind"));
        if (task_kind && seen.insert(*task_kind).second)
            program.task_kinds.push_back(*task_kind);
    }
    return Result<LoweredProgram>::success(std::move(program));
}

} // namespace

Result<LoweredProgram> lower_stream(const Literal& sources, const std::string& key,
                                    const std::vector<std::byte>& stream,
                                    const SourceResolver& resolver) {
    if (stream.empty() || stream.size() % 4U != 0U)
        return Result<LoweredProgram>::failure(
            decode_error(0, "command stream must contain complete 32-bit words"));
    LoweringState state{sources, key, stream, resolver, {}, {}, {}, {}, {}};
    // Branch targets are indexed by owning instruction as they are
    // recorded, so the per-instruction checks below never rescan the
    // whole target list.
    const std::int64_t stream_size = static_cast<std::int64_t>(stream.size());
    std::optional<std::int64_t> offset = 0;
    while (true) {
        while (offset && (*offset >= stream_size || state.parsed.contains(*offset))) {
            offset = std::nullopt;
            while (!state.pending.empty()) {
                const std::int64_t candidate = state.pending.front();
                state.pending.erase(state.pending.begin());
                if (candidate < stream_size && !state.parsed.contains(candidate)) {
                    offset = candidate;
                    break;
                }
            }
            if (!offset)
                break;
        }
        if (!offset)
            break;
        const std::int64_t start = *offset;
        state.parsed[start] = true;
        state.pending.erase(std::remove(state.pending.begin(), state.pending.end(), start),
                            state.pending.end());
        state.instruction_offsets.push_back(start);
        auto opcode_result = state.word(*offset);
        if (!opcode_result)
            return Result<LoweredProgram>::failure(opcode_result.error());
        const std::uint32_t opcode = opcode_result.value();
        offset = *offset + 4;
        const auto label = handler_label(state.effect_sources, opcode);
        if (!label)
            return Result<LoweredProgram>::failure(
                decode_error(start, "unknown dispatch opcode " + std::to_string(opcode)));
        const std::size_t instruction_index = state.next_index();
        state.dispatch_offset = *offset;
        state.dispatch_fields = {};
        state.dispatch_have_instruction = true;
        state.dispatch_instruction = instruction_index;
        state.dispatch_start = start;
        state.dispatch_opcode = opcode;
        state.dispatch_label = *label;
        state.dispatch_stream_size = stream_size;
        if (auto dispatched = dispatch_lower_opcode(state); !dispatched)
            return Result<LoweredProgram>::failure(dispatched.error());
        offset = state.dispatch_offset;
        Fields fields = state.dispatch_fields;
        bool have_instruction = state.dispatch_have_instruction;
        if (auto indexed = index_branch_targets(state, offset); !indexed)
            return Result<LoweredProgram>::failure(indexed.error());
        if (have_instruction)
            state.instructions.push_back(literal_record(std::move(fields)));
    }
    return finish_lowered_program(state);
}

} // namespace portemon::runtime::producer::operation_detail::effect_detail
