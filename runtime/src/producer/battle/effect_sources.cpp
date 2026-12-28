// Battle-effect source-table access and resolver ports over the
// Lua-passed effectSources tables (decoded once by the hgss.battle_effect
// operation decoder); resolver logic here transliterates
// BattleAnimationSources functions over those tables.
#include "runtime/src/producer/battle/effect_detail.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <utility>

namespace portemon::runtime::producer::operation_detail::effect_detail {
namespace {

[[nodiscard]] Literal record_of(std::vector<std::pair<std::string, Literal>> fields) {
    return literal_record(std::move(fields));
}

[[nodiscard]] Literal string_array(std::vector<std::string> values) {
    std::vector<Literal> items;
    items.reserve(values.size());
    for (std::string& value : values)
        items.push_back(literal_string(std::move(value)));
    return literal_array(std::move(items));
}

[[nodiscard]] Resolution resolved(Literal value) {
    Resolution result;
    result.resolved = true;
    result.value = std::move(value);
    return result;
}

[[nodiscard]] Resolution unresolved(std::string reason) {
    Resolution result;
    result.reason = std::move(reason);
    return result;
}

[[nodiscard]] std::uint32_t operand_at(const std::vector<std::uint32_t>& operands,
                                       std::size_t one_based) {
    return one_based >= 1 && one_based <= operands.size() ? operands[one_based - 1] : 0U;
}

[[nodiscard]] Literal picture_sets_from_mask(std::uint32_t mask) {
    std::vector<std::string> sets;
    const std::uint32_t position_mask = mask % 0x80U;
    if (position_mask % 0x80U >= 0x40U) {
        sets.push_back("all-battler-positions");
    } else if (position_mask % 0x40U >= 0x20U) {
        sets.push_back("other-battler-positions");
    } else {
        if (position_mask % 0x04U >= 0x02U)
            sets.push_back("active-battler");
        if (position_mask % 0x08U >= 0x04U)
            sets.push_back("active-battler-pair-when-enabled");
        if (position_mask % 0x10U >= 0x08U)
            sets.push_back("opposing-battler");
        if (position_mask % 0x20U >= 0x10U)
            sets.push_back("opposing-battler-pair-when-enabled");
    }
    return string_array(std::move(sets));
}

[[nodiscard]] std::optional<std::string> linear_role_target(std::uint32_t role) {
    switch (role) {
    case 2U:
        return std::string("attacker");
    case 4U:
        return std::string("attacker-related-position-when-paired");
    case 8U:
        return std::string("target");
    case 16U:
        return std::string("target-related-position-when-paired");
    default:
        return std::nullopt;
    }
}

[[nodiscard]] std::optional<std::string> picture_target_name(std::uint32_t code) {
    switch (code) {
    case 258U:
        return std::string("active-battler");
    case 260U:
        return std::string("active-battler-pair-when-enabled");
    case 264U:
        return std::string("opposing-battler");
    case 272U:
        return std::string("opposing-battler-pair-when-enabled");
    default:
        return std::nullopt;
    }
}

struct ConstantCallbackPlan final {
    std::uint32_t selector = 0;
    const char* callback = nullptr;
    const char* task_kind = nullptr;
    const char* context = nullptr;
    const char* battler_target = nullptr;
    const char* zero_count_error = nullptr;
};

inline constexpr std::array<ConstantCallbackPlan, 36> constant_callback_plans{{
    {0U, "battle-visual-none", "battle-visual-none", "pokemon-picture", nullptr,
     "empty callback carries no source operands"},
    {1U, "battle-visual-one-frame-task", "battle-visual-one-frame-task", "pokemon-picture", nullptr,
     "one-frame callback carries no source operands"},
    {2U, "battle-visual-one-frame-sound-task", "battle-visual-one-frame-sound-task",
     "pokemon-picture", nullptr, "one-frame sound callback carries no source operands"},
    {3U, "battle-visual-one-frame-uncounted-task", "battle-visual-one-frame-uncounted-task",
     "pokemon-picture", nullptr, "one-frame uncounted callback carries no source operands"},
    {21U, "battle-visual-show-attacker-obj-window-sprites",
     "battle-visual-show-attacker-obj-window-sprites", "battle-display", "attacker",
     "object-window callback carries no source operands"},
    {6U, "pokemon-picture-five-phase-affine-size-transition",
     "pokemon-picture-five-phase-affine-size-transition", "pokemon-picture", "attacker", nullptr},
    {37U, "pokemon-picture-target-background-slide", "pokemon-picture-target-background-slide",
     "battle-display", "target", nullptr},
    {41U, "battle-display-window-palette-transition", "battle-display-window-palette-transition",
     "battle-display", nullptr, nullptr},
    {70U, "pokemon-picture-affine-blend-palette-transition",
     "pokemon-picture-affine-blend-palette-transition", "battle-display", nullptr, nullptr},
    {79U, "pokemon-picture-target-priority-transition",
     "pokemon-picture-target-priority-transition", "pokemon-picture", "target", nullptr},
    {11U, "pokemon-picture-scale-position-transition", "pokemon-picture-scale-position-transition",
     "pokemon-picture", nullptr, nullptr},
    {18U, "pokemon-picture-palette-fade", "pokemon-picture-palette-fade", "pokemon-picture",
     nullptr, nullptr},
    {8U, "pokemon-picture-pic-orbit", "pokemon-picture-pic-orbit", "pokemon-picture", nullptr,
     nullptr},
    {7U, "pokemon-picture-four-sprite-wave-transition",
     "pokemon-picture-four-sprite-wave-transition", "pokemon-picture", nullptr, nullptr},
    {9U, "pokemon-picture-battler-pair-scale-transition",
     "pokemon-picture-battler-pair-scale-transition", "pokemon-picture", nullptr, nullptr},
    {12U, "battle-background-pokepic-slide", "battle-background-pokepic-slide", "battle-display",
     nullptr, nullptr},
    {13U, "pokemon-picture-palette-pulse-position-transition",
     "pokemon-picture-palette-pulse-position-transition", "pokemon-picture", nullptr, nullptr},
    {14U, "pokemon-picture-table-driven-position-transition",
     "pokemon-picture-table-driven-position-transition", "pokemon-picture", nullptr, nullptr},
    {15U, "pokemon-picture-leap-offscreen-transition", "pokemon-picture-leap-offscreen-transition",
     "pokemon-picture", "attacker", nullptr},
    {16U, "pokemon-picture-and-battle-palette-fade-cycle",
     "pokemon-picture-and-battle-palette-fade-cycle", "battle-palette", "attacker", nullptr},
    {17U, "sprite-affine-scale-and-blend-transition", "sprite-affine-scale-and-blend-transition",
     "battle-sprite", nullptr, nullptr},
    {19U, "pokemon-picture-repeated-scale-position-transition",
     "pokemon-picture-repeated-scale-position-transition", "pokemon-picture", nullptr, nullptr},
    {20U, "battle-background-picture-wipe-transition", "battle-background-picture-wipe-transition",
     "battle-display", nullptr, nullptr},
    {22U, "pokemon-picture-three-sprite-affine-transition",
     "pokemon-picture-three-sprite-affine-transition", "pokemon-picture", nullptr, nullptr},
    {23U, "pokemon-picture-vanish-and-restore-transition",
     "pokemon-picture-vanish-and-restore-transition", "pokemon-picture", nullptr, nullptr},
    {24U, "battle-background-picture-palette-scroll", "battle-background-picture-palette-scroll",
     "battle-display", nullptr, nullptr},
    {29U, "pokemon-picture-oscillating-axis-motion", "pokemon-picture-oscillating-axis-motion",
     "pokemon-picture", nullptr, nullptr},
    {30U, "pokemon-picture-two-battler-crossing-motion",
     "pokemon-picture-two-battler-crossing-motion", "pokemon-picture", nullptr, nullptr},
    {31U, "pokemon-picture-two-phase-entry-motion", "pokemon-picture-two-phase-entry-motion",
     "pokemon-picture", nullptr, nullptr},
    {32U, "pokemon-picture-managed-sprite-affine-pair-transition",
     "pokemon-picture-managed-sprite-affine-pair-transition", "pokemon-picture", nullptr, nullptr},
    {49U, "pokemon-picture-affine-sprite-entry-transition",
     "pokemon-picture-affine-sprite-entry-transition", "pokemon-picture", nullptr, nullptr},
    {47U, "pokemon-picture-height-position-transition",
     "pokemon-picture-height-position-transition", "pokemon-picture", nullptr, nullptr},
    {55U, "pokemon-picture-vanish-affine-transition", "pokemon-picture-vanish-affine-transition",
     "pokemon-picture", nullptr, nullptr},
    {56U, "battle-sprite-affine-appearance-transition",
     "battle-sprite-affine-appearance-transition", "battle-sprite", nullptr, nullptr},
    {58U, "pokemon-picture-three-sprite-position-wave-transition",
     "pokemon-picture-three-sprite-position-wave-transition", "pokemon-picture", nullptr, nullptr},
    {43U, "pokemon-picture-reciprocal-position-palette-transition",
     "pokemon-picture-reciprocal-position-palette-transition", "pokemon-picture", nullptr, nullptr},
}};

[[nodiscard]] std::optional<std::string> paired_picture_target_name(std::uint32_t code) {
    switch (code) {
    case 2U:
        return std::string("active-battler");
    case 4U:
        return std::string("active-battler-pair-when-enabled");
    case 8U:
        return std::string("opposing-battler");
    case 16U:
        return std::string("opposing-battler-pair-when-enabled");
    default:
        return std::nullopt;
    }
}

[[nodiscard]] std::optional<std::string> first_battler_target_name(std::uint32_t code) {
    switch (code) {
    case 0x802U:
        return std::string("first-battler-state-zero-or-two");
    case 0x804U:
        return std::string("first-battler-state-four");
    case 0x808U:
        return std::string("first-battler-state-one-or-three");
    case 0x810U:
        return std::string("first-battler-state-five");
    default:
        return std::nullopt;
    }
}

[[nodiscard]] std::optional<std::string> stretch_target_name(std::uint32_t code) {
    switch (code) {
    case 0x102U:
    case 0x104U:
        return std::string("attacker");
    case 0x108U:
    case 0x110U:
        return std::string("target");
    default:
        return first_battler_target_name(code);
    }
}

[[nodiscard]] Resolution callback_plan(std::string callback, std::string task_kind,
                                       std::string context, Literal parameters) {
    return resolved(record_of({{"callback", literal_string(std::move(callback))},
                               {"taskKind", literal_string(std::move(task_kind))},
                               {"context", literal_string(std::move(context))},
                               {"parameters", std::move(parameters)}}));
}

[[nodiscard]] std::optional<Resolution> constant_callback_plan_for(std::uint32_t selector,
                                                                   std::uint32_t count) {
    for (const ConstantCallbackPlan& plan : constant_callback_plans) {
        if (plan.selector != selector)
            continue;
        if (plan.zero_count_error != nullptr && count != 0U)
            return unresolved(plan.zero_count_error);
        Resolution resolution =
            callback_plan(plan.callback, plan.task_kind, plan.context, literal_record({}));
        if (plan.battler_target != nullptr)
            resolution.value =
                lit_set(resolution.value, "battlerTarget", literal_string(plan.battler_target));
        return resolution;
    }
    return std::nullopt;
}

} // namespace

const Literal* source_table(const Literal& sources, const char* name) {
    return lit_get(sources, name);
}

const Literal* lit_get(const Literal& table, const char* name) {
    return literal_field_value(table, name);
}

const Literal* lit_idx(const Literal& table, std::int64_t index) {
    const auto* owner = std::get_if<Literal::TableOwner>(&table.value);
    if (owner == nullptr || !*owner)
        return nullptr;
    for (const LiteralEntry& entry : (*owner)->entries) {
        const auto* key = std::get_if<std::int64_t>(&entry.key.value);
        if (key != nullptr && *key == index)
            return &entry.value;
    }
    return nullptr;
}

bool lit_is_table(const Literal& value) {
    const auto* owner = std::get_if<Literal::TableOwner>(&value.value);
    return owner != nullptr && *owner != nullptr;
}

std::optional<std::string> lit_string(const Literal* value) {
    if (value == nullptr)
        return std::nullopt;
    const auto* text = std::get_if<std::string>(&value->value);
    if (text == nullptr)
        return std::nullopt;
    return *text;
}

std::optional<double> lit_number(const Literal* value) {
    if (value == nullptr)
        return std::nullopt;
    const auto* number = std::get_if<double>(&value->value);
    if (number == nullptr)
        return std::nullopt;
    return *number;
}

std::optional<std::int64_t> lit_int(const Literal* value) {
    const auto number = lit_number(value);
    if (!number)
        return std::nullopt;
    return static_cast<std::int64_t>(*number);
}

std::size_t lit_array_size(const Literal& value) {
    const auto* owner = std::get_if<Literal::TableOwner>(&value.value);
    if (owner == nullptr || !*owner)
        return 0;
    std::size_t count = 0;
    for (const LiteralEntry& entry : (*owner)->entries)
        if (std::get_if<std::int64_t>(&entry.key.value) != nullptr)
            ++count;
    return count;
}

std::size_t lit_entry_count(const Literal& value) {
    const auto* owner = std::get_if<Literal::TableOwner>(&value.value);
    if (owner == nullptr || !*owner)
        return 0;
    return (*owner)->entries.size();
}

Literal lit_set(const Literal& table, const char* name, Literal value) {
    return literal_replace_field(table, name, std::move(value));
}

std::int32_t signed16_of(std::uint32_t value) {
    value %= 0x10000U;
    return value >= 0x8000U ? static_cast<std::int32_t>(value) - 0x10000
                            : static_cast<std::int32_t>(value);
}

std::int32_t signed32_of(std::uint32_t value) {
    return value >= 0x80000000U
               ? static_cast<std::int32_t>(static_cast<std::int64_t>(value) - 0x100000000LL)
               : static_cast<std::int32_t>(value);
}

std::int32_t signed8_of(std::uint32_t value) {
    value %= 0x100U;
    return value >= 0x80U ? static_cast<std::int32_t>(value) - 0x100
                          : static_cast<std::int32_t>(value);
}

std::optional<std::string> handler_label(const Literal& sources, std::uint32_t opcode) {
    const Literal* labels = source_table(sources, "BAS.HANDLER_LABELS");
    return lit_string(labels != nullptr ? lit_idx(*labels, static_cast<std::int64_t>(opcode) + 1)
                                        : nullptr);
}

const Literal* source_input(const Literal& sources, std::uint32_t opcode) {
    const Literal* inputs = source_table(sources, "BAS.SOURCE_INPUTS");
    return inputs != nullptr ? lit_idx(*inputs, opcode) : nullptr;
}

bool is_source_noop(std::uint32_t opcode) {
    return opcode == 6U || opcode == 7U || (opcode >= 27U && opcode <= 28U) ||
           (opcode >= 37U && opcode <= 43U) || opcode == 54U;
}

bool is_tile_plane_slot(const std::string& role, const std::string& slot) {
    if (role == "battle-background")
        return slot == "character";
    if (role != "battle-animation-callback")
        return false;
    // The sliding backdrop installs like the object-window stripes.
    if (slot == "character")
        return true;
    if (slot.size() != 18U)
        return false;
    // stripeGraphic<digit>Char
    return slot.compare(0U, 13U, "stripeGraphic") == 0 && slot[13] >= '0' && slot[13] <= '9' &&
           slot.compare(14U, 4U, "Char") == 0;
}

std::optional<std::string> resolve_task_kind(const Literal& sources, std::int64_t selector) {
    const Literal* kinds = source_table(sources, "BAS.VISUAL_TASK_KINDS");
    return lit_string(kinds != nullptr ? lit_idx(*kinds, selector) : nullptr);
}

std::optional<std::string> resolve_update_kind(const Literal& sources, std::int64_t selector) {
    const Literal* kinds = source_table(sources, "BAS.VISUAL_UPDATE_KINDS");
    return lit_string(kinds != nullptr ? lit_idx(*kinds, selector) : nullptr);
}

std::string resolve_sprite_effect_mode(const Literal& sources, std::uint32_t selector) {
    const Literal* modes = source_table(sources, "BAS.SPRITE_EFFECT_MODES");
    auto mode = lit_string(modes != nullptr ? lit_idx(*modes, selector) : nullptr);
    return mode.value_or("retain-source-draw-state");
}

std::optional<std::string> resolve_particle_resource(const Literal& sources,
                                                     std::uint32_t member_id) {
    const Literal* resources = source_table(sources, "BAS.PARTICLE_RESOURCES");
    return lit_string(resources != nullptr ? lit_idx(*resources, member_id) : nullptr);
}

const Literal* resolve_particle_source(const Literal& sources, const std::string& resource_key) {
    const Literal* particle_sources = source_table(sources, "BAS.PARTICLE_SOURCE_INPUTS");
    if (particle_sources == nullptr)
        return nullptr;
    const auto* owner = std::get_if<Literal::TableOwner>(&particle_sources->value);
    if (owner == nullptr || !*owner)
        return nullptr;
    for (const LiteralEntry& entry : (*owner)->entries) {
        const auto* key = std::get_if<std::string>(&entry.key.value);
        if (key != nullptr && *key == resource_key)
            return &entry.value;
    }
    return nullptr;
}

std::optional<std::string> resolve_battler_position(const Literal& sources, std::uint32_t index) {
    const Literal* positions = source_table(sources, "UP.BATTLER_POSITION_BY_INDEX");
    return lit_string(positions != nullptr ? lit_idx(*positions, index) : nullptr);
}

bool effect_key_shape_valid(const std::string& effect_key) {
    return !effect_key.empty() && effect_key.find('/') == std::string::npos;
}

std::optional<EffectRoute> resolve_route(const Literal& sources, const std::string& effect_key) {
    if (!effect_key_shape_valid(effect_key))
        return std::nullopt;
    const Literal* move_keys = source_table(sources, "MON.moveKeys");
    if (move_keys != nullptr && lit_is_table(*move_keys)) {
        const auto* owner = std::get_if<Literal::TableOwner>(&move_keys->value);
        for (const LiteralEntry& entry : (*owner)->entries) {
            const auto* move_id = std::get_if<std::int64_t>(&entry.key.value);
            const auto* key = std::get_if<std::string>(&entry.value.value);
            if (move_id != nullptr && key != nullptr && *key == effect_key && *move_id != 0) {
                EffectRoute route;
                route.kind = "move";
                route.move_id = static_cast<std::uint32_t>(*move_id);
                route.archive_symbol = "NARC_a_0_1_0";
                route.member_id = route.move_id;
                return route;
            }
        }
    }
    const Literal* roots = source_table(sources, "UP.NON_MOVE_ANIMATION_ROOTS");
    if (roots != nullptr && lit_is_table(*roots)) {
        const auto* owner = std::get_if<Literal::TableOwner>(&roots->value);
        for (const LiteralEntry& entry : (*owner)->entries) {
            const auto* category = std::get_if<std::int64_t>(&entry.key.value);
            const auto* key = std::get_if<std::string>(&entry.value.value);
            if (category != nullptr && key != nullptr && *key == effect_key) {
                EffectRoute route;
                route.kind = "battle-animation";
                route.animation_category = static_cast<std::uint32_t>(*category);
                route.archive_symbol = "NARC_a_0_6_1";
                route.member_id = route.animation_category;
                return route;
            }
        }
    }
    return std::nullopt;
}

Resolution resolve_configured_sprite(const Literal& sources, std::int64_t selector,
                                     const std::vector<std::uint32_t>& parameter_words) {
    if (selector < 0)
        return unresolved("configured sprite callback selector is invalid");
    const Literal* tasks = source_table(sources, "UP.CONFIGURED_SPRITE_TASKS");
    const Literal* task = tasks != nullptr ? lit_idx(*tasks, selector + 1) : nullptr;
    if (task == nullptr)
        return unresolved("configured sprite callback selector is outside the pinned table");
    const Literal* parameters_table = source_table(sources, "UP.CONFIGURED_SPRITE_PARAMETERS");
    const Literal* fields =
        parameters_table != nullptr ? lit_idx(*parameters_table, selector) : nullptr;
    std::vector<std::pair<std::string, Literal>> parameters;
    if (fields != nullptr && lit_is_table(*fields)) {
        // Lua ipairs over the field list: walk integer keys in order.
        for (std::int64_t position = 1;; ++position) {
            const Literal* field = lit_idx(*fields, position);
            if (field == nullptr)
                break;
            const std::string name = lit_string(lit_get(*field, "name")).value_or("");
            const std::int64_t index = lit_int(lit_get(*field, "index")).value_or(0);
            const std::string encoding = lit_string(lit_get(*field, "encoding")).value_or("");
            std::uint32_t value =
                index >= 1 && static_cast<std::size_t>(index) <= parameter_words.size()
                    ? parameter_words[static_cast<std::size_t>(index) - 1]
                    : 0U;
            std::int64_t signed_value = static_cast<std::int64_t>(value);
            if (encoding == "signed16") {
                signed_value = signed16_of(value);
            } else if (encoding == "unsigned16") {
                signed_value = static_cast<std::int64_t>(value % 0x10000U);
            } else if (encoding == "unsigned8") {
                signed_value = static_cast<std::int64_t>(value % 0x100U);
            } else if (encoding == "signed32") {
                signed_value = signed32_of(value);
            }
            parameters.emplace_back(name, literal_number(signed_value));
        }
    }
    return resolved(record_of(
        {{"taskKind", literal_string(lit_string(lit_get(*task, "taskKind")).value_or(""))},
         {"context", literal_string(lit_string(lit_get(*task, "context")).value_or(""))},
         {"parameters", literal_record(std::move(parameters))}}));
}

namespace {

[[nodiscard]] std::optional<std::int64_t>
battler_particle_candidate(const Literal& sources, std::uint32_t opcode,
                           const std::string& attacker_type, const std::string& target_type) {
    const Literal* candidates = source_table(sources, "UP.BATTLER_PARTICLE_CANDIDATES");
    const Literal* rows = candidates != nullptr ? lit_idx(*candidates, opcode) : nullptr;
    const Literal* position_index = source_table(sources, "UP.BATTLER_POSITION_INDEX");
    const auto attacker_index = lit_int(
        position_index != nullptr ? lit_get(*position_index, attacker_type.c_str()) : nullptr);
    const auto target_index = lit_int(
        position_index != nullptr ? lit_get(*position_index, target_type.c_str()) : nullptr);
    if (rows == nullptr || !attacker_index || !target_index)
        return std::nullopt;
    const Literal* row = lit_idx(*rows, *attacker_index + 1);
    const auto source_value =
        row != nullptr ? lit_int(lit_idx(*row, *target_index + 1)) : std::nullopt;
    if (!source_value || *source_value == 255)
        return std::nullopt;
    return opcode == 48U ? *source_value - 1 : *source_value;
}

} // namespace

Resolution resolve_particle_action(const Literal& sources, std::uint32_t opcode,
                                   const std::vector<std::uint32_t>& operands) {
    const Literal* definition = source_input(sources, opcode);
    if (definition == nullptr ||
        lit_string(lit_get(*definition, "role")) != std::string("battler-particle-action"))
        return unresolved("opcode has no battler particle action");
    const std::int64_t operand_count = lit_int(lit_get(*definition, "operandCount")).value_or(-1);
    if (operand_count < 0 || operands.size() != static_cast<std::size_t>(operand_count))
        return unresolved("battler particle operand shape is invalid");
    const std::int64_t callback_operand =
        lit_int(lit_get(*definition, "callbackOperand")).value_or(0);
    const Literal* profiles = source_table(sources, "UP.PARTICLE_ACTION_PROFILES");
    const std::string profile =
        lit_string(profiles != nullptr
                       ? lit_idx(*profiles,
                                 operand_at(operands, static_cast<std::size_t>(callback_operand)))
                       : nullptr)
            .value_or("");
    if (opcode == 46U || opcode == 47U) {
        if (profile.empty())
            return unresolved("particle callback selector is outside the pinned initializer table");
        const std::size_t resource_operand = opcode == 46U ? 2U : 3U;
        return resolved(record_of({
            {"actionProfile", literal_string(profile)},
            {"sourceEmitterSelections",
             record_of({{"emitter", literal_number(operand_at(operands, resource_operand))}})},
            {"taskKind", literal_string("battler-effect-continuation")},
        }));
    }
    if (profile.empty())
        return unresolved("particle callback table index is outside the pinned initializer table");
    const Literal* candidate_operands = lit_get(*definition, "candidateResNoOperands");
    static constexpr std::array<const char*, 6> positions{
        "solo-player",       "solo-enemy",         "player-side-slot-1",
        "enemy-side-slot-1", "player-side-slot-2", "enemy-side-slot-2"};
    std::vector<std::pair<std::string, Literal>> selections;
    for (const char* attacker : positions) {
        for (const char* target : positions) {
            const auto candidate = battler_particle_candidate(sources, opcode, attacker, target);
            Literal res_no = literal_string("source-assert");
            if (candidate) {
                const std::int64_t operand_index =
                    candidate_operands != nullptr
                        ? lit_int(lit_idx(*candidate_operands, *candidate + 1)).value_or(0)
                        : 0;
                res_no =
                    literal_number(operand_at(operands, static_cast<std::size_t>(operand_index)));
            }
            selections.emplace_back(std::string(attacker) + "/" + target, std::move(res_no));
        }
    }
    return resolved(record_of({
        {"actionProfile", literal_string(profile)},
        {"runtimeSelection", literal_string("battler-particle-position-pair")},
        {"sourceEmitterSelections", literal_record(std::move(selections))},
        {"taskKind", literal_string("battler-effect-continuation")},
    }));
}

namespace {
[[nodiscard]] Resolution callback_plan_sel_28(const Literal&, const std::vector<std::uint32_t>&,
                                              std::uint32_t, std::uint32_t) {
    std::vector<Literal> profiles;
    for (const auto& [power, profile] : std::array<std::pair<std::uint32_t, std::uint32_t>, 6>{
             {{30U, 1U}, {50U, 2U}, {70U, 3U}, {90U, 4U}, {110U, 5U}, {150U, 6U}}})
        profiles.push_back(record_of(
            {{"movePower", literal_number(power)}, {"profile", literal_number(profile)}}));
    return callback_plan(
        "battle-background-four-picture-move-power-transition",
        "battle-background-four-picture-move-power-transition", "battle-display",
        record_of({{"backgroundLayer", literal_string("battle-background-layer-3")},
                   {"pictureSets", string_array({"all-battler-positions"})},
                   {"durationTicks", literal_number(10U)},
                   {"defaultProfile", literal_number(0U)},
                   {"profileByMovePower", literal_array(std::move(profiles))}}));
}

[[nodiscard]] Resolution callback_plan_sel_51(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const auto target = picture_target_name(op(5));
    if (!target)
        return unresolved("selected horizontal picture offset follows its source assertion path");
    return callback_plan(
        "pokemon-picture-selected-horizontal-offset-transition",
        "pokemon-picture-selected-horizontal-offset-transition", "pokemon-picture",
        record_of(
            {{"pictureTarget", literal_string(*target)},
             {"durationTicks", literal_number(op(3) % 0x10000U)},
             {"signedOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))}}));
}

[[nodiscard]] Resolution callback_plan_sel_36(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const std::uint32_t flags = op(7);
    if (count != 5U)
        return unresolved("background transition callback requires five source operands");
    return callback_plan(
        "battle-background-position-transition", "battle-background-blend-transition",
        "battle-display",
        record_of({{"offsetX", literal_number(static_cast<std::int64_t>(signed16_of(op(3))))},
                   {"offsetY", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"ticksPerStep", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
                   {"steps", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"pictureSets", picture_sets_from_mask(flags)},
                   {"pictureAttributeOffset", literal_boolean(flags % 0x200U >= 0x100U)},
                   {"managedSpriteOffset", literal_boolean(flags % 0x400U >= 0x200U)},
                   {"backgroundPositionEnabled", literal_boolean(flags % 0x800U >= 0x400U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_38(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    std::vector<std::string> slots;
    const std::uint32_t mask = op(3);
    for (std::uint32_t slot = 0; slot < 4U; ++slot)
        if (((mask / (1U << slot)) % 2U) == 1U)
            slots.push_back("sprite-context-slot-" + std::to_string(slot));
    return callback_plan(
        "battle-sprite-blend-alpha-transition", "battle-sprite-blend-alpha-transition",
        "battle-display",
        record_of(
            {{"oamModeSpriteSlots", string_array(std::move(slots))},
             {"startCoefficientA", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
             {"targetCoefficientA", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
             {"startCoefficientB", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
             {"targetCoefficientB", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
             {"durationTicks", literal_number(op(8) % 0x10000U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_71(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    return callback_plan("pokemon-picture-selected-pair-transition",
                         "pokemon-picture-selected-pair-transition", "pokemon-picture",
                         record_of({{"pictureSets", picture_sets_from_mask(op(3))}}));
}

[[nodiscard]] Resolution callback_plan_sel_74(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 1U)
        return unresolved("background palette grayscale callback requires one source operand");
    if (op(3) == 0U)
        return resolved(
            record_of({{"op", literal_string("restore-main-background-from-grayscale")}}));
    return resolved(record_of({{"op", literal_string("grayscale-main-background-fade-buffer")}}));
}

[[nodiscard]] Resolution callback_plan_sel_34(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 5U || count > 6U)
        return unresolved("picture palette pulse callback requires five or six source operands");
    auto target = linear_role_target(op(3));
    if (!target)
        target = first_battler_target_name(op(3));
    if (!target)
        return unresolved("picture palette pulse callback follows its source assertion path");
    return callback_plan(
        "pokemon-picture-repeated-palette-fade", "pokemon-picture-repeated-palette-fade",
        "pokemon-picture",
        record_of({{"pictureTarget", literal_string(*target)},
                   {"framesPerStep", literal_number(op(4))},
                   {"repeatCount", literal_number(std::max<std::int64_t>(1, signed32_of(op(5))))},
                   {"targetColor", literal_number(static_cast<std::int64_t>(signed32_of(op(6))))},
                   {"fadeExtent", literal_number(op(7))},
                   {"pauseTicks", literal_number(op(8))}}));
}

[[nodiscard]] Resolution callback_plan_sel_35(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 8U)
        return unresolved("managed sprite scale pulse requires eight source operands");
    if (op(10) > 4U)
        return unresolved(
            "managed sprite scale pulse sprite context slot is outside the source table");
    const std::string battler_target = op(3) == 0U ? "attacker" : "target";
    const std::uint32_t packed = op(9);
    Resolution plan = callback_plan(
        "pokemon-picture-managed-sprite-scale-pulse-" + battler_target,
        "pokemon-picture-managed-sprite-scale-pulse", "battle-sprite",
        record_of({{"spriteContextSlot", literal_number(op(10))},
                   {"blendCoefficient", literal_number(op(4))},
                   {"scaleStart", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
                   {"scaleDivisor", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
                   {"scaleEnd", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"repeatCount", literal_number(op(8))},
                   {"firstDurationTicks",
                    literal_number(static_cast<std::int64_t>(signed16_of(packed / 0x10000U)))},
                   {"returnDurationTicks", literal_number(packed % 0x10000U)}}));
    plan.value = lit_set(plan.value, "battlerTarget", literal_string(battler_target));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_63(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 6U)
        return unresolved("sprite palette blend callback requires six source operands");
    const auto blend_target = linear_role_target(op(3));
    if (!blend_target)
        return unresolved("sprite palette blend callback follows its source assertion path");
    const std::int32_t delay = signed8_of(op(4));
    const std::int32_t step = signed8_of(op(5));
    const std::uint32_t start = op(6) % 0x100U;
    const std::uint32_t finish = op(7) % 0x100U;
    // StartPaletteBlend negates the step unless the blend rises.
    const std::int32_t signed_step = start < finish ? step : -step;
    std::uint32_t blends = 0;
    std::int64_t current = start;
    while (true) {
        ++blends;
        if (current == static_cast<std::int64_t>(finish))
            break;
        if (blends > 512U)
            return unresolved("sprite palette blend callback never reaches its end coefficient");
        const std::int64_t next = current + signed_step;
        std::int64_t next_s8 = next % 0x100;
        if (next_s8 < 0)
            next_s8 += 0x100;
        if (next_s8 >= 0x80)
            next_s8 -= 0x100;
        if (signed_step > 0)
            current = next_s8 > static_cast<std::int64_t>(finish) ? finish : next;
        else
            current = next_s8 < static_cast<std::int64_t>(finish) ? finish : next;
    }
    const std::int64_t period = delay > 1 ? delay : 1;
    return callback_plan("pokemon-picture-blend-sprite-palette",
                         "pokemon-picture-blend-sprite-palette", "pokemon-picture",
                         record_of({{"pictureTarget", literal_string(*blend_target)},
                                    {"wait", literal_number(static_cast<std::int64_t>(delay))},
                                    {"startCoefficient", literal_number(start)},
                                    {"endCoefficient", literal_number(finish)},
                                    {"nextColor", literal_number(op(8) % 0x10000U)},
                                    {"blendStep", literal_number(static_cast<std::int64_t>(step))},
                                    {"durationTicks", literal_number(static_cast<std::int64_t>(
                                                          1 + (blends - 1) * period))}}));
}

[[nodiscard]] Resolution callback_plan_sel_77(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 3U)
        return unresolved("selected picture position transition requires three source operands");
    const auto target = linear_role_target(op(4));
    if (!target)
        return unresolved("selected picture position transition follows its source assertion path");
    return callback_plan(
        "pokemon-picture-selected-position-transition",
        "pokemon-picture-selected-position-transition", "pokemon-picture",
        record_of({{"pictureTarget", literal_string(*target)},
                   {"direction", literal_string(op(3) == 0U ? "offscreen" : "home")},
                   {"durationTicks", literal_number(op(5) % 0x10000U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_68(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 5U)
        return unresolved("alternating background scroll requires five source operands");
    return callback_plan(
        "battle-background-alternating-scroll-transition",
        "battle-background-alternating-scroll-transition", "battle-display",
        record_of(
            {{"horizontalOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(3))))},
             {"verticalOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
             {"ticksPerDirection", literal_number(op(5))},
             {"directionChanges", literal_number(op(6))},
             {"phaseIntervalTicks", literal_number(op(7))},
             {"backgroundLayer", literal_string(op(8) == 0U ? "battle-background-layer-3"
                                                            : "battle-background-layer-2")}}));
}

[[nodiscard]] Resolution callback_plan_sel_76(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 1U)
        return unresolved("background scanline sine-wave callback requires one duration operand");
    return callback_plan(
        "battle-background-scanline-sine-wave-transition",
        "battle-background-scanline-sine-wave-transition", "battle-display",
        record_of({{"backgroundLayer", literal_string("battle-background-layer-3")},
                   {"durationTicks", literal_number(op(3))}}));
}

[[nodiscard]] Resolution callback_plan_sel_75(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (op(3) >= 5U)
        return unresolved("battle sprite appearance context slot is outside the source table");
    std::optional<std::string> priority;
    switch (op(5)) {
    case 0U:
        priority = "front";
        break;
    case 1U:
        priority = "middle";
        break;
    case 2U:
        priority = "back";
        break;
    case 3U:
        priority = "middle";
        break;
    case 0xFFU:
        priority = "unchanged";
        break;
    default:
        break;
    }
    if (!priority)
        return unresolved("battle sprite appearance priority follows an unsupported source path");
    std::string battler = "none";
    std::string pattern = "unchanged";
    if (op(6) != 0xFFU) {
        switch (op(7)) {
        case 0U:
            battler = "attacker";
            pattern = "standard";
            break;
        case 1U:
            battler = "defender";
            pattern = "standard";
            break;
        case 2U:
            battler = "attacker";
            pattern = "reversed";
            break;
        case 3U:
            battler = "defender";
            pattern = "reversed";
            break;
        default:
            break;
        }
    }
    return callback_plan(
        "battle-sprite-stepwise-drop", "battle-sprite-stepwise-drop", "battle-display",
        record_of({{"spriteContextSlot", literal_number(op(3))},
                   {"durationTicks", literal_number(op(4))},
                   {"spritePriority", literal_string(*priority)},
                   {"baseDrawPriorityEnabled", literal_boolean(op(6) != 0xFFU)},
                   {"baseDrawPriority", literal_number(op(6) == 0xFFU ? 0U : op(6))},
                   {"drawPriorityBattler", literal_string(battler)},
                   {"drawPriorityPattern", literal_string(pattern)},
                   {"hideWhenNotDoubleBattle", literal_boolean(op(7) == 2U || op(7) == 3U)},
                   {"stepwiseDrop", literal_boolean(op(8) != 0U)},
                   {"dropWindow", literal_string(op(9) == 0U ? "player-side" : "enemy-side")}}));
}

[[nodiscard]] Resolution callback_plan_sel_42(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const auto target = stretch_target_name(op(3));
    if (!target)
        return resolved(record_of({{"op", literal_string("noop")}}));
    const std::int32_t divisor = signed16_of(op(8));
    if (divisor == 0)
        return unresolved("stretch battler callback scale divisor is zero");
    const std::uint32_t packed_cycles = op(9);
    const std::uint32_t packed_durations = op(10);
    return callback_plan(
        "pokemon-picture-stretch-battler-transition", "pokemon-picture-stretch-battler-transition",
        "pokemon-picture",
        record_of({{"pictureTarget", literal_string(*target)},
                   {"startScaleX", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"endScaleX", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
                   {"startScaleY", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"endScaleY", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
                   {"scaleDivisor", literal_number(static_cast<std::int64_t>(divisor))},
                   {"cycleCount", literal_number(packed_cycles % 0x10000U)},
                   {"holdTicks", literal_number((packed_cycles / 0x10000U) % 0x10000U)},
                   {"stretchTicks", literal_number((packed_durations / 0x10000U) % 0x10000U)},
                   {"restoreTicks", literal_number(packed_durations % 0x10000U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_44(const Literal& sources,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t selector, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 7U)
        return unresolved("battle background callback requires its palette destination operand");
    const Literal* rows = source_table(sources, "BAS.BACKGROUND_MEMBER_ROWS");
    const Literal* row =
        rows != nullptr ? lit_idx(*rows, static_cast<std::int64_t>(op(3)) + 1) : nullptr;
    if (row == nullptr)
        return unresolved("battle background callback selector is outside the pinned table");
    const std::string task_kind = selector == 44U ? "battle-background-alpha-scroll-transition"
                                                  : "battle-background-sprite-slide-transition";
    const std::string lower = lit_string(source_table(sources, "BAS.LOWER_NARC")).value_or("");
    const auto selection = [&lower, row](const char* slot, std::int64_t member_index,
                                         const char* decoder, const char* kind) {
        return std::make_pair(
            std::string(slot),
            record_of(
                {{"archiveSymbol", literal_string(lower)},
                 {"memberId", literal_number(lit_int(lit_idx(*row, member_index)).value_or(0))},
                 {"decoder", literal_string(decoder)},
                 {"kind", literal_string(kind)}}));
    };
    Resolution plan = callback_plan(
        task_kind, task_kind, "battle-display",
        record_of(
            {{"backgroundLayer", literal_string("battle-background-layer-2")},
             {"initialScrollX", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
             {"initialScrollY", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
             {"horizontalStep", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
             {"verticalStep", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
             {"pairedPositionTransformEnabled", literal_boolean(op(8) != 0U)},
             {"paletteTarget", literal_string("battle-animation-palette-target")},
             {"blendCoefficient", literal_number(op(9) % 65536U)},
             {"slowdownInterval", literal_number(op(10) % 65536U)}}));
    plan.value = lit_set(plan.value, "runtimeSelection",
                         literal_string("battle-background-three-way-screen-selection"));
    plan.value = lit_set(plan.value, "sourceSelections",
                         literal_record({selection("character", 1, "char", "texture"),
                                         selection("palette", 2, "palette", "palette"),
                                         selection("screenDefault", 3, "screen", "map"),
                                         selection("screenBattlerClassFour", 4, "screen", "map"),
                                         selection("screenContextFlag", 5, "screen", "map")}));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_33(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 5U)
        return unresolved("palette fade callback requires five source operands");
    std::optional<std::string> target;
    switch (op(3)) {
    case 0U:
        target = "battle-animation-palette-target";
        break;
    case 1U:
        target = "main-extra-background-0";
        break;
    case 2U:
        target = "main-extra-background-1";
        break;
    default:
        break;
    }
    if (!target)
        return unresolved("palette fade callback follows its source assertion path");
    return callback_plan(
        "pokemon-picture-and-battle-palette-fade", "pokemon-picture-and-battle-palette-fade",
        "battle-palette",
        record_of({{"paletteTarget", literal_string(*target)},
                   {"wait", literal_number(static_cast<std::int64_t>(signed8_of(op(4))))},
                   {"startCoefficient", literal_number(op(5) % 0x100U)},
                   {"endCoefficient", literal_number(op(6) % 0x100U)},
                   {"nextColor", literal_number(op(7) % 0x10000U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_40(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 2U)
        return unresolved("vanished picture callback requires its two source operands");
    return resolved(record_of({{"op", literal_string("set-pokemon-picture-vanished")},
                               {"pictureSets", picture_sets_from_mask(op(3))},
                               {"vanished", literal_boolean(op(4) != 0U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_65(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    // The path operands (offsets, delay, duration) are read
    // unconditionally; a short frame has no defaults to fall back on.
    if (count < 5U)
        return unresolved("particle emitter path callback operands are truncated");
    if (op(3) > 70U)
        return unresolved("particle emitter path callback has an invalid emitter slot");
    std::optional<std::string> pair_order;
    if (op(9) == 0U)
        pair_order = "attacker-target";
    else if (op(9) == 1U)
        pair_order = "target-attacker";
    if (!pair_order)
        return unresolved("particle emitter path callback has an invalid battler pair order");
    std::uint32_t end_frame = op(10) % 0x10000U;
    if (end_frame == 0U)
        end_frame = 0xFFU;
    return callback_plan(
        "battle-particle-emitter-battler-path", "battle-particle-emitter-battler-path",
        "battle-particle-emitter",
        record_of({{"emitterSlot", literal_number(op(3))},
                   {"offsetX", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"offsetY", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
                   {"delayTicks", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"durationTicks", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
                   {"pairOrder", literal_string(*pair_order)},
                   {"startFrame", literal_number(op(10) / 0x10000U)},
                   {"endFrame", literal_number(end_frame)},
                   {"wave", literal_boolean(op(11) != 0U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_66(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (op(3) > 9U)
        return unresolved("particle emitter curved path context slot is outside the source table");
    std::optional<std::string> order;
    if (op(9) == 0U)
        order = "attacker-target";
    else if (op(9) == 1U)
        order = "target-attacker";
    if (!order)
        return unresolved("particle emitter curved path has an invalid battler order");
    std::uint32_t limit = op(10) % 0x10000U;
    if (limit == 0U)
        limit = 0xFFU;
    return callback_plan(
        "battle-particle-emitter-curved-battler-path",
        "battle-particle-emitter-curved-battler-path", "battle-particle-emitter",
        record_of(
            {{"emitterContextSlot", literal_number(op(3))},
             {"horizontalOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
             {"verticalOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
             {"durationTicks", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
             {"curveControl", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
             {"curveScale", literal_number(static_cast<std::int64_t>(signed32_of(op(8))))},
             {"battlerOrder", literal_string(*order)},
             {"initialInterpolationSteps", literal_number(op(10) / 0x10000U)},
             {"completionLimit", literal_number(limit)},
             {"sinusoidalOffset", literal_boolean(op(11) != 0U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_67(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const auto target = paired_picture_target_name(op(3));
    if (!target)
        return unresolved("selected picture vertical offset follows its source assertion path");
    return callback_plan(
        "pokemon-picture-vertical-offset-visibility-transition",
        "pokemon-picture-vertical-offset-visibility-transition", "pokemon-picture",
        record_of({{"pictureTarget", literal_string(*target)},
                   {"offsetStep", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"ticksPerStep", literal_number(op(7))},
                   {"applyVisibilityOffset", literal_boolean(op(8) != 0U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_57(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 4U)
        return unresolved("Pokepic offset transition requires four source operands");
    const auto target = picture_target_name(op(6));
    if (!target)
        return unresolved("Pokepic offset transition follows its source assertion path");
    return callback_plan(
        "pokemon-picture-offset-transition", "pokemon-picture-position-offset-transition",
        "pokemon-picture",
        record_of({{"pictureTarget", literal_string(*target)},
                   {"durationTicks", literal_number(static_cast<std::int64_t>(signed16_of(op(3))))},
                   {"offsetX", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"offsetY", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))}}));
}

[[nodiscard]] Resolution callback_plan_sel_60(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 3U)
        return unresolved("picture position-path callback requires three source operands");
    const std::string position_path = op(3) % 0x80U >= 0x40U   ? "all-battler-positions"
                                      : op(3) % 0x40U >= 0x20U ? "active-and-related-pair"
                                                               : "selected-position-anchors";
    const bool selected = position_path == "selected-position-anchors";
    return callback_plan(
        "pokemon-picture-position-path-transition", "pokemon-picture-position-path-transition",
        "pokemon-picture",
        record_of({{"positionPath", literal_string(position_path)},
                   {"attackerAnchor", literal_boolean(selected && op(3) % 4U >= 2U)},
                   {"attackerRelatedAnchor", literal_boolean(selected && op(3) % 8U >= 4U)},
                   {"targetAnchor", literal_boolean(selected && op(3) % 16U >= 8U)},
                   {"targetRelatedAnchor", literal_boolean(selected && op(3) % 32U >= 16U)},
                   {"stepMultiplier", literal_number(op(4))},
                   {"durationTicks", literal_number(op(5))}}));
}

[[nodiscard]] Resolution callback_plan_sel_78(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 1U)
        return unresolved("managed sprite frame-loop parameter shape is invalid");
    return callback_plan("managed-sprite-frame-loop", "managed-sprite-draw-loop", "sprite-system",
                         record_of({{"frameTicks", literal_number(op(3) == 0U ? 3U : op(3))}}));
}

[[nodiscard]] Resolution callback_plan_sel_4(const Literal&,
                                             const std::vector<std::uint32_t>& operands,
                                             std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const std::uint32_t mode = op(6);
    const std::string battler_target = (mode == 0U || mode == 2U) ? "target" : "attacker";
    const std::string pivot_mode = mode == 1U ? "explicit-pivot" : "derived-pivot";
    std::vector<std::pair<std::string, Literal>> parameters{
        {"startAngle", literal_number(static_cast<std::int64_t>(signed32_of(op(3))))},
        {"targetAngle", literal_number(static_cast<std::int64_t>(signed32_of(op(4))))},
        {"durationTicks", literal_number(op(5))},
        {"reverseDirection", literal_boolean(mode == 2U)}};
    if (mode == 1U) {
        parameters.emplace_back("pivotX",
                                literal_number(static_cast<std::int64_t>(signed16_of(op(7)))));
        parameters.emplace_back("pivotY",
                                literal_number(static_cast<std::int64_t>(signed16_of(op(8)))));
    }
    Resolution plan =
        callback_plan("pokemon-picture-z-rotation-" + battler_target + "-" + pivot_mode,
                      "pokemon-picture-z-rotation-transition", "pokemon-picture",
                      literal_record(std::move(parameters)));
    plan.value = lit_set(plan.value, "battlerTarget", literal_string(battler_target));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_5(const Literal&,
                                             const std::vector<std::uint32_t>& operands,
                                             std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    return callback_plan(
        "pokemon-picture-palette-fade-position-transition",
        "pokemon-picture-palette-fade-position-transition", "pokemon-picture",
        record_of(
            {{"growEndScale", literal_number(static_cast<std::int64_t>(signed16_of(op(3))))},
             {"settleEndScale", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
             {"approachTicks", literal_number(op(5))},
             {"settleTicks", literal_number(op(6))}}));
}

[[nodiscard]] Resolution callback_plan_sel_10(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 3U)
        return unresolved("picture circle callback requires three source operands");
    std::optional<std::pair<std::string, std::string>> mode_def;
    switch (op(5)) {
    case 2U:
        mode_def = {"pokemon-picture-sinusoidal-position-attacker", "attacker"};
        break;
    case 4U:
        mode_def = {"pokemon-picture-sinusoidal-position-attacker-pair", "attacker"};
        break;
    case 8U:
        mode_def = {"pokemon-picture-sinusoidal-position-target", "target"};
        break;
    case 16U:
        mode_def = {"pokemon-picture-sinusoidal-position-target-pair", "target"};
        break;
    default:
        break;
    }
    if (!mode_def)
        return unresolved("picture sinusoidal callback follows its source assertion path");
    Resolution plan = callback_plan(
        mode_def->first, "pokemon-picture-sinusoidal-position-motion", "pokemon-picture",
        record_of({{"orbitCount", literal_number(op(3))}, {"orbitTicks", literal_number(op(4))}}));
    plan.value = lit_set(plan.value, "battlerTarget", literal_string(mode_def->second));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_25(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const auto empty_params = [] { return literal_record({}); };
    const std::string battler_target = op(3) == 0U ? "attacker" : "target";
    Resolution plan =
        callback_plan("pokemon-picture-entry-offset-" + battler_target,
                      "pokemon-picture-entry-offset-transition", "pokemon-picture", empty_params());
    plan.value = lit_set(plan.value, "battlerTarget", literal_string(battler_target));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_73(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const std::uint32_t emitter_slot = op(3);
    if (emitter_slot > 15U)
        return unresolved(
            "particle emitter vertical path slot is outside the source emitter table");
    const std::uint32_t duration_ticks = op(6) % 0x10000U;
    if (duration_ticks == 0U)
        return unresolved(
            "particle emitter vertical path divides its endpoints by a positive duration");
    const std::uint32_t packed_frames = op(8);
    const std::uint32_t end_frame = packed_frames % 0x10000U;
    return callback_plan(
        "battle-particle-emitter-battler-vertical-path",
        "battle-particle-emitter-battler-vertical-path", "battle-particle-emitter",
        record_of({{"emitterSlot", literal_number(emitter_slot)},
                   {"battler", literal_string(op(4) == 0U ? "attacker" : "target")},
                   {"highPosition", literal_string(op(5) == 0U ? "start" : "end")},
                   {"durationTicks", literal_number(duration_ticks)},
                   {"delayTicks", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
                   {"startFrame", literal_number(packed_frames / 0x10000U)},
                   {"endFrame", literal_number(end_frame == 0U ? 0xFFU : end_frame)}}));
}

[[nodiscard]] Resolution callback_plan_sel_26(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const auto empty_params = [] { return literal_record({}); };
    const std::string battler_target = op(3) == 0U ? "target" : "attacker";
    Resolution plan = callback_plan("pokemon-picture-randomized-position-motion-" + battler_target,
                                    "pokemon-picture-randomized-position-motion", "pokemon-picture",
                                    empty_params());
    plan.value = lit_set(plan.value, "battlerTarget", literal_string(battler_target));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_27(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    return callback_plan(
        "battle-background-picture-scroll-oscillation",
        "battle-background-picture-scroll-oscillation", "battle-display",
        record_of({{"shake", literal_number(op(3) != 0U ? 1U : 0U)},
                   {"shakeAmpX", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"shakeAmpY", literal_number(static_cast<std::int64_t>(signed16_of(op(5))))},
                   {"shakeInterval", literal_number(static_cast<std::int64_t>(signed16_of(op(6))))},
                   {"shakeCount", literal_number(static_cast<std::int64_t>(signed16_of(op(7))))},
                   {"shakeExtra", literal_number(static_cast<std::int64_t>(signed16_of(op(8))))}}));
}

[[nodiscard]] Resolution callback_plan_sel_50(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    return callback_plan(
        "pokemon-picture-repeated-vanish-transition", "pokemon-picture-repeated-vanish-transition",
        "pokemon-picture",
        record_of({{"toggleCount",
                    literal_number(static_cast<std::uint64_t>(op(3)) * 2U % 0x100000000ULL)},
                   {"intervalTicks", literal_number(op(4))}}));
}

[[nodiscard]] Resolution callback_plan_sel_52(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 3U)
        return unresolved("picture position-offset callback requires three source operands");
    const auto target = picture_target_name(op(5));
    if (!target)
        return unresolved("picture position-offset callback follows its source assertion path");
    return callback_plan(
        "pokemon-picture-selected-position-offset-transition",
        "pokemon-picture-selected-position-offset-transition", "pokemon-picture",
        record_of(
            {{"pictureTarget", literal_string(*target)},
             {"durationTicks", literal_number(op(3))},
             {"signedOffset", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))}}));
}

[[nodiscard]] Resolution callback_plan_sel_53(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count < 5U)
        return unresolved("picture scale transition requires five source operands");
    return callback_plan(
        "pokemon-picture-two-phase-scale-transition", "pokemon-picture-two-phase-scale-transition",
        "pokemon-picture",
        record_of({{"firstScale", literal_number(static_cast<std::int64_t>(signed16_of(op(3))))},
                   {"secondScale", literal_number(static_cast<std::int64_t>(signed16_of(op(4))))},
                   {"firstDurationTicks", literal_number(op(5))},
                   {"secondDurationTicks", literal_number(op(6))},
                   {"phaseDelayTicks", literal_number(op(7) % 0x100U)}}));
}

[[nodiscard]] Resolution callback_plan_sel_48(const Literal&, const std::vector<std::uint32_t>&,
                                              std::uint32_t, std::uint32_t count) {
    if (count != 0U)
        return unresolved("defender knockback callback follows its source assertion path");
    Resolution plan =
        callback_plan("pokemon-picture-defender-knockback", "pokemon-picture-defender-knockback",
                      "pokemon-picture", record_of({{"durationTicks", literal_number(29U)}}));
    plan.value = lit_set(plan.value, "battlerTarget", literal_string("target"));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_59(const Literal&, const std::vector<std::uint32_t>&,
                                              std::uint32_t, std::uint32_t count) {
    if (count != 1U)
        return unresolved("attacker dash callback follows its source assertion path");
    Resolution plan = callback_plan("pokemon-picture-attacker-dash-afterimages",
                                    "pokemon-picture-attacker-dash-afterimages", "pokemon-picture",
                                    record_of({{"durationTicks", literal_number(22U)}}));
    plan.value = lit_set(plan.value, "battlerTarget", literal_string("attacker"));
    return plan;
}

[[nodiscard]] Resolution callback_plan_sel_61(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 2U)
        return unresolved("linear offscreen callback follows its source assertion path");
    const auto target = linear_role_target(op(3));
    if (!target)
        return unresolved("linear offscreen callback follows its source assertion path");
    return callback_plan("pokemon-picture-linear-offscreen-transition",
                         "pokemon-picture-linear-offscreen-transition", "pokemon-picture",
                         record_of({{"durationTicks", literal_number(op(4))},
                                    {"offscreenDistance", literal_number(144U)},
                                    {"exitOwnSide", literal_boolean(true)},
                                    {"pictureTarget", literal_string(*target)}}));
}

[[nodiscard]] Resolution callback_plan_sel_62(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 1U)
        return unresolved("reset position callback follows its source assertion path");
    const auto target = linear_role_target(op(3));
    if (!target)
        return unresolved("reset position callback follows its source assertion path");
    return callback_plan("pokemon-picture-reset-position-transition",
                         "pokemon-picture-reset-position-transition", "pokemon-picture",
                         record_of({{"pictureTarget", literal_string(*target)}}));
}

[[nodiscard]] Resolution callback_plan_sel_69(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (op(3) > 4U)
        return unresolved("mosaic transition sprite context slot is outside the source table");
    const std::int32_t step = signed16_of(op(4));
    if (step == 0)
        return unresolved("mosaic transition step of zero never reaches its target");
    const std::int64_t target = step < 0 ? 0 : 15;
    std::int64_t size_h = op(5);
    std::int64_t size_v = op(6);
    std::int64_t duration = 1;
    if (size_h != target && size_v != target) {
        std::int64_t writes = 0;
        while (true) {
            if (step < 0) {
                if (size_h + step > 0) {
                    size_h += step;
                    size_v += step;
                } else {
                    size_h = target;
                    size_v = target;
                }
            } else {
                if (size_h + step < 15) {
                    size_h += step;
                    size_v += step;
                } else {
                    size_h = target;
                    size_v = target;
                }
            }
            ++writes;
            if (writes > 64)
                return unresolved("mosaic transition sizes never reach their target");
            if (size_h == target || size_v == target)
                break;
        }
        duration = writes + 1;
    }
    return callback_plan("battle-sprite-mosaic-transition", "battle-sprite-mosaic-transition",
                         "battle-sprite",
                         record_of({{"spriteContextSlot", literal_number(op(3))},
                                    {"step", literal_number(static_cast<std::int64_t>(step))},
                                    {"initialHorizontal", literal_number(op(5))},
                                    {"initialVertical", literal_number(op(6))},
                                    {"durationTicks", literal_number(duration)}}));
}

[[nodiscard]] Resolution callback_plan_sel_72(const Literal&,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t, std::uint32_t) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    const std::uint32_t emitter_slot = op(3);
    if (emitter_slot > 15U)
        return unresolved("particle emitter sine motion slot is outside the source emitter table");
    const std::uint32_t particle_system_slot = op(12);
    if (particle_system_slot > 15U)
        return unresolved("particle emitter sine motion system slot is outside the source "
                          "particle system table");
    const std::int32_t duration_ticks = signed32_of(op(10));
    if (duration_ticks < 1)
        return unresolved("particle emitter sine motion divides its angles by a positive duration");
    return callback_plan(
        "battle-particle-emitter-battler-sine-motion",
        "battle-particle-emitter-battler-sine-motion", "battle-particle-emitter",
        record_of(
            {{"emitterSlot", literal_number(emitter_slot)},
             {"particleSystemSlot", literal_number(particle_system_slot)},
             {"battler", literal_string(op(11) == 0U ? "attacker" : "target")},
             {"horizontalStartAngleDegrees",
              literal_number(static_cast<std::int64_t>(signed32_of(op(4))))},
             {"horizontalEndAngleDegrees",
              literal_number(static_cast<std::int64_t>(signed32_of(op(5))))},
             {"verticalStartAngleDegrees",
              literal_number(static_cast<std::int64_t>(signed32_of(op(6))))},
             {"verticalEndAngleDegrees",
              literal_number(static_cast<std::int64_t>(signed32_of(op(7))))},
             {"horizontalAmplitude", literal_number(static_cast<std::int64_t>(signed32_of(op(8))))},
             {"verticalAmplitude", literal_number(static_cast<std::int64_t>(signed32_of(op(9))))},
             {"durationTicks", literal_number(static_cast<std::int64_t>(duration_ticks))}}));
}

[[nodiscard]] Resolution callback_plan_sel_80(const Literal& sources,
                                              const std::vector<std::uint32_t>& operands,
                                              std::uint32_t selector, std::uint32_t count) {
    const auto op = [&operands](std::size_t index) { return operand_at(operands, index); };
    if (count != 2U)
        return unresolved("object window scroll carries its graphic and target selections");
    const std::int64_t offset_y = selector == 80U   ? 3
                                  : selector == 81U ? -3
                                  : selector == 82U ? 3
                                                    : -6;
    const std::string callback = offset_y == 3    ? "battle-sprite-panel-slide-down"
                                 : offset_y == -3 ? "battle-sprite-panel-slide-up"
                                                  : "battle-sprite-panel-slide-far-up";
    const Literal* rows = source_table(sources, "BAS.OBJECT_WINDOW_BG_ROWS");
    const std::string lower = lit_string(source_table(sources, "BAS.LOWER_NARC")).value_or("");
    std::vector<std::pair<std::string, Literal>> selections;
    for (std::uint32_t graphic = 0; graphic < 4U; ++graphic) {
        const Literal* row =
            rows != nullptr ? lit_idx(*rows, static_cast<std::int64_t>(graphic) + 1) : nullptr;
        const auto row_value = [row](std::int64_t index) {
            return lit_int(row != nullptr ? lit_idx(*row, index) : nullptr).value_or(0);
        };
        const auto selection = [&lower, &row_value](const char* slot, std::int64_t member_index,
                                                    const char* decoder, const char* kind) {
            return std::make_pair(std::string(slot),
                                  record_of({{"archiveSymbol", literal_string(lower)},
                                             {"memberId", literal_number(row_value(member_index))},
                                             {"decoder", literal_string(decoder)},
                                             {"kind", literal_string(kind)}}));
        };
        selections.push_back(selection(("stripeGraphic" + std::to_string(graphic) + "Char").c_str(),
                                       1, "char", "texture"));
        selections.push_back(
            selection(("stripeGraphic" + std::to_string(graphic) + "Palette").c_str(), 2, "palette",
                      "palette"));
        selections.push_back(selection(
            ("stripeGraphic" + std::to_string(graphic) + "Screen").c_str(), 3, "screen", "map"));
    }
    Resolution plan = callback_plan(callback, "battle-sprite-panel-slide", "sprite-system",
                                    record_of({{"firstPanelOffsetX", literal_number(0U)},
                                               {"firstPanelOffsetY", literal_number(offset_y)},
                                               {"secondPanelOffsetX", literal_number(12U)},
                                               {"secondPanelOffsetY", literal_number(4U)},
                                               {"durationTicks", literal_number(37U)}}));
    plan.value =
        lit_set(plan.value, "runtimeSelection", literal_string("object-window-stripe-selection"));
    plan.value = lit_set(plan.value, "sourceSelections", literal_record(std::move(selections)));
    plan.value =
        lit_set(plan.value, "args", literal_array({literal_number(op(3)), literal_number(op(4))}));
    return plan;
}

} // namespace

namespace {
[[nodiscard]] Resolution dispatch_callback_low(const Literal& sources,
                                               const std::vector<std::uint32_t>& operands,
                                               std::uint32_t selector, std::uint32_t count) {
    switch (selector) {
    case 28U:
        return callback_plan_sel_28(sources, operands, selector, count);
    case 36U:
        return callback_plan_sel_36(sources, operands, selector, count);
    case 38U:
        return callback_plan_sel_38(sources, operands, selector, count);
    case 34U:
        return callback_plan_sel_34(sources, operands, selector, count);
    case 35U:
        return callback_plan_sel_35(sources, operands, selector, count);
    case 33U:
        return callback_plan_sel_33(sources, operands, selector, count);
    case 4U:
        return callback_plan_sel_4(sources, operands, selector, count);
    case 5U:
        return callback_plan_sel_5(sources, operands, selector, count);
    case 10U:
        return callback_plan_sel_10(sources, operands, selector, count);
    case 25U:
        return callback_plan_sel_25(sources, operands, selector, count);
    case 26U:
        return callback_plan_sel_26(sources, operands, selector, count);
    case 27U:
        return callback_plan_sel_27(sources, operands, selector, count);
    default:
        break;
    }
    return unresolved("battle animation callback selector is outside the normalized source set");
}

[[nodiscard]] Resolution dispatch_callback_high(const Literal& sources,
                                                const std::vector<std::uint32_t>& operands,
                                                std::uint32_t selector, std::uint32_t count) {
    switch (selector) {
    case 51U:
        return callback_plan_sel_51(sources, operands, selector, count);
    case 71U:
        return callback_plan_sel_71(sources, operands, selector, count);
    case 74U:
        return callback_plan_sel_74(sources, operands, selector, count);
    case 63U:
        return callback_plan_sel_63(sources, operands, selector, count);
    case 77U:
        return callback_plan_sel_77(sources, operands, selector, count);
    case 68U:
        return callback_plan_sel_68(sources, operands, selector, count);
    case 76U:
        return callback_plan_sel_76(sources, operands, selector, count);
    case 75U:
        return callback_plan_sel_75(sources, operands, selector, count);
    case 42U:
        return callback_plan_sel_42(sources, operands, selector, count);
    case 44U:
    case 45U:
        return callback_plan_sel_44(sources, operands, selector, count);
    case 40U:
        return callback_plan_sel_40(sources, operands, selector, count);
    case 65U:
        return callback_plan_sel_65(sources, operands, selector, count);
    case 66U:
        return callback_plan_sel_66(sources, operands, selector, count);
    case 67U:
        return callback_plan_sel_67(sources, operands, selector, count);
    case 57U:
        return callback_plan_sel_57(sources, operands, selector, count);
    case 60U:
        return callback_plan_sel_60(sources, operands, selector, count);
    case 78U:
        return callback_plan_sel_78(sources, operands, selector, count);
    case 73U:
        return callback_plan_sel_73(sources, operands, selector, count);
    case 50U:
        return callback_plan_sel_50(sources, operands, selector, count);
    case 52U:
        return callback_plan_sel_52(sources, operands, selector, count);
    case 53U:
        return callback_plan_sel_53(sources, operands, selector, count);
    case 48U:
        return callback_plan_sel_48(sources, operands, selector, count);
    case 59U:
        return callback_plan_sel_59(sources, operands, selector, count);
    case 61U:
        return callback_plan_sel_61(sources, operands, selector, count);
    case 62U:
        return callback_plan_sel_62(sources, operands, selector, count);
    case 69U:
        return callback_plan_sel_69(sources, operands, selector, count);
    case 72U:
        return callback_plan_sel_72(sources, operands, selector, count);
    case 80U:
    case 81U:
    case 82U:
    case 83U:
        return callback_plan_sel_80(sources, operands, selector, count);
    default:
        break;
    }
    return unresolved("battle animation callback selector is outside the normalized source set");
}

} // namespace

Resolution resolve_callback_plan(const Literal& sources,
                                 const std::vector<std::uint32_t>& operands) {
    if (operands.size() < 2)
        return unresolved("battle animation callback frame is truncated");
    const std::uint32_t selector = operands[0];
    const std::uint32_t count = operands[1];
    if (count > 10U || operands.size() != static_cast<std::size_t>(count) + 2U)
        return unresolved("battle animation callback parameter count is invalid");
    if (auto constant = constant_callback_plan_for(selector, count))
        return *constant;
    if (selector < 40U)
        return dispatch_callback_low(sources, operands, selector, count);
    return dispatch_callback_high(sources, operands, selector, count);
}

namespace {

[[nodiscard]] Resolution
resolve_particle_resource_selection(const Literal& sources,
                                    const std::vector<std::uint32_t>& operands, bool ex) {
    const Literal* definition = source_input(sources, ex ? 52U : 51U);
    const std::int64_t operand_count =
        definition != nullptr ? lit_int(lit_get(*definition, "operandCount")).value_or(-1) : -1;
    if (definition == nullptr || operands.size() != static_cast<std::size_t>(operand_count))
        return unresolved("particle resource operand shape is invalid");
    const std::int64_t member_operand = lit_int(lit_get(*definition, "memberOperand")).value_or(0);
    const std::uint32_t member_id = operand_at(operands, static_cast<std::size_t>(member_operand));
    const auto resource_key = resolve_particle_resource(sources, member_id);
    const std::string archive = lit_string(lit_get(*definition, "archiveSymbol")).value_or("");
    const std::string decoder = lit_string(lit_get(*definition, "decoder")).value_or("");
    const std::string kind = lit_string(lit_get(*definition, "kind")).value_or("");
    std::vector<std::pair<std::string, Literal>> selection_fields;
    if (resource_key)
        selection_fields.emplace_back("resourceKeys",
                                      record_of({{"particle", literal_string(*resource_key)}}));
    selection_fields.emplace_back(
        "sourceSelections",
        record_of({{"particle", record_of({{"archiveSymbol", literal_string(archive)},
                                           {"memberId", literal_number(member_id)},
                                           {"decoder", literal_string(decoder)},
                                           {"kind", literal_string(kind)}})}}));
    return resolved(record_of(std::move(selection_fields)));
}

[[nodiscard]] Resolution resolve_background_selection(const Literal& sources,
                                                      const std::vector<std::uint32_t>& operands) {
    const Literal* rows = source_table(sources, "BAS.BACKGROUND_MEMBER_ROWS");
    const Literal* row =
        rows != nullptr ? lit_idx(*rows, static_cast<std::int64_t>(operand_at(operands, 1)) + 1)
                        : nullptr;
    if (row == nullptr)
        return unresolved("battle background selector is outside the pinned table");
    const std::string archive = lit_string(source_table(sources, "BAS.LOWER_NARC")).value_or("");
    const auto member = [row, &archive](std::int64_t index, const char* decoder, const char* kind) {
        return record_of({{"archiveSymbol", literal_string(archive)},
                          {"memberId", literal_number(lit_int(lit_idx(*row, index)).value_or(0))},
                          {"decoder", literal_string(decoder)},
                          {"kind", literal_string(kind)}});
    };
    return resolved(record_of({
        {"sourceSelections", record_of({{"character", member(1, "char", "texture")},
                                        {"palette", member(2, "palette", "palette")},
                                        {"screenDefault", member(3, "screen", "map")},
                                        {"screenAlternate", member(4, "screen", "map")}})},
        {"runtimeSelection", literal_string("battle-background-screen-selection")},
    }));
}

[[nodiscard]] Resolution resolve_battler_resource_selection(const Literal& sources,
                                                            const std::vector<std::uint32_t>&) {
    const std::string archive = lit_string(source_table(sources, "BAS.SCENE_NARC")).value_or("");
    const auto fixed = [&archive](std::uint32_t member_id, const char* decoder, const char* kind) {
        return record_of({{"archiveSymbol", literal_string(archive)},
                          {"memberId", literal_number(member_id)},
                          {"decoder", literal_string(decoder)},
                          {"kind", literal_string(kind)}});
    };
    return resolved(record_of({
        {"sourceSelections", record_of({{"character", fixed(76, "char", "texture")},
                                        {"palette", fixed(75, "palette", "palette")},
                                        {"cell", fixed(77, "cell", "cell")},
                                        {"animation", fixed(78, "animation", "animation")}})},
        {"runtimeSelection", literal_string("battler-resource-selection")},
    }));
}

[[nodiscard]] Resolution
resolve_battler_picture_selection(const Literal& sources,
                                  const std::vector<std::uint32_t>& operands) {
    const Literal* targets = source_table(sources, "BAS.BATTLER_PICTURE_TARGETS");
    const auto target =
        lit_string(targets != nullptr ? lit_idx(*targets, operand_at(operands, 1)) : nullptr);
    if (!target)
        return unresolved("battler picture target selector is outside the source table");
    return resolved(record_of({
        {"battlerTarget", literal_string(*target)},
        {"runtimeSelection", literal_string("battler-pokemon-picture-resource")},
    }));
}

[[nodiscard]] Resolution
resolve_configured_sprite_selection(const Literal& sources,
                                    const std::vector<std::uint32_t>& operands) {
    if (operands.size() < 9 || operand_at(operands, 9) > 10U ||
        operands.size() != 9U + operand_at(operands, 9))
        return unresolved("configured sprite operand shape is invalid");
    std::vector<std::uint32_t> parameter_words;
    for (std::size_t index = 10; index <= operands.size(); ++index)
        parameter_words.push_back(operands[index - 1]);
    return resolve_configured_sprite(sources, operand_at(operands, 2), parameter_words);
}

[[nodiscard]] std::optional<Resolution>
resolve_member_operand_selection(const Literal* definition,
                                 const std::vector<std::uint32_t>& operands) {
    const auto member_operand = lit_int(lit_get(*definition, "memberOperand"));
    if (member_operand) {
        const Literal* slots = lit_get(*definition, "resourceSlots");
        const std::string slot =
            lit_string(slots != nullptr ? lit_idx(*slots, 1) : nullptr).value_or("");
        return resolved(record_of({
            {"sourceSelections",
             record_of(
                 {{slot,
                   record_of(
                       {{"archiveSymbol",
                         literal_string(
                             lit_string(lit_get(*definition, "archiveSymbol")).value_or(""))},
                        {"memberId", literal_number(operand_at(
                                         operands, static_cast<std::size_t>(*member_operand)))},
                        {"decoder",
                         literal_string(lit_string(lit_get(*definition, "decoder")).value_or(""))},
                        {"kind", literal_string(
                                     lit_string(lit_get(*definition, "kind")).value_or(""))}})}})},
        }));
    }
    return std::nullopt;
}

} // namespace

Resolution resolve_selection(const Literal& sources, const std::string& role,
                             const std::vector<std::uint32_t>& operands) {
    if (role == "battle-animation-callback")
        return resolve_callback_plan(sources, operands);
    if (role == "battler-particle-action") {
        std::uint32_t opcode = 0;
        switch (operands.size()) {
        case 3:
            opcode = 46;
            break;
        case 4:
            opcode = 47;
            break;
        case 8:
            opcode = 48;
            break;
        case 6:
            opcode = 49;
            break;
        default:
            break;
        }
        if (opcode == 0)
            return unresolved("battler particle operand shape is invalid");
        return resolve_particle_action(sources, opcode, operands);
    }
    if (role == "battler-particle-resource" || role == "battler-particle-resource-ex")
        return resolve_particle_resource_selection(sources, operands,
                                                   role == "battler-particle-resource-ex");
    const Literal* inputs = source_table(sources, "BAS.SOURCE_INPUTS");
    if (inputs != nullptr && lit_is_table(*inputs)) {
        const auto* owner = std::get_if<Literal::TableOwner>(&inputs->value);
        std::vector<std::pair<std::int64_t, const Literal*>> ordered;
        for (const LiteralEntry& entry : (*owner)->entries) {
            const auto* opcode = std::get_if<std::int64_t>(&entry.key.value);
            if (opcode != nullptr)
                ordered.emplace_back(*opcode, &entry.value);
        }
        std::sort(ordered.begin(), ordered.end());
        for (const auto& [opcode_value, definition] : ordered) {
            if (lit_string(lit_get(*definition, "role")) != role)
                continue;
            const auto operand_count = lit_int(lit_get(*definition, "operandCount"));
            if (operand_count && operands.size() != static_cast<std::size_t>(*operand_count))
                return unresolved("source input operand shape is invalid");
            const std::uint32_t opcode = static_cast<std::uint32_t>(opcode_value);
            if (opcode == 21U)
                return resolve_background_selection(sources, operands);
            if (opcode >= 46U && opcode <= 49U)
                return resolve_particle_action(sources, opcode, operands);
            if (opcode == 57U)
                return resolve_battler_resource_selection(sources, operands);
            if (opcode == 58U)
                return resolve_battler_picture_selection(sources, operands);
            if (opcode == 78U)
                return resolve_configured_sprite_selection(sources, operands);
            if (auto selected = resolve_member_operand_selection(definition, operands))
                return *selected;
        }
    }
    return unresolved("source selection role has no pinned route table");
}

} // namespace portemon::runtime::producer::operation_detail::effect_detail
