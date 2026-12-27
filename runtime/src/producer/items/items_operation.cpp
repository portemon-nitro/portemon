// Items and pokemon-care operation arms.
#include "runtime/src/producer/items/items_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/items/catalog.hpp"
#include "runtime/src/producer/mons/care.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <array>
#include <initializer_list>
#include <set>
#include <utility>

namespace portemon::runtime::producer::operation_detail {

static bool read_items_keys(const InputValue::Table& parameter_table, std::string_view field_name,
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

static bool read_care_keys(const InputValue::Table& parameter_table, std::string_view field_name,
                           std::vector<MonCatalogKey>& result) {
    const InputValue* table = field(parameter_table, field_name);
    std::vector<const InputValue*> rows;
    if (table == nullptr || !input_array(table, rows) || rows.empty())
        return false;
    std::set<std::string> seen_keys;
    for (const InputValue* row : rows) {
        MonCatalogKey key{};
        if (row == nullptr || !exact_fields(*row, {"nativeId", "key"}) ||
            !input_u32(field(row->as_table(), "nativeId"), key.native_id) ||
            !input_string(field(row->as_table(), "key"), key.key) || key.key.empty() ||
            !seen_keys.insert(key.key).second)
            return false;
        result.push_back(std::move(key));
    }
    return true;
}

static bool
read_items_u32_record(const InputValue::Table& parameter_table, std::string_view record,
                      std::initializer_list<std::pair<std::string_view, std::uint32_t*>> fields) {
    const InputValue* table = field(parameter_table, record);
    if (table == nullptr || !table->is_table() || table->as_table().keys.size() != fields.size())
        return false;
    for (const auto& key_value : table->as_table().keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        bool known = false;
        if (key != nullptr)
            for (const auto& [name, output] : fields) {
                (void)output;
                known = known || *key == name;
            }
        if (!known)
            return false;
    }
    for (const auto& [name, output] : fields)
        if (!input_u32(field(table->as_table(), name), *output))
            return false;
    return true;
}

static bool read_items_file_output(const InputValue& outputs, std::string_view role,
                                   std::string_view expected, FileOutput& destination) {
    const InputValue* binding = field(outputs.as_table(), role);
    std::string kind;
    return binding != nullptr && exact_fields(*binding, {"kind", "path"}) &&
           input_string(field(binding->as_table(), "kind"), kind) && kind == "file" &&
           input_string(field(binding->as_table(), "path"), destination.path) &&
           destination.path == expected;
}
static bool items_profile_valid(const InputValue& sources, const InputValue& parameters,
                                const InputValue& outputs, bool& has_icons) {
    constexpr std::array<std::string_view, 29> parameter_names{
        "versionId",           "language",       "itemKeys",     "typeKeys",
        "messageBanks",        "messageCounts",  "pocketKeys",   "machineRange",
        "berryRange",          "mailRange",      "holdEffects",  "fullRestoreId",
        "griseousOrbId",       "plateRange",     "machineMoves", "ballIds",
        "johtoBallIds",        "heldBindings",   "moodByKey",    "directUse",
        "iconRepresentatives", "formChangeKeys", "pocketSpecs",  "dataMembers",
        "restoreSentinels",    "bitfield",       "layout",       "charmap",
        "provenanceRepo"};
    has_icons = field(sources.as_table(), "itemIcons") != nullptr;
    std::vector<std::string_view> expected_parameters(parameter_names.begin(),
                                                      parameter_names.end());
    if (has_icons)
        expected_parameters.push_back("iconGraphics");
    const bool sources_valid = exact_fields(sources, {"itemData", "messages", "itemIcons"}) ||
                               exact_fields(sources, {"itemData", "messages"});
    const bool parameters_valid = [&]() {
        if (!parameters.is_table() ||
            parameters.as_table().keys.size() != expected_parameters.size())
            return false;
        std::set<std::string_view> seen;
        for (const auto& key_value : parameters.as_table().keys) {
            const auto* key = std::get_if<std::string>(&key_value);
            if (key == nullptr || !seen.insert(*key).second ||
                std::find(expected_parameters.begin(), expected_parameters.end(), *key) ==
                    expected_parameters.end())
                return false;
        }
        return true;
    }();
    const bool outputs_valid = exact_fields(outputs, {"catalog", "provenance", "index",
                                                      "iconManifest", "icons", "marker"}) ||
                               exact_fields(outputs, {"catalog", "provenance"});
    const bool outputs_match_icons =
        has_icons == exact_fields(outputs, {"catalog", "provenance", "index", "iconManifest",
                                            "icons", "marker"});
    return sources_valid && parameters_valid && outputs_valid && outputs_match_icons;
}

static Result<std::monostate> decode_items_icon_graphics(const InputValue& parameters,
                                                         ItemsOperation& operation) {
    std::vector<const InputValue*> icon_rows;
    if (!input_array(field(parameters.as_table(), "iconGraphics"), icon_rows) ||
        icon_rows.size() != 537U)
        return Result<std::monostate>::failure(invalid("items icon graphics are invalid"));
    for (std::size_t index = 0; index < icon_rows.size(); ++index) {
        const InputValue* row = icon_rows[index];
        ItemsIconGraphic graphic{};
        if (row == nullptr || !exact_fields(*row, {"nativeId", "ncgr", "nclr"}) ||
            !input_u32(field(row->as_table(), "nativeId"), graphic.native_id) ||
            graphic.native_id != index ||
            !input_u32(field(row->as_table(), "ncgr"), graphic.ncgr) ||
            !input_u32(field(row->as_table(), "nclr"), graphic.nclr))
            return Result<std::monostate>::failure(invalid("items icon graphics are invalid"));
        operation.icon_graphics.push_back(graphic);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_message_config(const InputValue::Table& parameter_table,
                                                          ItemsOperation& operation) {
    constexpr std::array<std::string_view, 6> bank_roles{"description", "name",   "nameIndefinite",
                                                         "namePlural",  "pocket", "berry"};
    const InputValue* banks = field(parameter_table, "messageBanks");
    const InputValue* counts = field(parameter_table, "messageCounts");
    if (banks == nullptr || !exact_fields(*banks, bank_roles) || counts == nullptr ||
        !exact_fields(*counts, bank_roles))
        return Result<std::monostate>::failure(invalid("items message config is invalid"));
    for (std::size_t index = 0; index < bank_roles.size(); ++index) {
        if (!input_u32(field(banks->as_table(), bank_roles[index]),
                       operation.message_bank_ids[index]) ||
            !input_u32(field(counts->as_table(), bank_roles[index]),
                       operation.message_counts[index]) ||
            operation.message_counts[index] == 0U)
            return Result<std::monostate>::failure(invalid("items message config is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_pocket_keys(const InputValue::Table& parameter_table,
                                                       ItemsOperation& operation) {
    std::vector<const InputValue*> pocket_rows;
    std::set<std::string> pocket_key_names;
    if (!input_array(field(parameter_table, "pocketKeys"), pocket_rows) || pocket_rows.size() != 8U)
        return Result<std::monostate>::failure(invalid("items pocket keys are invalid"));
    for (std::size_t index = 0; index < pocket_rows.size(); ++index) {
        ItemsPocketKey row{};
        if (pocket_rows[index] == nullptr || !exact_fields(*pocket_rows[index], {"id", "key"}) ||
            !input_u32(field(pocket_rows[index]->as_table(), "id"), row.id) || row.id != index ||
            !input_string(field(pocket_rows[index]->as_table(), "key"), row.key) ||
            row.key.empty() || !pocket_key_names.insert(row.key).second)
            return Result<std::monostate>::failure(invalid("items pocket keys are invalid"));
        operation.pocket_keys.push_back(std::move(row));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_ranges(const InputValue::Table& parameter_table,
                                                  ItemsOperation& operation) {
    if (!read_items_u32_record(parameter_table, "machineRange",
                               {{"firstTm", &operation.first_tm},
                                {"lastTm", &operation.last_tm},
                                {"firstHm", &operation.first_hm},
                                {"lastHm", &operation.last_hm}}) ||
        !read_items_u32_record(
            parameter_table, "berryRange",
            {{"first", &operation.first_berry}, {"last", &operation.last_berry}}) ||
        !read_items_u32_record(
            parameter_table, "mailRange",
            {{"first", &operation.first_mail}, {"last", &operation.last_mail}}) ||
        !read_items_u32_record(parameter_table, "holdEffects",
                               {{"friendshipUp", &operation.hold_friendship_up},
                                {"moneyUp", &operation.hold_money_up},
                                {"noEvolve", &operation.hold_no_evolve}}) ||
        !read_items_u32_record(
            parameter_table, "plateRange",
            {{"first", &operation.first_plate}, {"last", &operation.last_plate}}) ||
        operation.first_tm > operation.last_tm || operation.first_hm > operation.last_hm ||
        operation.first_berry > operation.last_berry ||
        operation.first_mail > operation.last_mail || operation.first_plate > operation.last_plate)
        return Result<std::monostate>::failure(invalid("items range config is invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_machine_moves(const InputValue::Table& parameter_table,
                                                         ItemsOperation& operation) {
    std::vector<const InputValue*> machine_rows;
    if (!input_array(field(parameter_table, "machineMoves"), machine_rows) ||
        machine_rows.size() != 100U)
        return Result<std::monostate>::failure(invalid("items machine moves are invalid"));
    for (std::size_t index = 0; index < machine_rows.size(); ++index) {
        ItemsMachineMove row{};
        if (machine_rows[index] == nullptr ||
            !exact_fields(*machine_rows[index], {"index", "move", "nativeId"}) ||
            !input_u32(field(machine_rows[index]->as_table(), "index"), row.index) ||
            row.index != index ||
            !input_string(field(machine_rows[index]->as_table(), "move"), row.move) ||
            row.move.empty() ||
            !input_u32(field(machine_rows[index]->as_table(), "nativeId"), row.native_id))
            return Result<std::monostate>::failure(invalid("items machine moves are invalid"));
        operation.machine_moves.push_back(std::move(row));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_held_bindings(const InputValue::Table& parameter_table,
                                                         ItemsOperation& operation) {
    std::vector<const InputValue*> binding_rows;
    if (!input_array(field(parameter_table, "heldBindings"), binding_rows) || binding_rows.empty())
        return Result<std::monostate>::failure(invalid("items held bindings are invalid"));
    for (const InputValue* row : binding_rows) {
        ItemsHeldBinding binding{};
        if (row == nullptr || !exact_fields(*row, {"itemKey", "class", "nativeId"}) ||
            !input_string(field(row->as_table(), "itemKey"), binding.item_key) ||
            binding.item_key.empty() ||
            !input_string(field(row->as_table(), "class"), binding.behavior) ||
            binding.behavior.empty() ||
            !input_u32(field(row->as_table(), "nativeId"), binding.native_id) ||
            (!operation.held_bindings.empty() &&
             operation.held_bindings.back().item_key >= binding.item_key))
            return Result<std::monostate>::failure(invalid("items held bindings are invalid"));
        operation.held_bindings.push_back(std::move(binding));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_moods(const InputValue::Table& parameter_table,
                                                 ItemsOperation& operation) {
    std::vector<const InputValue*> mood_rows;
    if (!input_array(field(parameter_table, "moodByKey"), mood_rows))
        return Result<std::monostate>::failure(invalid("items moods are invalid"));
    for (const InputValue* row : mood_rows) {
        ItemsMood mood{};
        if (row == nullptr || !exact_fields(*row, {"key", "mood"}) ||
            !input_string(field(row->as_table(), "key"), mood.key) || mood.key.empty() ||
            !input_i32(field(row->as_table(), "mood"), mood.mood) ||
            (!operation.moods.empty() && operation.moods.back().key >= mood.key))
            return Result<std::monostate>::failure(invalid("items moods are invalid"));
        operation.moods.push_back(std::move(mood));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_direct_use(const InputValue::Table& parameter_table,
                                                      ItemsOperation& operation) {
    const InputValue* direct_use = field(parameter_table, "directUse");
    if (direct_use == nullptr ||
        !exact_fields(*direct_use, {"repelKeys", "fluteKeys", "honeyKeys"}) ||
        !input_string_array(field(direct_use->as_table(), "repelKeys"),
                            operation.direct_use_repel_keys) ||
        !input_string_array(field(direct_use->as_table(), "honeyKeys"),
                            operation.direct_use_honey_keys) ||
        !std::is_sorted(operation.direct_use_repel_keys.begin(),
                        operation.direct_use_repel_keys.end()) ||
        !std::is_sorted(operation.direct_use_honey_keys.begin(),
                        operation.direct_use_honey_keys.end()))
        return Result<std::monostate>::failure(invalid("items direct-use config is invalid"));
    {
        std::vector<const InputValue*> flute_rows;
        if (!input_array(field(direct_use->as_table(), "fluteKeys"), flute_rows))
            return Result<std::monostate>::failure(invalid("items direct-use config is invalid"));
        for (const InputValue* row : flute_rows) {
            ItemsDirectFlute flute{};
            if (row == nullptr || !exact_fields(*row, {"key", "flute"}) ||
                !input_string(field(row->as_table(), "key"), flute.key) || flute.key.empty() ||
                !input_string(field(row->as_table(), "flute"), flute.flute) ||
                (flute.flute != "black" && flute.flute != "white") ||
                (!operation.direct_use_flutes.empty() &&
                 operation.direct_use_flutes.back().key >= flute.key))
                return Result<std::monostate>::failure(
                    invalid("items direct-use config is invalid"));
            operation.direct_use_flutes.push_back(std::move(flute));
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_pocket_specs(const InputValue::Table& parameter_table,
                                                        ItemsOperation& operation) {
    std::vector<const InputValue*> pocket_spec_rows;
    if (!input_array(field(parameter_table, "pocketSpecs"), pocket_spec_rows) ||
        pocket_spec_rows.size() != 8U)
        return Result<std::monostate>::failure(invalid("items pocket specs are invalid"));
    for (const InputValue* row : pocket_spec_rows) {
        ItemsPocketSpec spec{};
        if (row == nullptr ||
            !exact_fields(*row, {"key", "nativeId", "capacity", "maxQuantity", "ordering"}) ||
            !input_string(field(row->as_table(), "key"), spec.key) || spec.key.empty() ||
            !input_u32(field(row->as_table(), "nativeId"), spec.native_id) ||
            !input_u32(field(row->as_table(), "capacity"), spec.capacity) ||
            !input_u32(field(row->as_table(), "maxQuantity"), spec.max_quantity) ||
            !input_string(field(row->as_table(), "ordering"), spec.ordering) ||
            (spec.ordering != "manual" && spec.ordering != "native_id"))
            return Result<std::monostate>::failure(invalid("items pocket specs are invalid"));
        operation.pocket_specs.push_back(std::move(spec));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_data_members(const InputValue::Table& parameter_table,
                                                        ItemsOperation& operation) {
    std::vector<const InputValue*> member_rows;
    if (!input_array(field(parameter_table, "dataMembers"), member_rows) ||
        member_rows.size() != 537U)
        return Result<std::monostate>::failure(invalid("items data members are invalid"));
    for (std::size_t index = 0; index < member_rows.size(); ++index) {
        ItemsDataMember row{};
        if (member_rows[index] == nullptr ||
            !exact_fields(*member_rows[index], {"nativeId", "member"}) ||
            !input_u32(field(member_rows[index]->as_table(), "nativeId"), row.native_id) ||
            row.native_id != index ||
            !input_u32(field(member_rows[index]->as_table(), "member"), row.member))
            return Result<std::monostate>::failure(invalid("items data members are invalid"));
        operation.data_members.push_back(row);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_layout_records(const InputValue::Table& parameter_table,
                                                          ItemsOperation& operation) {
    if (!read_items_u32_record(parameter_table, "restoreSentinels",
                               {{"hpAll", &operation.hp_restore_all},
                                {"hpHalf", &operation.hp_restore_half},
                                {"hpQuarter", &operation.hp_restore_quarter},
                                {"ppAll", &operation.pp_restore_all}}) ||
        !read_items_u32_record(parameter_table, "bitfield",
                               {{"offset", &operation.bitfield_offset},
                                {"preventTossBit", &operation.prevent_toss_bit},
                                {"selectableBit", &operation.selectable_bit},
                                {"fieldPocketShift", &operation.field_pocket_shift},
                                {"fieldPocketMask", &operation.field_pocket_mask},
                                {"battlePocketShift", &operation.battle_pocket_shift},
                                {"battlePocketMask", &operation.battle_pocket_mask}}) ||
        !read_items_u32_record(parameter_table, "layout",
                               {{"size", &operation.item_data_size},
                                {"holdEffectOffset", &operation.hold_effect_offset},
                                {"fieldUseFuncOffset", &operation.field_use_func_offset},
                                {"battleUseFuncOffset", &operation.battle_use_func_offset},
                                {"partyUseOffset", &operation.party_use_offset},
                                {"partyParamOffset", &operation.party_param_offset}}) ||
        operation.prevent_toss_bit > 15U || operation.selectable_bit > 15U ||
        operation.field_pocket_shift > 15U || operation.field_pocket_mask == 0xffffffffU ||
        operation.battle_pocket_shift > 15U || operation.battle_pocket_mask == 0xffffffffU ||
        operation.item_data_size == 0U || operation.item_data_size > 1024U)
        return Result<std::monostate>::failure(invalid("items layout config is invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_glyphs(const InputValue* charmap,
                                                  ItemsOperation& operation) {
    std::vector<const InputValue*> glyph_rows;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_rows) || glyph_rows.empty())
        return Result<std::monostate>::failure(invalid("items charmap glyphs are invalid"));
    for (const InputValue* value : glyph_rows) {
        std::uint32_t code = 0;
        ItemsGlyph glyph{};
        if (value == nullptr || !exact_fields(*value, {"code", "text"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "text"), glyph.text) || glyph.text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(invalid("items charmap glyph is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        operation.glyphs.push_back(std::move(glyph));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_items_text_controls(const InputValue* charmap,
                                                         ItemsOperation& operation) {
    std::vector<const InputValue*> control_rows;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_rows) ||
        control_rows.empty())
        return Result<std::monostate>::failure(invalid("items charmap controls are invalid"));
    for (const InputValue* value : control_rows) {
        std::uint32_t code = 0;
        ItemsTextControl control{};
        if (value == nullptr || !exact_fields(*value, {"code", "name"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "name"), control.name) || control.name.empty() ||
            (!operation.text_controls.empty() && operation.text_controls.back().code >= code))
            return Result<std::monostate>::failure(invalid("items charmap control is invalid"));
        control.code = static_cast<std::uint16_t>(code);
        operation.text_controls.push_back(std::move(control));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokemon_care_layout(const InputValue::Table& parameter_table,
                                                         PokemonCareOperation& operation) {
    if (!read_items_u32_record(parameter_table, "eggSpecies",
                               {{"entrySize", &operation.egg_entry_size},
                                {"firstSpecies", &operation.egg_first_species},
                                {"lastSpecies", &operation.egg_last_species}}) ||
        !read_items_u32_record(parameter_table, "eggMoves",
                               {{"memberId", &operation.egg_moves_member},
                                {"headerBase", &operation.egg_header_base},
                                {"scanLimit", &operation.egg_scan_limit},
                                {"maxMoves", &operation.egg_max_moves}}) ||
        !read_items_u32_record(
            parameter_table, "tradeTable",
            {{"count", &operation.trade_count}, {"entrySize", &operation.trade_entry_size}}) ||
        !read_items_u32_record(parameter_table, "tradeMessages",
                               {{"memberId", &operation.trade_messages_member},
                                {"otNameOffset", &operation.trade_ot_name_offset}}) ||
        !read_items_u32_record(parameter_table, "tutorLearnsets",
                               {{"entrySize", &operation.tutor_entry_size},
                                {"speciesCount", &operation.tutor_species_count},
                                {"firstSpecies", &operation.tutor_first_species},
                                {"lastSpecies", &operation.tutor_last_species},
                                {"eggSpecies", &operation.tutor_egg_species},
                                {"badEggSpecies", &operation.tutor_bad_egg_species},
                                {"lastFormSpecies", &operation.tutor_last_form_species}}) ||
        operation.egg_entry_size == 0U || operation.egg_entry_size > 16U ||
        operation.egg_first_species == 0U ||
        operation.egg_first_species > operation.egg_last_species ||
        operation.egg_scan_limit == 0U || operation.egg_max_moves == 0U ||
        operation.egg_max_moves > 64U || operation.trade_count == 0U ||
        operation.trade_count > 64U || operation.trade_entry_size < 84U ||
        operation.tutor_entry_size == 0U || operation.tutor_species_count < 3U ||
        operation.tutor_first_species == 0U ||
        operation.tutor_first_species > operation.tutor_last_species ||
        operation.tutor_bad_egg_species <= operation.tutor_egg_species ||
        operation.tutor_last_form_species < operation.tutor_last_species)
        return Result<std::monostate>::failure(invalid("pokemon-care source layout is invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_pokemon_care_tutor_moves(const InputValue::Table& parameter_table,
                                PokemonCareOperation& operation) {
    const InputValue* tutor_moves = field(parameter_table, "tutorMoves");
    std::vector<const InputValue*> tutor_rows;
    if (tutor_moves == nullptr || !input_array(tutor_moves, tutor_rows) || tutor_rows.empty())
        return Result<std::monostate>::failure(invalid("pokemon-care tutor moves are invalid"));
    for (const InputValue* row : tutor_rows) {
        CareTutorMove move{};
        if (row == nullptr || !exact_fields(*row, {"move", "cost", "npc"}) ||
            !input_string(field(row->as_table(), "move"), move.move) || move.move.empty() ||
            !input_u32(field(row->as_table(), "cost"), move.cost) ||
            !input_string(field(row->as_table(), "npc"), move.npc) || move.npc.empty())
            return Result<std::monostate>::failure(invalid("pokemon-care tutor move is invalid"));
        operation.tutor_moves.push_back(std::move(move));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_pokemon_care_languages(const InputValue::Table& parameter_table,
                              PokemonCareOperation& operation) {
    const InputValue* languages = field(parameter_table, "tradeLanguages");
    std::vector<const InputValue*> language_rows;
    if (languages == nullptr || !input_array(languages, language_rows) || language_rows.empty())
        return Result<std::monostate>::failure(invalid("pokemon-care trade languages are invalid"));
    for (const InputValue* row : language_rows) {
        CareTradeLanguage language{};
        if (row == nullptr || !exact_fields(*row, {"id", "name"}) ||
            !input_u32(field(row->as_table(), "id"), language.id) ||
            !input_string(field(row->as_table(), "name"), language.name) || language.name.empty() ||
            (!operation.trade_languages.empty() &&
             operation.trade_languages.back().id >= language.id))
            return Result<std::monostate>::failure(
                invalid("pokemon-care trade language is invalid"));
        operation.trade_languages.push_back(std::move(language));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokemon_care_incense(const InputValue::Table& parameter_table,
                                                          PokemonCareOperation& operation) {
    const InputValue* incense = field(parameter_table, "incenseRows");
    std::vector<const InputValue*> incense_rows;
    if (incense == nullptr || !input_array(incense, incense_rows) || incense_rows.empty())
        return Result<std::monostate>::failure(invalid("pokemon-care incense rows are invalid"));
    for (const InputValue* row : incense_rows) {
        CareIncenseRow incense_row{};
        if (row == nullptr || !exact_fields(*row, {"baby", "item", "parent"}) ||
            !input_string(field(row->as_table(), "baby"), incense_row.baby) ||
            incense_row.baby.empty() ||
            !input_string(field(row->as_table(), "item"), incense_row.item) ||
            incense_row.item.empty() ||
            !input_string(field(row->as_table(), "parent"), incense_row.parent) ||
            incense_row.parent.empty())
            return Result<std::monostate>::failure(invalid("pokemon-care incense row is invalid"));
        operation.incense_rows.push_back(std::move(incense_row));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_pokemon_care_form_members(const InputValue::Table& parameter_table,
                                 PokemonCareOperation& operation) {
    const InputValue* forms = field(parameter_table, "formMembers");
    std::vector<const InputValue*> form_rows;
    if (forms == nullptr || !input_array(forms, form_rows) || form_rows.empty())
        return Result<std::monostate>::failure(invalid("pokemon-care form members are invalid"));
    for (const InputValue* row : form_rows) {
        CareFormMember member{};
        if (row == nullptr || !exact_fields(*row, {"speciesId", "form", "member"}) ||
            !input_u32(field(row->as_table(), "speciesId"), member.species_id) ||
            !input_u32(field(row->as_table(), "form"), member.form) ||
            !input_u32(field(row->as_table(), "member"), member.member) ||
            (!operation.form_members.empty() &&
             (operation.form_members.back().species_id > member.species_id ||
              (operation.form_members.back().species_id == member.species_id &&
               operation.form_members.back().form >= member.form))))
            return Result<std::monostate>::failure(invalid("pokemon-care form member is invalid"));
        operation.form_members.push_back(member);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokemon_care_glyphs(const InputValue* charmap,
                                                         PokemonCareOperation& operation) {
    std::vector<const InputValue*> glyph_rows;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_rows) || glyph_rows.empty())
        return Result<std::monostate>::failure(invalid("pokemon-care charmap glyphs are invalid"));
    for (const InputValue* value : glyph_rows) {
        std::uint32_t code = 0;
        ItemsGlyph glyph{};
        if (value == nullptr || !exact_fields(*value, {"code", "text"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "text"), glyph.text) || glyph.text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("pokemon-care charmap glyph is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        operation.glyphs.push_back(std::move(glyph));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_pokemon_care_text_controls(const InputValue* charmap,
                                                                PokemonCareOperation& operation) {
    std::vector<const InputValue*> control_rows;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_rows) ||
        control_rows.empty())
        return Result<std::monostate>::failure(
            invalid("pokemon-care charmap controls are invalid"));
    for (const InputValue* value : control_rows) {
        std::uint32_t code = 0;
        ItemsTextControl control{};
        if (value == nullptr || !exact_fields(*value, {"code", "name"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "name"), control.name) || control.name.empty() ||
            (!operation.text_controls.empty() && operation.text_controls.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("pokemon-care charmap control is invalid"));
        control.code = static_cast<std::uint16_t>(code);
        operation.text_controls.push_back(std::move(control));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> validate_pokemon_care_references(PokemonCareOperation& operation) {
    {
        const auto key_set = [](const std::vector<MonCatalogKey>& keys) {
            std::set<std::string> names;
            for (const MonCatalogKey& key : keys)
                names.insert(key.key);
            return names;
        };
        const std::set<std::string> species_names = key_set(operation.species_keys);
        const std::set<std::string> move_names = key_set(operation.move_keys);
        const std::set<std::string> item_names = key_set(operation.item_keys);
        const std::set<std::string> npc_names(operation.tutor_npc_names.begin(),
                                              operation.tutor_npc_names.end());
        for (const CareIncenseRow& row : operation.incense_rows)
            if (!species_names.contains(row.baby) || !species_names.contains(row.parent) ||
                !item_names.contains(row.item))
                return Result<std::monostate>::failure(
                    invalid("pokemon-care incense row names an unknown identity"));
        for (const CareTutorMove& row : operation.tutor_moves)
            if (!move_names.contains(row.move) || !npc_names.contains(row.npc))
                return Result<std::monostate>::failure(
                    invalid("pokemon-care tutor move names an unknown move or tutor"));
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_items(const InputValue& sources, const InputValue& parameters,
                               const InputValue& outputs) {
    bool has_icons = false;
    if (!items_profile_valid(sources, parameters, outputs, has_icons))
        return Result<Operation>::failure(invalid("items profile is invalid"));

    ItemsOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "itemData"), operation.item_data) ||
        !input_archive_source(field(sources.as_table(), "messages"), operation.messages))
        return Result<Operation>::failure(invalid("items sources are invalid"));
    if (has_icons) {
        ItemsArchiveSource icon_source{};
        if (!input_archive_source(field(sources.as_table(), "itemIcons"), icon_source))
            return Result<Operation>::failure(invalid("items icon source is invalid"));
        operation.item_icons = std::move(icon_source);
        if (auto step = decode_items_icon_graphics(parameters, operation); !step)
            return Result<Operation>::failure(step.error());
    }

    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(parameter_table, "language"), operation.language) ||
        operation.language.empty() ||
        !input_string(field(parameter_table, "provenanceRepo"), operation.provenance_repo) ||
        operation.provenance_repo.empty())
        return Result<Operation>::failure(invalid("items version is invalid"));
    if (!read_items_keys(parameter_table, "itemKeys", operation.item_keys, true) ||
        !read_items_keys(parameter_table, "typeKeys", operation.type_keys, true) ||
        operation.item_keys.size() != 537U || operation.item_keys.front().native_id != 0U ||
        operation.item_keys.back().native_id != 536U)
        return Result<Operation>::failure(invalid("items key config is invalid"));
    if (auto step = decode_items_message_config(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_pocket_keys(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_ranges(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!input_u32(field(parameter_table, "fullRestoreId"), operation.full_restore_id) ||
        !input_u32(field(parameter_table, "griseousOrbId"), operation.griseous_orb_id))
        return Result<Operation>::failure(invalid("items identity config is invalid"));
    if (auto step = decode_items_machine_moves(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!input_u32_array(field(parameter_table, "ballIds"), operation.ball_ids) ||
        operation.ball_ids.empty() ||
        !std::is_sorted(operation.ball_ids.begin(), operation.ball_ids.end()) ||
        std::adjacent_find(operation.ball_ids.begin(), operation.ball_ids.end()) !=
            operation.ball_ids.end())
        return Result<Operation>::failure(invalid("items ball identities are invalid"));
    if (!input_u32_array(field(parameter_table, "johtoBallIds"), operation.johto_ball_ids) ||
        !std::is_sorted(operation.johto_ball_ids.begin(), operation.johto_ball_ids.end()) ||
        std::adjacent_find(operation.johto_ball_ids.begin(), operation.johto_ball_ids.end()) !=
            operation.johto_ball_ids.end())
        return Result<Operation>::failure(invalid("items johto ball identities are invalid"));
    if (auto step = decode_items_held_bindings(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_moods(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_direct_use(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!input_string_array(field(parameter_table, "iconRepresentatives"),
                            operation.icon_representatives) ||
        operation.icon_representatives.empty() ||
        std::adjacent_find(operation.icon_representatives.begin(),
                           operation.icon_representatives.end()) !=
            operation.icon_representatives.end())
        return Result<Operation>::failure(invalid("items icon representatives are invalid"));
    if (!input_string_array(field(parameter_table, "formChangeKeys"), operation.form_change_keys))
        return Result<Operation>::failure(invalid("items form-change keys are invalid"));
    if (auto step = decode_items_pocket_specs(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_data_members(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_layout_records(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    const InputValue* charmap = field(parameter_table, "charmap");
    if (charmap == nullptr || !exact_fields(*charmap, {"version", "glyphs", "controlNames"}) ||
        !input_string(field(charmap->as_table(), "version"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<Operation>::failure(invalid("items charmap is invalid"));
    if (auto step = decode_items_glyphs(charmap, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_items_text_controls(charmap, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_items_file_output(outputs, "catalog", "data/generated/item/catalog.lua",
                                operation.catalog) ||
        !read_items_file_output(outputs, "provenance", "data/generated/item/provenance.lua",
                                operation.provenance))
        return Result<Operation>::failure(invalid("items outputs are invalid"));
    if (operation.item_icons.has_value() &&
        (!read_items_file_output(outputs, "index", "data/generated/item/index.lua",
                                 operation.index) ||
         !read_items_file_output(outputs, "iconManifest", "data/generated/item/icons.lua",
                                 operation.icon_manifest) ||
         !read_items_file_output(outputs, "icons", "assets/generated/item/icons.g4im",
                                 operation.icons) ||
         !read_items_file_output(outputs, "marker", "data/generated/item/complete",
                                 operation.marker)))
        return Result<Operation>::failure(invalid("items icon outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_pokemon_care(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    constexpr std::array<std::string_view, 5> source_names{"eggSpecies", "eggMoves", "trades",
                                                           "messages", "tutorLearnsets"};
    constexpr std::array<std::string_view, 14> parameter_names{
        "eggSpecies",    "eggMoves",       "tradeTable",     "tradeMessages", "tutorMoves",
        "tutorNpcNames", "tutorLearnsets", "tradeLanguages", "incenseRows",   "speciesKeys",
        "moveKeys",      "itemKeys",       "formMembers",    "charmap"};
    if (!exact_fields(sources, source_names) || !exact_fields(parameters, parameter_names) ||
        !exact_fields(outputs, {"catalog"}))
        return Result<Operation>::failure(invalid("pokemon-care profile is invalid"));
    PokemonCareOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "eggSpecies"), operation.egg_species) ||
        !input_archive_source(field(sources.as_table(), "eggMoves"), operation.egg_moves) ||
        !input_archive_source(field(sources.as_table(), "trades"), operation.trades) ||
        !input_archive_source(field(sources.as_table(), "messages"), operation.messages) ||
        !input_archive_source(field(sources.as_table(), "tutorLearnsets"),
                              operation.tutor_learnsets))
        return Result<Operation>::failure(invalid("pokemon-care sources are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (auto step = decode_pokemon_care_layout(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_pokemon_care_tutor_moves(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!input_string_array(field(parameter_table, "tutorNpcNames"), operation.tutor_npc_names) ||
        operation.tutor_npc_names.empty() ||
        std::set<std::string>(operation.tutor_npc_names.begin(), operation.tutor_npc_names.end())
                .size() != operation.tutor_npc_names.size())
        return Result<Operation>::failure(invalid("pokemon-care tutor names are invalid"));
    if (auto step = decode_pokemon_care_languages(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_pokemon_care_incense(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_care_keys(parameter_table, "speciesKeys", operation.species_keys) ||
        !read_care_keys(parameter_table, "moveKeys", operation.move_keys) ||
        !read_care_keys(parameter_table, "itemKeys", operation.item_keys))
        return Result<Operation>::failure(invalid("pokemon-care key config is invalid"));
    if (auto step = decode_pokemon_care_form_members(parameter_table, operation); !step)
        return Result<Operation>::failure(step.error());

    const InputValue* charmap = field(parameter_table, "charmap");
    if (charmap == nullptr || !exact_fields(*charmap, {"version", "glyphs", "controlNames"}) ||
        !input_string(field(charmap->as_table(), "version"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<Operation>::failure(invalid("pokemon-care charmap is invalid"));
    if (auto step = decode_pokemon_care_glyphs(charmap, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_pokemon_care_text_controls(charmap, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = validate_pokemon_care_references(operation); !step)
        return Result<Operation>::failure(step.error());

    const InputValue* catalog_binding = field(outputs.as_table(), "catalog");
    std::string kind;
    if (catalog_binding == nullptr || !exact_fields(*catalog_binding, {"kind", "path"}) ||
        !input_string(field(catalog_binding->as_table(), "kind"), kind) || kind != "file" ||
        !input_string(field(catalog_binding->as_table(), "path"), operation.catalog.path) ||
        operation.catalog.path != "data/generated/pokemon-care/catalog.lua")
        return Result<Operation>::failure(invalid("pokemon-care outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_pokemon_care_result(const PokemonCareOperation&,
                                                    const OperationResult& result) {
    const auto* care_result = std::get_if<PokemonCareCatalogResult>(&result);
    bool valid = care_result != nullptr;
    if (valid) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&care_result->catalog.value);
        valid = table != nullptr && *table != nullptr && !(*table)->entries.empty();
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("pokemon-care catalog result is invalid"));
    return Result<std::monostate>::success();
}

namespace {

// ROM archive sources resolve member-by-member as views into the verified
// cartridge bytes; literal byte sources (not present in the verified
// source) keep their parsed copies as the owning storage.
struct ArchiveMemberViews final {
    std::vector<std::vector<std::byte>> owned;
    std::vector<std::span<const std::byte>> views;
};

Result<ArchiveMemberViews> archive_member_views(OperationExecutionContext& context,
                                                const ItemsArchiveSource& source) {
    ArchiveMemberViews out;
    if (source.literal) {
        auto parsed = parse_narc_members(source.bytes->bytes());
        if (!parsed)
            return Result<ArchiveMemberViews>::failure(parsed.error());
        out.owned = std::move(parsed).value();
        out.views.reserve(out.owned.size());
        for (const std::vector<std::byte>& member : out.owned)
            out.views.push_back(std::span<const std::byte>(member.data(), member.size()));
        return Result<ArchiveMemberViews>::success(std::move(out));
    }
    auto directory = rom::inspect_narc(context.source_owner, source.path);
    if (!directory)
        return Result<ArchiveMemberViews>::failure(directory.error());
    out.views.reserve(directory.value()->members.size());
    for (std::uint32_t member_id = 0; member_id < directory.value()->members.size(); ++member_id) {
        auto view = narc_member_view(context.source_owner, source.path, member_id);
        if (!view)
            return Result<ArchiveMemberViews>::failure(view.error());
        out.views.push_back(view.value());
    }
    return Result<ArchiveMemberViews>::success(std::move(out));
}

} // namespace

Result<PreparedArtifact> execute_items(const ItemsOperation& items_operation,
                                       OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("items catalog requires a verified ROM"));
    auto item_data_members = archive_member_views(context, items_operation.item_data);
    auto message_members = archive_member_views(context, items_operation.messages);
    if (!item_data_members || !message_members)
        return Result<PreparedArtifact>::failure(!item_data_members ? item_data_members.error()
                                                                    : message_members.error());
    items::ItemMemberLists members{
        std::span<const std::span<const std::byte>>(item_data_members.value().views.data(),
                                                    item_data_members.value().views.size()),
        std::span<const std::span<const std::byte>>(message_members.value().views.data(),
                                                    message_members.value().views.size())};
    auto catalog = items::assemble_catalog(items_operation, members);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    auto provenance = items::assemble_provenance(items_operation, context.source_owner->sha1());
    if (!provenance)
        return Result<PreparedArtifact>::failure(provenance.error());
    auto catalog_bytes = codec::encode_lua_data(catalog.value());
    auto provenance_bytes = codec::encode_lua_data(provenance.value());
    if (!catalog_bytes || !provenance_bytes)
        return Result<PreparedArtifact>::failure(!catalog_bytes ? catalog_bytes.error()
                                                                : provenance_bytes.error());
    std::vector<std::pair<std::string, std::string>> named_outputs;
    named_outputs.emplace_back(items_operation.catalog.path, catalog_bytes.value());
    named_outputs.emplace_back(items_operation.provenance.path, provenance_bytes.value());
    if (items_operation.item_icons) {
        auto icon_members = archive_member_views(context, *items_operation.item_icons);
        if (!icon_members)
            return Result<PreparedArtifact>::failure(icon_members.error());
        auto icons = items::assemble_icons(
            items_operation,
            std::span<const std::span<const std::byte>>(icon_members.value().views.data(),
                                                        icon_members.value().views.size()));
        if (!icons)
            return Result<PreparedArtifact>::failure(icons.error());
        auto manifest_bytes = codec::encode_lua_data(icons.value().manifest);
        auto g4im_bytes = raster::encode_g4im(icons.value().image);
        if (!manifest_bytes || !g4im_bytes)
            return Result<PreparedArtifact>::failure(!manifest_bytes ? manifest_bytes.error()
                                                                     : g4im_bytes.error());
        const std::string catalog_hash =
            codec::sha1_hex(std::as_bytes(std::span(catalog_bytes.value())));
        const std::string icon_hash =
            codec::sha1_hex(std::as_bytes(std::span(icons.value().image.pixels)));
        const std::string manifest_hash =
            codec::sha1_hex(std::as_bytes(std::span(manifest_bytes.value())));
        auto dependency_bytes = codec::encode_lua_data(
            literal_record({{"catalog", literal_string(catalog_hash)},
                            {"icons", literal_string(icon_hash)},
                            {"iconManifest", literal_string(manifest_hash)}}));
        if (!dependency_bytes)
            return Result<PreparedArtifact>::failure(dependency_bytes.error());
        const std::string dependency_hash =
            codec::sha1_hex(std::as_bytes(std::span(dependency_bytes.value())));
        const std::string marker = std::string(schema_ids::item_cache_format) + ":" +
                                   std::string(context.source_owner->sha1()) + ":" +
                                   dependency_hash;
        auto index_bytes = codec::encode_lua_data(literal_record(
            {{"schema", literal_string(std::string(schema_ids::item_index_schema))},
             {"version", literal_record({{"id", literal_string(items_operation.version_id)},
                                         {"language", literal_string(items_operation.language)}})},
             {"catalogHash", literal_string(catalog_hash)},
             {"iconHash", literal_string(icon_hash)},
             {"catalog", literal_string(items_operation.catalog.path)},
             {"icons", literal_string(items_operation.icons.path)},
             {"iconManifest", literal_string(items_operation.icon_manifest.path)}}));
        if (!index_bytes)
            return Result<PreparedArtifact>::failure(index_bytes.error());
        named_outputs.emplace_back(items_operation.index.path, std::move(index_bytes).value());
        named_outputs.emplace_back(items_operation.icon_manifest.path, manifest_bytes.value());
        named_outputs.emplace_back(items_operation.icons.path, std::move(g4im_bytes).value());
        named_outputs.emplace_back(items_operation.marker.path, marker);
    }
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    for (auto& [path, bytes] : named_outputs) {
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

Result<PreparedArtifact> execute_pokemon_care(const PokemonCareOperation& care_operation,
                                              OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("pokemon-care catalog requires a verified ROM"));
    const auto resolve_archive =
        [&context](const ItemsArchiveSource& source) -> Result<storage::ImmutableBuffer> {
        if (source.literal)
            return Result<storage::ImmutableBuffer>::success(source.bytes);
        auto buffer = rom::read_file(context.source_owner, source.path, context.accounting);
        if (!buffer)
            return Result<storage::ImmutableBuffer>::failure(buffer.error());
        return buffer;
    };
    auto egg_species_buffer = resolve_archive(care_operation.egg_species);
    auto tutor_buffer = resolve_archive(care_operation.tutor_learnsets);
    if (!egg_species_buffer)
        return Result<PreparedArtifact>::failure(egg_species_buffer.error());
    if (!tutor_buffer)
        return Result<PreparedArtifact>::failure(tutor_buffer.error());
    auto egg_moves_members = archive_member_views(context, care_operation.egg_moves);
    auto trade_members = archive_member_views(context, care_operation.trades);
    auto message_members = archive_member_views(context, care_operation.messages);
    if (!egg_moves_members)
        return Result<PreparedArtifact>::failure(egg_moves_members.error());
    if (!trade_members)
        return Result<PreparedArtifact>::failure(trade_members.error());
    if (!message_members)
        return Result<PreparedArtifact>::failure(message_members.error());
    care::CareMemberLists members{
        egg_species_buffer.value()->bytes(),
        std::span<const std::span<const std::byte>>(egg_moves_members.value().views.data(),
                                                    egg_moves_members.value().views.size()),
        std::span<const std::span<const std::byte>>(trade_members.value().views.data(),
                                                    trade_members.value().views.size()),
        std::span<const std::span<const std::byte>>(message_members.value().views.data(),
                                                    message_members.value().views.size()),
        tutor_buffer.value()->bytes()};
    auto catalog = care::assemble_catalog(care_operation, members);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    auto catalog_bytes = codec::encode_lua_data(catalog.value());
    if (!catalog_bytes)
        return Result<PreparedArtifact>::failure(catalog_bytes.error());
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    auto buffer = make_buffer(catalog_bytes.value(), context.accounting);
    if (!buffer)
        return Result<PreparedArtifact>::failure(buffer.error());
    auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
    if (!blob)
        return Result<PreparedArtifact>::failure(blob.error());
    output_paths.push_back(care_operation.catalog.path);
    outputs.push_back(PreparedOutput{care_operation.catalog.path, std::move(blob).value()});
    OperationResult result{PokemonCareCatalogResult{std::move(catalog.value())}};
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

} // namespace portemon::runtime::producer::operation_detail
