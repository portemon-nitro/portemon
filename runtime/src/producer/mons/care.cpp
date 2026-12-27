// Checked pokemon-care catalog normalization for hgss.pokemon_care.
#include "runtime/src/producer/mons/care.hpp"

#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/ui/messages.hpp"

#include <algorithm>
#include <map>
#include <set>

namespace portemon::runtime::producer::care {
namespace {

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

using FieldList = std::vector<std::pair<std::string, LiteralValue>>;

// Shared literal builders from operation_support.
using operation_detail::literal_array;
using operation_detail::literal_number;
using operation_detail::literal_record;
using operation_detail::literal_string;

bool is_blank(const std::string& text) {
    for (char character : text) {
        switch (character) {
        case ' ':
        case '\t':
        case '\n':
        case '\v':
        case '\f':
        case '\r':
            break;
        default:
            return false;
        }
    }
    return true;
}

// Trade nickname/OT-name projection: the token stream must carry only glyph
// tokens before its first EOS, mirroring tradeName in the Lua oracle.
Result<std::string> trade_name(const std::vector<std::uint16_t>& words,
                               const std::map<std::uint16_t, std::string>& glyphs) {
    std::string name;
    bool terminated = false;
    for (std::size_t cursor = 0; cursor < words.size();) {
        if (words[cursor] == 0xffffU) {
            if (cursor + 1U >= words.size())
                break;
            if (words[cursor + 1] == 1U) {
                terminated = true;
                break;
            }
            return Result<std::string>::failure(
                invalid(std::string("the trade name carries an unsupported token")));
        }
        const auto found = glyphs.find(words[cursor]);
        if (found == glyphs.end())
            return Result<std::string>::failure(
                invalid(std::string("the trade name carries an unknown glyph")));
        name += found->second;
        ++cursor;
    }
    if (!terminated)
        return Result<std::string>::failure(invalid("the trade name has no terminator"));
    if (is_blank(name))
        return Result<std::string>::failure(invalid("the trade name prints nothing"));
    return Result<std::string>::success(std::move(name));
}

std::uint32_t learnset_row(std::uint32_t member, const PokemonCareOperation& operation) {
    const std::uint32_t base_rows =
        operation.tutor_last_species - operation.tutor_first_species + 1U;
    if (member <= operation.tutor_last_species)
        return member - operation.tutor_first_species;
    return base_rows + member - operation.tutor_bad_egg_species - 1U;
}

Result<std::string> care_species_key(const std::map<std::uint32_t, std::string>& species_by_id,
                                     std::uint32_t id) {
    const auto found = species_by_id.find(id);
    if (found == species_by_id.end())
        return Result<std::string>::failure(
            invalid("unknown species identity " + std::to_string(id)));
    return Result<std::string>::success(found->second);
}

} // namespace

static Result<FieldList>
assemble_egg_species(const PokemonCareOperation& operation, const CareMemberLists& members,
                     const std::map<std::uint32_t, std::string>& species_by_id) {
    // PMS egg-species table: one u16 per species at species * entrySize.
    if (members.egg_species.size() % operation.egg_entry_size != 0U)
        return Result<FieldList>::failure(invalid("the egg-species table is truncated"));
    const std::size_t egg_count = members.egg_species.size() / operation.egg_entry_size;
    if (egg_count <= operation.egg_last_species)
        return Result<FieldList>::failure(
            invalid("the egg-species table ends before its last species"));
    const codec::Reader egg_reader(members.egg_species);
    FieldList egg_species_entries;
    for (std::uint32_t species = operation.egg_first_species; species <= operation.egg_last_species;
         ++species) {
        auto mother = care_species_key(species_by_id, species);
        if (!mother)
            return Result<FieldList>::failure(mother.error());
        const auto egg_id =
            egg_reader.u16le(static_cast<std::size_t>(species) * operation.egg_entry_size);
        if (!egg_id)
            return Result<FieldList>::failure(egg_id.error());
        auto egg = care_species_key(species_by_id, egg_id.value());
        if (!egg)
            return Result<FieldList>::failure(egg.error());
        egg_species_entries.emplace_back(std::move(mother).value(),
                                         literal_string(std::move(egg).value()));
    }
    return Result<FieldList>::success(std::move(egg_species_entries));
}

static Result<FieldList>
assemble_egg_moves(const PokemonCareOperation& operation, const CareMemberLists& members,
                   const std::map<std::uint32_t, std::string>& species_by_id,
                   const std::map<std::uint32_t, std::string>& moves_by_id) {
    // Egg-move list: headers above headerBase open each species block.
    if (operation.egg_moves_member >= members.egg_moves.size())
        return Result<FieldList>::failure(invalid("the egg-move archive has no list member"));
    const std::span<const std::byte> egg_move_bytes = members.egg_moves[operation.egg_moves_member];
    if (egg_move_bytes.size() % 2U != 0U)
        return Result<FieldList>::failure(invalid("the egg-move list has a halfword remainder"));
    const codec::Reader egg_move_reader(egg_move_bytes);
    const std::size_t move_count = egg_move_bytes.size() / 2U;
    const std::size_t scan_limit = std::min<std::size_t>(move_count, operation.egg_scan_limit);
    FieldList egg_move_entries;
    std::set<std::string> egg_move_species;
    std::size_t index = 0;
    while (index < scan_limit) {
        const auto header = egg_move_reader.u16le(index * 2U);
        if (!header)
            return Result<FieldList>::failure(header.error());
        if (header.value() <= operation.egg_header_base)
            return Result<FieldList>::failure(
                invalid("the egg-move list starts without a species header"));
        const std::uint32_t species_id = header.value() - operation.egg_header_base;
        const auto species = care_species_key(species_by_id, species_id);
        if (!species)
            return Result<FieldList>::failure(species.error());
        if (!egg_move_species.insert(species.value()).second)
            return Result<FieldList>::failure(invalid("the egg-move list repeats a species block"));
        const std::string& species_name = species.value();
        std::vector<LiteralValue> moves;
        ++index;
        moves.reserve(std::min<std::size_t>(operation.egg_max_moves, move_count - index));
        while (index < move_count && moves.size() < operation.egg_max_moves) {
            const auto move_id = egg_move_reader.u16le(index * 2U);
            if (!move_id)
                return Result<FieldList>::failure(move_id.error());
            if (move_id.value() > operation.egg_header_base)
                break;
            const auto found = moves_by_id.find(move_id.value());
            if (found == moves_by_id.end())
                return Result<FieldList>::failure(
                    invalid("the egg-move list references an unknown move"));
            moves.push_back(literal_string(found->second));
            ++index;
        }
        if (moves.empty())
            return Result<FieldList>::failure(invalid("an egg-move block names no move"));
        if (index < move_count && moves.size() == operation.egg_max_moves) {
            const auto next = egg_move_reader.u16le(index * 2U);
            if (!next)
                return Result<FieldList>::failure(next.error());
            if (next.value() <= operation.egg_header_base)
                return Result<FieldList>::failure(
                    invalid("an egg-move block exceeds the source block width"));
        }
        egg_move_entries.emplace_back(species_name, literal_array(std::move(moves)));
    }
    return Result<FieldList>::success(std::move(egg_move_entries));
}

Result<std::vector<LiteralValue>> static assemble_trades(
    const PokemonCareOperation& operation, const CareMemberLists& members,
    const std::map<std::uint32_t, std::string>& species_by_id,
    const std::map<std::uint32_t, std::string>& items_by_id,
    const std::map<std::uint32_t, std::string>& languages,
    std::span<const messages::LabeledMessage> trade_bank,
    const std::map<std::uint16_t, std::string>& glyph_map) {
    // NPC trade table.
    if (members.trades.size() < operation.trade_count)
        return Result<std::vector<LiteralValue>>::failure(
            invalid("the trade archive is short its records"));
    std::vector<LiteralValue> trades;
    trades.reserve(operation.trade_count);
    for (std::uint32_t trade_id = 0; trade_id < operation.trade_count; ++trade_id) {
        const std::span<const std::byte> bytes = members.trades[trade_id];
        if (bytes.size() < operation.trade_entry_size)
            return Result<std::vector<LiteralValue>>::failure(
                invalid("the trade record is shorter than its source layout"));
        const codec::Reader reader(bytes);
        std::array<std::uint32_t, 21> columns{};
        for (std::uint32_t col = 0; col < columns.size(); ++col) {
            const auto value = reader.u32le(static_cast<std::size_t>(col) * 4U);
            if (!value)
                return Result<std::vector<LiteralValue>>::failure(value.error());
            columns[col] = value.value();
        }
        auto offered = care_species_key(species_by_id, columns[0]);
        auto requested = care_species_key(species_by_id, columns[19]);
        if (!offered || !requested)
            return Result<std::vector<LiteralValue>>::failure(!offered ? offered.error()
                                                                       : requested.error());
        const auto held = items_by_id.find(columns[15]);
        if (held == items_by_id.end())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("the trade record names an unknown held item"));
        const auto language = languages.find(columns[18]);
        if (language == languages.end())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("the trade record names an unknown language"));
        if (columns[16] != 0U && columns[16] != 1U)
            return Result<std::vector<LiteralValue>>::failure(
                invalid("the trade record names an unknown OT gender"));
        const auto nickname_index = trade_id;
        const auto ot_index = trade_id + operation.trade_ot_name_offset;
        if (nickname_index >= trade_bank.size() || ot_index >= trade_bank.size())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("the trade name index is missing"));
        auto nickname = trade_name(trade_bank[nickname_index].words, glyph_map);
        auto ot_name = trade_name(trade_bank[ot_index].words, glyph_map);
        if (!nickname || !ot_name)
            return Result<std::vector<LiteralValue>>::failure(!nickname ? nickname.error()
                                                                        : ot_name.error());
        std::vector<LiteralValue> ivs{literal_number(columns[1]), literal_number(columns[2]),
                                      literal_number(columns[3]), literal_number(columns[4]),
                                      literal_number(columns[5]), literal_number(columns[6])};
        trades.push_back(
            literal_record({{"offeredSpecies", literal_string(std::move(offered).value())},
                            {"requestedSpecies", literal_string(std::move(requested).value())},
                            {"personality", literal_number(columns[14])},
                            {"otId", literal_number(columns[8])},
                            {"ivs", literal_record({{"hp", std::move(ivs[0])},
                                                    {"attack", std::move(ivs[1])},
                                                    {"defense", std::move(ivs[2])},
                                                    {"speed", std::move(ivs[3])},
                                                    {"specialAttack", std::move(ivs[4])},
                                                    {"specialDefense", std::move(ivs[5])}})},
                            {"contest", literal_record({{"cool", literal_number(columns[9])},
                                                        {"beauty", literal_number(columns[10])},
                                                        {"cute", literal_number(columns[11])},
                                                        {"smart", literal_number(columns[12])},
                                                        {"tough", literal_number(columns[13])}})},
                            {"heldItem", literal_string(held->second)},
                            {"otGender", literal_number(columns[16])},
                            {"language", literal_string(language->second)},
                            {"nickname", literal_string(std::move(nickname).value())},
                            {"otName", literal_string(std::move(ot_name).value())},
                            {"unusedFlag", literal_number(columns[20])}}));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(trades));
}

static Result<FieldList>
assemble_learnsets(const PokemonCareOperation& operation, const CareMemberLists& members,
                   const std::map<std::uint32_t, std::string>& species_by_id) {
    // Per-species tutor compatibility.
    const std::size_t expected_learnsets =
        (static_cast<std::size_t>(operation.tutor_species_count) - 2U) * operation.tutor_entry_size;
    if (members.tutor_learnsets.size() != expected_learnsets)
        return Result<FieldList>::failure(
            invalid("the move tutor table is not one row per species"));
    std::map<std::uint32_t, std::map<std::uint32_t, std::uint32_t>> form_members;
    for (const CareFormMember& row : operation.form_members) {
        if (row.member < operation.tutor_first_species ||
            row.member > operation.tutor_last_form_species)
            return Result<FieldList>::failure(invalid("the tutor row member is out of range"));
        form_members[row.species_id][row.form] = row.member;
    }
    std::vector<std::string> tutor_inventory_moves;
    tutor_inventory_moves.reserve(operation.tutor_moves.size());
    for (const CareTutorMove& row : operation.tutor_moves)
        tutor_inventory_moves.push_back(row.move);
    FieldList learnset_entries;
    for (std::uint32_t species = operation.tutor_first_species;
         species <= operation.tutor_last_species; ++species) {
        auto species_name = care_species_key(species_by_id, species);
        if (!species_name)
            return Result<FieldList>::failure(species_name.error());
        const auto forms = form_members.find(species);
        if (forms == form_members.end() || forms->second.empty())
            return Result<FieldList>::failure(
                invalid("the tutor table misses a species form plan"));
        std::uint32_t max_form = 0;
        for (const auto& [form, member] : forms->second) {
            max_form = std::max(max_form, form);
            (void)member;
        }
        for (std::uint32_t form = 0; form <= max_form; ++form)
            if (!forms->second.contains(form))
                return Result<FieldList>::failure(invalid("the tutor form plan is not dense"));
        std::map<std::uint32_t, std::vector<LiteralValue>> form_moves;
        for (std::uint32_t form = 0; form <= max_form; ++form) {
            const std::uint32_t member = forms->second.find(form)->second;
            const std::size_t offset = static_cast<std::size_t>(learnset_row(member, operation)) *
                                       operation.tutor_entry_size;
            std::vector<LiteralValue> learnable;
            for (std::size_t bit = 0; bit < tutor_inventory_moves.size(); ++bit) {
                const std::size_t at = offset + bit / 8U;
                if (at >= members.tutor_learnsets.size())
                    return Result<FieldList>::failure(invalid("the tutor row exceeds its table"));
                const std::uint8_t byte =
                    std::to_integer<std::uint8_t>(members.tutor_learnsets[at]);
                if (((byte >> (bit % 8U)) & 1U) == 1U)
                    learnable.push_back(literal_string(tutor_inventory_moves[bit]));
            }
            if (form == 0U) {
                form_moves[1U] = learnable;
            } else if (member != species) {
                form_moves[form + 1U] = learnable;
            }
        }
        const std::uint32_t max_key = form_moves.rbegin()->first;
        std::vector<LiteralValue> rows;
        for (std::uint32_t key = 1U; key <= max_key; ++key) {
            const auto found = form_moves.find(key);
            if (found == form_moves.end())
                return Result<FieldList>::failure(invalid("the tutor form lists stay dense"));
            rows.push_back(literal_array(std::move(found->second)));
        }
        learnset_entries.emplace_back(std::move(species_name).value(),
                                      literal_array(std::move(rows)));
    }
    return Result<FieldList>::success(std::move(learnset_entries));
}

Result<LiteralValue> assemble_catalog(const PokemonCareOperation& operation,
                                      const CareMemberLists& members) {
    // The decoder owns key uniqueness; assembly builds the lookup tables.
    std::map<std::uint32_t, std::string> species_by_id;
    for (const MonCatalogKey& row : operation.species_keys) {
        species_by_id[row.native_id] = row.key;
    }
    std::map<std::uint32_t, std::string> moves_by_id;
    for (const MonCatalogKey& row : operation.move_keys) {
        moves_by_id[row.native_id] = row.key;
    }
    std::map<std::uint32_t, std::string> items_by_id;
    for (const MonCatalogKey& row : operation.item_keys) {
        items_by_id[row.native_id] = row.key;
    }

    auto egg_species_entries = assemble_egg_species(operation, members, species_by_id);
    if (!egg_species_entries)
        return Result<LiteralValue>::failure(egg_species_entries.error());

    auto egg_move_entries = assemble_egg_moves(operation, members, species_by_id, moves_by_id);
    if (!egg_move_entries)
        return Result<LiteralValue>::failure(egg_move_entries.error());

    // Source incense pairs.
    std::vector<LiteralValue> incense;
    incense.reserve(operation.incense_rows.size());
    for (const CareIncenseRow& row : operation.incense_rows) {
        incense.push_back(literal_record({{"baby", literal_string(row.baby)},
                                          {"item", literal_string(row.item)},
                                          {"parent", literal_string(row.parent)}}));
    }
    if (incense.empty())
        return Result<LiteralValue>::failure(invalid("the incense table carries no rows"));

    // Message bank for trade names.
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(operation.glyphs.size());
    for (const ItemsGlyph& glyph : operation.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    std::vector<messages::TextControl> controls;
    controls.reserve(operation.text_controls.size());
    for (const ItemsTextControl& control : operation.text_controls)
        controls.push_back(messages::TextControl{control.code, control.name});
    if (operation.trade_messages_member >= members.messages.size())
        return Result<LiteralValue>::failure(invalid("the trade message bank is missing"));
    auto trade_bank = messages::decode_labeled_bank(
        members.messages[operation.trade_messages_member], glyphs, controls);
    if (!trade_bank)
        return Result<LiteralValue>::failure(trade_bank.error());
    std::map<std::uint16_t, std::string> glyph_map;
    for (const ItemsGlyph& glyph : operation.glyphs)
        glyph_map[glyph.code] = glyph.text;
    std::map<std::uint32_t, std::string> languages;
    for (const CareTradeLanguage& row : operation.trade_languages)
        languages.emplace(row.id, row.name);

    auto trades = assemble_trades(operation, members, species_by_id, items_by_id, languages,
                                  trade_bank.value(), glyph_map);
    if (!trades)
        return Result<LiteralValue>::failure(trades.error());

    // Move-tutor inventory.
    std::vector<LiteralValue> tutor_moves;
    tutor_moves.reserve(operation.tutor_moves.size());
    for (const CareTutorMove& row : operation.tutor_moves) {
        tutor_moves.push_back(literal_record({{"move", literal_string(row.move)},
                                              {"cost", literal_number(row.cost)},
                                              {"npc", literal_string(row.npc)}}));
    }
    if (tutor_moves.empty())
        return Result<LiteralValue>::failure(invalid("the tutor inventory carries no rows"));

    auto learnset_entries = assemble_learnsets(operation, members, species_by_id);
    if (!learnset_entries)
        return Result<LiteralValue>::failure(learnset_entries.error());

    return Result<LiteralValue>::success(literal_record(
        {{"schema", literal_string(std::string(schema_ids::pokemon_care_catalog_schema))},
         {"eggSpecies", literal_record(std::move(egg_species_entries).value())},
         {"eggMoves", literal_record(std::move(egg_move_entries).value())},
         {"incense", literal_array(std::move(incense))},
         {"trades", literal_array(std::move(trades).value())},
         {"tutors",
          literal_record({{"moves", literal_array(std::move(tutor_moves))},
                          {"learnsets", literal_record(std::move(learnset_entries).value())}})}}));
}

} // namespace portemon::runtime::producer::care
