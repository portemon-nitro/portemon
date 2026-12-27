// Pokedex data catalog assembly: see pokedex_data.hpp for the
// contract. Table layouts mirror PokedexCatalogCompiler.lua exactly:
// entry-indexed species slots (entry e carries species e), bounded
// member sizes, terminated habitat lists, inverse cross-checks, and
// gender-invalid empty height slots.
#include "runtime/src/producer/ui/pokedex_data.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"

#include <algorithm>
#include <memory>
#include <optional>
#include <set>
#include <utility>

namespace portemon::runtime::producer::pokedex_data {
namespace {

Error invalid(std::string message) { return Error{ErrorCode::invalid_input, std::move(message)}; }

LiteralValue literal_string(std::string value) { return LiteralValue{std::move(value)}; }

LiteralValue literal_number(std::int64_t value) { return LiteralValue{static_cast<double>(value)}; }

LiteralValue literal_bool(bool value) { return LiteralValue{value}; }

LiteralValue literal_array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue literal_record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

using Bytes = std::span<const std::byte>;

std::uint16_t read_u16(Bytes bytes, std::size_t offset) {
    return static_cast<std::uint16_t>(std::to_integer<unsigned char>(bytes[offset]) |
                                      (std::to_integer<unsigned char>(bytes[offset + 1U]) << 8U));
}

std::uint32_t read_u32(Bytes bytes, std::size_t offset) {
    return static_cast<std::uint32_t>(std::to_integer<unsigned char>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned char>(bytes[offset + 1U])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned char>(bytes[offset + 2U])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned char>(bytes[offset + 3U])) << 24U);
}

std::int32_t read_s16(Bytes bytes, std::size_t offset) {
    const std::uint16_t value = read_u16(bytes, offset);
    return value >= 32768U ? static_cast<std::int32_t>(value) - 65536
                           : static_cast<std::int32_t>(value);
}

std::uint8_t read_byte(Bytes bytes, std::size_t offset) {
    return std::to_integer<unsigned char>(bytes[offset]);
}

struct Measures final {
    Bytes heights;
    Bytes weights;
    Bytes shapes;
    std::array<Bytes, 8> scales{};
};

struct OutdoorRect final {
    std::string region;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
};

struct ProvenanceParts final {
    LiteralValue provenance;
    std::string marker;
};

LiteralValue literal_string_array(const std::vector<std::string>& values) {
    std::vector<LiteralValue> items;
    items.reserve(values.size());
    for (const std::string& value : values)
        items.push_back(literal_string(value));
    return literal_array(std::move(items));
}

LiteralValue literal_string_map(const std::map<std::string, std::vector<std::string>>& lists) {
    std::vector<std::pair<std::string, LiteralValue>> fields;
    fields.reserve(lists.size());
    for (const auto& [name, keys] : lists)
        fields.push_back({name, literal_string_array(keys)});
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue sorts_literal_value(const std::array<std::vector<std::string>, 4>& sorts) {
    return literal_record({
        {"heaviest", literal_string_array(sorts[0])},
        {"lightest", literal_string_array(sorts[1])},
        {"tallest", literal_string_array(sorts[2])},
        {"shortest", literal_string_array(sorts[3])},
    });
}

LiteralValue habitat_sets_record(const std::vector<std::pair<std::string, LiteralValue>>& sets) {
    std::vector<std::pair<std::string, LiteralValue>> fields;
    fields.reserve(sets.size());
    for (const auto& [name, value] : sets)
        fields.push_back({name, value});
    return literal_record(std::move(fields));
}

LiteralValue area_record_name(const PokedexAreaRecordSelection& record) {
    return literal_record({
        {"bankId", literal_number(record.bank_id)},
        {"messageId", literal_number(record.message_id)},
    });
}

LiteralValue form_variant_record(std::uint32_t id, std::uint32_t form,
                                 const std::optional<std::string>& gender) {
    std::vector<std::pair<std::string, LiteralValue>> fields{{"id", literal_number(id)},
                                                             {"form", literal_number(form)}};
    if (gender)
        fields.push_back({"gender", literal_string(*gender)});
    return literal_record(std::move(fields));
}

LiteralValue form_policy_record(bool personality, std::string kind,
                                std::vector<LiteralValue> variants, std::uint32_t default_variant,
                                bool remember_caught) {
    return literal_record({
        {"kind", literal_string(std::move(kind))},
        {"variants", literal_array(std::move(variants))},
        {"defaultVariant", literal_number(default_variant)},
        {"rememberCaughtVariants", literal_bool(remember_caught)},
        {"rememberFirstPersonality", literal_bool(personality)},
    });
}

struct Assembler final {
    const PokedexDataOperation& operation;
    const Archives& archives;
    const std::map<std::string, SpeciesFacts>& species;

    // Catalog assembly state, populated by the sequential parse steps.
    Measures base_measures{};
    Measures origin_measures{};
    std::array<std::vector<std::string>, 4> base_sorts{};
    std::array<std::vector<std::string>, 4> origin_sorts{};
    std::vector<std::string> national{};
    std::vector<std::string> johto{};
    std::vector<std::string> alphabetical{};
    std::map<std::string, std::vector<std::string>> letters{};
    std::map<std::string, std::vector<std::string>> type_lists{};
    std::map<std::string, std::vector<std::string>> shape_lists{};
    std::map<std::string, std::vector<std::string>> origin_shape_lists{};
    std::vector<LiteralValue> slider_steps{};
    std::vector<std::string> area_johto{};
    std::vector<std::string> area_kanto{};
    std::vector<std::string> area_unknown{};
    std::vector<OutdoorRect> outdoor_rects{};
    std::vector<std::pair<std::string, LiteralValue>> area_geometry{};
    std::vector<std::pair<std::string, LiteralValue>> habitat_records{};
    std::vector<std::pair<std::string, LiteralValue>> all_area_sets{};
    std::vector<PokedexBackYOffsetResult> back_rows{};
    std::shared_ptr<LiteralValue::Table> back_table = std::make_shared<LiteralValue::Table>();
    std::vector<std::pair<std::string, LiteralValue>> species_records{};

    [[nodiscard]] Result<Bytes> member(std::span<const std::vector<std::byte>> archive,
                                       std::uint32_t member_id, std::string_view label) const {
        if (member_id >= archive.size())
            return Result<Bytes>::failure(
                invalid(std::string("pokedex ") + std::string(label) + " member is unavailable"));
        return Result<Bytes>::success(Bytes{archive[member_id].data(), archive[member_id].size()});
    }

    [[nodiscard]] Result<std::string> key_for_id(std::uint32_t id, std::string_view label) const {
        if (id >= operation.species_keys.size() || operation.species_keys[id].empty() ||
            species.find(operation.species_keys[id]) == species.end())
            return Result<std::string>::failure(
                invalid(std::string("pokedex ") + std::string(label) +
                        " references unmapped species id " + std::to_string(id)));
        return Result<std::string>::success(operation.species_keys[id]);
    }

    [[nodiscard]] Result<std::vector<std::string>>
    keys_for_ids(const std::vector<std::uint32_t>& ids, std::string_view label) const {
        std::vector<std::string> keys;
        keys.reserve(ids.size());
        std::set<std::string> seen;
        for (const std::uint32_t id : ids) {
            auto key = key_for_id(id, label);
            if (!key)
                return Result<std::vector<std::string>>::failure(key.error());
            if (!seen.insert(key.value()).second)
                return Result<std::vector<std::string>>::failure(
                    invalid(std::string("pokedex ") + std::string(label) + " repeats species " +
                            key.value()));
            keys.push_back(std::move(key).value());
        }
        return Result<std::vector<std::string>>::success(std::move(keys));
    }

    [[nodiscard]] Result<std::vector<std::uint32_t>>
    read_id_list(std::span<const std::vector<std::byte>> archive, std::uint32_t member_id,
                 std::uint32_t count, std::string_view label) const {
        auto bytes = member(archive, member_id, label);
        if (!bytes)
            return Result<std::vector<std::uint32_t>>::failure(bytes.error());
        if (bytes.value().size() != static_cast<std::size_t>(count) * 2U)
            return Result<std::vector<std::uint32_t>>::failure(
                invalid(std::string("pokedex ") + std::string(label) + " member has wrong size"));
        std::vector<std::uint32_t> ids;
        ids.reserve(count);
        for (std::uint32_t index = 0; index < count; ++index)
            ids.push_back(read_u16(bytes.value(), static_cast<std::size_t>(index) * 2U));
        return Result<std::vector<std::uint32_t>>::success(std::move(ids));
    }

    [[nodiscard]] Result<std::vector<std::string>>
    read_order_list(std::span<const std::vector<std::byte>> archive, std::uint32_t member_id,
                    std::uint32_t count, std::string_view label) const {
        auto ids = read_id_list(archive, member_id, count, label);
        if (!ids)
            return Result<std::vector<std::string>>::failure(ids.error());
        return keys_for_ids(ids.value(), label);
    }

    [[nodiscard]] Result<std::vector<std::string>>
    read_key_list(std::span<const std::vector<std::byte>> archive, std::uint32_t member_id,
                  std::string_view label) const {
        auto bytes = member(archive, member_id, label);
        if (!bytes)
            return Result<std::vector<std::string>>::failure(bytes.error());
        if (bytes.value().size() % 2U != 0U)
            return Result<std::vector<std::string>>::failure(
                invalid(std::string("pokedex ") + std::string(label) + " is not u16-aligned"));
        std::vector<std::uint32_t> ids;
        for (std::size_t offset = 0; offset < bytes.value().size(); offset += 2U)
            ids.push_back(read_u16(bytes.value(), offset));
        return keys_for_ids(ids, label);
    }

    [[nodiscard]] Result<Measures> parse_measures(std::span<const std::vector<std::byte>> archive,
                                                  std::string_view label) const {
        const std::uint32_t slots = operation.species_slots;
        auto heights = member(archive, 0, label);
        auto weights = member(archive, 1, label);
        auto shapes = member(archive, 2, label);
        if (!heights || !weights || !shapes)
            return Result<Measures>::failure(
                invalid(std::string("pokedex ") + std::string(label) + " measures unavailable"));
        if (heights.value().size() != static_cast<std::size_t>(slots) * 4U ||
            weights.value().size() != static_cast<std::size_t>(slots) * 4U ||
            shapes.value().size() != slots)
            return Result<Measures>::failure(invalid(std::string("pokedex ") + std::string(label) +
                                                     " measurement tables have wrong shape"));
        Measures measures{heights.value(), weights.value(), shapes.value(), {}};
        for (std::uint32_t index = 0; index < 8U; ++index) {
            const std::uint32_t member_id = 3U + index;
            auto scale = member(archive, member_id, label);
            if (!scale)
                return Result<Measures>::failure(scale.error());
            if (scale.value().size() != static_cast<std::size_t>(slots) * 2U)
                return Result<Measures>::failure(invalid(std::string("pokedex ") +
                                                         std::string(label) +
                                                         " geometry member has wrong size"));
            measures.scales[index] = scale.value();
        }
        return Result<Measures>::success(measures);
    }

    [[nodiscard]] LiteralValue profile_measurements(const Measures& parsed) const {
        std::vector<std::pair<std::string, LiteralValue>> records;
        for (std::uint32_t id = 1; id < operation.species_slots; ++id) {
            const std::string& key = operation.species_keys[id];
            if (key.empty() || species.find(key) == species.end())
                continue;
            const auto scale = [&parsed, id](std::uint32_t member_index) {
                return read_s16(parsed.scales[member_index], static_cast<std::size_t>(id) * 2U);
            };
            // Member slots 3..10 map (0-based indices 0..7 here) to
            // female trainer/mon (3,4), male trainer/mon (5,6),
            // female trainer/mon yOffset (7,8), male trainer/mon
            // yOffset (9,10) in the oracle record.
            records.push_back(
                {key,
                 literal_record({
                     {"heightDm",
                      literal_number(read_u32(parsed.heights, static_cast<std::size_t>(id) * 4U))},
                     {"weightHg",
                      literal_number(read_u32(parsed.weights, static_cast<std::size_t>(id) * 4U))},
                     {"scale", literal_record({
                                   {"male", literal_record({
                                                {"trainer", literal_number(scale(2))},
                                                {"mon", literal_number(scale(3))},
                                            })},
                                   {"female", literal_record({
                                                  {"trainer", literal_number(scale(0))},
                                                  {"mon", literal_number(scale(1))},
                                              })},
                               })},
                     {"yOffset", literal_record({
                                     {"male", literal_record({
                                                  {"trainer", literal_number(scale(6))},
                                                  {"mon", literal_number(scale(7))},
                                              })},
                                     {"female", literal_record({
                                                    {"trainer", literal_number(scale(4))},
                                                    {"mon", literal_number(scale(5))},
                                                })},
                                 })},
                 })});
        }
        auto table = std::make_shared<LiteralValue::Table>();
        table->entries.reserve(records.size());
        for (auto& [key, value] : records)
            table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
        return LiteralValue{LiteralValue::TableOwner(std::move(table))};
    }

    [[nodiscard]] Result<std::array<std::vector<std::string>, 4>>
    parse_sorts(std::span<const std::vector<std::byte>> archive, std::string_view label) const {
        std::array<std::vector<std::string>, 4> sorts;
        const std::uint32_t count = operation.species_slots - 1U;
        for (std::uint32_t index = 0; index < 4U; ++index) {
            auto keys = read_order_list(archive, 14U + index, count, label);
            if (!keys)
                return Result<std::array<std::vector<std::string>, 4>>::failure(keys.error());
            sorts[index] = std::move(keys).value();
        }
        return Result<std::array<std::vector<std::string>, 4>>::success(std::move(sorts));
    }

    [[nodiscard]] std::optional<std::uint32_t> alt_height_member(const std::string& key,
                                                                 std::uint32_t form) const {
        for (const auto& family : operation.alt_height_families) {
            if (family.key != key)
                continue;
            if (form >= family.forms)
                return std::nullopt;
            // Facing is always back (0) for this catalog field, so all
            // three oracle branches reduce to base + stride * form.
            return family.base + family.stride * form;
        }
        return std::nullopt;
    }

    [[nodiscard]] Result<LiteralValue>
    ordered_form_policy(const PokedexOrderedPolicySelection& policy,
                        const std::vector<std::uint32_t>& resolved,
                        const std::set<std::uint32_t>& resolved_set, bool personality) const {
        std::vector<LiteralValue> variants;
        if (policy.gendered) {
            for (const auto& fixed : operation.pichu_variants) {
                if (resolved_set.contains(fixed.form))
                    variants.push_back(form_variant_record(fixed.id, fixed.form, fixed.gender));
            }
            for (const std::uint32_t form : resolved) {
                if (form >= 2U)
                    variants.push_back(form_variant_record(form + 1U, form, std::nullopt));
            }
        } else {
            for (std::uint32_t form = 0; form < policy.capacity; ++form) {
                if (resolved_set.contains(form))
                    variants.push_back(form_variant_record(form, form, std::nullopt));
            }
            for (const std::uint32_t form : resolved) {
                if (form >= policy.capacity)
                    variants.push_back(form_variant_record(form, form, std::nullopt));
            }
        }
        if (variants.empty())
            variants.push_back(
                form_variant_record(0, resolved.empty() ? 0U : resolved.front(), std::nullopt));
        const auto* first = std::get_if<LiteralValue::TableOwner>(&variants.front().value);
        std::uint32_t default_variant = 0;
        if (first != nullptr && *first != nullptr && !(*first)->entries.empty()) {
            const LiteralValue& id_value = (*first)->entries.front().value;
            if (const auto* number = std::get_if<double>(&id_value.value))
                default_variant = static_cast<std::uint32_t>(*number);
        }
        return Result<LiteralValue>::success(
            form_policy_record(personality, "ordered", std::move(variants), default_variant,
                               policy.remember_caught_variants));
    }

    [[nodiscard]] Result<LiteralValue>
    automatic_form_policy(const std::string& key, const PokedexAutomaticPolicySelection& family,
                          const std::set<std::uint32_t>& resolved_set, bool personality) const {
        std::vector<LiteralValue> variants;
        for (std::uint32_t form = 0; form < family.count; ++form) {
            if (!resolved_set.contains(form))
                return Result<LiteralValue>::failure(
                    invalid("pokedex automatic form family is missing a native form: " + key));
            variants.push_back(form_variant_record(form, form, std::nullopt));
        }
        return Result<LiteralValue>::success(
            form_policy_record(personality, "automatic", std::move(variants), 0, false));
    }

    [[nodiscard]] Result<LiteralValue> form_policy(const std::string& key,
                                                   const SpeciesFacts& facts) const {
        std::vector<std::uint32_t> resolved = facts.form_ids;
        std::sort(resolved.begin(), resolved.end());
        resolved.erase(std::unique(resolved.begin(), resolved.end()), resolved.end());
        const std::set<std::uint32_t> resolved_set(resolved.begin(), resolved.end());
        const bool personality =
            std::find(operation.personality_families.begin(), operation.personality_families.end(),
                      key) != operation.personality_families.end();
        for (const auto& policy : operation.ordered_policies) {
            if (policy.key != key)
                continue;
            return ordered_form_policy(policy, resolved, resolved_set, personality);
        }
        for (const auto& family : operation.automatic_families) {
            if (family.key != key)
                continue;
            return automatic_form_policy(key, family, resolved_set, personality);
        }
        return Result<LiteralValue>::success(form_policy_record(
            personality, "ordinary",
            {form_variant_record(0, resolved.empty() ? 0U : resolved.front(), std::nullopt)}, 0,
            false));
    }
    [[nodiscard]] Result<std::monostate> check_archive_counts() const {
        const auto check_count = [](std::size_t actual, std::uint32_t expected,
                                    std::string_view label) -> Result<std::monostate> {
            if (actual != expected)
                return Result<std::monostate>::failure(
                    invalid(std::string("pokedex ") + std::string(label) +
                            " archive has unexpected member count"));
            return Result<std::monostate>::success();
        };
        if (auto checked = check_count(archives.measures_base.size(),
                                       operation.measures_member_count, "base measures");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked = check_count(archives.measures_origin.size(),
                                       operation.measures_member_count, "origin measures");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked =
                check_count(archives.slider.size(), operation.slider_member_count, "slider");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked =
                check_count(archives.habitat.size(), operation.habitat_member_count, "habitat");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked = check_count(archives.johto_inverse.size(),
                                       operation.inverse_member_count, "johto inverse");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked = check_count(archives.portrait_y.size(),
                                       operation.portrait_y_member_count, "portrait heights");
            !checked)
            return Result<std::monostate>::failure(checked.error());
        if (auto checked =
                check_count(archives.portrait_y_alt.size(), operation.portrait_y_alt_member_count,
                            "alternate portrait heights");
            !checked)
            return Result<std::monostate>::failure(checked.error());

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_measures_and_orders() {
        const std::uint32_t species_count = operation.species_slots - 1U;
        auto parsed_base_measures = parse_measures(archives.measures_base, "base measures");
        if (!parsed_base_measures)
            return Result<std::monostate>::failure(parsed_base_measures.error());
        base_measures = std::move(parsed_base_measures).value();
        auto parsed_origin_measures = parse_measures(archives.measures_origin, "origin measures");
        if (!parsed_origin_measures)
            return Result<std::monostate>::failure(parsed_origin_measures.error());
        origin_measures = std::move(parsed_origin_measures).value();
        auto parsed_base_sorts = parse_sorts(archives.measures_base, "base sort order");
        if (!parsed_base_sorts)
            return Result<std::monostate>::failure(parsed_base_sorts.error());
        base_sorts = std::move(parsed_base_sorts).value();
        auto parsed_origin_sorts = parse_sorts(archives.measures_origin, "origin sort order");
        if (!parsed_origin_sorts)
            return Result<std::monostate>::failure(parsed_origin_sorts.error());
        origin_sorts = std::move(parsed_origin_sorts).value();
        auto parsed_national =
            read_order_list(archives.measures_base, 11, species_count, "national order");
        if (!parsed_national)
            return Result<std::monostate>::failure(parsed_national.error());
        national = std::move(parsed_national).value();
        auto parsed_johto =
            read_order_list(archives.measures_base, 12, operation.johto_count, "johto order");
        if (!parsed_johto)
            return Result<std::monostate>::failure(parsed_johto.error());
        johto = std::move(parsed_johto).value();
        auto parsed_alphabetical =
            read_order_list(archives.measures_base, 13, species_count, "alphabetical order");
        if (!parsed_alphabetical)
            return Result<std::monostate>::failure(parsed_alphabetical.error());
        alphabetical = std::move(parsed_alphabetical).value();
        {
            const std::set<std::string> national_set(national.begin(), national.end());
            for (const std::string& key : alphabetical) {
                if (!national_set.contains(key))
                    return Result<std::monostate>::failure(invalid(
                        "pokedex alphabetical order covers species outside national order"));
            }
            if (alphabetical.size() != national.size())
                return Result<std::monostate>::failure(
                    invalid("pokedex alphabetical order does not cover every species"));
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_criteria_lists() {
        for (std::size_t index = 0; index < operation.letter_order.size(); ++index) {
            auto keys = read_key_list(archives.measures_base,
                                      static_cast<std::uint32_t>(17U + index + 1U), "letter list");
            if (!keys)
                return Result<std::monostate>::failure(keys.error());
            letters[operation.letter_order[index]] = std::move(keys).value();
        }
        for (std::uint32_t member_id = 44; member_id <= 61; ++member_id) {
            auto bytes = member(archives.measures_base, member_id, "extra letter slot");
            if (!bytes)
                return Result<std::monostate>::failure(bytes.error());
            if (!bytes.value().empty())
                return Result<std::monostate>::failure(
                    invalid("pokedex extra letter slot is not empty"));
        }
        for (std::size_t index = 0; index < operation.type_order.size(); ++index) {
            auto keys = read_key_list(archives.measures_base,
                                      static_cast<std::uint32_t>(61U + index + 1U), "type list");
            if (!keys)
                return Result<std::monostate>::failure(keys.error());
            type_lists[operation.type_order[index]] = std::move(keys).value();
        }
        for (std::size_t index = 0; index < operation.shape_order.size(); ++index) {
            auto keys = read_key_list(archives.measures_base,
                                      static_cast<std::uint32_t>(78U + index + 1U), "shape list");
            if (!keys)
                return Result<std::monostate>::failure(keys.error());
            shape_lists[operation.shape_order[index]] = std::move(keys).value();
        }
        for (std::size_t index = 0; index < operation.shape_order.size(); ++index) {
            auto keys =
                read_key_list(archives.measures_origin,
                              static_cast<std::uint32_t>(78U + index + 1U), "origin shape list");
            if (!keys)
                return Result<std::monostate>::failure(keys.error());
            origin_shape_lists[operation.shape_order[index]] = std::move(keys).value();
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_slider_and_areas() {
        const std::uint32_t slots = operation.species_slots;
        auto slider_member = member(archives.slider, 0, "slider rows");
        if (!slider_member)
            return Result<std::monostate>::failure(slider_member.error());
        if (slider_member.value().size() != static_cast<std::size_t>(operation.slider_rows) * 4U)
            return Result<std::monostate>::failure(invalid("pokedex slider member has wrong size"));
        slider_steps.reserve(operation.slider_rows);
        for (std::uint32_t row = 0; row < operation.slider_rows; ++row) {
            slider_steps.push_back(literal_record({
                {"heightDm", literal_number(read_u16(slider_member.value(),
                                                     static_cast<std::size_t>(row) * 4U))},
                {"weightHg", literal_number(read_u16(slider_member.value(),
                                                     static_cast<std::size_t>(row) * 4U + 2U))},
            }));
        }
        auto mask_member = member(archives.slider, 1, "area masks");
        if (!mask_member)
            return Result<std::monostate>::failure(mask_member.error());
        if (mask_member.value().size() != slots)
            return Result<std::monostate>::failure(
                invalid("pokedex area mask member has wrong size"));

        const auto order_like_national = [this](const std::vector<std::string>& list) {
            const std::set<std::string> wanted(list.begin(), list.end());
            std::vector<std::string> ordered;
            for (const std::string& key : national) {
                if (wanted.contains(key))
                    ordered.push_back(key);
            }
            return ordered;
        };
        for (std::uint32_t id = 1; id < slots; ++id) {
            const std::string& key = operation.species_keys[id];
            if (key.empty() || species.find(key) == species.end())
                continue;
            const std::uint8_t mask = read_byte(mask_member.value(), id);
            if ((mask & operation.mask_johto) != 0U)
                area_johto.push_back(key);
            if ((mask & operation.mask_kanto) != 0U)
                area_kanto.push_back(key);
            if ((mask & operation.mask_unknown) != 0U)
                area_unknown.push_back(key);
        }
        area_johto = order_like_national(area_johto);
        area_kanto = order_like_national(area_kanto);
        area_unknown = order_like_national(area_unknown);

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_area_geometry() {
        auto dungeon_geometry = member(archives.habitat, 0, "dungeon geometry");
        auto outdoor_geometry = member(archives.habitat, 1, "outdoor geometry");
        if (!dungeon_geometry || !outdoor_geometry)
            return Result<std::monostate>::failure(
                invalid("pokedex habitat geometry members are unavailable"));
        if (dungeon_geometry.value().size() != static_cast<std::size_t>(26U) * 4U ||
            outdoor_geometry.value().size() != static_cast<std::size_t>(70U) * 36U)
            return Result<std::monostate>::failure(
                invalid("pokedex habitat geometry has wrong size"));
        if (operation.area_outdoor.empty() || operation.area_dungeon.empty() ||
            operation.area_order.size() !=
                operation.area_outdoor.size() + operation.area_dungeon.size())
            return Result<std::monostate>::failure(invalid("pokedex area records are incomplete"));

        // Geometry records are entry-indexed: record 0 is the source
        // sentinel and valid area id v reads record v.
        for (std::uint32_t id = 1; id <= operation.area_outdoor.size(); ++id) {
            const std::size_t base = static_cast<std::size_t>(id) * 36U;
            const std::uint8_t raw_x = read_byte(outdoor_geometry.value(), base);
            const PokedexAreaRecordSelection& outdoor_record = operation.area_outdoor[id - 1U];
            const std::uint32_t x =
                outdoor_record.rect_x.value_or(read_byte(outdoor_geometry.value(), base));
            const std::uint32_t y =
                outdoor_record.rect_y.value_or(read_byte(outdoor_geometry.value(), base + 1U));
            const std::uint32_t width =
                outdoor_record.rect_width.value_or(read_byte(outdoor_geometry.value(), base + 2U));
            const std::uint32_t height =
                outdoor_record.rect_height.value_or(read_byte(outdoor_geometry.value(), base + 3U));
            std::vector<LiteralValue> marker_mask;
            marker_mask.reserve(32U);
            for (std::uint32_t index = 0; index < 32U; ++index)
                marker_mask.push_back(
                    literal_number(read_byte(outdoor_geometry.value(), base + 4U + index)));
            const std::string key = "dex-outdoor-" + std::to_string(id);
            const std::string region = raw_x < 22U ? "johto" : "kanto";
            outdoor_rects.push_back({region, x, y, width, height});
            area_geometry.push_back(
                {key, literal_record({
                          {"kind", literal_string("outdoor")},
                          {"region", literal_string(region)},
                          {"mapKey", literal_string(key)},
                          {"name", area_record_name(operation.area_outdoor[id - 1U])},
                          {"rect", literal_record({
                                       {"x", literal_number(x)},
                                       {"y", literal_number(y)},
                                       {"width", literal_number(width)},
                                       {"height", literal_number(height)},
                                   })},
                          {"markerMask", literal_array(std::move(marker_mask))},
                      })});
        }
        for (std::uint32_t id = 1; id <= operation.area_dungeon.size(); ++id) {
            const std::size_t base = static_cast<std::size_t>(id) * 4U;
            const std::uint8_t x = read_byte(dungeon_geometry.value(), base);
            const std::uint8_t y = read_byte(dungeon_geometry.value(), base + 1U);
            const std::string key = "dex-dungeon-" + std::to_string(id);
            const std::string region = x < 22U ? "johto" : "kanto";
            const PokedexAreaRecordSelection& record = operation.area_dungeon[id - 1U];
            area_geometry.push_back(
                {key, literal_record({
                          {"kind", literal_string("dungeon")},
                          {"region", literal_string(region)},
                          {"mapKey", literal_string(key)},
                          {"name", area_record_name(record)},
                          {"position", literal_record({
                                           {"x", literal_number(x)},
                                           {"y", literal_number(y)},
                                       })},
                          {"markerShape", literal_number(record.shape)},
                          {"markerOffsetPx", literal_record({
                                                 {"x", literal_number(record.offset_x)},
                                                 {"y", literal_number(record.offset_y)},
                                             })},
                      })});
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::vector<std::uint32_t>> read_area_list(std::uint32_t group,
                                                                    std::uint32_t slot) const {
        const std::uint32_t member_id = operation.habitat_bases[group] + slot;
        auto bytes = member(archives.habitat, member_id, "habitat list");
        if (!bytes)
            return Result<std::vector<std::uint32_t>>::failure(bytes.error());
        if (bytes.value().size() < 4U || bytes.value().size() % 4U != 0U)
            return Result<std::vector<std::uint32_t>>::failure(
                invalid("pokedex habitat list is not a u32 row grid"));
        std::vector<std::uint32_t> values;
        for (std::size_t offset = 0; offset < bytes.value().size(); offset += 4U)
            values.push_back(read_u32(bytes.value(), offset));
        if (values.empty() || values.back() != 0U)
            return Result<std::vector<std::uint32_t>>::failure(
                invalid("pokedex habitat list has no zero terminator"));
        values.pop_back();
        return Result<std::vector<std::uint32_t>>::success(std::move(values));
    }

    [[nodiscard]] Result<std::vector<std::string>>
    area_keys_for(std::uint32_t group, std::uint32_t slot, bool outdoor) const {
        auto values = read_area_list(group, slot);
        if (!values)
            return Result<std::vector<std::string>>::failure(values.error());
        const std::uint32_t limit = outdoor
                                        ? static_cast<std::uint32_t>(operation.area_outdoor.size())
                                        : static_cast<std::uint32_t>(operation.area_dungeon.size());
        std::vector<std::string> keys;
        for (const std::uint32_t area_id : values.value()) {
            if (area_id < 1U || area_id > limit)
                return Result<std::vector<std::string>>::failure(
                    invalid("pokedex habitat list references illegal area"));
            keys.push_back(std::string(outdoor ? "dex-outdoor-" : "dex-dungeon-") +
                           std::to_string(area_id));
        }
        return Result<std::vector<std::string>>::success(std::move(keys));
    }

    [[nodiscard]] Result<std::vector<std::pair<std::string, LiteralValue>>>
    habitat_sets_for_slot(std::uint32_t slot) const {
        const auto side = [this, slot](std::uint32_t dungeon_group,
                                       std::uint32_t outdoor_group) -> Result<LiteralValue> {
            auto dungeon = area_keys_for(dungeon_group, slot, false);
            auto outdoor = area_keys_for(outdoor_group, slot, true);
            if (!dungeon)
                return Result<LiteralValue>::failure(dungeon.error());
            if (!outdoor)
                return Result<LiteralValue>::failure(outdoor.error());
            return Result<LiteralValue>::success(literal_record({
                {"dungeon", literal_string_array(dungeon.value())},
                {"outdoor", literal_string_array(outdoor.value())},
            }));
        };
        const std::array<std::pair<std::string, std::pair<std::uint32_t, std::uint32_t>>, 4> sides{
            {{"morning", {0U, 3U}}, {"day", {1U, 4U}}, {"night", {2U, 5U}}, {"other", {6U, 7U}}}};
        std::vector<std::pair<std::string, LiteralValue>> sets;
        sets.reserve(sides.size());
        for (const auto& [name, groups] : sides) {
            auto value = side(groups.first, groups.second);
            if (!value)
                return Result<std::vector<std::pair<std::string, LiteralValue>>>::failure(
                    value.error());
            sets.push_back({name, std::move(value).value()});
        }
        return Result<std::vector<std::pair<std::string, LiteralValue>>>::success(std::move(sets));
    }

    [[nodiscard]] Result<std::monostate> parse_habitats() {
        const std::uint32_t slots = operation.species_slots;
        for (std::uint32_t group = 0; group < 8U; ++group) {
            auto values = read_area_list(group, slots - 1U + 1U);
            if (!values)
                return Result<std::monostate>::failure(values.error());
            if (!values.value().empty())
                return Result<std::monostate>::failure(
                    invalid("pokedex unused habitat slot carries encounters"));
        }
        auto parsed_all_area_sets = habitat_sets_for_slot(0);
        if (!parsed_all_area_sets)
            return Result<std::monostate>::failure(parsed_all_area_sets.error());
        all_area_sets = std::move(parsed_all_area_sets).value();
        for (std::uint32_t id = 1; id < slots; ++id) {
            const std::string& key = operation.species_keys[id];
            if (key.empty() || species.find(key) == species.end())
                continue;
            auto sets = habitat_sets_for_slot(id);
            if (!sets)
                return Result<std::monostate>::failure(sets.error());
            habitat_records.push_back({key, habitat_sets_record(sets.value())});
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> validate_johto_inverse() {
        const std::uint32_t slots = operation.species_slots;
        auto inverse_member = member(archives.johto_inverse, 0, "johto inverse");
        if (!inverse_member)
            return Result<std::monostate>::failure(inverse_member.error());
        if (inverse_member.value().size() != static_cast<std::size_t>(slots) * 2U)
            return Result<std::monostate>::failure(invalid("pokedex johto inverse has wrong size"));
        std::vector<std::uint32_t> inverse(slots, 0);
        for (std::uint32_t id = 1; id < slots; ++id)
            inverse[id] = read_u16(inverse_member.value(), static_cast<std::size_t>(id) * 2U);
        std::uint32_t nonzero = 0;
        for (std::uint32_t id = 1; id < slots; ++id) {
            if (inverse[id] != 0U)
                ++nonzero;
        }
        if (nonzero != operation.johto_count)
            return Result<std::monostate>::failure(invalid("pokedex johto inverse count mismatch"));
        for (std::size_t position = 0; position < johto.size(); ++position) {
            const SpeciesFacts& facts = species.at(johto[position]);
            if (facts.native_id >= slots || inverse[facts.native_id] != position + 1U)
                return Result<std::monostate>::failure(
                    invalid("pokedex johto inverse entry mismatch"));
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> validate_unreachable_portrait_heights() {
        const std::uint32_t slots = operation.species_slots;
        for (std::uint32_t id = 1; id < slots; ++id) {
            const std::string& key = operation.species_keys[id];
            const auto found = species.find(key);
            if (key.empty() || found == species.end())
                continue;
            const std::uint8_t ratio = found->second.gender_ratio;
            std::vector<std::uint32_t> invalid_members;
            if (ratio == 0U || ratio == 255U) {
                invalid_members = {4U * id, 4U * id + 2U};
            } else if (ratio == 254U) {
                invalid_members = {4U * id + 1U, 4U * id + 3U};
            }
            for (const std::uint32_t member_id : invalid_members) {
                if (member_id < archives.portrait_y.size() &&
                    !archives.portrait_y[member_id].empty())
                    return Result<std::monostate>::failure(
                        invalid("pokedex unreachable height member is not empty"));
            }
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_back_offsets() {
        const std::uint32_t slots = operation.species_slots;
        for (std::uint32_t id = 1; id < slots; ++id) {
            const std::string& key = operation.species_keys[id];
            const auto found = species.find(key);
            if (key.empty() || found == species.end())
                continue;
            std::vector<std::uint32_t> forms = found->second.form_ids;
            std::sort(forms.begin(), forms.end());
            forms.erase(std::unique(forms.begin(), forms.end()), forms.end());
            const std::uint8_t ratio = found->second.gender_ratio;
            const std::vector<bool> genders =
                ratio == 254U
                    ? std::vector<bool>{true}
                    : std::vector<bool>{false, ratio != 0U && ratio != 255U ? true : false};
            const std::vector<bool> valid_genders =
                ratio == 0U || ratio == 255U ? std::vector<bool>{false} : genders;
            for (const std::uint32_t form : forms) {
                const std::optional<std::uint32_t> alt_member = alt_height_member(key, form);
                std::optional<std::uint8_t> alt_offset;
                if (alt_member) {
                    if (*alt_member >= archives.portrait_y_alt.size() ||
                        archives.portrait_y_alt[*alt_member].empty())
                        return Result<std::monostate>::failure(
                            invalid("pokedex alternate back height is uninitialized"));
                    alt_offset = std::to_integer<unsigned char>(
                        archives.portrait_y_alt[*alt_member].front());
                }
                for (const bool female : valid_genders) {
                    std::uint8_t offset_value = 0;
                    if (alt_offset) {
                        offset_value = *alt_offset;
                    } else {
                        const std::uint32_t member_id = 4U * id + (female ? 0U : 1U);
                        if (member_id >= archives.portrait_y.size() ||
                            archives.portrait_y[member_id].empty())
                            return Result<std::monostate>::failure(
                                invalid("pokedex back height is uninitialized"));
                        offset_value =
                            std::to_integer<unsigned char>(archives.portrait_y[member_id].front());
                    }
                    back_rows.push_back({key, form, female, offset_value});
                    const std::string selector = key + "/f" + std::to_string(form) + "/" +
                                                 (female ? "female" : "male") + "/plain/back";
                    back_table->entries.push_back(
                        {LiteralKey{selector}, literal_number(offset_value)});
                }
            }
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<std::monostate> parse_species_records() {
        const std::uint32_t slots = operation.species_slots;
        std::map<std::string, std::uint32_t> national_position;
        for (std::size_t index = 0; index < national.size(); ++index)
            national_position[national[index]] = static_cast<std::uint32_t>(index + 1U);
        std::map<std::string, std::uint32_t> johto_position;
        for (std::size_t index = 0; index < johto.size(); ++index)
            johto_position[johto[index]] = static_cast<std::uint32_t>(index + 1U);

        for (const auto& [key, facts] : species) {
            auto policy = form_policy(key, facts);
            if (!policy)
                return Result<std::monostate>::failure(policy.error());
            std::vector<std::pair<std::string, LiteralValue>> fields{
                {"formPolicy", std::move(policy).value()}};
            if (national_position.contains(key)) {
                fields.push_back({"nationalNumber", literal_number(national_position[key])});
                if (const auto johto_found = johto_position.find(key);
                    johto_found != johto_position.end())
                    fields.push_back({"johtoNumber", literal_number(johto_found->second)});
                if (facts.native_id >= slots)
                    return Result<std::monostate>::failure(
                        invalid("pokedex species id out of range"));
                const std::uint8_t shape_byte = read_byte(base_measures.shapes, facts.native_id);
                if (shape_byte > 13U || shape_byte >= operation.shape_order.size())
                    return Result<std::monostate>::failure(
                        invalid("pokedex body shape is invalid"));
                fields.push_back({"shape", literal_string(operation.shape_order[shape_byte])});
            }
            species_records.push_back({key, literal_record(std::move(fields))});
        }

        return Result<std::monostate>::success();
    }

    [[nodiscard]] Result<LiteralValue> build_catalog() {
        const std::set<std::string> exclusion_national(
            operation.completion_exclusions_national.begin(),
            operation.completion_exclusions_national.end());
        const std::set<std::string> exclusion_johto(operation.completion_exclusions_johto.begin(),
                                                    operation.completion_exclusions_johto.end());
        const auto completion_list = [](const std::vector<std::string>& order,
                                        const std::set<std::string>& excluded) {
            std::vector<LiteralValue> items;
            for (const std::string& key : order) {
                if (!excluded.contains(key))
                    items.push_back(literal_string(key));
            }
            return items;
        };
        auto completion_johto = completion_list(johto, exclusion_johto);
        auto completion_national = completion_list(national, exclusion_national);

        auto species_table = std::make_shared<LiteralValue::Table>();
        species_table->entries.reserve(species_records.size());
        for (auto& [key, value] : species_records)
            species_table->entries.push_back({LiteralKey{key}, std::move(value)});

        auto area_geometry_table = std::make_shared<LiteralValue::Table>();
        area_geometry_table->entries.reserve(area_geometry.size());
        for (auto& [key, value] : area_geometry)
            area_geometry_table->entries.push_back({LiteralKey{key}, std::move(value)});

        auto habitats_table = std::make_shared<LiteralValue::Table>();
        habitats_table->entries.reserve(habitat_records.size());
        for (auto& [key, value] : habitat_records)
            habitats_table->entries.push_back({LiteralKey{key}, std::move(value)});

        std::vector<LiteralValue> area_order;
        {
            std::set<std::string> geometry_keys;
            for (const auto& [key, value] : area_geometry)
                geometry_keys.insert(key);
            std::set<std::string> ordered_keys;
            for (const std::string& key : operation.area_order) {
                if (geometry_keys.contains(key) == false || !ordered_keys.insert(key).second)
                    return Result<LiteralValue>::failure(invalid("pokedex area order is invalid"));
                area_order.push_back(literal_string(key));
            }
            if (ordered_keys.size() != geometry_keys.size())
                return Result<LiteralValue>::failure(invalid("pokedex area order is incomplete"));
        }

        std::vector<LiteralValue> type_option_order;
        type_option_order.reserve(operation.type_order.size());
        for (const std::string& name : operation.type_order)
            type_option_order.push_back(literal_string(name));
        type_option_order.push_back(literal_string("unrestricted"));
        std::vector<LiteralValue> shape_option_order;
        shape_option_order.reserve(operation.shape_option_order.size());
        for (const std::string& name : operation.shape_option_order)
            shape_option_order.push_back(literal_string(name));
        shape_option_order.push_back(literal_string("unrestricted"));

        return Result<LiteralValue>::success(literal_record({
            {"schema", literal_string(operation.catalog_schema)},
            {"versionId", literal_string(operation.version_id)},
            {"nativeLanguage", literal_string(operation.language)},
            {"species", LiteralValue{LiteralValue::TableOwner(std::move(species_table))}},
            {"dexOrders", literal_record({
                              {"johto", literal_string_array(johto)},
                              {"national", literal_string_array(national)},
                          })},
            {"completionSets", literal_record({
                                   {"johto", literal_array(std::move(completion_johto))},
                                   {"national", literal_array(std::move(completion_national))},
                               })},
            {"sortOrders", literal_record({
                               {"alphabetical", literal_string_array(alphabetical)},
                           })},
            {"measurementProfiles",
             literal_record({
                 {"base", literal_record({
                              {"measurements", profile_measurements(base_measures)},
                              {"shapes", literal_string_map(shape_lists)},
                              {"sorts", sorts_literal_value(base_sorts)},
                          })},
                 {"giratina_origin", literal_record({
                                         {"measurements", profile_measurements(origin_measures)},
                                         {"shapes", literal_string_map(origin_shape_lists)},
                                         {"sorts", sorts_literal_value(origin_sorts)},
                                     })},
             })},
            {"criteria", literal_record({
                             {"letters", literal_string_map(letters)},
                             {"types", literal_string_map(type_lists)},
                             {"areas", literal_record({
                                           {"johto", literal_string_array(area_johto)},
                                           {"kanto", literal_string_array(area_kanto)},
                                           {"unknown", literal_string_array(area_unknown)},
                                       })},
                             {"typeOptionOrder", literal_array(std::move(type_option_order))},
                             {"shapeOptionOrder", literal_array(std::move(shape_option_order))},
                         })},
            {"sliderSteps", literal_array(std::move(slider_steps))},
            {"areaGeometry",
             LiteralValue{LiteralValue::TableOwner(std::move(area_geometry_table))}},
            {"areaOrder", literal_array(std::move(area_order))},
            {"habitats", LiteralValue{LiteralValue::TableOwner(std::move(habitats_table))}},
            {"allAreaSets", habitat_sets_record(all_area_sets)},
            {"evaluation", operation.evaluation},
            {"pictures",
             literal_record({
                 {"backYOffset", LiteralValue{LiteralValue::TableOwner(std::move(back_table))}},
             })},
            {"textBindings", operation.text_bindings},
            {"searchText", operation.search_text},
            {"entryText", operation.entry_text},
            {"formNames", operation.form_names},
        }));
    }

    [[nodiscard]] Result<ProvenanceParts> build_provenance(const std::vector<ArchiveInput>& inputs,
                                                           std::string_view rom_sha1) {
        std::vector<LiteralValue> input_records;
        input_records.reserve(inputs.size());
        for (const ArchiveInput& input : inputs) {
            input_records.push_back(literal_record({
                {"path", literal_string(input.path)},
                {"sha1", literal_string(input.sha1)},
                {"members", literal_number(input.member_count)},
            }));
        }
        LiteralValue provenance = literal_record({
            {"schema", literal_string(operation.catalog_schema)},
            {"cacheFormat", literal_string(operation.cache_format)},
            {"versionId", literal_string(operation.version_id)},
            {"versionRomSha1", literal_string(std::string(rom_sha1))},
            {"source", operation.provenance_source},
            {"inputs", literal_array(std::move(input_records))},
            {"dependencies", literal_array({literal_string("mon-catalog:global")})},
        });
        auto encoded_provenance = codec::encode_lua_data(provenance);
        if (!encoded_provenance)
            return Result<ProvenanceParts>::failure(encoded_provenance.error());
        const std::string dependency_hash =
            codec::sha1_hex(std::as_bytes(std::span(encoded_provenance.value())));
        // The stored provenance record carries the hash and marker fields
        // the oracle sink attaches before hashing is recomputed? No: the
        // oracle hashes the provenance WITHOUT dependencyHash/marker
        // (hashLua(provenance) precedes attaching both). Rebuild with the
        // hash appended in field order, matching the oracle record shape.
        const auto append_field = [&provenance](std::string key, LiteralValue value) {
            const auto* table = std::get_if<LiteralValue::TableOwner>(&provenance.value);
            if (table == nullptr || !*table)
                return false;
            auto rebuilt = std::make_shared<LiteralValue::Table>();
            rebuilt->entries = (*table)->entries;
            rebuilt->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
            provenance = LiteralValue{LiteralValue::TableOwner(std::move(rebuilt))};
            return true;
        };
        if (!append_field("dependencyHash", literal_string(dependency_hash)))
            return Result<ProvenanceParts>::failure(invalid("pokedex provenance is malformed"));
        const std::string marker =
            operation.cache_format + ":" + std::string(rom_sha1) + ":" + dependency_hash;
        if (!append_field("marker", literal_string(marker)))
            return Result<ProvenanceParts>::failure(invalid("pokedex provenance is malformed"));

        return Result<ProvenanceParts>::success(ProvenanceParts{std::move(provenance), marker});
    }

    [[nodiscard]] PokedexResult build_projection() {
        PokedexResult projection;
        projection.native_language = operation.language;
        projection.species_order = national;
        for (const std::string region_name : {"johto", "kanto"}) {
            bool found = false;
            std::uint32_t x0 = UINT32_MAX, y0 = UINT32_MAX, x1 = 0, y1 = 0;
            for (const OutdoorRect& rect : outdoor_rects) {
                if (rect.region != region_name)
                    continue;
                found = true;
                x0 = std::min(x0, rect.x);
                y0 = std::min(y0, rect.y);
                x1 = std::max(x1, rect.x + rect.width);
                y1 = std::max(y1, rect.y + rect.height);
            }
            PokedexRegionBoundsResult bounds;
            bounds.region = region_name;
            if (!found) {
                bounds.x = operation.area_fallback_x;
                bounds.y = operation.area_fallback_y;
                bounds.width = operation.area_fallback_width;
                bounds.height = operation.area_fallback_height;
            } else {
                bounds.x = x0;
                bounds.y = y0;
                bounds.width = x1 - x0;
                bounds.height = y1 - y0;
            }
            projection.region_bounds.push_back(std::move(bounds));
        }
        projection.back_y_offset = std::move(back_rows);
        projection.text_bindings = operation.text_bindings;

        return projection;
    }
};

} // namespace

Result<Artifacts> assemble_catalog(const PokedexDataOperation& operation, const Archives& archives,
                                   const std::vector<ArchiveInput>& inputs,
                                   const std::map<std::string, SpeciesFacts>& species,
                                   std::string_view rom_sha1) {
    Assembler assembler{operation, archives, species};
    if (auto step = assembler.check_archive_counts(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_measures_and_orders(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_criteria_lists(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_slider_and_areas(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_area_geometry(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_habitats(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.validate_johto_inverse(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.validate_unreachable_portrait_heights(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_back_offsets(); !step)
        return Result<Artifacts>::failure(step.error());
    if (auto step = assembler.parse_species_records(); !step)
        return Result<Artifacts>::failure(step.error());
    auto catalog = assembler.build_catalog();
    if (!catalog)
        return Result<Artifacts>::failure(catalog.error());
    auto provenance = assembler.build_provenance(inputs, rom_sha1);
    if (!provenance)
        return Result<Artifacts>::failure(provenance.error());
    auto projection = assembler.build_projection();
    auto parts = std::move(provenance).value();
    return Result<Artifacts>::success(Artifacts{std::move(catalog).value(),
                                                std::move(parts.provenance),
                                                std::move(parts.marker), std::move(projection)});
}
} // namespace portemon::runtime::producer::pokedex_data
