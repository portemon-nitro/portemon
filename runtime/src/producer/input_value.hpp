// One owned, temporary representation for protected Lua value admission.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cassert>
#include <cmath>
#include <cstdint>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

using InputKey = std::variant<std::string, std::int64_t>;

class InputValue final {
  public:
    ~InputValue() = default;
    struct Table final {
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
    };

    // A literal tree read straight from Lua: the finalize record values the
    // request reader admits without building a second tree.
    using Storage =
        std::variant<bool, double, std::string, Table, storage::ImmutableBuffer, LiteralValue>;

    InputValue(InputValue&&) noexcept = default;
    InputValue& operator=(InputValue&&) noexcept = default;
    InputValue(const InputValue&) = delete;
    InputValue& operator=(const InputValue&) = delete;

    [[nodiscard]] static InputValue boolean(bool value) { return InputValue(Storage(value)); }

    [[nodiscard]] static Result<InputValue> number(double value) {
        if (!std::isfinite(value)) {
            return Result<InputValue>::failure(
                {ErrorCode::invalid_input, "input number must be finite"});
        }
        return Result<InputValue>::success(InputValue(Storage(value)));
    }

    [[nodiscard]] static InputValue string(std::string value) {
        return InputValue(Storage(std::move(value)));
    }

    [[nodiscard]] static Result<InputValue> table(std::vector<InputKey> keys,
                                                  std::vector<InputValue> values) {
        if (keys.size() != values.size()) {
            return Result<InputValue>::failure(
                {ErrorCode::invalid_input, "input table key/value counts differ"});
        }
        Table table{std::move(keys), std::move(values)};
        return Result<InputValue>::success(InputValue(Storage(std::move(table))));
    }

    [[nodiscard]] static Result<InputValue> bytes(storage::ImmutableBuffer value) {
        if (!value) {
            return Result<InputValue>::failure(
                {ErrorCode::invalid_input, "input byte owner is empty"});
        }
        return Result<InputValue>::success(InputValue(Storage(std::move(value))));
    }

    [[nodiscard]] static InputValue literal(LiteralValue value) {
        return InputValue(Storage(std::move(value)));
    }

    [[nodiscard]] bool as_boolean() const {
        assert(std::holds_alternative<bool>(value_));
        return std::get<bool>(value_);
    }

    [[nodiscard]] double as_number() const {
        assert(std::holds_alternative<double>(value_));
        return std::get<double>(value_);
    }

    [[nodiscard]] const std::string& as_string() const {
        assert(std::holds_alternative<std::string>(value_));
        return std::get<std::string>(value_);
    }

    [[nodiscard]] const Table& as_table() const {
        assert(std::holds_alternative<Table>(value_));
        return std::get<Table>(value_);
    }

    [[nodiscard]] const storage::ImmutableBuffer& as_bytes() const {
        assert(std::holds_alternative<storage::ImmutableBuffer>(value_));
        return std::get<storage::ImmutableBuffer>(value_);
    }

    [[nodiscard]] const LiteralValue& as_literal() const {
        assert(std::holds_alternative<LiteralValue>(value_));
        return std::get<LiteralValue>(value_);
    }

    [[nodiscard]] bool is_table() const noexcept { return std::holds_alternative<Table>(value_); }
    [[nodiscard]] bool is_string() const noexcept {
        return std::holds_alternative<std::string>(value_);
    }
    [[nodiscard]] bool is_boolean() const noexcept { return std::holds_alternative<bool>(value_); }
    [[nodiscard]] bool is_number() const noexcept { return std::holds_alternative<double>(value_); }
    [[nodiscard]] bool is_bytes() const noexcept {
        return std::holds_alternative<storage::ImmutableBuffer>(value_);
    }
    [[nodiscard]] bool is_literal() const noexcept {
        return std::holds_alternative<LiteralValue>(value_);
    }

  private:
    explicit InputValue(Storage value) noexcept : value_(std::move(value)) {}

    Storage value_;
};

} // namespace portemon::runtime::producer
