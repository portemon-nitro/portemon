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

[[nodiscard]] Result<Literal> decode_particle_operands(LoweringState& state, std::int64_t start,
                                                       std::uint32_t opcode,
                                                       const std::string& label,
                                                       std::int64_t& offset) {
    const Literal* definition = source_input(state.effect_sources, opcode);
    if (definition == nullptr)
        return Result<Literal>::failure(
            decode_error(start, "particle handler frame is source-declared"));
    const auto operand_count_field = lit_int(lit_get(*definition, "operandCount"));
    if (!operand_count_field || *operand_count_field < 0)
        return Result<Literal>::failure(
            decode_error(start, "particle handler definition has no operand count"));
    const std::int64_t operand_count = *operand_count_field;
    std::vector<std::uint32_t> operands;
    for (std::int64_t index = 0; index < operand_count; ++index) {
        auto word = state.word(offset + index * 4);
        if (!word)
            return Result<Literal>::failure(word.error());
        operands.push_back(word.value());
    }
    if (opcode == 47U && operands.size() > 1 && operands[1] > 70U)
        return Result<Literal>::failure(decode_error(
            start, "particle continuation slot is outside the source-allocated table", offset + 4));
    Resolution resolved = state.resolver("battler-particle-action", operands);
    if (!resolved.resolved || !lit_is_table(resolved.value))
        return Result<Literal>::failure(decode_error(
            start, "handler " + label + " requires an unresolved particle action profile",
            offset + static_cast<std::int64_t>(operands.size()) * 4));
    if (lit_string(lit_get(resolved.value, "taskKind")) !=
        std::string("battler-effect-continuation"))
        return Result<Literal>::failure(
            decode_error(start, "particle action resolver returned an unknown task kind",
                         offset + static_cast<std::int64_t>(operands.size()) * 4));
    if (!operands.empty() && operands[0] > 15U)
        return Result<Literal>::failure(
            decode_error(start, "particle handler names a system outside the 16 slots", offset));
    Fields fields{{"op", str("create-parameterized-battler-effect")},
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
            return Result<Literal>::failure(decode_error(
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
            return Result<Literal>::failure(decode_error(
                start, "particle action resolver returned an invalid position-pair emitter map",
                offset + static_cast<std::int64_t>(operands.size()) * 4));
        fields.emplace_back("runtimeSelection", str("battler-particle-position-pair"));
        fields.emplace_back("emitterCases", *emitter_cases);
    }
    offset += static_cast<std::int64_t>(operands.size()) * 4;
    const std::int64_t callback_operand =
        lit_int(lit_get(*definition, "callbackOperand")).value_or(0);
    const std::uint32_t callback_index =
        callback_operand >= 1 && static_cast<std::size_t>(callback_operand) <= operands.size()
            ? operands[static_cast<std::size_t>(callback_operand) - 1]
            : 0U;
    const auto trailer_word = [&state](std::int64_t at) -> Result<std::uint32_t> {
        return state.word(at);
    };
    if (callback_index == 17U) {
        auto config_count = trailer_word(offset + 4);
        if (!config_count)
            return Result<Literal>::failure(config_count.error());
        if (config_count.value() != 6U)
            return Result<Literal>::failure(
                decode_error(offset, "emitter config count disagrees with the source reader"));
        std::array<std::uint32_t, 6> config{};
        for (std::size_t index = 0; index < config.size(); ++index) {
            auto word = trailer_word(offset + 8 + static_cast<std::int64_t>(index) * 4);
            if (!word)
                return Result<Literal>::failure(word.error());
            config[index] = word.value();
        }
        fields.emplace_back("emitterConfig", literal_record({{"zMode", num(config[0])},
                                                             {"battlerOrder", num(config[1])},
                                                             {"positionMode", num(config[2])},
                                                             {"axisMode", num(config[3])},
                                                             {"flags", num(config[4])},
                                                             {"cameraMode", num(config[5])}}));
        offset += 8 + static_cast<std::int64_t>(config_count.value()) * 4;
        const std::uint32_t position_mode = config[2];
        if (position_mode == 100U || position_mode == 101U) {
            std::vector<Literal> type_offsets;
            for (std::uint32_t type_index = 0; type_index < 6U; ++type_index) {
                auto block_count = trailer_word(offset + 4);
                if (!block_count)
                    return Result<Literal>::failure(block_count.error());
                if (block_count.value() != 4U)
                    return Result<Literal>::failure(decode_error(
                        offset, "emitter type offset count disagrees with the source reader"));
                auto ignore_side = trailer_word(offset + 8);
                auto x = trailer_word(offset + 12);
                auto y = trailer_word(offset + 16);
                auto z = trailer_word(offset + 20);
                if (!ignore_side || !x || !y || !z)
                    return Result<Literal>::failure(invalid("emitter type offset is truncated"));
                type_offsets.push_back(literal_record({{"ignoreSide", num(ignore_side.value())},
                                                       {"x", num_signed(signed32_of(x.value()))},
                                                       {"y", num_signed(signed32_of(y.value()))},
                                                       {"z", num_signed(signed32_of(z.value()))}}));
                offset += 8 + static_cast<std::int64_t>(block_count.value()) * 4;
            }
            fields.emplace_back("typeOffsets", literal_array(std::move(type_offsets)));
        }
        if (position_mode == 3U || position_mode == 4U || position_mode == 5U ||
            position_mode == 12U || position_mode == 13U) {
            auto offset_count = trailer_word(offset + 4);
            if (!offset_count)
                return Result<Literal>::failure(offset_count.error());
            if (offset_count.value() != 4U)
                return Result<Literal>::failure(
                    decode_error(offset, "emitter offset count disagrees with the source reader"));
            auto ignore_side = trailer_word(offset + 8);
            auto x = trailer_word(offset + 12);
            auto y = trailer_word(offset + 16);
            auto z = trailer_word(offset + 20);
            if (!ignore_side || !x || !y || !z)
                return Result<Literal>::failure(invalid("emitter offset is truncated"));
            fields.emplace_back("emitterOffset",
                                literal_record({{"ignoreSide", num(ignore_side.value())},
                                                {"x", num_signed(signed32_of(x.value()))},
                                                {"y", num_signed(signed32_of(y.value()))},
                                                {"z", num_signed(signed32_of(z.value()))}}));
            offset += 8 + static_cast<std::int64_t>(offset_count.value()) * 4;
        }
        std::vector<Literal> field_scripts;
        for (const std::uint32_t mask : {2U, 16U, 32U, 64U, 128U, 4096U, 8192U}) {
            if ((config[4] / mask) % 2U != 1U)
                continue;
            auto field_count = trailer_word(offset + 4);
            if (!field_count)
                return Result<Literal>::failure(field_count.error());
            if (field_count.value() != 5U)
                return Result<Literal>::failure(
                    decode_error(offset, "emitter field count disagrees with the source reader"));
            auto mode = trailer_word(offset + 8);
            auto ignore_side = trailer_word(offset + 12);
            auto x = trailer_word(offset + 16);
            auto y = trailer_word(offset + 20);
            auto z = trailer_word(offset + 24);
            if (!mode || !ignore_side || !x || !y || !z)
                return Result<Literal>::failure(invalid("emitter field script is truncated"));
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
        // The camera trailer is consumed last (position, then flags,
        // then camera).
        if (config[5] == 2U) {
            auto camera_count = trailer_word(offset + 4);
            if (!camera_count)
                return Result<Literal>::failure(camera_count.error());
            if (camera_count.value() != 4U)
                return Result<Literal>::failure(
                    decode_error(offset, "emitter camera count disagrees with the source reader"));
            auto x = trailer_word(offset + 12);
            auto y = trailer_word(offset + 16);
            auto z = trailer_word(offset + 20);
            if (!x || !y || !z)
                return Result<Literal>::failure(invalid("emitter camera angles are truncated"));
            fields.emplace_back("cameraAngles", literal_record({{"x", num(x.value())},
                                                                {"y", num(y.value())},
                                                                {"z", num(z.value())}}));
            offset += 8 + static_cast<std::int64_t>(camera_count.value()) * 4;
        }
    }
    if (callback_index >= 5U && callback_index <= 16U) {
        std::vector<Literal> script_vectors;
        for (std::uint32_t vector_index = 0; vector_index < 7U; ++vector_index) {
            auto vector_count = trailer_word(offset + 4);
            if (!vector_count)
                return Result<Literal>::failure(vector_count.error());
            if (vector_count.value() != 3U)
                return Result<Literal>::failure(decode_error(
                    offset, "emitter script vector count disagrees with the source reader"));
            auto x = trailer_word(offset + 8);
            auto y = trailer_word(offset + 12);
            auto z = trailer_word(offset + 16);
            if (!x || !y || !z)
                return Result<Literal>::failure(invalid("emitter script vector is truncated"));
            script_vectors.push_back(literal_record({{"x", num_signed(signed32_of(x.value()))},
                                                     {"y", num_signed(signed32_of(y.value()))},
                                                     {"z", num_signed(signed32_of(z.value()))}}));
            offset += 8 + static_cast<std::int64_t>(vector_count.value()) * 4;
        }
        fields.emplace_back("scriptVectors", literal_array(std::move(script_vectors)));
        auto position_count = trailer_word(offset + 4);
        if (!position_count)
            return Result<Literal>::failure(position_count.error());
        if (position_count.value() != 3U)
            return Result<Literal>::failure(decode_error(
                offset, "emitter script position count disagrees with the source reader"));
        auto px = trailer_word(offset + 8);
        auto py = trailer_word(offset + 12);
        auto pz = trailer_word(offset + 16);
        if (!px || !py || !pz)
            return Result<Literal>::failure(invalid("emitter script position is truncated"));
        fields.emplace_back("scriptPosition",
                            literal_record({{"x", num_signed(signed32_of(px.value()))},
                                            {"y", num_signed(signed32_of(py.value()))},
                                            {"z", num_signed(signed32_of(pz.value()))}}));
        offset += 8 + static_cast<std::int64_t>(position_count.value()) * 4;
        if (callback_index == 11U || callback_index == 16U) {
            auto target_count = trailer_word(offset + 4);
            if (!target_count)
                return Result<Literal>::failure(target_count.error());
            if (target_count.value() != 4U)
                return Result<Literal>::failure(decode_error(
                    offset, "emitter script target count disagrees with the source reader"));
            auto tx = trailer_word(offset + 8);
            auto ty = trailer_word(offset + 12);
            auto tz = trailer_word(offset + 16);
            auto scale_kind = trailer_word(offset + 20);
            if (!tx || !ty || !tz || !scale_kind)
                return Result<Literal>::failure(invalid("emitter script target is truncated"));
            fields.emplace_back("scriptTarget",
                                literal_record({{"x", num_signed(signed32_of(tx.value()))},
                                                {"y", num_signed(signed32_of(ty.value()))},
                                                {"z", num_signed(signed32_of(tz.value()))},
                                                {"scaleKind", num(scale_kind.value())}}));
            offset += 8 + static_cast<std::int64_t>(target_count.value()) * 4;
        }
    }
    return Result<Literal>::success(literal_record(std::move(fields)));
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
    std::map<std::size_t, std::vector<BranchRef>> targets_by_instruction;
    std::size_t targets_indexed = 0;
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
        const auto add_target = [&state, instruction_index](std::int64_t target,
                                                            std::optional<std::string> field,
                                                            std::optional<std::size_t> case_index) {
            state.targets.push_back(
                BranchRef{instruction_index, target, std::move(field), case_index});
        };
        Fields fields;
        bool have_instruction = true;
        const auto word_at = [&state](std::int64_t at) -> Result<std::uint32_t> {
            return state.word(at);
        };
        if (is_source_noop(opcode)) {
            fields = {{"op", str("noop")}};
        } else if (opcode == 0U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("interpreter-wait")}, {"values", words_array({value.value()})}};
            offset = *offset + 4;
        } else if (opcode == 5U) {
            auto sound_id = word_at(*offset);
            if (!sound_id)
                return Result<LoweredProgram>::failure(sound_id.error());
            sound_id = Result<std::uint32_t>::success(sound_id.value() % 65536U);
            if (sound_id.value() == 0U) {
                fields = {{"op", str("noop")}};
            } else {
                auto sound = resolve_sound(state.effect_sources, sound_id.value(), start);
                if (!sound)
                    return Result<LoweredProgram>::failure(sound.error());
                fields = {{"op", str("play-sound")}, {"sound", str(sound.value())}};
            }
            offset = *offset + 4;
        } else if (opcode == 8U) {
            auto first = word_at(*offset);
            auto second = word_at(*offset + 4);
            if (!first || !second)
                return Result<LoweredProgram>::failure(
                    invalid("set-blend-alpha operands are truncated"));
            fields = {{"op", str("set-blend-alpha")},
                      {"values", words_array({first.value() % 65536U, second.value() % 65536U})}};
            offset = *offset + 8;
        } else if (opcode == 9U) {
            fields = {{"op", str("reset-blend-alpha")}};
        } else if (opcode == 12U) {
            auto slot = word_at(*offset);
            auto value = word_at(*offset + 4);
            if (!slot || !value)
                return Result<LoweredProgram>::failure(
                    invalid("set-parameter operands are truncated"));
            fields = slot.value() >= 10U
                         ? Fields{{"op", str("noop")}}
                         : Fields{{"op", str("set-parameter")},
                                  {"values", words_array({slot.value(), value.value()})}};
            offset = *offset + 8;
        } else if (opcode == 17U) {
            auto component = word_at(*offset);
            auto value = word_at(*offset + 4);
            if (!component || !value)
                return Result<LoweredProgram>::failure(
                    invalid("set-background-component operands are truncated"));
            fields = {{"op", str("set-background-component")},
                      {"values", literal_array({num(component.value()),
                                                num_signed(signed16_of(value.value()))})}};
            offset = *offset + 8;
        } else if (opcode == 15U) {
            auto skip = word_at(*offset);
            if (!skip)
                return Result<LoweredProgram>::failure(skip.error());
            offset = *offset + static_cast<std::int64_t>(skip.value()) * 4;
            if (*offset > stream_size)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "word-count skip leaves the program"));
            fields = {{"op", str("skip-words")}};
            add_target(*offset, std::nullopt, std::nullopt);
        } else if (opcode == 32U) {
            auto operand = word_at(*offset);
            if (!operand)
                return Result<LoweredProgram>::failure(operand.error());
            fields = {{"op", str("clear-background-plane")}, {"values", words_array({2U})}};
            offset = *offset + 4;
        } else if (opcode == 4U) {
            fields = {{"op", str("reset-battle-presentation")}};
        } else if (opcode == 56U) {
            fields = {{"op", str("create-managed-sprite-manager")}};
        } else if (opcode == 59U) {
            fields = {{"op", str("dispose-shared-sprite-manager")}};
        } else if (opcode == 1U) {
            fields = {
                {"op", str("wait-interpreter-counter")},
                {"cursorRule",
                 str("pending-redispatch-current-opcode; zero-advances-past-current-opcode")}};
            add_target(start, std::string("branchTarget"), std::nullopt);
        } else if (opcode == 19U || opcode == 20U) {
            fields = {{"op", str("wait-for-battle-phase")},
                      {"values", words_array({opcode == 19U ? 2U : 0U})},
                      {"cursorRule", str("advance-when-phase-matches")}};
        } else if (opcode == 29U) {
            fields = {{"op", str("wait-for-sound")},
                      {"values", words_array({90U})},
                      {"cursorRule", str("advance-when-sound-finishes")}};
        } else if (opcode == 22U) {
            auto sound_id = word_at(*offset);
            auto pan = word_at(*offset + 4);
            if (!sound_id || !pan)
                return Result<LoweredProgram>::failure(
                    invalid("positioned sound operands are truncated"));
            if (sound_id.value() % 65536U == 0U) {
                fields = {{"op", str("noop")}};
            } else {
                auto sound = resolve_sound(state.effect_sources, sound_id.value() % 65536U, start);
                if (!sound)
                    return Result<LoweredProgram>::failure(sound.error());
                fields = {{"op", str("play-positioned-sound")},
                          {"sound", str(sound.value())},
                          {"values", literal_array({num_signed(signed8_of(pan.value()))})}};
            }
            offset = *offset + 8;
        } else if (opcode == 23U) {
            auto pan = word_at(*offset);
            if (!pan)
                return Result<LoweredProgram>::failure(pan.error());
            fields = {{"op", str("set-effect-pan")},
                      {"values", literal_array({num_signed(signed8_of(pan.value()))})}};
            offset = *offset + 4;
        } else if (opcode == 24U || opcode == 35U || opcode == 36U) {
            auto sound_id = word_at(*offset);
            if (!sound_id)
                return Result<LoweredProgram>::failure(sound_id.error());
            auto sound = resolve_sound(state.effect_sources, sound_id.value() % 65536U, start);
            if (!sound)
                return Result<LoweredProgram>::failure(sound.error());
            auto v1 = word_at(*offset + 4);
            auto v2 = word_at(*offset + 8);
            auto v3 = word_at(*offset + 12);
            auto v4 = word_at(*offset + 16);
            if (!v1 || !v2 || !v3 || !v4)
                return Result<LoweredProgram>::failure(
                    invalid("sound action operands are truncated"));
            fields = {{"op", str("submit-sound-action")},
                      {"sound", str(sound.value())},
                      {"taskKind", str("positioned-sound-motion")},
                      {"panConversion", str(opcode == 24U ? "converted-step"
                                                          : (opcode == 35U ? "raw" : "converted"))},
                      {"values",
                       literal_array(
                           {num_signed(signed8_of(v1.value())), num_signed(signed8_of(v2.value())),
                            num_signed(signed8_of(v3.value())), num(v4.value() % 256U)})}};
            offset = *offset + 20;
        } else if (opcode == 25U) {
            auto sound_id = word_at(*offset);
            if (!sound_id)
                return Result<LoweredProgram>::failure(sound_id.error());
            auto sound = resolve_sound(state.effect_sources, sound_id.value() % 65536U, start);
            if (!sound)
                return Result<LoweredProgram>::failure(sound.error());
            auto v1 = word_at(*offset + 4);
            auto v2 = word_at(*offset + 8);
            auto v3 = word_at(*offset + 12);
            if (!v1 || !v2 || !v3)
                return Result<LoweredProgram>::failure(
                    invalid("sound action operands are truncated"));
            fields = {{"op", str("submit-sound-action")},
                      {"sound", str(sound.value())},
                      {"taskKind", str("repeated-sound-playback")},
                      {"values", literal_array({num_signed(signed8_of(v1.value())),
                                                num(v2.value() % 256U), num(v3.value() % 256U)})}};
            offset = *offset + 16;
        } else if (opcode == 26U) {
            auto sound_id = word_at(*offset);
            if (!sound_id)
                return Result<LoweredProgram>::failure(sound_id.error());
            auto sound = resolve_sound(state.effect_sources, sound_id.value() % 65536U, start);
            if (!sound)
                return Result<LoweredProgram>::failure(sound.error());
            auto v1 = word_at(*offset + 4);
            auto v2 = word_at(*offset + 8);
            if (!v1 || !v2)
                return Result<LoweredProgram>::failure(
                    invalid("sound action operands are truncated"));
            fields = {{"op", str("submit-sound-action")},
                      {"sound", str(sound.value())},
                      {"taskKind", str("delayed-sound-playback")},
                      {"values", literal_array({num_signed(signed8_of(v1.value())),
                                                num(v2.value() % 256U)})}};
            offset = *offset + 12;
        } else if (opcode >= 46U && opcode <= 49U) {
            auto instruction = decode_particle_operands(state, start, opcode, *label, *offset);
            if (!instruction)
                return Result<LoweredProgram>::failure(instruction.error());
            state.instructions.push_back(instruction.value());
            have_instruction = false;
        } else if (opcode == 50U) {
            fields = {{"op", str("wait-for-battler-effects")},
                      {"cursorRule", str("advance-when-effects-finish")}};
        } else if (opcode == 51U || opcode == 52U) {
            std::vector<std::uint32_t> operands;
            const std::int64_t word_count = opcode == 51U ? 2 : 3;
            for (std::int64_t index = 0; index < word_count; ++index) {
                auto operand = word_at(*offset + index * 4);
                if (!operand)
                    return Result<LoweredProgram>::failure(
                        invalid("particle resource operands are truncated"));
                operands.push_back(operand.value());
            }
            auto created = particle_resource_fields(
                state, opcode == 51U ? "battler-particle-resource" : "battler-particle-resource-ex",
                start, *offset, operands, *offset + word_count * 4);
            if (!created)
                return Result<LoweredProgram>::failure(created.error());
            fields = created.value();
            offset = *offset + word_count * 4;
        } else if (opcode == 82U) {
            auto mode_word = word_at(*offset);
            auto first = word_at(*offset + 4);
            auto second = word_at(*offset + 8);
            if (!mode_word || !first || !second)
                return Result<LoweredProgram>::failure(
                    invalid("sprite effect operands are truncated"));
            fields = {
                {"op", str("start-sprite-effect")},
                {"taskKind", str("managed-sprite-draw-loop")},
                {"taskStartRule", str("battle-helper-equals-one")},
                {"mode", str(resolve_sprite_effect_mode(state.effect_sources, mode_word.value()))},
                {"values", words_array({first.value(), second.value()})}};
            offset = *offset + 12;
        } else if (opcode == 86U) {
            auto first = word_at(*offset);
            auto packed_task = word_at(*offset + 4);
            auto packed_update = word_at(*offset + 8);
            if (!first || !packed_task || !packed_update)
                return Result<LoweredProgram>::failure(
                    invalid("visual update operands are truncated"));
            const auto task_kind = resolve_task_kind(
                state.effect_sources, static_cast<std::int64_t>(packed_task.value() % 65536U));
            if (!task_kind)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "invalid visual update task selector", *offset + 12));
            // Native packing: kind is the low s16 of packedUpdate and the
            // signed amount is its high half.
            const auto update_kind = resolve_update_kind(
                state.effect_sources,
                static_cast<std::int64_t>(signed16_of(packed_update.value() % 65536U)));
            if (!update_kind)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "invalid visual axis adjustment", *offset + 12));
            fields = {{"op", str("update-battle-visual")},
                      {"taskKind", str(*task_kind)},
                      {"updateKind", str(*update_kind)},
                      {"values",
                       literal_array({num(first.value()), num(packed_task.value() / 65536U),
                                      num_signed(signed16_of(packed_update.value() / 65536U))})}};
            {
                auto resource_keys =
                    background_resource_keys(state, *label, start, first.value(), *offset + 12);
                if (!resource_keys)
                    return Result<LoweredProgram>::failure(resource_keys.error());
                fields.emplace_back("resourceKeys", resource_keys.value());
                fields.emplace_back("runtimeSelection", str("battle-background-screen-selection"));
            }
            offset = *offset + 12;
        } else if (opcode == 53U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("destroy-battler-effect")},
                      {"values", words_array({value.value()})}};
            offset = *offset + 4;
        } else if (opcode == 84U) {
            fields = {{"op", str("wait-for-confirm-input")},
                      {"values", words_array({1U})},
                      {"cursorRule", str("advance-when-confirm-input-matches")}};
        } else if (opcode == 30U) {
            auto parameter = word_at(*offset);
            auto expected = word_at(*offset + 4);
            auto target = word_at(*offset + 8);
            if (!parameter || !expected || !target)
                return Result<LoweredProgram>::failure(
                    invalid("branch-on-parameter operands are truncated"));
            if (parameter.value() >= 10U)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "parameter index is outside the ten-slot context"));
            fields = {{"op", str("branch-on-parameter")},
                      {"values", words_array({parameter.value(), expected.value()})}};
            add_target(static_cast<std::int64_t>(target.value()), std::string("branchTarget"),
                       std::nullopt);
            offset = *offset + 12;
        } else if (opcode == 31U) {
            auto selector_word = word_at(*offset);
            auto mode = word_at(*offset + 4);
            if (!selector_word || !mode)
                return Result<LoweredProgram>::failure(
                    invalid("show-pokemon-picture operands are truncated"));
            fields = {{"op", str("show-pokemon-picture")},
                      {"values", words_array({selector_word.value(), mode.value()})}};
            if (mode.value() == 1U)
                fields.emplace_back("taskKind", str("pokemon-picture-animation"));
            offset = *offset + 8;
        } else if (opcode == 33U) {
            auto operand = word_at(*offset);
            if (!operand)
                return Result<LoweredProgram>::failure(operand.error());
            fields = {{"op", str("branch-on-interpreter-state")}, {"values", literal_array({})}};
            offset = *offset + 4;
        } else if (opcode == 14U) {
            auto expected = word_at(*offset);
            auto count = word_at(*offset + 4);
            if (!expected || !count)
                return Result<LoweredProgram>::failure(
                    invalid("branch-on-battle-field operands are truncated"));
            fields = {{"op", str("branch-on-battle-field")},
                      {"values", words_array({expected.value()})}};
            add_target(*offset + 4 + static_cast<std::int64_t>(count.value()) * 4,
                       std::string("branchTarget"), std::nullopt);
            offset = *offset + 8;
        } else if (opcode == 13U) {
            auto clear_count = word_at(*offset);
            auto set_count = word_at(*offset + 4);
            if (!clear_count || !set_count)
                return Result<LoweredProgram>::failure(
                    invalid("branch-on-battle-flag operands are truncated"));
            const std::int64_t clear_target =
                *offset + static_cast<std::int64_t>(clear_count.value()) * 4;
            const std::int64_t set_target =
                *offset + 4 + static_cast<std::int64_t>(set_count.value()) * 4;
            fields = {{"op", str("branch-on-battle-flag")}, {"values", words_array({1U})}};
            add_target(set_target, std::string("branchTarget"), std::nullopt);
            add_target(clear_target, std::string("alternateTarget"), std::nullopt);
            offset = std::min(clear_target, set_target);
        } else if (opcode == 16U || opcode == 18U) {
            auto action = word_at(*offset);
            auto packed = word_at(*offset + 4);
            if (!action || !packed)
                return Result<LoweredProgram>::failure(
                    invalid("visual task operands are truncated"));
            // SwitchBackground (16) always loads the background and
            // RestoreBackground (18) always cleans up; the low word only
            // picks the transition func (0-5, or low+3 for restore).
            const std::uint32_t source_selector = packed.value() % 65536U;
            const std::string task_kind = opcode == 16U ? "battle-background-resource-load"
                                                        : "battle-presentation-resource-cleanup";
            if ((opcode == 16U && source_selector > 5U) || (opcode == 18U && source_selector > 2U))
                return Result<LoweredProgram>::failure(
                    decode_error(start, "invalid visual task selector", *offset + 8));
            fields = {{"op", str("start-visual-task")},
                      {"taskKind", str(task_kind)},
                      {"values", words_array({action.value(), packed.value() / 65536U})}};
            if (task_kind == "battle-background-resource-load") {
                auto resource_keys =
                    background_resource_keys(state, *label, start, action.value(), *offset + 8);
                if (!resource_keys)
                    return Result<LoweredProgram>::failure(resource_keys.error());
                fields.emplace_back("resourceKeys", resource_keys.value());
                fields.emplace_back("runtimeSelection", str("battle-background-screen-selection"));
            }
            offset = *offset + 8;
        } else if (opcode == 2U) {
            auto count = word_at(*offset);
            if (!count)
                return Result<LoweredProgram>::failure(count.error());
            const std::int64_t body_offset = *offset + 4;
            fields = {
                {"op", str("reserve-loop-slot")},
                {"values", words_array({count.value() % 256U})},
                {"cursorRule",
                 str("advance-to-body-when-loop-slot-free; otherwise-redispatch-count-word")}};
            add_target(body_offset, std::string("branchTarget"), std::nullopt);
            add_target(body_offset, std::string("resumeTarget"), std::nullopt);
            offset = body_offset;
        } else if (opcode == 10U) {
            auto count = word_at(*offset);
            if (!count)
                return Result<LoweredProgram>::failure(count.error());
            const std::int64_t call_target = *offset + static_cast<std::int64_t>(count.value()) * 4;
            fields = {
                {"op", str("call-subprogram")},
                {"cursorRule",
                 str("call-first-free-subprogram-slot; all-slots-busy-redispatch-count-word")}};
            add_target(call_target, std::string("branchTarget"), std::nullopt);
            add_target(*offset + 4, std::string("returnTarget"), std::nullopt);
            offset = call_target;
        } else if (opcode == 11U) {
            fields = {{"op", str("return-subprogram")},
                      {"cursorRule", str("return-to-active-subprogram-slot")}};
            offset = *offset + 4;
        } else if (opcode == 3U) {
            fields = {{"op", str("advance-loop-slot")},
                      {"cursorRule", str("rewind-to-active-loop-body-until-count")}};
        } else if (opcode == 34U) {
            // SwitchBackgroundBySide selects among three staged
            // backgrounds at runtime (defender side, opposing side,
            // contest); every set stages so the selection never goes
            // unstaged.
            std::vector<std::uint32_t> background_ids;
            for (std::int64_t index = 0; index < 3; ++index) {
                auto background_id = word_at(*offset + index * 4);
                if (!background_id)
                    return Result<LoweredProgram>::failure(
                        invalid("visual task operands are truncated"));
                background_ids.push_back(background_id.value());
            }
            fields = {{"op", str("start-visual-task")},
                      {"taskKind", str("battle-background-resource-load")},
                      {"values", words_array(background_ids)}};
            std::vector<std::pair<std::string, Literal>> sets;
            for (const auto& [side, background_id] :
                 std::array<std::pair<const char*, std::uint32_t>, 3>{
                     {{"player", background_ids[0]},
                      {"enemy", background_ids[1]},
                      {"contest", background_ids[2]}}}) {
                auto resource_keys =
                    background_resource_keys(state, *label, start, background_id, *offset + 12);
                if (!resource_keys)
                    return Result<LoweredProgram>::failure(resource_keys.error());
                sets.emplace_back(side, resource_keys.value());
            }
            fields.emplace_back("backgroundResourceSets", literal_record(std::move(sets)));
            fields.emplace_back("runtimeSelection", str("battle-background-screen-selection"));
            offset = *offset + 12;
        } else if (opcode == 70U) {
            static constexpr std::array<const char*, 6> conditions{"clear", "rain", "sand",
                                                                   "sun",   "hail", "other"};
            std::vector<Literal> cases;
            cases.reserve(conditions.size());
            for (const char* condition : conditions)
                cases.push_back(literal_record({{"condition", str(condition)}}));
            std::int64_t next_offset = stream_size;
            for (std::size_t case_index = 0; case_index < 6U; ++case_index) {
                auto count = word_at(*offset + static_cast<std::int64_t>(case_index) * 4);
                if (!count)
                    return Result<LoweredProgram>::failure(count.error());
                const std::int64_t target = *offset + static_cast<std::int64_t>(case_index) * 4 +
                                            static_cast<std::int64_t>(count.value()) * 4;
                next_offset = std::min(next_offset, target);
                add_target(target, std::nullopt, case_index + 1);
            }
            fields = {{"op", str("branch-on-weather-condition")},
                      {"branchCases", literal_array(std::move(cases))}};
            offset = next_offset;
        } else if (opcode == 71U) {
            auto count = word_at(*offset);
            if (!count)
                return Result<LoweredProgram>::failure(count.error());
            const std::int64_t match_target =
                *offset + static_cast<std::int64_t>(count.value()) * 4;
            const std::int64_t other_target = *offset + 4;
            fields = {{"op", str("branch-on-interpreter-state")}, {"values", words_array({1U})}};
            add_target(match_target, std::string("branchTarget"), std::nullopt);
            add_target(other_target, std::string("alternateTarget"), std::nullopt);
            offset = std::min(match_target, other_target);
        } else if (opcode == 64U) {
            auto selector_word = word_at(*offset);
            auto ordinary_count = word_at(*offset + 4);
            auto special_count = word_at(*offset + 8);
            if (!selector_word || !ordinary_count || !special_count)
                return Result<LoweredProgram>::failure(
                    invalid("branch-on-side-predicate operands are truncated"));
            const std::int64_t ordinary_target =
                *offset + 4 + static_cast<std::int64_t>(ordinary_count.value()) * 4;
            const std::int64_t special_target =
                *offset + 8 + static_cast<std::int64_t>(special_count.value()) * 4;
            fields = {{"op", str("branch-on-side-predicate")},
                      {"values", words_array({selector_word.value()})}};
            add_target(special_target, std::string("branchTarget"), std::nullopt);
            add_target(ordinary_target, std::string("alternateTarget"), std::nullopt);
            offset = std::min(ordinary_target, special_target);
        } else if (opcode == 66U) {
            auto stop_selector = word_at(*offset);
            if (!stop_selector)
                return Result<LoweredProgram>::failure(stop_selector.error());
            fields = {{"op", str("wait-for-cry")},
                      {"values", words_array({stop_selector.value()})},
                      {"cursorRule", str("leave-on-finished-cry; otherwise-consume-stop-word")}};
            add_target(start, std::string("branchTarget"), std::nullopt);
            add_target(*offset + 4, std::string("alternateTarget"), std::nullopt);
            offset = *offset + 4;
        } else if (opcode == 72U) {
            auto count = word_at(*offset);
            if (!count)
                return Result<LoweredProgram>::failure(count.error());
            const std::int64_t equal_target =
                *offset + static_cast<std::int64_t>(count.value()) * 4;
            const std::int64_t unequal_target = *offset + 4;
            fields = {{"op", str("branch-on-side-equality")}, {"values", literal_array({})}};
            add_target(equal_target, std::string("branchTarget"), std::nullopt);
            add_target(unequal_target, std::string("alternateTarget"), std::nullopt);
            offset = std::min(equal_target, unequal_target);
        } else if (opcode == 87U) {
            auto count = word_at(*offset);
            if (!count)
                return Result<LoweredProgram>::failure(count.error());
            const std::int64_t set_target = *offset + static_cast<std::int64_t>(count.value()) * 4;
            const std::int64_t clear_target = *offset + 4;
            fields = {{"op", str("branch-on-battle-flag")}, {"values", words_array({2U})}};
            add_target(set_target, std::string("branchTarget"), std::nullopt);
            add_target(clear_target, std::string("alternateTarget"), std::nullopt);
            offset = std::min(set_target, clear_target);
        } else if (opcode == 44U) {
            auto sound_id = word_at(*offset);
            if (!sound_id)
                return Result<LoweredProgram>::failure(sound_id.error());
            auto sound = resolve_sound(state.effect_sources, sound_id.value() % 65536U, start);
            if (!sound)
                return Result<LoweredProgram>::failure(sound.error());
            fields = {{"op", str("stop-sound")}, {"sound", str(sound.value())}};
            offset = *offset + 4;
        } else if (opcode == 45U) {
            auto selector_word = word_at(*offset);
            auto count = word_at(*offset + 4);
            if (!selector_word || !count)
                return Result<LoweredProgram>::failure(invalid("callback operands are truncated"));
            if (count.value() > 10U)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "parameter count exceeds the ten-slot context"));
            std::vector<std::uint32_t> source_operands{selector_word.value(), count.value()};
            for (std::uint32_t index = 0; index < count.value(); ++index) {
                auto value = word_at(*offset + 8 + static_cast<std::int64_t>(index) * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                source_operands.push_back(value.value());
            }
            Resolution resolved = resolver("battle-animation-callback", source_operands);
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(
                    decode_error(start,
                                 "handler " + *label +
                                     " requires an unresolved source callback: " + resolved.reason,
                                 *offset));
            if (lit_get(resolved.value, "op") != nullptr) {
                auto resource_keys = check_source_result(*offset, resolved.value, {}, {});
                if (!resource_keys)
                    return Result<LoweredProgram>::failure(resource_keys.error());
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
                    return Result<LoweredProgram>::failure(decode_error(
                        start, "source resolver returned an invalid direct callback operation",
                        *offset));
                if (lit_entry_count(resource_keys.value()) != 0)
                    return Result<LoweredProgram>::failure(decode_error(
                        *offset, "direct callback operation cannot return resource keys"));
                if (noop) {
                    fields = {{"op", str("noop")}};
                } else if (vanished) {
                    fields = {{"op", str(op_name)},
                              {"pictureSets", *lit_get(resolved.value, "pictureSets")},
                              {"vanished", *lit_get(resolved.value, "vanished")}};
                } else {
                    fields = {{"op", str(op_name)}};
                }
                offset = *offset + 8 + static_cast<std::int64_t>(count.value()) * 4;
            } else {
                const auto callback = lit_string(lit_get(resolved.value, "callback"));
                const auto task_kind = lit_string(lit_get(resolved.value, "taskKind"));
                const auto context = lit_string(lit_get(resolved.value, "context"));
                const Literal* parameters = lit_get(resolved.value, "parameters");
                if (!callback || callback->empty() || !task_kind || task_kind->empty() ||
                    !context || context->empty() || parameters == nullptr ||
                    !lit_is_table(*parameters))
                    return Result<LoweredProgram>::failure(decode_error(
                        *offset, "source resolver returned an invalid semantic callback"));
                std::vector<std::string> expected_slots;
                if (*task_kind == "battle-background-alpha-scroll-transition" ||
                    *task_kind == "battle-background-sprite-slide-transition") {
                    expected_slots = {"character", "palette", "screenDefault",
                                      "screenBattlerClassFour", "screenContextFlag"};
                } else if (*task_kind == "battle-sprite-panel-slide") {
                    for (std::uint32_t graphic = 0; graphic < 4U; ++graphic) {
                        expected_slots.push_back("stripeGraphic" + std::to_string(graphic) +
                                                 "Char");
                        expected_slots.push_back("stripeGraphic" + std::to_string(graphic) +
                                                 "Palette");
                        expected_slots.push_back("stripeGraphic" + std::to_string(graphic) +
                                                 "Screen");
                    }
                }
                auto resource_keys =
                    check_source_result(*offset, resolved.value, expected_slots, {});
                if (!resource_keys)
                    return Result<LoweredProgram>::failure(resource_keys.error());
                const bool has_resources = lit_entry_count(resource_keys.value()) != 0;
                if (has_resources) {
                    const auto selection = lit_string(lit_get(resolved.value, "runtimeSelection"));
                    if (selection != std::string("battle-background-three-way-screen-selection") &&
                        selection != std::string("object-window-stripe-selection"))
                        return Result<LoweredProgram>::failure(decode_error(
                            *offset, "source callback resources have no runtime selection"));
                }
                fields = {{"op", str("invoke-battle-animation-callback")},
                          {"callback", str(*callback)},
                          {"taskKind", str(*task_kind)},
                          {"taskContext", str(*context)}};
                if (const Literal* target = lit_get(resolved.value, "battlerTarget"))
                    fields.emplace_back("battlerTarget", *target);
                fields.emplace_back("parameters", *parameters);
                if (has_resources)
                    fields.emplace_back("resourceKeys", resource_keys.value());
                if (const Literal* selection = lit_get(resolved.value, "runtimeSelection"))
                    fields.emplace_back("runtimeSelection", *selection);
                if (const Literal* args = lit_get(resolved.value, "args")) {
                    fields.emplace_back("args", *args);
                } else {
                    // Native CallFunc copies every script word into the
                    // scratch context before invoking.
                    fields.emplace_back(
                        "args", words_array(std::vector<std::uint32_t>(source_operands.begin() + 2,
                                                                       source_operands.end())));
                }
                offset = *offset + 8 + static_cast<std::int64_t>(count.value()) * 4;
            }
        } else if (opcode == 60U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("delete-managed-sprite")},
                      {"values", words_array({value.value()})},
                      {"taskKind", str("pokemon-battler-sprite-slot")}};
            offset = *offset + 4;
        } else if (opcode == 61U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("destroy-effect-slot")}, {"values", words_array({value.value()})}};
            offset = *offset + 4;
        } else if (opcode == 62U || opcode == 63U) {
            auto first = word_at(*offset);
            auto second = word_at(*offset + 4);
            if (!first || !second)
                return Result<LoweredProgram>::failure(
                    invalid("battler byte operands are truncated"));
            fields = {
                {"op", str(opcode == 62U ? "set-battler-state-byte" : "set-battler-effect-byte")},
                {"values", words_array({first.value(), second.value() % 256U})}};
            offset = *offset + 8;
        } else if (opcode == 65U) {
            auto first = word_at(*offset);
            auto second = word_at(*offset + 4);
            auto third = word_at(*offset + 8);
            if (!first || !second || !third)
                return Result<LoweredProgram>::failure(invalid("play-cry operands are truncated"));
            fields = {{"op", str("play-cry")},
                      {"values",
                       literal_array({num(first.value()), num_signed(signed8_of(second.value())),
                                      num(third.value())})}};
            offset = *offset + 12;
        } else if (opcode == 67U) {
            fields = {{"op", str("clear-parameters")}};
        } else if (opcode == 68U || opcode == 69U) {
            auto selector_word = word_at(*offset);
            if (!selector_word)
                return Result<LoweredProgram>::failure(selector_word.error());
            if (opcode == 68U && selector_word.value() > 3U)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "presentation layout selector exceeds the source table"));
            fields = {{"op", str(opcode == 68U ? "submit-presentation-layout"
                                               : "submit-presentation-update")},
                      {"values", words_array({selector_word.value()})}};
            offset = *offset + 4;
        } else if (opcode == 21U) {
            auto selector_word = word_at(*offset);
            if (!selector_word)
                return Result<LoweredProgram>::failure(selector_word.error());
            Resolution resolved = resolver("battle-background", {selector_word.value()});
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(decode_error(
                    start, "handler " + *label + " requires unresolved battle background resource",
                    *offset + 4));
            if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
                std::string("battle-background-screen-selection"))
                return Result<LoweredProgram>::failure(decode_error(
                    start, "source resolver returned an unknown battle background selection",
                    *offset + 4));
            auto resource_keys = check_source_result(
                *offset + 4, resolved.value,
                {"character", "palette", "screenDefault", "screenAlternate"}, {});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            fields = {{"op", str("load-battle-background")},
                      {"resourceKeys", resource_keys.value()},
                      {"runtimeSelection", str("battle-background-screen-selection")}};
            offset = *offset + 4;
        } else if (opcode == 57U) {
            auto selector_word = word_at(*offset);
            if (!selector_word)
                return Result<LoweredProgram>::failure(selector_word.error());
            Resolution resolved = resolver("managed-sprite-resource-set", {selector_word.value()});
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(decode_error(
                    start, "handler " + *label + " requires unresolved managed sprite resources",
                    *offset + 4));
            if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
                std::string("battler-resource-selection"))
                return Result<LoweredProgram>::failure(decode_error(
                    start, "source resolver returned an unknown battler resource selection",
                    *offset + 4));
            auto resource_keys = check_source_result(
                *offset + 4, resolved.value, {"character", "palette", "cell", "animation"}, {});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            fields = {{"op", str("load-managed-sprite-resources")},
                      {"resourceKeys", resource_keys.value()},
                      {"runtimeSelection", str("battler-resource-selection")}};
            offset = *offset + 4;
        } else if (opcode == 58U) {
            std::vector<std::uint32_t> operands;
            for (std::int64_t index = 0; index < 4; ++index) {
                auto value = word_at(*offset + index * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                operands.push_back(value.value());
            }
            Resolution resolved = resolver("battler-sprite-resource-set", operands);
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(decode_error(
                    start,
                    "handler " + *label + " requires unresolved battler Pokémon picture selection",
                    *offset + 16));
            if (lit_string(lit_get(resolved.value, "runtimeSelection")) !=
                std::string("battler-pokemon-picture-resource"))
                return Result<LoweredProgram>::failure(decode_error(
                    start, "source resolver returned an unknown battler Pokémon picture selection",
                    *offset + 16));
            auto resource_keys = check_source_result(*offset + 16, resolved.value, {}, {});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            const auto battler_target = lit_string(lit_get(resolved.value, "battlerTarget"));
            if (!battler_target || battler_target->empty())
                return Result<LoweredProgram>::failure(decode_error(
                    start, "source resolver returned no semantic battler target", *offset + 16));
            fields = {{"op", str("create-pokemon-sprite")},
                      {"values", words_array({operands[1]})},
                      {"battlerTarget", str(*battler_target)},
                      {"spriteSlot", num(operands[2])},
                      {"runtimeSelection", str("battler-pokemon-picture-resource")},
                      {"taskKind", str("pokemon-battler-sprite-slot")}};
            offset = *offset + 16;
        } else if (opcode == 79U) {
            std::vector<std::uint32_t> operands;
            for (std::int64_t index = 0; index < 8; ++index) {
                auto value = word_at(*offset + index * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                operands.push_back(value.value());
            }
            Resolution resolved = resolver("managed-sprite-template", operands);
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(decode_error(
                    start,
                    "handler " + *label + " requires unresolved managed sprite template resources",
                    *offset + 32));
            auto resource_keys = check_source_result(*offset + 32, resolved.value,
                                                     {"character", "palette", "cell", "animation"},
                                                     {"multiCell", "multiAnimation"});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            for (const auto& [slot, operand_index] :
                 std::array<std::pair<const char*, std::size_t>, 2>{
                     {{"multiCell", 6U}, {"multiAnimation", 7U}}}) {
                const bool absent = operands[operand_index] == 0xffffffffU;
                if (absent && lit_get(resource_keys.value(), slot) != nullptr)
                    return Result<LoweredProgram>::failure(decode_error(
                        start,
                        "managed sprite optional resource does not match its source sentinel",
                        *offset + 32));
            }
            fields = {{"op", str("create-managed-sprite")},
                      {"values", words_array({operands[0], operands[1]})},
                      {"resourceKeys", resource_keys.value()}};
            offset = *offset + 32;
        } else if (opcode == 78U) {
            std::vector<std::uint32_t> operands;
            for (std::int64_t index = 0; index < 9; ++index) {
                auto value = word_at(*offset + index * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                operands.push_back(value.value());
            }
            const std::uint32_t parameter_count = operands[8];
            if (parameter_count > 10U)
                return Result<LoweredProgram>::failure(decode_error(
                    start, "configured sprite parameter count exceeds the ten-slot context",
                    *offset + 32));
            std::vector<std::uint32_t> source_operands = operands;
            for (std::uint32_t index = 0; index < parameter_count; ++index) {
                auto value = word_at(*offset + 36 + static_cast<std::int64_t>(index) * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                source_operands.push_back(value.value());
            }
            Resolution resolved = resolver("configured-sprite-action", source_operands);
            const std::int64_t instruction_offset =
                *offset + 36 + static_cast<std::int64_t>(parameter_count) * 4;
            if (!resolved.resolved) {
                const std::int64_t selector_offset =
                    resolved.reason.find("callback selector") != std::string::npos
                        ? *offset + 4
                        : instruction_offset;
                return Result<LoweredProgram>::failure(decode_error(
                    start,
                    "handler " + *label + " requires unresolved configured sprite action: " +
                        (resolved.reason.empty() ? std::string("source selection is unavailable")
                                                 : resolved.reason),
                    selector_offset));
            }
            auto resource_keys = check_source_result(instruction_offset, resolved.value,
                                                     {"character", "palette", "cell", "animation"},
                                                     {"multiCell", "multiAnimation"});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            const auto task_kind = lit_string(lit_get(resolved.value, "taskKind"));
            if (!task_kind || task_kind->empty())
                return Result<LoweredProgram>::failure(decode_error(
                    instruction_offset, "source resolver returned no configured sprite task kind"));
            const auto context = lit_string(lit_get(resolved.value, "context"));
            if (!context || context->empty())
                return Result<LoweredProgram>::failure(decode_error(
                    instruction_offset, "source resolver returned no configured sprite context"));
            const Literal* parameters = lit_get(resolved.value, "parameters");
            if (parameters == nullptr || !lit_is_table(*parameters))
                return Result<LoweredProgram>::failure(
                    decode_error(instruction_offset,
                                 "source resolver returned no typed configured sprite parameters"));
            fields = {{"op", str("create-configured-sprite")},
                      {"parameters", *parameters},
                      {"taskKind", str(*task_kind)},
                      {"taskContext", str(*context)},
                      {"resourceKeys", resource_keys.value()},
                      {"args", words_array(std::vector<std::uint32_t>(source_operands.begin() + 9,
                                                                      source_operands.end()))}};
            offset = instruction_offset;
        } else if (opcode >= 74U && opcode <= 77U) {
            auto manager_slot = word_at(*offset);
            auto member_selector = word_at(*offset + 4);
            if (!manager_slot || !member_selector)
                return Result<LoweredProgram>::failure(
                    invalid("sprite resource operands are truncated"));
            std::string role;
            std::string op_name;
            std::string slot;
            switch (opcode) {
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
            if (opcode == 75U) {
                auto third = word_at(*offset + 8);
                if (!third)
                    return Result<LoweredProgram>::failure(third.error());
                operands.push_back(third.value());
            }
            Resolution resolved = resolver(role, operands);
            if (!resolved.resolved)
                return Result<LoweredProgram>::failure(
                    decode_error(start, "handler " + *label + " requires unresolved " + role,
                                 *offset + static_cast<std::int64_t>(operands.size()) * 4));
            auto resource_keys =
                check_source_result(*offset + static_cast<std::int64_t>(operands.size()) * 4,
                                    resolved.value, {slot}, {});
            if (!resource_keys)
                return Result<LoweredProgram>::failure(resource_keys.error());
            fields = {{"op", str(op_name)},
                      {"resourceKeys", resource_keys.value()},
                      {"values", opcode == 75U ? words_array({manager_slot.value(), operands[2]})
                                               : words_array({manager_slot.value()})}};
            offset = *offset + static_cast<std::int64_t>(operands.size()) * 4;
        } else if (opcode == 73U) {
            std::vector<std::uint32_t> values;
            for (std::int64_t index = 0; index < 8; ++index) {
                auto value = word_at(*offset + index * 4);
                if (!value)
                    return Result<LoweredProgram>::failure(value.error());
                values.push_back(value.value());
            }
            const Resolution capacities = resolver("managed-sprite-manager-capacities", values);
            if (!capacities.resolved)
                return Result<LoweredProgram>::failure(
                    decode_error(start, capacities.reason.empty()
                                            ? "managed sprite manager capacities are unresolved"
                                            : capacities.reason));
            fields = {{"op", str("create-sprite-manager")}, {"values", words_array(values)}};
            offset = *offset + 32;
        } else if (opcode == 80U) {
            auto manager_index = word_at(*offset);
            if (!manager_index)
                return Result<LoweredProgram>::failure(manager_index.error());
            const Resolution disposal =
                resolver("managed-sprite-manager-disposal", {manager_index.value()});
            if (!disposal.resolved)
                return Result<LoweredProgram>::failure(decode_error(
                    start, disposal.reason.empty() ? "managed sprite manager disposal is unresolved"
                                                   : disposal.reason));
            fields = {{"op", str("dispose-sprite-manager")},
                      {"values", words_array({manager_index.value()})}};
            offset = *offset + 4;
        } else if (opcode == 81U) {
            auto first = word_at(*offset);
            auto second = word_at(*offset + 4);
            if (!first || !second)
                return Result<LoweredProgram>::failure(invalid("draw flag operands are truncated"));
            fields = {{"op", str("set-managed-sprite-draw-flag")},
                      {"values", words_array({first.value(), second.value()})}};
            offset = *offset + 8;
        } else if (opcode == 83U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("clear-effect-slot")}, {"values", words_array({value.value()})}};
            offset = *offset + 4;
        } else if (opcode == 85U) {
            auto value = word_at(*offset);
            if (!value)
                return Result<LoweredProgram>::failure(value.error());
            fields = {{"op", str("start-brightness-transition")},
                      {"values", words_array({value.value() % 256U})}};
            offset = *offset + 4;
        } else if (opcode == 55U) {
            fields = {{"op", str("source-assertion")},
                      {"target", num(static_cast<std::uint32_t>(instruction_index))},
                      {"cursorRule",
                       str("invoke-assert-service; redispatch-current-word-if-it-returns")}};
            offset = stream_size;
        } else {
            auto next_offset = read_unresolved_frame(opcode, stream, start, *offset);
            if (!next_offset)
                return Result<LoweredProgram>::failure(next_offset.error());
            static const std::map<std::uint32_t, const char*> unresolved_map{
                {21U, "battle background resource"}, {46U, "battler animation callback"},
                {47U, "battler animation callback"}, {48U, "battler animation callback"},
                {49U, "battler animation callback"}, {57U, "managed sprite resources"},
                {58U, "battler sprite resources"},   {74U, "sprite character resource"},
                {75U, "sprite palette resource"},    {76U, "sprite cell resource"},
                {77U, "sprite animation resource"},  {79U, "managed sprite template"}};
            const auto found = unresolved_map.find(opcode);
            if (found == unresolved_map.end())
                return Result<LoweredProgram>::failure(decode_error(
                    start, "handler " + *label + " has no semantic lowering", next_offset.value()));
            return Result<LoweredProgram>::failure(
                decode_error(start, "handler " + *label + " requires unresolved " + found->second,
                             next_offset.value()));
        }
        while (targets_indexed < state.targets.size()) {
            const BranchRef& branch = state.targets[targets_indexed++];
            targets_by_instruction[branch.instruction].push_back(branch);
        }
        const auto owned_targets = targets_by_instruction.find(instruction_index);
        if (opcode == 13U || opcode == 64U || opcode == 66U || opcode == 71U || opcode == 72U ||
            opcode == 87U) {
            if (owned_targets != targets_by_instruction.end())
                for (const BranchRef& branch : owned_targets->second)
                    if (branch.offset > stream_size)
                        return Result<LoweredProgram>::failure(
                            decode_error(start, "count-derived branch target leaves the program",
                                         branch.offset));
        }
        {
            std::vector<std::int64_t> branch_targets;
            if (owned_targets != targets_by_instruction.end())
                for (const BranchRef& branch : owned_targets->second)
                    branch_targets.push_back(branch.offset);
            if (!branch_targets.empty()) {
                const std::int64_t current_offset = *offset;
                for (const std::int64_t branch_offset : branch_targets)
                    if (branch_offset < stream_size && !state.parsed.contains(branch_offset) &&
                        branch_offset != current_offset)
                        state.pending.push_back(branch_offset);
                std::sort(state.pending.begin(), state.pending.end());
                if (!state.pending.empty() && state.pending.front() < current_offset) {
                    if (current_offset < stream_size && !state.parsed.contains(current_offset)) {
                        state.pending.push_back(current_offset);
                        std::sort(state.pending.begin(), state.pending.end());
                    }
                    offset = state.pending.front();
                    state.pending.erase(state.pending.begin());
                }
            }
        }
        if (have_instruction)
            state.instructions.push_back(literal_record(std::move(fields)));
    }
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

} // namespace portemon::runtime::producer::operation_detail::effect_detail
