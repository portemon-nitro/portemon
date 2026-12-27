// Checked move battle-fact normalization for the closed hgss.battle_data operation.
#include "runtime/src/producer/battle/data.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"

#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/model/catalog.hpp"
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <map>
#include <set>
#include <utility>

namespace portemon::runtime::producer::battle {
namespace {

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

using FieldList = std::vector<std::pair<std::string, LiteralValue>>;

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::uint32_t value) {
    return LiteralValue{static_cast<double>(value)};
}

LiteralValue literal_number(std::int32_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue literal_boolean(bool value) { return LiteralValue{value}; }

LiteralValue literal_record(FieldList fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back(LiteralEntry{LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

Result<LiteralValue> encode_move(std::uint32_t move_id, const std::string& key,
                                 const model::MoveRecord& decoded, const std::string& category_key,
                                 const std::string& type_key, const std::string& name,
                                 const std::string& description,
                                 const BattleDataMoveBinding& binding) {
    if (binding.key != key || binding.params_native_id != move_id)
        return Result<LiteralValue>::failure(invalid("move battle binding identity disagrees"));
    FieldList flags{{"dealsDamage", literal_boolean(decoded.power > 0U)},
                    {"checksAccuracy", literal_boolean(decoded.accuracy > 0U)},
                    {"contact", literal_boolean((decoded.flags & 1U) != 0U)},
                    {"protectable", literal_boolean((decoded.flags & 2U) != 0U)},
                    {"reflectable", literal_boolean((decoded.flags & 4U) != 0U)},
                    {"snatchable", literal_boolean((decoded.flags & 8U) != 0U)},
                    {"flinchEligible", literal_boolean((decoded.flags & 32U) != 0U)},
                    {"mirrorable", literal_boolean((decoded.flags & 16U) != 0U)}};
    return Result<LiteralValue>::success(literal_record(
        {{"nativeId", literal_number(move_id)},
         {"name", literal_string(name)},
         {"description", literal_string(description)},
         {"effect", literal_number(decoded.effect)},
         {"category", literal_string(category_key)},
         {"power", literal_number(decoded.power)},
         {"moveType", literal_string(type_key)},
         {"accuracy", literal_number(decoded.accuracy)},
         {"basePp", literal_number(decoded.base_pp)},
         {"effectChance", literal_number(decoded.effect_chance)},
         {"range", literal_number(decoded.range)},
         {"priority", literal_number(static_cast<std::int32_t>(decoded.priority))},
         {"behavior",
          literal_record({{"key", literal_string(binding.behavior)},
                          {"params", literal_record({{"nativeId", literal_number(move_id)}})}})},
         {"target", literal_string("range_" + std::to_string(decoded.range))},
         {"flags", literal_record(std::move(flags))}}));
}

[[nodiscard]] Result<std::monostate>
validate_move_keys(const BattleDataOperation& operation,
                   std::map<std::uint32_t, std::string>& move_key_by_id) {
    std::set<std::string> move_key_set;
    for (const MonCatalogKey& row : operation.move_keys) {
        if (row.key.empty() || !move_key_set.insert(row.key).second ||
            !move_key_by_id.emplace(row.native_id, row.key).second)
            return Result<std::monostate>::failure(invalid("battle-data move keys are invalid"));
    }
    if (move_key_by_id.empty() || move_key_by_id.begin()->first != 1U)
        return Result<std::monostate>::failure(invalid("battle-data move keys must start at 1"));
    const std::uint32_t last_move = move_key_by_id.rbegin()->first;
    for (std::uint32_t native_id = 1; native_id <= last_move; ++native_id) {
        if (!move_key_by_id.contains(native_id))
            return Result<std::monostate>::failure(
                invalid("source move identity has no semantic key"));
    }

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
validate_move_bindings(const BattleDataOperation& operation,
                       std::map<std::uint32_t, BattleDataMoveBinding>& bindings) {
    for (const BattleDataMoveBinding& row : operation.move_bindings) {
        if (row.key.empty() || row.behavior.empty() || !bindings.emplace(row.native_id, row).second)
            return Result<std::monostate>::failure(
                invalid("battle-data move bindings are invalid"));
    }

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
validate_category_keys(const BattleDataOperation& operation,
                       std::map<std::uint32_t, std::string>& category_by_id) {
    for (const MonCatalogKey& row : operation.damage_categories) {
        if (row.key.empty() || !category_by_id.emplace(row.native_id, row.key).second)
            return Result<std::monostate>::failure(
                invalid("battle-data damage categories are invalid"));
    }
    if (category_by_id.size() != 3U || !category_by_id.contains(0U) ||
        !category_by_id.contains(1U) || !category_by_id.contains(2U))
        return Result<std::monostate>::failure(
            invalid("battle-data damage categories must cover 0..2"));

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
validate_type_keys(const BattleDataOperation& operation,
                   std::map<std::uint32_t, std::string>& type_by_id) {
    for (const MonCatalogKey& row : operation.type_keys) {
        if (row.key.empty() || !type_by_id.emplace(row.native_id, row.key).second)
            return Result<std::monostate>::failure(invalid("battle-data type keys are invalid"));
    }
    if (type_by_id.size() != 18U)
        return Result<std::monostate>::failure(invalid("battle-data type keys must cover 0..17"));
    for (std::uint32_t native_id = 0; native_id < 18U; ++native_id) {
        if (!type_by_id.contains(native_id))
            return Result<std::monostate>::failure(
                invalid("source type identity has no semantic key"));
    }

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
decode_message_banks(const BattleDataOperation& operation, const BattleDataMemberLists& members,
                     const std::vector<messages::Glyph>& glyphs,
                     const std::vector<messages::TextControl>& controls,
                     std::array<std::vector<std::string>, 2>& banks) {
    for (std::size_t role = 0; role < banks.size(); ++role) {
        const std::uint32_t member_id = operation.message_bank_ids[role];
        if (member_id >= members.messages.size())
            return Result<std::monostate>::failure(invalid("battle-data message bank is missing"));
        const std::vector<std::byte>& bytes = members.messages[member_id];
        auto decoded = messages::decode_text_bank(
            std::span<const std::byte>(bytes.data(), bytes.size()), glyphs, controls);
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        if (decoded.value().size() != operation.message_counts[role])
            return Result<std::monostate>::failure(
                invalid("battle-data message bank count disagrees with config"));
        banks[role] = std::move(decoded).value();
    }

    return Result<std::monostate>::success();
}

[[nodiscard]] Result<std::monostate>
encode_move_entries(const BattleDataOperation&, const BattleDataMemberLists& members,
                    std::map<std::uint32_t, std::string>& move_key_by_id,
                    const std::map<std::uint32_t, BattleDataMoveBinding>& bindings,
                    const std::map<std::uint32_t, std::string>& category_by_id,
                    const std::map<std::uint32_t, std::string>& type_by_id,
                    const std::array<std::vector<std::string>, 2>& banks, FieldList& move_entries) {
    const std::uint32_t last_move = move_key_by_id.rbegin()->first;
    move_entries.reserve(last_move);
    for (std::uint32_t move_id = 1; move_id <= last_move; ++move_id) {
        if (move_id >= members.moves.size())
            return Result<std::monostate>::failure(invalid("battle-data move member is missing"));
        const std::vector<std::byte>& bytes = members.moves[move_id];
        auto decoded = model::decode_move(std::span<const std::byte>(bytes.data(), bytes.size()));
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        const model::MoveRecord& record = decoded.value();
        const auto category = category_by_id.find(record.category);
        if (category == category_by_id.end())
            return Result<std::monostate>::failure(
                invalid("battle-data move carries an unknown category"));
        const auto type = type_by_id.find(record.type);
        if (type == type_by_id.end())
            return Result<std::monostate>::failure(
                invalid("battle-data move carries an unknown type"));
        if (move_id >= banks[0].size() || banks[0][move_id].empty())
            return Result<std::monostate>::failure(invalid("battle-data move has no name"));
        if (move_id >= banks[1].size())
            return Result<std::monostate>::failure(invalid("battle-data move has no description"));
        const auto binding = bindings.find(move_id);
        if (binding == bindings.end())
            return Result<std::monostate>::failure(
                invalid("battle-data move has no behavior binding"));
        auto encoded =
            encode_move(move_id, move_key_by_id[move_id], record, category->second, type->second,
                        banks[0][move_id], banks[1][move_id], binding->second);
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        move_entries.emplace_back(move_key_by_id[move_id], std::move(encoded).value());
    }

    return Result<std::monostate>::success();
}

} // namespace

Result<LiteralValue> assemble_catalog(const BattleDataOperation& operation,
                                      const BattleDataMemberLists& members) {
    std::map<std::uint32_t, std::string> move_key_by_id;
    if (auto checked = validate_move_keys(operation, move_key_by_id); !checked)
        return Result<LiteralValue>::failure(checked.error());
    std::map<std::uint32_t, BattleDataMoveBinding> bindings;
    if (auto checked = validate_move_bindings(operation, bindings); !checked)
        return Result<LiteralValue>::failure(checked.error());
    std::map<std::uint32_t, std::string> category_by_id;
    if (auto checked = validate_category_keys(operation, category_by_id); !checked)
        return Result<LiteralValue>::failure(checked.error());
    std::map<std::uint32_t, std::string> type_by_id;
    if (auto checked = validate_type_keys(operation, type_by_id); !checked)
        return Result<LiteralValue>::failure(checked.error());
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(operation.glyphs.size());
    for (const ItemsGlyph& glyph : operation.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    std::vector<messages::TextControl> controls;
    controls.reserve(operation.text_controls.size());
    for (const ItemsTextControl& control : operation.text_controls)
        controls.push_back(messages::TextControl{control.code, control.name});
    std::array<std::vector<std::string>, 2> banks{};
    if (auto checked = decode_message_banks(operation, members, glyphs, controls, banks); !checked)
        return Result<LiteralValue>::failure(checked.error());
    FieldList move_entries;
    if (auto checked = encode_move_entries(operation, members, move_key_by_id, bindings,
                                           category_by_id, type_by_id, banks, move_entries);
        !checked)
        return Result<LiteralValue>::failure(checked.error());
    std::sort(move_entries.begin(), move_entries.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    return Result<LiteralValue>::success(
        literal_record({{"schema", literal_string(std::string(schema_ids::battle_data_schema))},
                        {"version", literal_record({{"id", literal_string(operation.version_id)}})},
                        {"moves", literal_record(std::move(move_entries))}}));
}

} // namespace portemon::runtime::producer::battle
