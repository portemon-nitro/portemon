// Encounters, battle-data and trainers operation decode arms.
#include "runtime/src/producer/battle/battle_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/battle/data.hpp"
#include "runtime/src/producer/battle/encounters.hpp"
#include "runtime/src/producer/battle/trainers.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

[[nodiscard]] bool read_catalog_keys(const InputValue::Table& parameter_table,
                                     std::string_view field_name,
                                     std::vector<MonCatalogKey>& result, bool required) {
    const InputValue* table = field(parameter_table, field_name);
    std::vector<const InputValue*> rows;
    if (table == nullptr || !input_array(table, rows) || (required && rows.empty()))
        return false;
    std::set<std::string> seen_keys;
    for (const InputValue* row : rows) {
        MonCatalogKey key{};
        if (row == nullptr || !exact_fields(*row, {"nativeId", "key"}) ||
            !input_u32(field(row->as_table(), "nativeId"), key.native_id) ||
            !input_string(field(row->as_table(), "key"), key.key) || key.key.empty() ||
            (!result.empty() && result.back().native_id >= key.native_id) ||
            !seen_keys.insert(key.key).second)
            return false;
        result.push_back(std::move(key));
    }
    return true;
}

[[nodiscard]] Result<std::monostate>
decode_catalog_marker_outputs(const InputValue& outputs, std::string& catalog_path,
                              std::string& marker_path, const char* catalog_expected,
                              const char* marker_expected, const char* context) {
    const InputValue* catalog_binding = field(outputs.as_table(), "catalog");
    const InputValue* marker_binding = field(outputs.as_table(), "marker");
    std::string kind;
    if (catalog_binding == nullptr || !exact_fields(*catalog_binding, {"kind", "path"}) ||
        !input_string(field(catalog_binding->as_table(), "kind"), kind) || kind != "file" ||
        !input_string(field(catalog_binding->as_table(), "path"), catalog_path) ||
        catalog_path != catalog_expected)
        return Result<std::monostate>::failure(invalid(context));
    if (marker_binding == nullptr || !exact_fields(*marker_binding, {"kind", "path"}) ||
        !input_string(field(marker_binding->as_table(), "kind"), kind) || kind != "file" ||
        !input_string(field(marker_binding->as_table(), "path"), marker_path) ||
        marker_path != marker_expected)
        return Result<std::monostate>::failure(invalid(context));
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_encounters_layout(EncountersOperation& operation,
                                                              const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* layout_value = field(parameter_table, "encounterLayout");
    constexpr std::array<std::string_view, 7> layout_fields{
        "memberSize", "landSlots", "surfSlots", "rockSlots", "rodSlots", "radioSlots", "offsets"};
    constexpr std::array<std::string_view, 21> offset_fields{
        "walkRate", "surfRate", "rockRate", "oldRate",    "goodRate",    "superRate", "landLevels",
        "morning",  "day",      "night",    "radioHoenn", "radioSinnoh", "surf",      "rock",
        "oldRod",   "goodRod",  "superRod", "landSwarm",  "surfSwarm",   "nightFish", "fishSwarm"};
    if (layout_value == nullptr || !exact_fields(*layout_value, layout_fields))
        return Result<std::monostate>::failure(invalid("encounters layout is invalid"));
    const auto& layout_table = layout_value->as_table();
    EncounterLayout& layout = operation.layout;
    if (!input_u32(field(layout_table, "memberSize"), layout.member_size) ||
        !input_u32(field(layout_table, "landSlots"), layout.land_slots) ||
        !input_u32(field(layout_table, "surfSlots"), layout.surf_slots) ||
        !input_u32(field(layout_table, "rockSlots"), layout.rock_slots) ||
        !input_u32(field(layout_table, "rodSlots"), layout.rod_slots) ||
        !input_u32(field(layout_table, "radioSlots"), layout.radio_slots) ||
        layout.member_size != 196U || layout.land_slots != 12U || layout.surf_slots != 5U ||
        layout.rock_slots != 2U || layout.rod_slots != 5U || layout.radio_slots != 2U)
        return Result<std::monostate>::failure(invalid("encounters layout counts are invalid"));
    const InputValue* offsets_value = field(layout_table, "offsets");
    if (offsets_value == nullptr || !exact_fields(*offsets_value, offset_fields))
        return Result<std::monostate>::failure(invalid("encounters layout offsets are invalid"));
    const auto& offsets_table = offsets_value->as_table();
    EncounterLayoutOffsets& offsets = layout.offsets;
    const std::pair<std::string_view, std::uint32_t*> offset_rows[] = {
        {"walkRate", &offsets.walk_rate},
        {"surfRate", &offsets.surf_rate},
        {"rockRate", &offsets.rock_rate},
        {"oldRate", &offsets.old_rate},
        {"goodRate", &offsets.good_rate},
        {"superRate", &offsets.super_rate},
        {"landLevels", &offsets.land_levels},
        {"morning", &offsets.morning},
        {"day", &offsets.day},
        {"night", &offsets.night},
        {"radioHoenn", &offsets.radio_hoenn},
        {"radioSinnoh", &offsets.radio_sinnoh},
        {"surf", &offsets.surf},
        {"rock", &offsets.rock},
        {"oldRod", &offsets.old_rod},
        {"goodRod", &offsets.good_rod},
        {"superRod", &offsets.super_rod},
        {"landSwarm", &offsets.land_swarm},
        {"surfSwarm", &offsets.surf_swarm},
        {"nightFish", &offsets.night_fish},
        {"fishSwarm", &offsets.fish_swarm}};
    for (const auto& [field_name, output] : offset_rows) {
        if (!input_u32(field(offsets_table, field_name), *output) || *output >= layout.member_size)
            return Result<std::monostate>::failure(invalid("encounters layout offset is invalid"));
    }
    const InputValue* weights_value = field(parameter_table, "slotWeights");
    constexpr std::array<std::string_view, 4> weights_fields{"land", "surf", "rod", "rock"};
    if (weights_value == nullptr || !exact_fields(*weights_value, weights_fields))
        return Result<std::monostate>::failure(invalid("encounters slot weights are invalid"));
    const auto& weights_table = weights_value->as_table();
    EncounterSlotWeights& weights = operation.slot_weights;
    const std::pair<std::string_view, std::vector<std::uint32_t>*> weight_rows[] = {
        {"land", &weights.land},
        {"surf", &weights.surf},
        {"rod", &weights.rod},
        {"rock", &weights.rock}};
    const std::uint32_t weight_counts[] = {layout.land_slots, layout.surf_slots, layout.rod_slots,
                                           layout.rock_slots};
    for (std::size_t index = 0; index < 4; ++index) {
        if (!input_u32_array(field(weights_table, weight_rows[index].first),
                             *weight_rows[index].second) ||
            weight_rows[index].second->size() != weight_counts[index])
            return Result<std::monostate>::failure(invalid("encounters slot weights are invalid"));
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_encounters_replacements(EncountersOperation& operation,
                                                                    const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const EncounterLayout& layout = operation.layout;
    const InputValue* slots_value = field(parameter_table, "replacementSlots");
    constexpr std::array<std::string_view, 6> replacement_fields{
        "radioFirst", "radioSecond", "landSwarm", "surfSwarm", "nightFishRods", "fishSwarmRods"};
    if (slots_value == nullptr || !exact_fields(*slots_value, replacement_fields))
        return Result<std::monostate>::failure(invalid("encounters replacement slots are invalid"));
    const auto& replacement_table = slots_value->as_table();
    EncounterReplacementSlots& replacements = operation.replacement_slots;
    const auto read_slot_pair = [&replacement_table](std::string_view field_name,
                                                     std::uint32_t* output, std::uint32_t limit) {
        std::vector<std::uint32_t> values;
        if (!input_u32_array(field(replacement_table, field_name), values) || values.size() != 2U)
            return false;
        for (std::uint32_t value : values) {
            if (value >= limit)
                return false;
        }
        output[0] = values[0];
        output[1] = values[1];
        return true;
    };
    std::vector<std::uint32_t> surf_swarm_values;
    if (!read_slot_pair("radioFirst", replacements.radio_first.data(), layout.land_slots) ||
        !read_slot_pair("radioSecond", replacements.radio_second.data(), layout.land_slots) ||
        !read_slot_pair("landSwarm", replacements.land_swarm.data(), layout.land_slots) ||
        !input_u32_array(field(replacement_table, "surfSwarm"), surf_swarm_values) ||
        surf_swarm_values.size() != 1U || surf_swarm_values[0] >= layout.surf_slots)
        return Result<std::monostate>::failure(invalid("encounters replacement slots are invalid"));
    replacements.surf_swarm[0] = surf_swarm_values[0];
    const InputValue* night_fish_value = field(replacement_table, "nightFishRods");
    constexpr std::array<std::string_view, 2> night_fish_fields{"good_rod", "super_rod"};
    if (night_fish_value == nullptr || !exact_fields(*night_fish_value, night_fish_fields) ||
        !input_u32(field(night_fish_value->as_table(), "good_rod"),
                   replacements.night_fish_good_rod) ||
        !input_u32(field(night_fish_value->as_table(), "super_rod"),
                   replacements.night_fish_super_rod))
        return Result<std::monostate>::failure(
            invalid("encounters night-fishing rods are invalid"));
    const InputValue* fish_swarm_value = field(replacement_table, "fishSwarmRods");
    constexpr std::array<std::string_view, 3> fish_swarm_fields{"old_rod", "good_rod", "super_rod"};
    if (fish_swarm_value == nullptr || !exact_fields(*fish_swarm_value, fish_swarm_fields))
        return Result<std::monostate>::failure(
            invalid("encounters fishing-swarm rods are invalid"));
    const auto& fish_swarm_table = fish_swarm_value->as_table();
    const std::pair<std::string_view, std::vector<std::uint32_t>*> fish_swarm_rows[] = {
        {"old_rod", &replacements.fish_swarm_old_rod},
        {"good_rod", &replacements.fish_swarm_good_rod},
        {"super_rod", &replacements.fish_swarm_super_rod}};
    for (const auto& [field_name, output] : fish_swarm_rows) {
        if (!input_u32_array(field(fish_swarm_table, field_name), *output) || output->empty())
            return Result<std::monostate>::failure(
                invalid("encounters fishing-swarm rods are invalid"));
        for (std::uint32_t value : *output) {
            if (value >= layout.rod_slots)
                return Result<std::monostate>::failure(
                    invalid("encounters fishing-swarm rod is invalid"));
        }
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_encounters_species(EncountersOperation& operation,
                                                               const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* species_value = field(parameter_table, "speciesKeys");
    std::vector<const InputValue*> species_rows;
    if (species_value == nullptr || !input_array(species_value, species_rows) ||
        species_rows.empty())
        return Result<std::monostate>::failure(invalid("encounters species keys are invalid"));
    for (const InputValue* row : species_rows) {
        MonCatalogKey key{};
        if (row == nullptr || !exact_fields(*row, {"nativeId", "key"}) ||
            !input_u32(field(row->as_table(), "nativeId"), key.native_id) ||
            !input_string(field(row->as_table(), "key"), key.key) || key.key.empty() ||
            (!operation.species_keys.empty() &&
             operation.species_keys.back().native_id >= key.native_id))
            return Result<std::monostate>::failure(invalid("encounters species keys are invalid"));
        for (const MonCatalogKey& existing : operation.species_keys) {
            if (existing.key == key.key)
                return Result<std::monostate>::failure(
                    invalid("encounters species keys are invalid"));
        }
        operation.species_keys.push_back(std::move(key));
    }
    if (std::none_of(operation.species_keys.begin(), operation.species_keys.end(),
                     [](const MonCatalogKey& row) { return row.native_id == 0U; }))
        return Result<std::monostate>::failure(
            invalid("encounters species catalog carries no NONE sentinel"));
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_encounters_roamers(EncountersOperation& operation,
                                                               const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* roamers_value = field(parameter_table, "roamerSources");
    constexpr std::array<std::string_view, 3> roamer_fields{"routes", "adjacency", "slots"};
    if (roamers_value == nullptr || !exact_fields(*roamers_value, roamer_fields))
        return Result<std::monostate>::failure(invalid("encounters roamer sources are invalid"));
    const auto& roamer_table = roamers_value->as_table();
    EncounterRoamers& roamers = operation.roamers;
    if (!input_string_array(field(roamer_table, "routes"), roamers.routes) ||
        roamers.routes.empty())
        return Result<std::monostate>::failure(invalid("encounters roamer routes are invalid"));
    for (const std::string& route : roamers.routes) {
        if (route.empty())
            return Result<std::monostate>::failure(invalid("encounters roamer routes are invalid"));
    }
    std::vector<const InputValue*> adjacency_rows;
    if (!input_array(field(roamer_table, "adjacency"), adjacency_rows) ||
        adjacency_rows.size() != roamers.routes.size())
        return Result<std::monostate>::failure(invalid("encounters roamer adjacency is invalid"));
    for (const InputValue* row : adjacency_rows) {
        std::vector<std::uint32_t> neighbours;
        if (row == nullptr || !input_u32_array(row, neighbours) || neighbours.empty())
            return Result<std::monostate>::failure(
                invalid("encounters roamer adjacency is invalid"));
        for (std::uint32_t neighbour : neighbours) {
            if (neighbour >= roamers.routes.size())
                return Result<std::monostate>::failure(
                    invalid("encounters roamer adjacency is invalid"));
        }
        roamers.adjacency.push_back(std::move(neighbours));
    }
    std::vector<const InputValue*> roamer_slots;
    if (!input_array(field(roamer_table, "slots"), roamer_slots) || roamer_slots.empty())
        return Result<std::monostate>::failure(invalid("encounters roamer slots are invalid"));
    for (std::size_t index = 0; index < roamer_slots.size(); ++index) {
        const InputValue* row = roamer_slots[index];
        EncounterRoamerSlot slot{};
        constexpr std::array<std::string_view, 6> roamer_slot_fields{
            "slot", "key", "species", "level", "regionMin", "regionCount"};
        if (row == nullptr || !exact_fields(*row, roamer_slot_fields) ||
            !input_u32(field(row->as_table(), "slot"), slot.slot) || slot.slot != index ||
            !input_string(field(row->as_table(), "key"), slot.key) || slot.key.empty() ||
            !input_string(field(row->as_table(), "species"), slot.species) ||
            slot.species.empty() || !input_u32(field(row->as_table(), "level"), slot.level) ||
            slot.level == 0U || !input_u32(field(row->as_table(), "regionMin"), slot.region_min) ||
            !input_u32(field(row->as_table(), "regionCount"), slot.region_count) ||
            slot.region_count == 0U ||
            static_cast<std::uint64_t>(slot.region_min) + slot.region_count > roamers.routes.size())
            return Result<std::monostate>::failure(invalid("encounters roamer slots are invalid"));
        roamers.slots.push_back(std::move(slot));
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
decode_encounters_safari_objects(EncountersOperation& operation, const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> safari_object_rows;
    if (!input_array(field(parameter_table, "safariObjects"), safari_object_rows) ||
        safari_object_rows.size() != 24U)
        return Result<std::monostate>::failure(invalid("encounters safari objects are invalid"));
    for (const InputValue* row : safari_object_rows) {
        EncounterSafariObject object{};
        const InputValue* female =
            row == nullptr || !row->is_table() ? nullptr : field(row->as_table(), "femaleModelKey");
        constexpr std::array<std::string_view, 5> required_fields{
            "width", "height", "objectType", "placementRequiresSurf", "modelKey"};
        constexpr std::array<std::string_view, 6> female_fields{
            "width", "height", "objectType", "placementRequiresSurf", "modelKey", "femaleModelKey"};
        if (row == nullptr ||
            !(female != nullptr ? exact_fields(*row, female_fields)
                                : exact_fields(*row, required_fields)) ||
            !input_u32(field(row->as_table(), "width"), object.width) || object.width == 0U ||
            !input_u32(field(row->as_table(), "height"), object.height) || object.height == 0U ||
            !input_u32(field(row->as_table(), "objectType"), object.object_type) ||
            !input_boolean(field(row->as_table(), "placementRequiresSurf"),
                           object.placement_requires_surf) ||
            !input_string(field(row->as_table(), "modelKey"), object.model_key) ||
            object.model_key.empty())
            return Result<std::monostate>::failure(
                invalid("encounters safari objects are invalid"));
        if (female != nullptr) {
            std::string female_key;
            if (!input_string(female, female_key) || female_key.empty())
                return Result<std::monostate>::failure(
                    invalid("encounters safari objects are invalid"));
            object.female_model_key = std::move(female_key);
        }
        operation.safari_objects.push_back(std::move(object));
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_battle_data_bindings(BattleDataOperation& operation,
                                                                 const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    std::vector<const InputValue*> binding_rows;
    if (!input_array(field(parameter_table, "moveBindings"), binding_rows) || binding_rows.empty())
        return Result<std::monostate>::failure(invalid("battle-data move bindings are invalid"));
    for (const InputValue* row : binding_rows) {
        BattleDataMoveBinding binding{};
        if (row == nullptr ||
            !exact_fields(*row, {"nativeId", "key", "behavior", "paramsNativeId"}) ||
            !input_u32(field(row->as_table(), "nativeId"), binding.native_id) ||
            binding.native_id == 0U || !input_string(field(row->as_table(), "key"), binding.key) ||
            binding.key.empty() ||
            !input_string(field(row->as_table(), "behavior"), binding.behavior) ||
            binding.behavior.empty() ||
            !input_u32(field(row->as_table(), "paramsNativeId"), binding.params_native_id) ||
            (!operation.move_bindings.empty() &&
             operation.move_bindings.back().native_id >= binding.native_id))
            return Result<std::monostate>::failure(
                invalid("battle-data move bindings are invalid"));
        operation.move_bindings.push_back(std::move(binding));
    }
    constexpr std::array<std::string_view, 2> bank_roles{"moveName", "moveDescription"};
    const InputValue* banks = field(parameter_table, "messageBanks");
    const InputValue* counts = field(parameter_table, "messageCounts");
    if (banks == nullptr || !exact_fields(*banks, bank_roles) || counts == nullptr ||
        !exact_fields(*counts, {"moves"}))
        return Result<std::monostate>::failure(invalid("battle-data message config is invalid"));
    std::uint32_t move_count = 0;
    if (!input_u32(field(counts->as_table(), "moves"), move_count) || move_count == 0U)
        return Result<std::monostate>::failure(invalid("battle-data message config is invalid"));
    for (std::size_t index = 0; index < bank_roles.size(); ++index) {
        if (!input_u32(field(banks->as_table(), bank_roles[index]),
                       operation.message_bank_ids[index]))
            return Result<std::monostate>::failure(
                invalid("battle-data message config is invalid"));
        operation.message_counts[index] = move_count;
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_battle_data_charmap(BattleDataOperation& operation,
                                                                const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* charmap = field(parameter_table, "charmap");
    if (charmap == nullptr || !exact_fields(*charmap, {"version", "glyphs", "controlNames"}) ||
        !input_string(field(charmap->as_table(), "version"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<std::monostate>::failure(invalid("battle-data charmap is invalid"));
    std::vector<const InputValue*> glyph_rows;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_rows) || glyph_rows.empty())
        return Result<std::monostate>::failure(invalid("battle-data charmap glyphs are invalid"));
    for (const InputValue* value : glyph_rows) {
        std::uint32_t code = 0;
        ItemsGlyph glyph{};
        if (value == nullptr || !exact_fields(*value, {"code", "text"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "text"), glyph.text) || glyph.text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(invalid("battle-data charmap glyph is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        operation.glyphs.push_back(std::move(glyph));
    }
    std::vector<const InputValue*> control_rows;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_rows) ||
        control_rows.empty())
        return Result<std::monostate>::failure(invalid("battle-data charmap controls are invalid"));
    for (const InputValue* value : control_rows) {
        std::uint32_t code = 0;
        ItemsTextControl control{};
        if (value == nullptr || !exact_fields(*value, {"code", "name"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "name"), control.name) || control.name.empty() ||
            (!operation.text_controls.empty() && operation.text_controls.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("battle-data charmap control is invalid"));
        control.code = static_cast<std::uint16_t>(code);
        operation.text_controls.push_back(std::move(control));
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_trainers_layout(TrainersOperation& operation,
                                                            const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* layout_value = field(parameter_table, "trainerLayout");
    constexpr std::array<std::string_view, 7> layout_fields{
        "recordSize", "memberSizes",  "speciesMask",    "formShift",
        "rivalClass", "aiDoublesBit", "memberAlignment"};
    if (layout_value == nullptr || !exact_fields(*layout_value, layout_fields))
        return Result<std::monostate>::failure(invalid("trainers layout is invalid"));
    const auto& layout_table = layout_value->as_table();
    TrainersLayout& layout = operation.layout;
    std::vector<std::uint32_t> member_sizes;
    if (!input_u32(field(layout_table, "recordSize"), layout.record_size) ||
        !input_u32_array(field(layout_table, "memberSizes"), member_sizes) ||
        !input_u32(field(layout_table, "speciesMask"), layout.species_mask) ||
        !input_u32(field(layout_table, "formShift"), layout.form_shift) ||
        !input_u32(field(layout_table, "rivalClass"), layout.rival_class) ||
        !input_u32(field(layout_table, "aiDoublesBit"), layout.ai_doubles_bit) ||
        !input_u32(field(layout_table, "memberAlignment"), layout.member_alignment) ||
        layout.record_size != 20U ||
        member_sizes != std::vector<std::uint32_t>{8U, 16U, 10U, 18U} ||
        layout.species_mask != 0x3ffU || layout.form_shift != 10U || layout.rival_class != 23U ||
        layout.ai_doubles_bit != 7U || layout.member_alignment != 4U)
        return Result<std::monostate>::failure(invalid("trainers layout counts are invalid"));
    layout.member_sizes = {member_sizes[0], member_sizes[1], member_sizes[2], member_sizes[3]};
    std::vector<const InputValue*> prize_rows;
    if (!input_array(field(parameter_table, "prizeMoneyRates"), prize_rows) ||
        prize_rows.size() != 129U)
        return Result<std::monostate>::failure(invalid("trainers prize rates are invalid"));
    for (std::size_t index = 0; index < prize_rows.size(); ++index) {
        const InputValue* row = prize_rows[index];
        TrainersPrizeRate rate{};
        if (row == nullptr || !exact_fields(*row, {"class", "rate"}) ||
            !input_u32(field(row->as_table(), "class"), rate.trainer_class) ||
            rate.trainer_class != index || !input_u32(field(row->as_table(), "rate"), rate.rate))
            return Result<std::monostate>::failure(invalid("trainers prize rates are invalid"));
        operation.prize_rates.push_back(rate);
    }
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_trainers_music(TrainersOperation& operation,
                                                           const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* music_value = field(parameter_table, "encounterMusic");
    if (music_value == nullptr || !exact_fields(*music_value, {"default", "entries"}))
        return Result<std::monostate>::failure(invalid("trainers encounter music is invalid"));
    const auto& music_table = music_value->as_table();
    const InputValue* music_default = field(music_table, "default");
    if (music_default == nullptr || !exact_fields(*music_default, {"johto", "kanto"}) ||
        !input_string(field(music_default->as_table(), "johto"),
                      operation.encounter_music.default_johto) ||
        operation.encounter_music.default_johto.empty() ||
        !input_string(field(music_default->as_table(), "kanto"),
                      operation.encounter_music.default_kanto) ||
        operation.encounter_music.default_kanto.empty())
        return Result<std::monostate>::failure(invalid("trainers encounter music is invalid"));
    std::vector<const InputValue*> music_rows;
    if (!input_array(field(music_table, "entries"), music_rows))
        return Result<std::monostate>::failure(invalid("trainers encounter music is invalid"));
    for (const InputValue* row : music_rows) {
        TrainersEncounterMusicEntry entry{};
        if (row == nullptr || !exact_fields(*row, {"class", "johto", "kanto"}) ||
            !input_u32(field(row->as_table(), "class"), entry.trainer_class) ||
            !input_string(field(row->as_table(), "johto"), entry.johto) || entry.johto.empty() ||
            !input_string(field(row->as_table(), "kanto"), entry.kanto) || entry.kanto.empty() ||
            (!operation.encounter_music.entries.empty() &&
             operation.encounter_music.entries.back().trainer_class >= entry.trainer_class))
            return Result<std::monostate>::failure(invalid("trainers encounter music is invalid"));
        operation.encounter_music.entries.push_back(std::move(entry));
    }
    if (!input_string_array(field(parameter_table, "movementTypes"), operation.movement_types) ||
        operation.movement_types.size() != 57U ||
        std::any_of(operation.movement_types.begin(), operation.movement_types.end(),
                    [](const std::string& type) { return type.empty(); }))
        return Result<std::monostate>::failure(invalid("trainers movement table is invalid"));
    const InputValue* message_banks = field(parameter_table, "messageBanks");
    if (message_banks == nullptr || !exact_fields(*message_banks, {"trainerNames"}) ||
        !input_u32(field(message_banks->as_table(), "trainerNames"), operation.trainer_names_bank))
        return Result<std::monostate>::failure(invalid("trainers message banks are invalid"));
    const InputValue* field_messages = field(parameter_table, "fieldMessages");
    constexpr std::array<std::string_view, 4> field_message_fields{"memberId", "offsetSize",
                                                                   "pairSize", "messageBank"};
    if (field_messages == nullptr || !exact_fields(*field_messages, field_message_fields) ||
        !input_u32(field(field_messages->as_table(), "memberId"), operation.field_message_member) ||
        !input_u32(field(field_messages->as_table(), "offsetSize"), operation.field_offset_size) ||
        operation.field_offset_size != 2U ||
        !input_u32(field(field_messages->as_table(), "pairSize"), operation.field_pair_size) ||
        operation.field_pair_size != 4U ||
        !input_u32(field(field_messages->as_table(), "messageBank"), operation.field_message_bank))
        return Result<std::monostate>::failure(invalid("trainers field messages are invalid"));
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate> decode_trainers_charmap(TrainersOperation& operation,
                                                             const InputValue& parameters) {
    const auto& parameter_table = parameters.as_table();
    const InputValue* charmap = field(parameter_table, "charmap");
    if (charmap == nullptr || !exact_fields(*charmap, {"version", "glyphs", "controlNames"}) ||
        !input_string(field(charmap->as_table(), "version"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<std::monostate>::failure(invalid("trainers charmap is invalid"));
    std::vector<const InputValue*> glyph_rows;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_rows) || glyph_rows.empty())
        return Result<std::monostate>::failure(invalid("trainers charmap glyphs are invalid"));
    for (const InputValue* value : glyph_rows) {
        std::uint32_t code = 0;
        ItemsGlyph glyph{};
        if (value == nullptr || !exact_fields(*value, {"code", "text"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "text"), glyph.text) || glyph.text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(invalid("trainers charmap glyph is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        operation.glyphs.push_back(std::move(glyph));
    }
    std::vector<const InputValue*> control_rows;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_rows) ||
        control_rows.empty())
        return Result<std::monostate>::failure(invalid("trainers charmap controls are invalid"));
    for (const InputValue* value : control_rows) {
        std::uint32_t code = 0;
        ItemsTextControl control{};
        if (value == nullptr || !exact_fields(*value, {"code", "name"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "name"), control.name) || control.name.empty() ||
            (!operation.text_controls.empty() && operation.text_controls.back().code >= code))
            return Result<std::monostate>::failure(invalid("trainers charmap control is invalid"));
        control.code = static_cast<std::uint16_t>(code);
        operation.text_controls.push_back(std::move(control));
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<Operation> decode_encounters(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    constexpr std::array<std::string_view, 5> encounters_sources{
        "encounters", "bugContestEncounters", "bugContestTrainers", "safari", "pokeathlon"};
    constexpr std::array<std::string_view, 7> encounters_parameters{
        "versionId",   "encounterLayout", "slotWeights",  "replacementSlots",
        "speciesKeys", "roamerSources",   "safariObjects"};
    if (!exact_fields(sources, encounters_sources) ||
        !exact_fields(parameters, encounters_parameters) ||
        !exact_fields(outputs, {"catalog", "marker"}))
        return Result<Operation>::failure(invalid("encounters profile bindings are invalid"));
    EncountersOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "encounters"), operation.encounters) ||
        !input_archive_source(field(sources.as_table(), "bugContestEncounters"),
                              operation.bug_contest_encounters) ||
        !input_archive_source(field(sources.as_table(), "bugContestTrainers"),
                              operation.bug_contest_trainers) ||
        !input_archive_source(field(sources.as_table(), "safari"), operation.safari) ||
        !input_archive_source(field(sources.as_table(), "pokeathlon"), operation.pokeathlon))
        return Result<Operation>::failure(invalid("encounters sources are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver"))
        return Result<Operation>::failure(invalid("encounters version is invalid"));
    if (auto checked = decode_encounters_layout(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_encounters_replacements(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_encounters_species(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_encounters_roamers(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_encounters_safari_objects(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_catalog_marker_outputs(
            outputs, operation.catalog.path, operation.marker.path,
            "data/generated/battle/encounters.lua", "data/generated/battle/encounters.complete",
            "encounters outputs are invalid");
        !checked)
        return Result<Operation>::failure(checked.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_battle_data(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    constexpr std::array<std::string_view, 2> source_names{"moves", "messages"};
    constexpr std::array<std::string_view, 9> parameter_names{
        "versionId", "language",     "moveKeys",      "moveBindings", "damageCategories",
        "typeKeys",  "messageBanks", "messageCounts", "charmap"};
    if (!exact_fields(sources, source_names) || !exact_fields(parameters, parameter_names) ||
        !exact_fields(outputs, {"catalog", "marker"}))
        return Result<Operation>::failure(invalid("battle-data profile is invalid"));
    BattleDataOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "moves"), operation.moves) ||
        !input_archive_source(field(sources.as_table(), "messages"), operation.messages))
        return Result<Operation>::failure(invalid("battle-data sources are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(parameter_table, "language"), operation.language) ||
        operation.language.empty())
        return Result<Operation>::failure(invalid("battle-data version is invalid"));
    if (!read_catalog_keys(parameter_table, "moveKeys", operation.move_keys, true) ||
        !read_catalog_keys(parameter_table, "damageCategories", operation.damage_categories,
                           true) ||
        !read_catalog_keys(parameter_table, "typeKeys", operation.type_keys, true))
        return Result<Operation>::failure(invalid("battle-data key config is invalid"));
    if (auto checked = decode_battle_data_bindings(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_battle_data_charmap(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_catalog_marker_outputs(
            outputs, operation.catalog.path, operation.marker.path,
            "data/generated/battle/battle_data.lua", "data/generated/battle/battle_data.complete",
            "battle-data outputs are invalid");
        !checked)
        return Result<Operation>::failure(checked.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_trainers(const InputValue& sources, const InputValue& parameters,
                                  const InputValue& outputs) {
    constexpr std::array<std::string_view, 5> trainers_sources{
        "trainerData", "trainerParties", "trainerFieldOffsets", "trainerFieldPairs", "messages"};
    constexpr std::array<std::string_view, 11> trainers_parameters{
        "versionId",     "trainerLayout", "prizeMoneyRates", "encounterMusic",
        "movementTypes", "messageBanks",  "fieldMessages",   "itemKeys",
        "speciesKeys",   "moveKeys",      "charmap"};
    if (!exact_fields(sources, trainers_sources) ||
        !exact_fields(parameters, trainers_parameters) ||
        !exact_fields(outputs, {"catalog", "marker"}))
        return Result<Operation>::failure(invalid("trainers profile bindings are invalid"));
    TrainersOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "trainerData"), operation.trainer_data) ||
        !input_archive_source(field(sources.as_table(), "trainerParties"),
                              operation.trainer_parties) ||
        !input_archive_source(field(sources.as_table(), "trainerFieldOffsets"),
                              operation.field_offsets) ||
        !input_archive_source(field(sources.as_table(), "trainerFieldPairs"),
                              operation.field_pairs) ||
        !input_archive_source(field(sources.as_table(), "messages"), operation.messages))
        return Result<Operation>::failure(invalid("trainers sources are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver"))
        return Result<Operation>::failure(invalid("trainers version is invalid"));
    if (auto checked = decode_trainers_layout(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_trainers_music(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (!read_catalog_keys(parameter_table, "itemKeys", operation.item_keys, true) ||
        !read_catalog_keys(parameter_table, "speciesKeys", operation.species_keys, true) ||
        !read_catalog_keys(parameter_table, "moveKeys", operation.move_keys, true))
        return Result<Operation>::failure(invalid("trainers key config is invalid"));
    if (auto checked = decode_trainers_charmap(operation, parameters); !checked)
        return Result<Operation>::failure(checked.error());
    if (auto checked = decode_catalog_marker_outputs(
            outputs, operation.catalog.path, operation.marker.path,
            "data/generated/battle/trainers.lua", "data/generated/battle/trainers.complete",
            "trainers outputs are invalid");
        !checked)
        return Result<Operation>::failure(checked.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<PreparedArtifact> execute_encounters(const EncountersOperation& encounters_operation,
                                            OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("encounters catalog requires a verified ROM"));
    const auto resolve_source =
        [&context](const ItemsArchiveSource& source) -> Result<storage::ImmutableBuffer> {
        if (source.literal)
            return Result<storage::ImmutableBuffer>::success(source.bytes);
        auto buffer = rom::read_file(context.source_owner, source.path, context.accounting);
        if (!buffer)
            return Result<storage::ImmutableBuffer>::failure(buffer.error());
        return buffer;
    };
    auto archive_bytes = resolve_source(encounters_operation.encounters);
    auto bug_encounters = resolve_source(encounters_operation.bug_contest_encounters);
    auto bug_trainers = resolve_source(encounters_operation.bug_contest_trainers);
    auto safari_bytes = resolve_source(encounters_operation.safari);
    auto pokeathlon_bytes = resolve_source(encounters_operation.pokeathlon);
    if (!archive_bytes || !bug_encounters || !bug_trainers || !safari_bytes || !pokeathlon_bytes)
        return Result<PreparedArtifact>::failure(!archive_bytes    ? archive_bytes.error()
                                                 : !bug_encounters ? bug_encounters.error()
                                                 : !bug_trainers   ? bug_trainers.error()
                                                 : !safari_bytes   ? safari_bytes.error()
                                                                   : pokeathlon_bytes.error());
    auto members = parse_narc_members(archive_bytes.value()->bytes());
    auto safari_members = parse_narc_members(safari_bytes.value()->bytes());
    auto pokeathlon_members = parse_narc_members(pokeathlon_bytes.value()->bytes());
    if (!members || !safari_members || !pokeathlon_members)
        return Result<PreparedArtifact>::failure(!members          ? members.error()
                                                 : !safari_members ? safari_members.error()
                                                                   : pokeathlon_members.error());
    encounters::EncounterMemberLists lists{
        std::span<const std::vector<std::byte>>(members.value().data(), members.value().size()),
        std::span<const std::byte>(bug_encounters.value()->bytes()),
        std::span<const std::byte>(bug_trainers.value()->bytes()),
        std::span<const std::vector<std::byte>>(safari_members.value().data(),
                                                safari_members.value().size()),
        std::span<const std::vector<std::byte>>(pokeathlon_members.value().data(),
                                                pokeathlon_members.value().size())};
    auto catalog = encounters::assemble_catalog(encounters_operation, lists);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    auto catalog_bytes = codec::encode_lua_data(catalog.value());
    if (!catalog_bytes)
        return Result<PreparedArtifact>::failure(catalog_bytes.error());
    const std::string marker = "encounter-catalog-cache-v5:" + context.source_owner->sha1() + ":" +
                               codec::sha1_hex(std::as_bytes(std::span(catalog_bytes.value())));
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const std::array<std::pair<std::string, std::string>, 2> payloads{
        std::pair{encounters_operation.catalog.path, catalog_bytes.value()},
        std::pair{encounters_operation.marker.path, marker}};
    for (const auto& [path, bytes] : payloads) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult result{std::monostate{}};
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_battle_data(const BattleDataOperation& battle_operation,
                                             OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("battle-data catalog requires a verified ROM"));
    const auto resolve_archive =
        [&context](const ItemsArchiveSource& source) -> Result<storage::ImmutableBuffer> {
        if (source.literal)
            return Result<storage::ImmutableBuffer>::success(source.bytes);
        auto buffer = rom::read_file(context.source_owner, source.path, context.accounting);
        if (!buffer)
            return Result<storage::ImmutableBuffer>::failure(buffer.error());
        return buffer;
    };
    auto moves_buffer = resolve_archive(battle_operation.moves);
    auto messages_buffer = resolve_archive(battle_operation.messages);
    if (!moves_buffer || !messages_buffer)
        return Result<PreparedArtifact>::failure(!moves_buffer ? moves_buffer.error()
                                                               : messages_buffer.error());
    auto moves_members = parse_narc_members(moves_buffer.value()->bytes());
    auto message_members = parse_narc_members(messages_buffer.value()->bytes());
    if (!moves_members || !message_members)
        return Result<PreparedArtifact>::failure(!moves_members ? moves_members.error()
                                                                : message_members.error());
    battle::BattleDataMemberLists lists{
        std::span<const std::vector<std::byte>>(moves_members.value().data(),
                                                moves_members.value().size()),
        std::span<const std::vector<std::byte>>(message_members.value().data(),
                                                message_members.value().size())};
    auto catalog = battle::assemble_catalog(battle_operation, lists);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    auto catalog_bytes = codec::encode_lua_data(catalog.value());
    if (!catalog_bytes)
        return Result<PreparedArtifact>::failure(catalog_bytes.error());
    const std::string marker = "battle-data-cache-v5:" + context.source_owner->sha1() + ":" +
                               codec::sha1_hex(std::as_bytes(std::span(catalog_bytes.value())));
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const std::array<std::pair<std::string, std::string>, 2> payloads{
        std::pair{battle_operation.catalog.path, catalog_bytes.value()},
        std::pair{battle_operation.marker.path, marker}};
    for (const auto& [path, bytes] : payloads) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult result{std::monostate{}};
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_trainers(const TrainersOperation& trainers_operation,
                                          OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("trainers catalog requires a verified ROM"));
    const auto resolve_archive =
        [&context](const ItemsArchiveSource& source) -> Result<storage::ImmutableBuffer> {
        if (source.literal)
            return Result<storage::ImmutableBuffer>::success(source.bytes);
        auto buffer = rom::read_file(context.source_owner, source.path, context.accounting);
        if (!buffer)
            return Result<storage::ImmutableBuffer>::failure(buffer.error());
        return buffer;
    };
    auto headers_buffer = resolve_archive(trainers_operation.trainer_data);
    auto parties_buffer = resolve_archive(trainers_operation.trainer_parties);
    auto offsets_buffer = resolve_archive(trainers_operation.field_offsets);
    auto pairs_buffer = resolve_archive(trainers_operation.field_pairs);
    auto messages_buffer = resolve_archive(trainers_operation.messages);
    if (!headers_buffer || !parties_buffer || !offsets_buffer || !pairs_buffer || !messages_buffer)
        return Result<PreparedArtifact>::failure(!headers_buffer   ? headers_buffer.error()
                                                 : !parties_buffer ? parties_buffer.error()
                                                 : !offsets_buffer ? offsets_buffer.error()
                                                 : !pairs_buffer   ? pairs_buffer.error()
                                                                   : messages_buffer.error());
    auto headers_members = parse_narc_members(headers_buffer.value()->bytes());
    auto parties_members = parse_narc_members(parties_buffer.value()->bytes());
    auto offsets_members = parse_narc_members(offsets_buffer.value()->bytes());
    auto pairs_members = parse_narc_members(pairs_buffer.value()->bytes());
    auto message_members = parse_narc_members(messages_buffer.value()->bytes());
    if (!headers_members || !parties_members || !offsets_members || !pairs_members ||
        !message_members)
        return Result<PreparedArtifact>::failure(!headers_members   ? headers_members.error()
                                                 : !parties_members ? parties_members.error()
                                                 : !offsets_members ? offsets_members.error()
                                                 : !pairs_members   ? pairs_members.error()
                                                                    : message_members.error());
    trainers::TrainerMemberLists lists{
        std::span<const std::vector<std::byte>>(headers_members.value().data(),
                                                headers_members.value().size()),
        std::span<const std::vector<std::byte>>(parties_members.value().data(),
                                                parties_members.value().size()),
        std::span<const std::vector<std::byte>>(offsets_members.value().data(),
                                                offsets_members.value().size()),
        std::span<const std::vector<std::byte>>(pairs_members.value().data(),
                                                pairs_members.value().size()),
        std::span<const std::vector<std::byte>>(message_members.value().data(),
                                                message_members.value().size())};
    auto catalog = trainers::assemble_catalog(trainers_operation, lists);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    auto catalog_bytes = codec::encode_lua_data(catalog.value());
    if (!catalog_bytes)
        return Result<PreparedArtifact>::failure(catalog_bytes.error());
    const std::string marker = "trainer-catalog-cache-v3:" + context.source_owner->sha1() + ":" +
                               codec::sha1_hex(std::as_bytes(std::span(catalog_bytes.value())));
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const std::array<std::pair<std::string, std::string>, 2> payloads{
        std::pair{trainers_operation.catalog.path, catalog_bytes.value()},
        std::pair{trainers_operation.marker.path, marker}};
    for (const auto& [path, bytes] : payloads) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult result{std::monostate{}};
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}
} // namespace portemon::runtime::producer::operation_detail
