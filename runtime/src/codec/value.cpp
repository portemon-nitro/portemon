// Strict tagged literal admission for generated data.
#include "runtime/src/codec/value.hpp"

#include "runtime/src/producer/input_value.hpp"

#include <algorithm>
#include <cmath>
#include <set>
#include <string_view>
#include <utility>

namespace portemon::runtime::producer {
bool operator==(const LiteralEntry& left, const LiteralEntry& right) {
    return left.key.value == right.key.value && left.value == right.value;
}

bool operator==(const LiteralValue& left, const LiteralValue& right) {
    if (left.value.index() != right.value.index())
        return false;
    const auto* left_table = std::get_if<LiteralValue::TableOwner>(&left.value);
    if (left_table != nullptr) {
        const auto* right_table = std::get_if<LiteralValue::TableOwner>(&right.value);
        if ((left_table->get() == nullptr) != (right_table->get() == nullptr))
            return false;
        if (left_table->get() == nullptr)
            return true;
        return (*left_table)->entries == (*right_table)->entries;
    }
    if (const auto* number = std::get_if<double>(&left.value))
        return *number == std::get<double>(right.value);
    if (const auto* text = std::get_if<std::string>(&left.value))
        return *text == std::get<std::string>(right.value);
    if (const auto* boolean = std::get_if<bool>(&left.value))
        return *boolean == std::get<bool>(right.value);
    return true;
}

namespace {
Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

const InputValue* field(const InputValue::Table& table, std::string_view name) {
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

bool exact_fields(const InputValue& value, std::initializer_list<std::string_view> names) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    if (table.keys.size() != names.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(names.begin(), names.end(), *key) == names.end()) {
            return false;
        }
    }
    return true;
}

bool dense_array(const InputValue& value) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::int64_t>(&table.keys[index]);
        if (key == nullptr || *key != static_cast<std::int64_t>(index + 1))
            return false;
    }
    return true;
}

Result<LiteralKey> decode_key(const InputValue& value) {
    if (!exact_fields(value, {"kind", "value"})) {
        return Result<LiteralKey>::failure(invalid("literal key must have kind and value"));
    }
    const auto& table = value.as_table();
    const InputValue* kind = field(table, "kind");
    const InputValue* payload = field(table, "value");
    if (kind == nullptr || payload == nullptr || !kind->is_string()) {
        return Result<LiteralKey>::failure(invalid("literal key is malformed"));
    }
    if (kind->as_string() == "string" && payload->is_string()) {
        return Result<LiteralKey>::success(LiteralKey{payload->as_string()});
    }
    if (kind->as_string() == "number" && payload->is_number()) {
        const double number = payload->as_number();
        constexpr double upper_exclusive = 9223372036854775808.0;
        constexpr double lower = -9223372036854775808.0;
        if (std::trunc(number) == number && number >= lower && number < upper_exclusive) {
            return Result<LiteralKey>::success(LiteralKey{static_cast<std::int64_t>(number)});
        }
    }
    return Result<LiteralKey>::failure(invalid("literal key kind or value is invalid"));
}

Result<LiteralValue> decode(const InputValue& value, std::size_t depth) {
    if (depth > 128 || !value.is_table()) {
        return Result<LiteralValue>::failure(
            invalid("literal value must be a bounded tagged table"));
    }
    const auto& table = value.as_table();
    const InputValue* kind = field(table, "kind");
    if (kind == nullptr || !kind->is_string()) {
        return Result<LiteralValue>::failure(invalid("literal kind is missing"));
    }
    const std::string& tag = kind->as_string();
    if (tag == "nil" && exact_fields(value, {"kind"})) {
        return Result<LiteralValue>::success(LiteralValue{std::monostate{}});
    }
    if (tag == "boolean" || tag == "number" || tag == "string") {
        if (!exact_fields(value, {"kind", "value"})) {
            return Result<LiteralValue>::failure(invalid("literal fields do not match its kind"));
        }
        const InputValue* payload = field(table, "value");
        if (payload == nullptr)
            return Result<LiteralValue>::failure(invalid("literal payload is missing"));
        if (tag == "boolean" && payload->is_boolean()) {
            return Result<LiteralValue>::success(LiteralValue{payload->as_boolean()});
        }
        if (tag == "number" && payload->is_number() && std::isfinite(payload->as_number())) {
            return Result<LiteralValue>::success(LiteralValue{payload->as_number()});
        }
        if (tag == "string" && payload->is_string()) {
            return Result<LiteralValue>::success(LiteralValue{payload->as_string()});
        }
        return Result<LiteralValue>::failure(invalid("literal payload type is invalid"));
    }
    if (tag != "table" || !exact_fields(value, {"kind", "entries"})) {
        return Result<LiteralValue>::failure(invalid("literal kind or fields are invalid"));
    }
    const InputValue* entries_value = field(table, "entries");
    if (entries_value == nullptr || !dense_array(*entries_value)) {
        return Result<LiteralValue>::failure(invalid("literal entries must be a dense array"));
    }
    auto owner = std::make_shared<LiteralValue::Table>();
    const auto& entries = entries_value->as_table();
    owner->entries.reserve(entries.values.size());
    std::set<std::variant<std::string, std::int64_t>> keys;
    for (const InputValue& entry : entries.values) {
        if (!exact_fields(entry, {"key", "value"})) {
            return Result<LiteralValue>::failure(invalid("literal entry must have key and value"));
        }
        const auto& fields = entry.as_table();
        const InputValue* key_value = field(fields, "key");
        const InputValue* item_value = field(fields, "value");
        if (key_value == nullptr || item_value == nullptr) {
            return Result<LiteralValue>::failure(invalid("literal entry is incomplete"));
        }
        auto key = decode_key(*key_value);
        if (!key)
            return Result<LiteralValue>::failure(key.error());
        if (!keys.insert(key.value().value).second) {
            return Result<LiteralValue>::failure(invalid("literal table has duplicate keys"));
        }
        auto item = decode(*item_value, depth + 1);
        if (!item)
            return item;
        if (std::holds_alternative<std::monostate>(item.value().value)) {
            return Result<LiteralValue>::failure(invalid("literal table values cannot be nil"));
        }
        owner->entries.push_back(LiteralEntry{std::move(key).value(), std::move(item).value()});
    }
    return Result<LiteralValue>::success(LiteralValue{LiteralValue::TableOwner(std::move(owner))});
}

Result<LiteralValue> decode_plain(const InputValue& value, std::size_t depth) {
    if (depth > 64)
        return Result<LiteralValue>::failure(
            invalid("asset contract definitions exceed the depth limit"));
    if (value.is_boolean())
        return Result<LiteralValue>::success(LiteralValue{value.as_boolean()});
    if (value.is_number() && std::isfinite(value.as_number()))
        return Result<LiteralValue>::success(LiteralValue{value.as_number()});
    if (value.is_string())
        return Result<LiteralValue>::success(LiteralValue{value.as_string()});
    if (!value.is_table())
        return Result<LiteralValue>::failure(
            invalid("asset contract definitions contain an unsupported value"));

    const auto& input = value.as_table();
    if (input.keys.size() != input.values.size())
        return Result<LiteralValue>::failure(
            invalid("asset contract definition table is malformed"));
    auto owner = std::make_shared<LiteralValue::Table>();
    owner->entries.reserve(input.values.size());
    std::set<std::variant<std::string, std::int64_t>> keys;
    for (std::size_t index = 0; index < input.keys.size(); ++index) {
        LiteralKey key{input.keys[index]};
        if (!keys.insert(key.value).second)
            return Result<LiteralValue>::failure(
                invalid("asset contract definitions contain duplicate keys"));
        auto item = decode_plain(input.values[index], depth + 1);
        if (!item)
            return item;
        owner->entries.push_back(LiteralEntry{std::move(key), std::move(item).value()});
    }
    std::sort(owner->entries.begin(), owner->entries.end(),
              [](const auto& left, const auto& right) { return left.key.value < right.key.value; });
    return Result<LiteralValue>::success(LiteralValue{LiteralValue::TableOwner(std::move(owner))});
}
} // namespace

Result<LiteralValue> decode_literal(const InputValue& value) { return decode(value, 0); }
Result<LiteralValue> decode_plain_literal(const InputValue& value) {
    return decode_plain(value, 0);
}
} // namespace portemon::runtime::producer
