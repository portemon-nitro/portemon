// Owned admission values preserve shape and reject malformed numeric data.
#include "runtime/src/codec/value.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cmath>
#include <cstdint>
#include <limits>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {

void value_tests() {
    using producer::InputKey;
    using producer::InputValue;

    auto finite = InputValue::number(1.25);
    PORTEMON_CHECK(finite);
    if (finite) {
        PORTEMON_CHECK(finite.value().as_number() == 1.25);
    }
    auto invalid_number = InputValue::number(std::numeric_limits<double>::infinity());
    PORTEMON_CHECK(!invalid_number);
    PORTEMON_CHECK(invalid_number.error().code == ErrorCode::invalid_input);

    std::vector<InputKey> keys;
    keys.emplace_back(std::string("name"));
    keys.emplace_back(std::int64_t{0});
    std::vector<InputValue> values;
    values.push_back(InputValue::string("fixture"));
    values.push_back(InputValue::boolean(true));
    auto table = InputValue::table(std::move(keys), std::move(values));
    PORTEMON_CHECK(table);
    if (table) {
        const auto& fields = table.value().as_table();
        PORTEMON_CHECK(fields.keys.size() == 2);
        PORTEMON_CHECK(fields.values.size() == 2);
        PORTEMON_CHECK(std::holds_alternative<std::string>(fields.keys[0]));
        PORTEMON_CHECK(std::holds_alternative<std::int64_t>(fields.keys[1]));
        PORTEMON_CHECK(fields.values[0].as_string() == "fixture");
        PORTEMON_CHECK(fields.values[1].as_boolean());
    }

    std::vector<InputValue> definition_values;
    definition_values.push_back(InputValue::boolean(true));
    definition_values.push_back(InputValue::string("integer-key"));
    definition_values.push_back(std::move(finite).value());
    auto definitions = InputValue::table({std::string("z"), std::int64_t{2}, std::string("a")},
                                         std::move(definition_values));
    PORTEMON_CHECK(definitions);
    if (definitions) {
        auto decoded = producer::decode_plain_literal(definitions.value());
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* entries =
                std::get_if<producer::LiteralValue::TableOwner>(&decoded.value().value);
            PORTEMON_CHECK(entries != nullptr);
            if (entries != nullptr && *entries != nullptr) {
                PORTEMON_CHECK((*entries)->entries.size() == 3);
                if ((*entries)->entries.size() == 3) {
                    const auto* first_key =
                        std::get_if<std::string>(&(*entries)->entries[0].key.value);
                    const auto* second_key =
                        std::get_if<std::string>(&(*entries)->entries[1].key.value);
                    const auto* third_key =
                        std::get_if<std::int64_t>(&(*entries)->entries[2].key.value);
                    PORTEMON_CHECK(first_key != nullptr && *first_key == "a");
                    PORTEMON_CHECK(second_key != nullptr && *second_key == "z");
                    PORTEMON_CHECK(third_key != nullptr && *third_key == 2);
                }
            }
        }
    }

    // Duplicate keys stay rejected after decoding drops its key set
    // (BRIDGE-7): adjacent comparison after the canonical sort must
    // still find them, for string and integer keys alike.
    auto dup_string_first = InputValue::number(1);
    auto dup_string_second = InputValue::number(2);
    std::vector<InputValue> dup_string_values;
    dup_string_values.push_back(std::move(dup_string_first).value());
    dup_string_values.push_back(std::move(dup_string_second).value());
    auto duplicate_strings =
        InputValue::table({std::string("a"), std::string("a")}, std::move(dup_string_values));
    PORTEMON_CHECK(duplicate_strings);
    if (duplicate_strings)
        PORTEMON_CHECK(!producer::decode_plain_literal(duplicate_strings.value()));
    auto dup_int_first = InputValue::number(1);
    auto dup_int_second = InputValue::number(2);
    std::vector<InputValue> dup_int_values;
    dup_int_values.push_back(std::move(dup_int_first).value());
    dup_int_values.push_back(std::move(dup_int_second).value());
    auto duplicate_integers =
        InputValue::table({std::int64_t{1}, std::int64_t{1}}, std::move(dup_int_values));
    PORTEMON_CHECK(duplicate_integers);
    if (duplicate_integers)
        PORTEMON_CHECK(!producer::decode_plain_literal(duplicate_integers.value()));

    auto empty = InputValue::table({}, {});
    PORTEMON_CHECK(empty);
    if (empty) {
        PORTEMON_CHECK(empty.value().as_table().values.empty());
    }
    auto malformed = InputValue::table(std::vector<InputKey>{std::string("key")}, {});
    PORTEMON_CHECK(!malformed);
}

} // namespace portemon::runtime::tests
