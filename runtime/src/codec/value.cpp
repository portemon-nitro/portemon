// Strict plain literal admission for generated data: Lua tables pass
// through with their native key and value types, no tagged wrapper.
#include "runtime/src/codec/value.hpp"

#include "runtime/src/producer/input_value.hpp"

#include <algorithm>
#include <cmath>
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
    if (const auto* leaf = std::get_if<LiteralValue::LeafOwner>(&left.value)) {
        const auto& other = std::get<LiteralValue::LeafOwner>(right.value);
        if ((leaf->get() == nullptr) != (other.get() == nullptr))
            return false;
        if (leaf->get() == nullptr)
            return true;
        return (*leaf)->family == other->family && (*leaf)->selector == other->selector &&
               (*leaf)->path == other->path;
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
    for (std::size_t index = 0; index < input.keys.size(); ++index) {
        auto item = decode_plain(input.values[index], depth + 1);
        if (!item)
            return item;
        owner->entries.push_back(
            LiteralEntry{LiteralKey{input.keys[index]}, std::move(item).value()});
    }
    std::sort(owner->entries.begin(), owner->entries.end(),
              [](const auto& left, const auto& right) { return left.key.value < right.key.value; });
    // After the sort, duplicate keys are adjacent.
    if (std::adjacent_find(owner->entries.begin(), owner->entries.end(),
                           [](const LiteralEntry& left, const LiteralEntry& right) {
                               return left.key.value == right.key.value;
                           }) != owner->entries.end())
        return Result<LiteralValue>::failure(
            invalid("asset contract definitions contain duplicate keys"));
    return Result<LiteralValue>::success(LiteralValue{LiteralValue::TableOwner(std::move(owner))});
}
} // namespace

// Plain-table admission under the public name; tagged wrappers are
// not accepted.
Result<LiteralValue> decode_plain_literal(const InputValue& value) {
    return decode_plain(value, 0);
}
} // namespace portemon::runtime::producer
