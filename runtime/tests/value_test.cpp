// Owned admission values preserve shape and reject malformed numeric data.
#include "runtime/src/producer/input_value.hpp"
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

    auto empty = InputValue::table({}, {});
    PORTEMON_CHECK(empty);
    if (empty) {
        PORTEMON_CHECK(empty.value().as_table().values.empty());
    }
    auto malformed = InputValue::table(std::vector<InputKey>{std::string("key")}, {});
    PORTEMON_CHECK(!malformed);
}

} // namespace portemon::runtime::tests
