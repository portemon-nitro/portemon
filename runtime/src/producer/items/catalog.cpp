// Checked item catalog normalization for the closed hgss.items operation.
#include "runtime/src/producer/items/catalog.hpp"

#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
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

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_number(std::int32_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue literal_boolean(bool value) { return LiteralValue{value}; }

LiteralValue literal_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(LiteralEntry{LiteralKey{static_cast<std::int64_t>(index + 1)},
                                              std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_record(FieldList fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back(LiteralEntry{LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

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

} // namespace

Result<LiteralValue> assemble_catalog(const ItemsOperation& operation,
                                      const ItemMemberLists& members) {
    std::map<std::uint32_t, std::string> pocket_by_id;
    std::set<std::string> pocket_key_set;
    for (const ItemsPocketKey& row : operation.pocket_keys) {
        if (row.key.empty() || !pocket_key_set.insert(row.key).second ||
            !pocket_by_id.emplace(row.id, row.key).second)
            return Result<LiteralValue>::failure(invalid("item pocket keys are invalid"));
    }
    if (pocket_by_id.size() != 8U)
        return Result<LiteralValue>::failure(invalid("item pocket keys must cover pockets 0..7"));

    std::map<std::uint32_t, std::string> item_key_by_id;
    std::set<std::string> item_key_set;
    std::uint32_t previous_item = 0;
    bool first_item = true;
    for (const MonCatalogKey& row : operation.item_keys) {
        if (row.key.empty() || !item_key_set.insert(row.key).second ||
            (!first_item && previous_item >= row.native_id))
            return Result<LiteralValue>::failure(invalid("item keys are invalid"));
        first_item = false;
        previous_item = row.native_id;
        item_key_by_id[row.native_id] = row.key;
    }
    for (std::uint32_t native_id = 0; native_id <= 536U; ++native_id)
        if (!item_key_by_id.contains(native_id))
            return Result<LiteralValue>::failure(
                invalid("source item identity has no semantic key"));

    std::map<std::uint32_t, std::string> type_by_id;
    for (const MonCatalogKey& row : operation.type_keys)
        type_by_id[row.native_id] = row.key;

    std::map<std::uint32_t, std::uint32_t> member_by_identity;
    for (const ItemsDataMember& row : operation.data_members) {
        if (row.native_id > 536U || row.member >= members.item_data.size() ||
            !member_by_identity.emplace(row.native_id, row.member).second)
            return Result<LiteralValue>::failure(invalid("item data members are invalid"));
    }
    if (member_by_identity.size() != 537U)
        return Result<LiteralValue>::failure(invalid("item data members must cover 0..536"));

    std::map<std::uint32_t, std::uint32_t> machine_by_index;
    for (const ItemsMachineMove& row : operation.machine_moves) {
        if (row.index > 99U || row.move.empty() ||
            !machine_by_index.emplace(row.index, row.native_id).second)
            return Result<LiteralValue>::failure(invalid("item machine moves are invalid"));
    }
    if (machine_by_index.size() != 100U)
        return Result<LiteralValue>::failure(invalid("item machine moves must cover 0..99"));

    std::map<std::string, ItemsHeldBinding> bindings;
    for (const ItemsHeldBinding& row : operation.held_bindings) {
        if (row.item_key.empty() || row.behavior.empty() ||
            !bindings.emplace(row.item_key, row).second)
            return Result<LiteralValue>::failure(invalid("item held bindings are invalid"));
    }
    std::map<std::string, std::int32_t> moods;
    for (const ItemsMood& row : operation.moods) {
        if (row.key.empty() || !moods.emplace(row.key, row.mood).second)
            return Result<LiteralValue>::failure(invalid("item moods are invalid"));
    }
    const std::set<std::string> direct_use_repel_keys(operation.direct_use_repel_keys.begin(),
                                                      operation.direct_use_repel_keys.end());
    const std::set<std::string> direct_use_honey_keys(operation.direct_use_honey_keys.begin(),
                                                      operation.direct_use_honey_keys.end());
    std::map<std::string, std::string> direct_use_flutes;
    for (const ItemsDirectFlute& row : operation.direct_use_flutes)
        direct_use_flutes.emplace(row.key, row.flute);
    std::set<std::string> form_change_keys(operation.form_change_keys.begin(),
                                           operation.form_change_keys.end());
    if (form_change_keys.size() != operation.form_change_keys.size())
        return Result<LiteralValue>::failure(invalid("item form-change keys are invalid"));
    std::set<std::uint32_t> ball_ids(operation.ball_ids.begin(), operation.ball_ids.end());
    std::set<std::uint32_t> johto_ball_ids(operation.johto_ball_ids.begin(),
                                           operation.johto_ball_ids.end());
    if (ball_ids.size() != operation.ball_ids.size() ||
        !std::is_sorted(operation.ball_ids.begin(), operation.ball_ids.end()))
        return Result<LiteralValue>::failure(invalid("item ball identities are invalid"));

    if (operation.pocket_specs.size() != 8U)
        return Result<LiteralValue>::failure(invalid("item pocket specs must cover 8 pockets"));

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
            return Result<LiteralValue>::failure(invalid("item message bank is missing"));
        const std::vector<std::byte>& bytes = members.messages[member_id];
        auto decoded = messages::decode_text_bank(
            std::span<const std::byte>(bytes.data(), bytes.size()), glyphs, controls);
        if (!decoded)
            return Result<LiteralValue>::failure(decoded.error());
        if (decoded.value().size() != operation.message_counts[role])
            return Result<LiteralValue>::failure(
                invalid("item message bank count disagrees with config"));
        banks[role] = std::move(decoded).value();
    }
    const auto require_text = [&](std::size_t bank, std::uint32_t id, const char* what,
                                  std::uint32_t native_id) -> Result<std::string> {
        if (id >= banks[bank].size() || banks[bank][id].empty())
            return Result<std::string>::failure(
                Error{ErrorCode::invalid_input, std::string("item ") + std::to_string(native_id) +
                                                    " has no " + what + " text"});
        return Result<std::string>::success(banks[bank][id]);
    };

    FieldList item_entries;
    item_entries.reserve(537U);
    FieldList pocket_entries;
    for (const ItemsPocketSpec& spec : operation.pocket_specs) {
        if (spec.key.empty() || (spec.ordering != "manual" && spec.ordering != "native_id"))
            return Result<LiteralValue>::failure(invalid("item pocket spec is invalid"));
        pocket_entries.emplace_back(
            spec.key, literal_record({{"nativeId", literal_number(spec.native_id)},
                                      {"capacity", literal_number(spec.capacity)},
                                      {"maxQuantity", literal_number(spec.max_quantity)},
                                      {"ordering", literal_string(spec.ordering)}}));
    }
    FieldList pocket_name_entries;
    for (std::uint32_t pocket_id = 0; pocket_id <= 7U; ++pocket_id) {
        auto text = require_text(4U, pocket_id, "pocket name", pocket_id);
        if (!text)
            return Result<LiteralValue>::failure(text.error());
        pocket_name_entries.emplace_back(pocket_by_id[pocket_id],
                                         literal_string(std::move(text).value()));
    }

    for (std::uint32_t native_id = 0; native_id <= 536U; ++native_id) {
        const std::string& key = item_key_by_id[native_id];
        const std::uint32_t member_id = member_by_identity[native_id];
        const std::vector<std::byte>& bytes = members.item_data[member_id];
        auto decoded_row =
            decode_row(std::span<const std::byte>(bytes.data(), bytes.size()), operation);
        if (!decoded_row)
            return Result<LiteralValue>::failure(decoded_row.error());
        const DecodedRow& decoded = decoded_row.value();
        const std::string& pocket_key = pocket_by_id[decoded.field_pocket];
        if (pocket_key.empty())
            return Result<LiteralValue>::failure(
                invalid("source item identity selects an unknown pocket"));
        const bool is_machine = native_id >= operation.first_tm && native_id <= operation.last_hm;
        const bool is_berry =
            native_id >= operation.first_berry && native_id <= operation.last_berry;
        const bool is_mail = native_id >= operation.first_mail && native_id <= operation.last_mail;
        if ((pocket_key == "tmhm") != is_machine || (pocket_key == "berries") != is_berry ||
            (pocket_key == "mail") != is_mail)
            return Result<LiteralValue>::failure(
                invalid("source item identity disagrees on pocket membership"));
        const bool is_hm = native_id >= operation.first_hm && native_id <= operation.last_hm;
        std::string held_form_effect = "none";
        if (native_id == operation.griseous_orb_id) {
            held_form_effect = "griseous_orb";
        } else if (native_id >= operation.first_plate && native_id <= operation.last_plate) {
            held_form_effect = "arceus_plate";
        }
        auto name = require_text(1U, native_id, "item name", native_id);
        auto indefinite = require_text(2U, native_id, "item indefinite name", native_id);
        auto plural = require_text(3U, native_id, "item plural name", native_id);
        if (!name || !indefinite || !plural)
            return Result<LiteralValue>::failure(!name         ? name.error()
                                                 : !indefinite ? indefinite.error()
                                                               : plural.error());
        if (native_id >= banks[0].size())
            return Result<LiteralValue>::failure(
                invalid("source item identity has no description"));
        const std::optional<std::int32_t> mood =
            moods.contains(key) ? std::optional<std::int32_t>(moods[key]) : std::nullopt;
        auto party_use = normalize_party_use(key, pocket_key, is_machine, decoded, mood,
                                             form_change_keys, operation);
        if (!party_use)
            return Result<LiteralValue>::failure(party_use.error());
        const bool battle_only = party_use.value().battle_only;

        const auto binding = bindings.find(key);
        if (binding == bindings.end())
            return Result<LiteralValue>::failure(invalid("item has no held behavior binding"));
        if (binding->second.native_id != native_id)
            return Result<LiteralValue>::failure(invalid("item held binding identity disagrees"));
        LiteralValue held_behavior = LiteralValue{false};
        if (binding->second.behavior != "held") {
            held_behavior = literal_record(
                {{"key", literal_string(binding->second.behavior)},
                 {"params", literal_record({{"nativeId", literal_number(native_id)},
                                            {"holdEffect", literal_number(decoded.hold_effect)},
                                            {"modifier", literal_number(decoded.hold_param)}})}});
        } else if (pocket_key == "key_items" || is_hm) {
            held_behavior = literal_record(
                {{"key", literal_string("no_hold")},
                 {"params", literal_record({{"nativeId", literal_number(native_id)}})}});
        } else {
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
            held_behavior = literal_record(
                {{"key", literal_string(effect_key)},
                 {"params", literal_record({{"nativeId", literal_number(native_id)},
                                            {"holdEffect", literal_number(decoded.hold_effect)},
                                            {"modifier", literal_number(decoded.hold_param)}})}});
        }

        std::optional<LiteralValue> direct_use;
        if (direct_use_repel_keys.contains(key)) {
            if (decoded.field_use_func != 19U)
                return Result<LiteralValue>::failure(
                    Error{ErrorCode::invalid_input,
                          "item " + key + " carries an unexpected field use function"});
            if (decoded.hold_param == 0U)
                return Result<LiteralValue>::failure(Error{
                    ErrorCode::invalid_input, "item " + key + " carries no repel step count"});
            direct_use = literal_record(
                {{"kind", literal_string("repel")}, {"steps", literal_number(decoded.hold_param)}});
        } else if (const auto flute = direct_use_flutes.find(key);
                   flute != direct_use_flutes.end()) {
            direct_use = literal_record(
                {{"kind", literal_string("flute")}, {"flute", literal_string(flute->second)}});
        } else if (direct_use_honey_keys.contains(key)) {
            direct_use = literal_record({{"kind", literal_string("honey")}});
        }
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
            {"isBall", literal_boolean(ball_ids.contains(native_id))},
            {"isJohtoBall", literal_boolean(johto_ball_ids.contains(native_id))},
            {"friendshipBoost",
             literal_boolean(decoded.hold_effect == operation.hold_friendship_up)},
            {"icon", literal_string(key)},
            {"isHm", literal_boolean(is_hm)},
            {"canHold",
             literal_boolean(pocket_key != "key_items" && pocket_key != "mail" && !is_hm)},
            {"heldFormEffect", literal_string(held_form_effect)},
            {"partyUse", std::move(party_use).value().record},
        };
        if (direct_use.has_value()) {
            const auto field_use_it =
                std::find_if(fields.begin(), fields.end(),
                             [](const auto& entry) { return entry.first == "fieldUseFunc"; });
            fields.insert(field_use_it + 1, {"directUse", std::move(*direct_use)});
        }
        if (native_id == operation.full_restore_id)
            fields.emplace_back("lowHpOnly", literal_boolean(true));
        if (is_machine) {
            const std::uint32_t index = native_id - operation.first_tm;
            const auto found = machine_by_index.find(index);
            if (found == machine_by_index.end())
                return Result<LiteralValue>::failure(invalid("item machine move is missing"));
            fields.emplace_back("tmhmMoveNativeId", literal_number(found->second));
        }
        if (is_berry) {
            auto berry_name =
                require_text(5U, native_id - operation.first_berry, "berry name", native_id);
            if (!berry_name)
                return Result<LiteralValue>::failure(berry_name.error());
            fields.emplace_back("berryNameSingular",
                                literal_string(std::string(berry_name.value())));
            fields.emplace_back("berryNamePlural", literal_string(std::move(berry_name).value()));
        }
        fields.emplace_back("heldBehavior", std::move(held_behavior));
        if (battle_only)
            fields.emplace_back("battleUse", battle_use_record(decoded.party));
        FieldList natural_gift{{"power", literal_number(decoded.natural_gift_power)},
                               {"typeId", literal_number(decoded.natural_gift_type)}};
        if (type_by_id.contains(decoded.natural_gift_type))
            natural_gift.emplace_back("type",
                                      literal_string(type_by_id[decoded.natural_gift_type]));
        fields.emplace_back("fling",
                            literal_record({{"effect", literal_number(decoded.fling_effect)},
                                            {"power", literal_number(decoded.fling_power)}}));
        fields.emplace_back("naturalGift", literal_record(std::move(natural_gift)));
        item_entries.emplace_back(key, literal_record(std::move(fields)));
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
        {{"schema", literal_string("g4-item-provenance-v1")},
         {"source", literal_record({{"repo", literal_string(operation.provenance_repo)}})},
         {"rom", literal_record({{"version", literal_string(operation.version_id)},
                                 {"sha1", literal_string(std::string(rom_sha1))}})}}));
}

namespace {

// Member unwrap mirrors the oracle loader envelope rule: an 0x10/0x11 lead
// with a nonzero declared length selects LZ10/LZ11 decoding.
Result<std::vector<std::byte>> unwrap_icon_member(const std::vector<std::byte>& stored) {
    const bool plausible =
        stored.size() >= 5U &&
        (stored.front() == std::byte{0x10} || stored.front() == std::byte{0x11}) &&
        (std::to_integer<unsigned>(stored[1]) | (std::to_integer<unsigned>(stored[2]) << 8U) |
         (std::to_integer<unsigned>(stored[3]) << 16U)) != 0U;
    if (!plausible)
        return Result<std::vector<std::byte>>::success(stored);
    if (stored.front() == std::byte{0x11})
        return codec::decode_lz11(std::span<const std::byte>(stored));
    return codec::decode_lz10(std::span<const std::byte>(stored));
}

std::size_t opaque_count(const std::vector<std::uint8_t>& pixels) {
    std::size_t count = 0;
    for (std::size_t index = 3; index < pixels.size(); index += 4U)
        if (pixels[index] != 0U)
            ++count;
    return count;
}

} // namespace

Result<ItemIconsResult> assemble_icons(const ItemsOperation& operation,
                                       std::span<const std::vector<std::byte>> icon_members) {
    constexpr std::uint32_t cell_size = 32U;
    if (icon_members.size() <= 1U || operation.icon_graphics.size() != 537U)
        return Result<ItemIconsResult>::failure(invalid("item icon inputs are invalid"));
    auto cell_bytes = unwrap_icon_member(icon_members[1]);
    if (!cell_bytes)
        return Result<ItemIconsResult>::failure(cell_bytes.error());
    auto cells_decoded = nitro::g2d::decode_ncer(cell_bytes.value());
    if (!cells_decoded || cells_decoded.value().cells.size() != 1U ||
        cells_decoded.value().cells.front().objects.size() != 1U ||
        cells_decoded.value().cells.front().objects.front().width != cell_size ||
        cells_decoded.value().cells.front().objects.front().height != cell_size ||
        cells_decoded.value().cells.front().objects.front().palette != 0U)
        return Result<ItemIconsResult>::failure(
            invalid("item icon shared cell is not the 32x32 palette-0 OBJ"));
    std::map<std::uint32_t, std::string> key_by_native;
    for (const auto& row : operation.item_keys)
        key_by_native[row.native_id] = row.key;
    struct Selection final {
        std::string key;
        std::uint32_t ncgr = 0;
        std::uint32_t nclr = 0;
        std::size_t combo = 0;
        std::size_t cell = 0;
    };
    std::vector<Selection> selections;
    selections.reserve(operation.icon_graphics.size());
    for (const auto& graphic : operation.icon_graphics) {
        const auto key = key_by_native.find(graphic.native_id);
        if (key == key_by_native.end())
            return Result<ItemIconsResult>::failure(invalid("item icon key is missing"));
        selections.push_back(Selection{key->second, graphic.ncgr, graphic.nclr, 0U, 0U});
    }
    std::sort(selections.begin(), selections.end(),
              [](const Selection& left, const Selection& right) { return left.key < right.key; });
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
    std::vector<std::vector<std::uint8_t>> pixels_by_combo;
    pixels_by_combo.reserve(combos.size());
    for (const auto& [ncgr_id, nclr_id] : combos) {
        if (ncgr_id >= icon_members.size() || nclr_id >= icon_members.size())
            return Result<ItemIconsResult>::failure(invalid("item icon member is absent"));
        auto char_bytes = unwrap_icon_member(icon_members[ncgr_id]);
        if (!char_bytes)
            return Result<ItemIconsResult>::failure(char_bytes.error());
        auto character = nitro::g2d::decode_ncgr(char_bytes.value());
        if (!character || character.value().depth != 3U ||
            character.value().tiles.size() != cell_size * cell_size / 2U)
            return Result<ItemIconsResult>::failure(
                invalid("item icon is not a complete 4bpp frame"));
        auto palette_bytes = unwrap_icon_member(icon_members[nclr_id]);
        if (!palette_bytes)
            return Result<ItemIconsResult>::failure(palette_bytes.error());
        auto palette = nitro::g2d::decode_nclr(palette_bytes.value());
        if (!palette || palette.value().colors.size() < 16U)
            return Result<ItemIconsResult>::failure(invalid("item icon palette is incomplete"));
        std::vector<std::uint8_t> pixels(cell_size * cell_size * 4U, 0U);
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
                            (static_cast<std::size_t>(y) * cell_size + tx * 8U + col * 2U + half) *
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
    std::vector<std::vector<std::uint8_t>> cells;
    std::map<std::vector<std::uint8_t>, std::size_t> cell_of_pixels;
    std::map<std::string, std::size_t> cell_of_selector;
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
            std::copy(source_row, source_row + cell_size * 4U, destination_row);
        }
    }
    std::size_t visible = 0;
    for (const auto& cell : cells)
        visible += opaque_count(cell);
    if (visible == 0U)
        return Result<ItemIconsResult>::failure(invalid("item icon atlas is blank"));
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
        literal_record({{"schema", literal_string("g4-item-icons-v1")},
                        {"atlas", literal_string(operation.icons.path)},
                        {"entries", literal_record(std::move(entries))},
                        {"representative", literal_array(std::move(representative_values))}});
    return Result<ItemIconsResult>::success(ItemIconsResult{std::move(manifest), std::move(image)});
}

} // namespace portemon::runtime::producer::items
