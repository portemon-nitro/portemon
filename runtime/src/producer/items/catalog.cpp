// Checked item catalog normalization for the closed hgss.items operation.
#include "runtime/src/producer/items/catalog.hpp"

#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <optional>
#include <set>

namespace portemon::runtime::producer::items {
namespace {

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

using FieldList = std::vector<std::pair<std::string, LiteralValue>>;

// Shared literal builders from operation_support.
using operation_detail::literal_array;
using operation_detail::literal_boolean;
using operation_detail::literal_number;
using operation_detail::literal_record;
using operation_detail::literal_string;

struct DecodedParty final {
    bool slp_heal = false;
    bool psn_heal = false;
    bool brn_heal = false;
    bool frz_heal = false;
    bool prz_heal = false;
    bool cfs_heal = false;
    bool inf_heal = false;
    bool guard_spec = false;
    bool revive = false;
    bool revive_all = false;
    bool level_up = false;
    bool evolve = false;
    std::uint32_t atk_stages = 0;
    std::uint32_t def_stages = 0;
    std::uint32_t spatk_stages = 0;
    std::uint32_t spdef_stages = 0;
    std::uint32_t speed_stages = 0;
    std::uint32_t accuracy_stages = 0;
    std::uint32_t critical_stages = 0;
    bool pp_up = false;
    bool pp_max = false;
    bool pp_restore = false;
    bool pp_restore_all = false;
    bool hp_restore = false;
    bool hp_ev_up = false;
    bool atk_ev_up = false;
    bool def_ev_up = false;
    bool speed_ev_up = false;
    bool spatk_ev_up = false;
    bool spdef_ev_up = false;
    bool friendship_lo = false;
    bool friendship_med = false;
    bool friendship_hi = false;
    std::int32_t hp_ev_delta = 0;
    std::int32_t atk_ev_delta = 0;
    std::int32_t def_ev_delta = 0;
    std::int32_t speed_ev_delta = 0;
    std::int32_t spatk_ev_delta = 0;
    std::int32_t spdef_ev_delta = 0;
    std::uint32_t hp_restore_param = 0;
    std::uint32_t pp_restore_param = 0;
    std::int32_t friendship_lo_param = 0;
    std::int32_t friendship_med_param = 0;
    std::int32_t friendship_hi_param = 0;
};

struct DecodedRow final {
    std::uint32_t price = 0;
    std::uint32_t hold_effect = 0;
    std::uint32_t hold_param = 0;
    std::uint32_t fling_effect = 0;
    std::uint32_t fling_power = 0;
    std::uint32_t natural_gift_power = 0;
    std::uint32_t natural_gift_type = 0;
    bool prevent_toss = false;
    bool selectable = false;
    std::uint32_t field_pocket = 0;
    std::uint32_t battle_pocket = 0;
    std::uint32_t battle_use_func = 0;
    std::uint32_t field_use_func = 0;
    bool party_use = false;
    DecodedParty party{};
};

std::int32_t to_signed(std::uint32_t byte) {
    return byte >= 128U ? static_cast<std::int32_t>(byte) - 256 : static_cast<std::int32_t>(byte);
}

Result<DecodedRow> decode_row(std::span<const std::byte> member, const ItemsOperation& operation) {
    if (member.size() != operation.item_data_size)
        return Result<DecodedRow>::failure(invalid("item_data member has an unexpected size"));
    const codec::Reader reader(member);
    const auto byte_at = [&reader](std::size_t offset) -> Result<std::uint32_t> {
        const auto byte = reader.u8(offset);
        if (!byte)
            return Result<std::uint32_t>::failure(byte.error());
        return Result<std::uint32_t>::success(byte.value());
    };
    DecodedRow row{};
    const auto price = reader.u16le(0U);
    if (!price)
        return Result<DecodedRow>::failure(price.error());
    row.price = price.value();
    const auto hold = byte_at(operation.hold_effect_offset);
    const auto hold_param = byte_at(operation.hold_effect_offset + 1U);
    const auto fling_effect = byte_at(5U);
    const auto fling_power = byte_at(6U);
    const auto natural_gift_power = byte_at(7U);
    const auto word = reader.u16le(operation.bitfield_offset);
    const auto battle_use_func = byte_at(operation.battle_use_func_offset);
    const auto field_use_func = byte_at(operation.field_use_func_offset);
    const auto party_use = byte_at(operation.party_use_offset);
    if (!hold)
        return Result<DecodedRow>::failure(hold.error());
    if (!hold_param)
        return Result<DecodedRow>::failure(hold_param.error());
    if (!fling_effect)
        return Result<DecodedRow>::failure(fling_effect.error());
    if (!fling_power)
        return Result<DecodedRow>::failure(fling_power.error());
    if (!natural_gift_power)
        return Result<DecodedRow>::failure(natural_gift_power.error());
    if (!word)
        return Result<DecodedRow>::failure(word.error());
    if (!battle_use_func)
        return Result<DecodedRow>::failure(battle_use_func.error());
    if (!field_use_func)
        return Result<DecodedRow>::failure(field_use_func.error());
    if (!party_use)
        return Result<DecodedRow>::failure(party_use.error());
    row.hold_effect = hold.value();
    row.hold_param = hold_param.value();
    row.fling_effect = fling_effect.value();
    row.fling_power = fling_power.value();
    row.natural_gift_power = natural_gift_power.value();
    const std::uint32_t bits = word.value();
    row.natural_gift_type = bits % 32U;
    row.prevent_toss = ((bits >> operation.prevent_toss_bit) & 1U) == 1U;
    row.selectable = ((bits >> operation.selectable_bit) & 1U) == 1U;
    row.field_pocket =
        static_cast<std::uint32_t>((bits >> operation.field_pocket_shift) %
                                   (static_cast<std::uint64_t>(operation.field_pocket_mask) + 1U));
    row.battle_pocket =
        static_cast<std::uint32_t>((bits >> operation.battle_pocket_shift) %
                                   (static_cast<std::uint64_t>(operation.battle_pocket_mask) + 1U));
    row.battle_use_func = battle_use_func.value();
    row.field_use_func = field_use_func.value();
    row.party_use = party_use.value() == 1U;
    DecodedParty party{};
    const auto flag = [&byte_at, &operation](std::uint32_t index) -> Result<std::uint32_t> {
        return byte_at(operation.party_param_offset + index);
    };
    std::array<std::uint32_t, 7> flags{};
    for (std::uint32_t index = 0; index < 7U; ++index) {
        const auto value = flag(index);
        if (!value)
            return Result<DecodedRow>::failure(invalid("item party parameters are truncated"));
        flags[index] = value.value();
    }
    const auto has = [&flags](std::uint32_t index, std::uint32_t bit) {
        return ((flags[index] >> bit) & 1U) == 1U;
    };
    party.slp_heal = has(0U, 0U);
    party.psn_heal = has(0U, 1U);
    party.brn_heal = has(0U, 2U);
    party.frz_heal = has(0U, 3U);
    party.prz_heal = has(0U, 4U);
    party.cfs_heal = has(0U, 5U);
    party.inf_heal = has(0U, 6U);
    party.guard_spec = has(0U, 7U);
    party.revive = has(1U, 0U);
    party.revive_all = has(1U, 1U);
    party.level_up = has(1U, 2U);
    party.evolve = has(1U, 3U);
    party.atk_stages = (flags[1] >> 4U) & 15U;
    party.def_stages = flags[2] & 15U;
    party.spatk_stages = (flags[2] >> 4U) & 15U;
    party.spdef_stages = flags[3] & 15U;
    party.speed_stages = (flags[3] >> 4U) & 15U;
    party.accuracy_stages = flags[4] & 15U;
    party.critical_stages = (flags[4] >> 4U) & 3U;
    party.pp_up = has(4U, 6U);
    party.pp_max = has(4U, 7U);
    party.pp_restore = has(5U, 0U);
    party.pp_restore_all = has(5U, 1U);
    party.hp_restore = has(5U, 2U);
    party.hp_ev_up = has(5U, 3U);
    party.atk_ev_up = has(5U, 4U);
    party.def_ev_up = has(5U, 5U);
    party.speed_ev_up = has(5U, 6U);
    party.spatk_ev_up = has(5U, 7U);
    party.spdef_ev_up = has(6U, 0U);
    party.friendship_lo = has(6U, 1U);
    party.friendship_med = has(6U, 2U);
    party.friendship_hi = has(6U, 3U);
    std::array<std::int32_t*, 6> deltas{&party.hp_ev_delta,    &party.atk_ev_delta,
                                        &party.def_ev_delta,   &party.speed_ev_delta,
                                        &party.spatk_ev_delta, &party.spdef_ev_delta};
    for (std::uint32_t index = 0; index < 6U; ++index) {
        const auto delta = flag(7U + index);
        if (!delta)
            return Result<DecodedRow>::failure(invalid("item effort deltas are truncated"));
        *deltas[index] = to_signed(delta.value());
    }
    const auto hp_param = flag(13U);
    const auto pp_param = flag(14U);
    const auto lo_param = flag(15U);
    const auto med_param = flag(16U);
    const auto hi_param = flag(17U);
    if (!hp_param || !pp_param || !lo_param || !med_param || !hi_param)
        return Result<DecodedRow>::failure(invalid("item restore parameters are truncated"));
    party.hp_restore_param = hp_param.value();
    party.pp_restore_param = pp_param.value();
    party.friendship_lo_param = to_signed(lo_param.value());
    party.friendship_med_param = to_signed(med_param.value());
    party.friendship_hi_param = to_signed(hi_param.value());
    row.party = party;
    return Result<DecodedRow>::success(row);
}

Result<FieldList> pp_fields(const DecodedParty& party, std::int32_t mood,
                            const ItemsOperation& operation, const std::string& key) {
    std::string target = "one";
    if (!party.pp_up && !party.pp_max && party.pp_restore_all)
        target = "all";
    FieldList fields{{"kind", literal_string("pp")}, {"target", literal_string(target)}};
    if (party.pp_up) {
        fields.emplace_back("boost", literal_number(1U));
    } else if (party.pp_max) {
        fields.emplace_back("boost", literal_number(3U));
    } else {
        const std::uint32_t param = party.pp_restore_param;
        if (param == operation.pp_restore_all) {
            fields.emplace_back("restore", literal_string("full"));
        } else if (param >= 1U && param < operation.pp_restore_all) {
            fields.emplace_back("restore", literal_number(param));
        } else {
            return Result<FieldList>::failure(
                Error{ErrorCode::invalid_input,
                      std::string("item ") + key + " carries an invalid power-point restore"});
        }
    }
    fields.emplace_back("mood", literal_number(mood));
    return Result<FieldList>::success(std::move(fields));
}

Result<FieldList> ev_fields(const DecodedParty& party, std::int32_t mood, const std::string& key) {
    static constexpr std::array<const char*, 6> k_stats{
        {"hp", "attack", "defense", "speed", "specialAttack", "specialDefense"}};
    const std::array<std::pair<bool, std::int32_t>, 6> values{{
        {party.hp_ev_up, party.hp_ev_delta},
        {party.atk_ev_up, party.atk_ev_delta},
        {party.def_ev_up, party.def_ev_delta},
        {party.speed_ev_up, party.speed_ev_delta},
        {party.spatk_ev_up, party.spatk_ev_delta},
        {party.spdef_ev_up, party.spdef_ev_delta},
    }};
    std::vector<LiteralValue> changes{};
    for (std::size_t index = 0; index < values.size(); ++index) {
        if (!values[index].first)
            continue;
        const std::int32_t delta = values[index].second;
        if (delta == 0 || delta < -100 || delta > 100)
            return Result<FieldList>::failure(
                Error{ErrorCode::invalid_input,
                      std::string("item ") + key + " carries an out-of-range effort delta"});
        changes.push_back(literal_record(
            {{"stat", literal_string(k_stats[index])}, {"delta", literal_number(delta)}}));
    }
    return Result<FieldList>::success(FieldList{{"kind", literal_string("ev")},
                                                {"changes", literal_array(std::move(changes))},
                                                {"mood", literal_number(mood)}});
}

Result<FieldList> medicine_fields(const DecodedParty& party, std::int32_t mood,
                                  const ItemsOperation& operation, const std::string& key) {
    FieldList fields{
        {"kind", literal_string("medicine")},
        {"cures", literal_record({{"sleep", literal_boolean(party.slp_heal)},
                                  {"poison", literal_boolean(party.psn_heal)},
                                  {"burn", literal_boolean(party.brn_heal)},
                                  {"freeze", literal_boolean(party.frz_heal)},
                                  {"paralysis", literal_boolean(party.prz_heal)}})},
        {"revive", literal_string(party.revive ? "single" : "none")},
        {"mood", literal_number(mood)},
    };
    if (party.hp_restore) {
        const std::uint32_t param = party.hp_restore_param;
        LiteralValue restore = LiteralValue{false};
        if (param == operation.hp_restore_all) {
            restore = literal_record({{"kind", literal_string("full")}});
        } else if (param == operation.hp_restore_half) {
            restore = literal_record({{"kind", literal_string("half")}});
        } else if (param == operation.hp_restore_quarter) {
            restore = literal_record({{"kind", literal_string("quarter")}});
        } else if (param >= 1U && param < operation.hp_restore_quarter) {
            restore = literal_record(
                {{"kind", literal_string("fixed")}, {"amount", literal_number(param)}});
        } else {
            return Result<FieldList>::failure(
                Error{ErrorCode::invalid_input,
                      std::string("item ") + key + " carries an invalid health restore"});
        }
        fields.emplace_back("restore", std::move(restore));
    }
    return Result<FieldList>::success(std::move(fields));
}

LiteralValue battle_use_record(const DecodedParty& party) {
    return literal_record(
        {{"cures", literal_record({{"confusion", literal_boolean(party.cfs_heal)},
                                   {"infatuation", literal_boolean(party.inf_heal)}})},
         {"guardSpec", literal_boolean(party.guard_spec)},
         {"stages", literal_record({{"attack", literal_number(party.atk_stages)},
                                    {"defense", literal_number(party.def_stages)},
                                    {"specialAttack", literal_number(party.spatk_stages)},
                                    {"specialDefense", literal_number(party.spdef_stages)},
                                    {"speed", literal_number(party.speed_stages)},
                                    {"accuracy", literal_number(party.accuracy_stages)},
                                    {"critical", literal_number(party.critical_stages)}})}});
}

LiteralValue friendship_record(const DecodedParty& party) {
    return literal_record({{"lo", literal_number(party.friendship_lo_param)},
                           {"med", literal_number(party.friendship_med_param)},
                           {"hi", literal_number(party.friendship_hi_param)}});
}

// Normalizes one identity's party-use record exactly like the Lua oracle.
// battle_only marks the deferred record carrying the battle-only reason
// (the caller then stages the battle-use riders).
struct PartyUse final {
    LiteralValue record;
    bool battle_only = false;
};

Result<PartyUse> normalize_party_use(const std::string& key, const std::string& pocket_key,
                                     bool is_machine, const DecodedRow& decoded,
                                     std::optional<std::int32_t> mood,
                                     const std::set<std::string>& form_change_keys,
                                     const ItemsOperation& operation) {
    PartyUse result;
    if (is_machine) {
        result.record = literal_record({{"kind", literal_string("machine")}});
        return Result<PartyUse>::success(std::move(result));
    }
    if (pocket_key == "mail") {
        result.record = literal_record(
            {{"kind", literal_string("deferred")}, {"reason", literal_string("mail")}});
        return Result<PartyUse>::success(std::move(result));
    }
    if (form_change_keys.contains(key)) {
        result.record = literal_record(
            {{"kind", literal_string("deferred")}, {"reason", literal_string("form_change")}});
        return Result<PartyUse>::success(std::move(result));
    }
    const DecodedParty& party = decoded.party;
    if (!decoded.party_use) {
        result.record = literal_record({{"kind", literal_string("none")}});
        return Result<PartyUse>::success(std::move(result));
    }
    const bool has_friendship = party.friendship_lo || party.friendship_med || party.friendship_hi;
    if (party.level_up) {
        FieldList fields{{"kind", literal_string("deferred")},
                         {"reason", literal_string("level_up")}};
        if (has_friendship)
            fields.emplace_back("friendship", friendship_record(party));
        if (mood.has_value())
            fields.emplace_back("mood", literal_number(*mood));
        result.record = literal_record(std::move(fields));
        return Result<PartyUse>::success(std::move(result));
    }
    if (party.evolve) {
        result.record = literal_record(
            {{"kind", literal_string("deferred")}, {"reason", literal_string("evolution")}});
        return Result<PartyUse>::success(std::move(result));
    }
    const std::uint32_t stages = party.atk_stages + party.def_stages + party.spatk_stages +
                                 party.spdef_stages + party.speed_stages + party.accuracy_stages +
                                 party.critical_stages;
    const bool riders = party.guard_spec || party.cfs_heal || party.inf_heal || stages != 0U;
    if (party.revive_all) {
        result.record = literal_record({{"kind", literal_string("revive_all")}});
        return Result<PartyUse>::success(std::move(result));
    }
    const bool has_medicine = party.slp_heal || party.psn_heal || party.brn_heal ||
                              party.frz_heal || party.prz_heal || party.hp_restore || party.revive;
    const bool has_pp = party.pp_up || party.pp_max || party.pp_restore || party.pp_restore_all;
    const bool has_ev = party.hp_ev_up || party.atk_ev_up || party.def_ev_up || party.speed_ev_up ||
                        party.spatk_ev_up || party.spdef_ev_up;
    const std::uint32_t families =
        (has_medicine ? 1U : 0U) + (has_pp ? 1U : 0U) + (has_ev ? 1U : 0U);
    if (families > 1U)
        return Result<PartyUse>::failure(
            Error{ErrorCode::invalid_input,
                  std::string("item ") + key + " carries flags from several effect families"});
    if (families == 0U && riders) {
        result.battle_only = true;
        FieldList deferred{{"kind", literal_string("deferred")},
                           {"reason", literal_string("battle_only")}};
        if (mood.has_value())
            deferred.emplace_back("mood", literal_number(*mood));
        result.record = literal_record(std::move(deferred));
        return Result<PartyUse>::success(std::move(result));
    }
    auto fields =
        has_pp && families != 0U
            ? pp_fields(party, mood.value_or(0), operation, key)
            : (has_ev && families != 0U ? ev_fields(party, mood.value_or(0), key)
                                        : medicine_fields(party, mood.value_or(0), operation, key));
    if (!fields)
        return Result<PartyUse>::failure(fields.error());
    FieldList record = std::move(fields).value();
    if (has_friendship)
        record.emplace_back("friendship", friendship_record(party));
    result.record = literal_record(std::move(record));
    return Result<PartyUse>::success(std::move(result));
}

Result<std::string> item_require_text(const std::array<std::vector<std::string>, 6>& banks,
                                      std::size_t bank, std::uint32_t id, const char* what,
                                      std::uint32_t native_id) {
    if (id >= banks[bank].size() || banks[bank][id].empty())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input,
                  std::string("item ") + std::to_string(native_id) + " has no " + what + " text"});
    return Result<std::string>::success(banks[bank][id]);
}

struct ItemCatalogLookups final {
    std::map<std::uint32_t, std::string> pocket_by_id;
    std::map<std::uint32_t, std::string> item_key_by_id;
    std::map<std::uint32_t, std::string> type_by_id;
    std::map<std::uint32_t, std::uint32_t> member_by_identity;
    std::map<std::uint32_t, std::uint32_t> machine_by_index;
    std::map<std::string, ItemsHeldBinding> bindings;
    std::map<std::string, std::int32_t> moods;
    std::set<std::string> direct_use_repel_keys;
    std::set<std::string> direct_use_honey_keys;
    std::map<std::string, std::string> direct_use_flutes;
    std::set<std::string> form_change_keys;
    std::set<std::uint32_t> ball_ids;
    std::set<std::uint32_t> johto_ball_ids;
};
Result<ItemCatalogLookups> build_item_lookups(const ItemsOperation& operation,
                                              const ItemMemberLists& members) {
    std::map<std::uint32_t, std::string> pocket_by_id;
    for (const ItemsPocketKey& row : operation.pocket_keys)
        pocket_by_id[row.id] = row.key;

    std::map<std::uint32_t, std::string> item_key_by_id;
    for (const MonCatalogKey& row : operation.item_keys)
        item_key_by_id[row.native_id] = row.key;

    std::map<std::uint32_t, std::string> type_by_id;
    for (const MonCatalogKey& row : operation.type_keys)
        type_by_id[row.native_id] = row.key;

    std::map<std::uint32_t, std::uint32_t> member_by_identity;
    for (const ItemsDataMember& row : operation.data_members) {
        if (row.member >= members.item_data.size())
            return Result<ItemCatalogLookups>::failure(invalid("item data member is absent"));
        member_by_identity[row.native_id] = row.member;
    }

    std::map<std::uint32_t, std::uint32_t> machine_by_index;
    for (const ItemsMachineMove& row : operation.machine_moves)
        machine_by_index[row.index] = row.native_id;

    std::map<std::string, ItemsHeldBinding> bindings;
    for (const ItemsHeldBinding& row : operation.held_bindings)
        bindings.emplace(row.item_key, row);
    std::map<std::string, std::int32_t> moods;
    for (const ItemsMood& row : operation.moods)
        moods.emplace(row.key, row.mood);
    const std::set<std::string> direct_use_repel_keys(operation.direct_use_repel_keys.begin(),
                                                      operation.direct_use_repel_keys.end());
    const std::set<std::string> direct_use_honey_keys(operation.direct_use_honey_keys.begin(),
                                                      operation.direct_use_honey_keys.end());
    std::map<std::string, std::string> direct_use_flutes;
    for (const ItemsDirectFlute& row : operation.direct_use_flutes)
        direct_use_flutes.emplace(row.key, row.flute);
    const std::set<std::string> form_change_keys(operation.form_change_keys.begin(),
                                                 operation.form_change_keys.end());
    const std::set<std::uint32_t> ball_ids(operation.ball_ids.begin(), operation.ball_ids.end());
    const std::set<std::uint32_t> johto_ball_ids(operation.johto_ball_ids.begin(),
                                                 operation.johto_ball_ids.end());
    return Result<ItemCatalogLookups>::success(ItemCatalogLookups{
        std::move(pocket_by_id), std::move(item_key_by_id), std::move(type_by_id),
        std::move(member_by_identity), std::move(machine_by_index), std::move(bindings),
        std::move(moods), direct_use_repel_keys, direct_use_honey_keys,
        std::move(direct_use_flutes), form_change_keys, ball_ids, johto_ball_ids});
}

Result<std::array<std::vector<std::string>, 6>>
decode_item_text_banks(const ItemsOperation& operation, const ItemMemberLists& members) {
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(operation.glyphs.size());
    for (const ItemsGlyph& glyph : operation.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    std::vector<messages::TextControl> controls;
    controls.reserve(operation.text_controls.size());
    for (const ItemsTextControl& control : operation.text_controls)
        controls.push_back(messages::TextControl{control.code, control.name});

    std::array<std::vector<std::string>, 6> banks{};
    for (std::size_t role = 0; role < banks.size(); ++role) {
        const std::uint32_t member_id = operation.message_bank_ids[role];
        if (member_id >= members.messages.size())
            return Result<std::array<std::vector<std::string>, 6>>::failure(
                invalid("item message bank is missing"));
        auto decoded = messages::decode_text_bank(members.messages[member_id], glyphs, controls);
        if (!decoded)
            return Result<std::array<std::vector<std::string>, 6>>::failure(decoded.error());
        if (decoded.value().size() != operation.message_counts[role])
            return Result<std::array<std::vector<std::string>, 6>>::failure(
                invalid("item message bank count disagrees with config"));
        banks[role] = std::move(decoded).value();
    }
    return Result<std::array<std::vector<std::string>, 6>>::success(std::move(banks));
}

Result<LiteralValue>
assemble_held_behavior(std::uint32_t native_id, const ItemsOperation& operation,
                       const DecodedRow& decoded, const std::string& pocket_key, bool is_hm,
                       const ItemCatalogLookups& lookups, const std::string& key) {
    const auto binding = lookups.bindings.find(key);
    if (binding == lookups.bindings.end())
        return Result<LiteralValue>::failure(invalid("item has no held behavior binding"));
    if (binding->second.native_id != native_id)
        return Result<LiteralValue>::failure(invalid("item held binding identity disagrees"));
    if (binding->second.behavior != "held") {
        return Result<LiteralValue>::success(literal_record(
            {{"key", literal_string(binding->second.behavior)},
             {"params", literal_record({{"nativeId", literal_number(native_id)},
                                        {"holdEffect", literal_number(decoded.hold_effect)},
                                        {"modifier", literal_number(decoded.hold_param)}})}}));
    }
    if (pocket_key == "key_items" || is_hm) {
        return Result<LiteralValue>::success(literal_record(
            {{"key", literal_string("no_hold")},
             {"params", literal_record({{"nativeId", literal_number(native_id)}})}}));
    }
    std::string effect_key = "unmapped_hold_effect";
    if (decoded.hold_effect == 0U) {
        effect_key = "no_hold_effect";
    } else if (decoded.hold_effect == operation.hold_friendship_up) {
        effect_key = "friendship_up";
    } else if (decoded.hold_effect == operation.hold_money_up) {
        effect_key = "money_up";
    } else if (decoded.hold_effect == operation.hold_no_evolve) {
        effect_key = "prevents_evolution";
    }
    return Result<LiteralValue>::success(literal_record(
        {{"key", literal_string(effect_key)},
         {"params", literal_record({{"nativeId", literal_number(native_id)},
                                    {"holdEffect", literal_number(decoded.hold_effect)},
                                    {"modifier", literal_number(decoded.hold_param)}})}}));
}

Result<std::optional<LiteralValue>> assemble_direct_use(const std::string& key,
                                                        const DecodedRow& decoded,
                                                        const ItemCatalogLookups& lookups) {
    if (lookups.direct_use_repel_keys.contains(key)) {
        if (decoded.field_use_func != 19U)
            return Result<std::optional<LiteralValue>>::failure(
                Error{ErrorCode::invalid_input,
                      "item " + key + " carries an unexpected field use function"});
        if (decoded.hold_param == 0U)
            return Result<std::optional<LiteralValue>>::failure(
                Error{ErrorCode::invalid_input, "item " + key + " carries no repel step count"});
        return Result<std::optional<LiteralValue>>::success(literal_record(
            {{"kind", literal_string("repel")}, {"steps", literal_number(decoded.hold_param)}}));
    }
    if (const auto flute = lookups.direct_use_flutes.find(key);
        flute != lookups.direct_use_flutes.end()) {
        return Result<std::optional<LiteralValue>>::success(literal_record(
            {{"kind", literal_string("flute")}, {"flute", literal_string(flute->second)}}));
    }
    if (lookups.direct_use_honey_keys.contains(key))
        return Result<std::optional<LiteralValue>>::success(
            literal_record({{"kind", literal_string("honey")}}));
    return Result<std::optional<LiteralValue>>::success(std::nullopt);
}

Result<std::monostate> append_item_tail_fields(std::uint32_t native_id,
                                               const ItemsOperation& operation,
                                               const DecodedRow& decoded,
                                               const ItemCatalogLookups& lookups,
                                               const std::array<std::vector<std::string>, 6>& banks,
                                               bool is_machine, bool is_berry, bool battle_only,
                                               LiteralValue held_behavior, FieldList& fields) {
    if (native_id == operation.full_restore_id)
        fields.emplace_back("lowHpOnly", literal_boolean(true));
    if (is_machine) {
        const std::uint32_t index = native_id - operation.first_tm;
        const auto found = lookups.machine_by_index.find(index);
        if (found == lookups.machine_by_index.end())
            return Result<std::monostate>::failure(invalid("item machine move is missing"));
        fields.emplace_back("tmhmMoveNativeId", literal_number(found->second));
    }
    if (is_berry) {
        auto berry_name = item_require_text(banks, 5U, native_id - operation.first_berry,
                                            "berry name", native_id);
        if (!berry_name)
            return Result<std::monostate>::failure(berry_name.error());
        fields.emplace_back("berryNameSingular", literal_string(std::string(berry_name.value())));
        fields.emplace_back("berryNamePlural", literal_string(std::move(berry_name).value()));
    }
    fields.emplace_back("heldBehavior", std::move(held_behavior));
    if (battle_only)
        fields.emplace_back("battleUse", battle_use_record(decoded.party));
    FieldList natural_gift{{"power", literal_number(decoded.natural_gift_power)},
                           {"typeId", literal_number(decoded.natural_gift_type)}};
    if (lookups.type_by_id.contains(decoded.natural_gift_type))
        natural_gift.emplace_back("type",
                                  literal_string(lookups.type_by_id.at(decoded.natural_gift_type)));
    fields.emplace_back("fling", literal_record({{"effect", literal_number(decoded.fling_effect)},
                                                 {"power", literal_number(decoded.fling_power)}}));
    fields.emplace_back("naturalGift", literal_record(std::move(natural_gift)));
    return Result<std::monostate>::success();
}

Result<std::pair<std::string, LiteralValue>>
assemble_item_record(std::uint32_t native_id, const ItemsOperation& operation,
                     const ItemMemberLists& members, ItemCatalogLookups& lookups,
                     const std::array<std::vector<std::string>, 6>& banks) {
    const std::string& key = lookups.item_key_by_id[native_id];
    const std::uint32_t member_id = lookups.member_by_identity[native_id];
    auto decoded_row = decode_row(members.item_data[member_id], operation);
    if (!decoded_row)
        return Result<std::pair<std::string, LiteralValue>>::failure(decoded_row.error());
    const DecodedRow& decoded = decoded_row.value();
    const std::string& pocket_key = lookups.pocket_by_id[decoded.field_pocket];
    if (pocket_key.empty())
        return Result<std::pair<std::string, LiteralValue>>::failure(
            invalid("source item identity selects an unknown pocket"));
    const bool is_machine = native_id >= operation.first_tm && native_id <= operation.last_hm;
    const bool is_berry = native_id >= operation.first_berry && native_id <= operation.last_berry;
    const bool is_mail = native_id >= operation.first_mail && native_id <= operation.last_mail;
    if ((pocket_key == "tmhm") != is_machine || (pocket_key == "berries") != is_berry ||
        (pocket_key == "mail") != is_mail)
        return Result<std::pair<std::string, LiteralValue>>::failure(
            invalid("source item identity disagrees on pocket membership"));
    const bool is_hm = native_id >= operation.first_hm && native_id <= operation.last_hm;
    std::string held_form_effect = "none";
    if (native_id == operation.griseous_orb_id) {
        held_form_effect = "griseous_orb";
    } else if (native_id >= operation.first_plate && native_id <= operation.last_plate) {
        held_form_effect = "arceus_plate";
    }
    auto name = item_require_text(banks, 1U, native_id, "item name", native_id);
    auto indefinite = item_require_text(banks, 2U, native_id, "item indefinite name", native_id);
    auto plural = item_require_text(banks, 3U, native_id, "item plural name", native_id);
    if (!name || !indefinite || !plural)
        return Result<std::pair<std::string, LiteralValue>>::failure(!name ? name.error()
                                                                     : !indefinite
                                                                         ? indefinite.error()
                                                                         : plural.error());
    if (native_id >= banks[0].size())
        return Result<std::pair<std::string, LiteralValue>>::failure(
            invalid("source item identity has no description"));
    const std::optional<std::int32_t> mood = lookups.moods.contains(key)
                                                 ? std::optional<std::int32_t>(lookups.moods[key])
                                                 : std::nullopt;
    auto party_use = normalize_party_use(key, pocket_key, is_machine, decoded, mood,
                                         lookups.form_change_keys, operation);
    if (!party_use)
        return Result<std::pair<std::string, LiteralValue>>::failure(party_use.error());
    const bool battle_only = party_use.value().battle_only;

    auto held_behavior =
        assemble_held_behavior(native_id, operation, decoded, pocket_key, is_hm, lookups, key);
    if (!held_behavior)
        return Result<std::pair<std::string, LiteralValue>>::failure(held_behavior.error());
    auto direct_use = assemble_direct_use(key, decoded, lookups);
    if (!direct_use)
        return Result<std::pair<std::string, LiteralValue>>::failure(direct_use.error());
    FieldList fields{
        {"nativeId", literal_number(native_id)},
        {"price", literal_number(decoded.price)},
        {"name", literal_string(std::move(name).value())},
        {"nameIndefinite", literal_string(std::move(indefinite).value())},
        {"namePlural", literal_string(std::move(plural).value())},
        {"description", literal_string(banks[0][native_id])},
        {"pocket", literal_string(pocket_key)},
        {"battlePocket", literal_number(decoded.battle_pocket)},
        {"battleUseFunc", literal_number(decoded.battle_use_func)},
        {"fieldUseFunc", literal_number(decoded.field_use_func)},
        {"preventToss", literal_boolean(decoded.prevent_toss)},
        {"selectable", literal_boolean(decoded.selectable)},
        {"isBall", literal_boolean(lookups.ball_ids.contains(native_id))},
        {"isJohtoBall", literal_boolean(lookups.johto_ball_ids.contains(native_id))},
        {"friendshipBoost", literal_boolean(decoded.hold_effect == operation.hold_friendship_up)},
        {"icon", literal_string(key)},
        {"isHm", literal_boolean(is_hm)},
        {"canHold", literal_boolean(pocket_key != "key_items" && pocket_key != "mail" && !is_hm)},
        {"heldFormEffect", literal_string(held_form_effect)},
        {"partyUse", std::move(party_use).value().record},
    };
    auto direct = std::move(direct_use).value();
    if (direct.has_value()) {
        const auto field_use_it = std::find_if(fields.begin(), fields.end(), [](const auto& entry) {
            return entry.first == "fieldUseFunc";
        });
        fields.insert(field_use_it + 1, {"directUse", std::move(*direct)});
    }
    if (auto step = append_item_tail_fields(native_id, operation, decoded, lookups, banks,
                                            is_machine, is_berry, battle_only,
                                            std::move(held_behavior).value(), fields);
        !step)
        return Result<std::pair<std::string, LiteralValue>>::failure(step.error());
    return Result<std::pair<std::string, LiteralValue>>::success(
        std::pair{key, literal_record(std::move(fields))});
}

} // namespace

Result<LiteralValue> assemble_catalog(const ItemsOperation& operation,
                                      const ItemMemberLists& members) {
    // The decoder owns config shape and coverage; assembly keeps only the
    // checks that depend on the ROM member lists themselves.
    auto lookups = build_item_lookups(operation, members);
    if (!lookups)
        return Result<LiteralValue>::failure(lookups.error());

    auto banks_result = decode_item_text_banks(operation, members);
    if (!banks_result)
        return Result<LiteralValue>::failure(banks_result.error());
    auto banks = std::move(banks_result).value();

    FieldList item_entries;
    item_entries.reserve(537U);
    FieldList pocket_entries;
    for (const ItemsPocketSpec& spec : operation.pocket_specs) {
        pocket_entries.emplace_back(
            spec.key, literal_record({{"nativeId", literal_number(spec.native_id)},
                                      {"capacity", literal_number(spec.capacity)},
                                      {"maxQuantity", literal_number(spec.max_quantity)},
                                      {"ordering", literal_string(spec.ordering)}}));
    }
    FieldList pocket_name_entries;
    for (std::uint32_t pocket_id = 0; pocket_id <= 7U; ++pocket_id) {
        auto text = item_require_text(banks, 4U, pocket_id, "pocket name", pocket_id);
        if (!text)
            return Result<LiteralValue>::failure(text.error());
        pocket_name_entries.emplace_back(lookups.value().pocket_by_id[pocket_id],
                                         literal_string(std::move(text).value()));
    }

    for (std::uint32_t native_id = 0; native_id <= 536U; ++native_id) {
        auto record = assemble_item_record(native_id, operation, members, lookups.value(), banks);
        if (!record)
            return Result<LiteralValue>::failure(record.error());
        item_entries.push_back(std::move(record).value());
    }

    return Result<LiteralValue>::success(literal_record(
        {{"schema", literal_string(std::string(schema_ids::item_catalog_schema))},
         {"version", literal_record({{"id", literal_string(operation.version_id)},
                                     {"language", literal_string(operation.language)}})},
         {"items", literal_record(std::move(item_entries))},
         {"pockets", literal_record(std::move(pocket_entries))},
         {"pocketNames", literal_record(std::move(pocket_name_entries))}}));
}

Result<LiteralValue> assemble_provenance(const ItemsOperation& operation,
                                         std::string_view rom_sha1) {
    return Result<LiteralValue>::success(literal_record(
        {{"schema", literal_string(std::string(schema_ids::item_provenance_schema))},
         {"source", literal_record({{"repo", literal_string(operation.provenance_repo)}})},
         {"rom", literal_record({{"version", literal_string(operation.version_id)},
                                 {"sha1", literal_string(std::string(rom_sha1))}})}}));
}

namespace {

// Member unwrap mirrors the oracle loader envelope rule: an 0x10/0x11 lead
// with a nonzero declared length selects LZ10/LZ11 decoding.
Result<std::vector<std::byte>> unwrap_icon_member(std::span<const std::byte> stored) {
    const bool plausible =
        stored.size() >= 5U &&
        (stored.front() == std::byte{0x10} || stored.front() == std::byte{0x11}) &&
        (std::to_integer<unsigned>(stored[1]) | (std::to_integer<unsigned>(stored[2]) << 8U) |
         (std::to_integer<unsigned>(stored[3]) << 16U)) != 0U;
    if (!plausible)
        return Result<std::vector<std::byte>>::success(
            std::vector<std::byte>(stored.begin(), stored.end()));
    if (stored.front() == std::byte{0x11})
        return codec::decode_lz11(stored);
    return codec::decode_lz10(stored);
}

std::size_t opaque_count(const std::vector<std::uint8_t>& pixels) {
    std::size_t count = 0;
    for (std::size_t index = 3; index < pixels.size(); index += 4U)
        if (pixels[index] != 0U)
            ++count;
    return count;
}

} // namespace

struct ItemIconSelection final {
    std::string key;
    std::uint32_t ncgr = 0;
    std::uint32_t nclr = 0;
    std::size_t combo = 0;
    std::size_t cell = 0;
};

Result<std::monostate> static decode_item_icon_cell(
    std::span<const std::span<const std::byte>> icon_members) {
    constexpr std::uint32_t cell_size = 32U;
    auto cell_bytes = unwrap_icon_member(icon_members[1]);
    if (!cell_bytes)
        return Result<std::monostate>::failure(cell_bytes.error());
    auto cells_decoded = nitro::g2d::decode_ncer(cell_bytes.value());
    if (!cells_decoded || cells_decoded.value().cells.size() != 1U ||
        cells_decoded.value().cells.front().objects.size() != 1U ||
        cells_decoded.value().cells.front().objects.front().width != cell_size ||
        cells_decoded.value().cells.front().objects.front().height != cell_size ||
        cells_decoded.value().cells.front().objects.front().palette != 0U)
        return Result<std::monostate>::failure(
            invalid("item icon shared cell is not the 32x32 palette-0 OBJ"));
    return Result<std::monostate>::success();
}
static Result<std::vector<ItemIconSelection>>
build_item_icon_selections(const ItemsOperation& operation) {
    std::map<std::uint32_t, std::string> key_by_native;
    for (const auto& row : operation.item_keys)
        key_by_native[row.native_id] = row.key;
    std::vector<ItemIconSelection> selections;
    selections.reserve(operation.icon_graphics.size());
    for (const auto& graphic : operation.icon_graphics) {
        const auto key = key_by_native.find(graphic.native_id);
        if (key == key_by_native.end())
            return Result<std::vector<ItemIconSelection>>::failure(
                invalid("item icon key is missing"));
        selections.push_back(ItemIconSelection{key->second, graphic.ncgr, graphic.nclr, 0U, 0U});
    }
    std::sort(selections.begin(), selections.end(),
              [](const ItemIconSelection& left, const ItemIconSelection& right) {
                  return left.key < right.key;
              });
    return Result<std::vector<ItemIconSelection>>::success(std::move(selections));
}

std::vector<std::pair<std::uint32_t, std::uint32_t>> static assign_item_icon_combos(
    std::vector<ItemIconSelection>& selections) {
    std::vector<std::pair<std::uint32_t, std::uint32_t>> combos;
    std::map<std::pair<std::uint32_t, std::uint32_t>, std::size_t> combo_index;
    for (auto& selection : selections) {
        const auto combo_key = std::make_pair(selection.ncgr, selection.nclr);
        const auto found = combo_index.find(combo_key);
        if (found == combo_index.end()) {
            combo_index.emplace(combo_key, combos.size());
            selection.combo = combos.size();
            combos.push_back(combo_key);
        } else {
            selection.combo = found->second;
        }
    }
    return combos;
}

Result<std::vector<std::vector<std::uint8_t>>> static decode_item_icon_pixels(
    const std::vector<std::pair<std::uint32_t, std::uint32_t>>& combos,
    std::span<const std::span<const std::byte>> icon_members) {
    constexpr std::uint32_t cell_size = 32U;
    std::vector<std::vector<std::uint8_t>> pixels_by_combo;
    pixels_by_combo.reserve(combos.size());
    for (const auto& [ncgr_id, nclr_id] : combos) {
        if (ncgr_id >= icon_members.size() || nclr_id >= icon_members.size())
            return Result<std::vector<std::vector<std::uint8_t>>>::failure(
                invalid("item icon member is absent"));
        auto char_bytes = unwrap_icon_member(icon_members[ncgr_id]);
        if (!char_bytes)
            return Result<std::vector<std::vector<std::uint8_t>>>::failure(char_bytes.error());
        auto character = nitro::g2d::decode_ncgr(char_bytes.value());
        if (!character || character.value().depth != 3U ||
            character.value().tiles.size() != static_cast<std::size_t>(cell_size) * cell_size / 2U)
            return Result<std::vector<std::vector<std::uint8_t>>>::failure(
                invalid("item icon is not a complete 4bpp frame"));
        auto palette_bytes = unwrap_icon_member(icon_members[nclr_id]);
        if (!palette_bytes)
            return Result<std::vector<std::vector<std::uint8_t>>>::failure(palette_bytes.error());
        auto palette = nitro::g2d::decode_nclr(palette_bytes.value());
        if (!palette || palette.value().colors.size() < 16U)
            return Result<std::vector<std::vector<std::uint8_t>>>::failure(
                invalid("item icon palette is incomplete"));
        std::vector<std::uint8_t> pixels(static_cast<std::size_t>(cell_size) * cell_size * 4U, 0U);
        const std::span<const std::byte> tiles = character.value().tiles;
        for (std::uint32_t y = 0; y < cell_size; ++y) {
            const std::size_t tile_row = y / 8U;
            const std::size_t row_in_tile = y % 8U;
            for (std::uint32_t tx = 0; tx < 4U; ++tx) {
                const std::size_t base = (tile_row * 4U + tx) * 32U + row_in_tile * 4U;
                for (std::uint32_t col = 0; col < 4U; ++col) {
                    const std::uint32_t packed = std::to_integer<std::uint8_t>(tiles[base + col]);
                    for (std::uint32_t half = 0; half < 2U; ++half) {
                        const std::uint32_t nibble = half == 0U ? packed & 0x0fU : packed >> 4U;
                        if (nibble == 0U)
                            continue;
                        const auto& color = palette.value().colors[nibble];
                        const std::size_t destination =
                            (static_cast<std::size_t>(y) * cell_size +
                             static_cast<std::size_t>(tx) * 8U +
                             static_cast<std::size_t>(col) * 2U + half) *
                            4U;
                        pixels[destination] = static_cast<std::uint8_t>(color.r);
                        pixels[destination + 1U] = static_cast<std::uint8_t>(color.g);
                        pixels[destination + 2U] = static_cast<std::uint8_t>(color.b);
                        pixels[destination + 3U] = 255U;
                    }
                }
            }
        }
        pixels_by_combo.push_back(std::move(pixels));
    }
    return Result<std::vector<std::vector<std::uint8_t>>>::success(std::move(pixels_by_combo));
}

static void assign_item_icon_cells(std::vector<ItemIconSelection>& selections,
                                   const std::vector<std::vector<std::uint8_t>>& pixels_by_combo,
                                   std::vector<std::vector<std::uint8_t>>& cells,
                                   std::map<std::string, std::size_t>& cell_of_selector) {
    std::map<std::vector<std::uint8_t>, std::size_t> cell_of_pixels;
    for (auto& selection : selections) {
        const auto& pixels = pixels_by_combo[selection.combo];
        const auto found = cell_of_pixels.find(pixels);
        if (found == cell_of_pixels.end()) {
            cell_of_pixels.emplace(pixels, cells.size());
            selection.cell = cells.size();
            cells.push_back(pixels);
        } else {
            selection.cell = found->second;
        }
        cell_of_selector[selection.key] = selection.cell;
    }
}

struct ItemIconAtlas final {
    raster::Image image;
    std::uint32_t cols = 0;
};

static Result<ItemIconAtlas>
compose_item_icon_atlas(const std::vector<std::vector<std::uint8_t>>& cells) {
    constexpr std::uint32_t cell_size = 32U;
    const std::uint32_t cols = std::max(
        1U, static_cast<std::uint32_t>(std::ceil(std::sqrt(static_cast<double>(cells.size())))));
    const std::uint32_t rows =
        std::max(1U, static_cast<std::uint32_t>((cells.size() + cols - 1U) / cols));
    raster::Image image{cols * cell_size, rows * cell_size,
                        std::vector<std::uint8_t>(static_cast<std::size_t>(cols) * rows *
                                                      cell_size * cell_size * 4U,
                                                  0U)};
    for (std::size_t index = 0; index < cells.size(); ++index) {
        const std::uint32_t base_x = static_cast<std::uint32_t>(index % cols) * cell_size;
        const std::uint32_t base_y = static_cast<std::uint32_t>(index / cols) * cell_size;
        for (std::uint32_t y = 0; y < cell_size; ++y) {
            const std::uint8_t* source_row =
                cells[index].data() + static_cast<std::size_t>(y) * cell_size * 4U;
            std::uint8_t* destination_row =
                image.pixels.data() +
                (static_cast<std::size_t>(base_y + y) * image.width + base_x) * 4U;
            std::copy(source_row, source_row + static_cast<std::size_t>(cell_size) * 4U,
                      destination_row);
        }
    }
    std::size_t visible = 0;
    for (const auto& cell : cells)
        visible += opaque_count(cell);
    if (visible == 0U)
        return Result<ItemIconAtlas>::failure(invalid("item icon atlas is blank"));
    return Result<ItemIconAtlas>::success(ItemIconAtlas{std::move(image), cols});
}
Result<ItemIconsResult> assemble_icons(const ItemsOperation& operation,
                                       std::span<const std::span<const std::byte>> icon_members) {
    constexpr std::uint32_t cell_size = 32U;
    if (icon_members.size() <= 1U || operation.icon_graphics.size() != 537U)
        return Result<ItemIconsResult>::failure(invalid("item icon inputs are invalid"));
    if (auto step = decode_item_icon_cell(icon_members); !step)
        return Result<ItemIconsResult>::failure(step.error());

    auto selections_result = build_item_icon_selections(operation);
    if (!selections_result)
        return Result<ItemIconsResult>::failure(selections_result.error());
    auto selections = std::move(selections_result).value();

    auto combos = assign_item_icon_combos(selections);

    auto pixels_result = decode_item_icon_pixels(combos, icon_members);
    if (!pixels_result)
        return Result<ItemIconsResult>::failure(pixels_result.error());
    auto pixels_by_combo = std::move(pixels_result).value();

    std::vector<std::vector<std::uint8_t>> cells;
    std::map<std::string, std::size_t> cell_of_selector;
    assign_item_icon_cells(selections, pixels_by_combo, cells, cell_of_selector);
    auto atlas_result = compose_item_icon_atlas(cells);
    if (!atlas_result)
        return Result<ItemIconsResult>::failure(atlas_result.error());
    auto atlas = std::move(atlas_result).value();
    raster::Image image = std::move(atlas.image);
    const std::uint32_t cols = atlas.cols;

    for (const std::string& selector : operation.icon_representatives) {
        const auto found = cell_of_selector.find(selector);
        if (found == cell_of_selector.end() || opaque_count(cells[found->second]) == 0U)
            return Result<ItemIconsResult>::failure(
                invalid("item icon representative addresses no visible pixels"));
    }
    std::vector<std::pair<std::string, LiteralValue>> entries;
    entries.reserve(selections.size());
    for (const auto& selection : selections) {
        const std::uint32_t x = static_cast<std::uint32_t>(selection.cell % cols) * cell_size;
        const std::uint32_t y = static_cast<std::uint32_t>(selection.cell / cols) * cell_size;
        entries.emplace_back(selection.key,
                             literal_record({{"x", literal_number(x)},
                                             {"y", literal_number(y)},
                                             {"width", literal_number(cell_size)},
                                             {"height", literal_number(cell_size)}}));
    }
    std::vector<LiteralValue> representative_values;
    representative_values.reserve(operation.icon_representatives.size());
    for (const std::string& selector : operation.icon_representatives)
        representative_values.push_back(literal_string(selector));
    LiteralValue manifest =
        literal_record({{"schema", literal_string(std::string(schema_ids::item_icons_schema))},
                        {"atlas", literal_string(operation.icons.path)},
                        {"entries", literal_record(std::move(entries))},
                        {"representative", literal_array(std::move(representative_values))}});
    return Result<ItemIconsResult>::success(ItemIconsResult{std::move(manifest), std::move(image)});
}

} // namespace portemon::runtime::producer::items
