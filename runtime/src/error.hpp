// Small value-based errors shared across the native runtime.
#pragma once

#include <cassert>
#include <cstdint>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>

namespace portemon::runtime {

enum class ErrorCode : std::uint8_t {
    invalid_input,
    out_of_range,
    overflow,
    allocation_failed,
    closed,
    io,
    codec,
    conflict,
    cancelled,
    persistence,
    terminal,
};

struct Error final {
    ErrorCode code;
    std::string context;
};

template <typename T> class [[nodiscard]] Result final {
  public:
    static Result success(T value) { return Result(std::move(value)); }
    static Result failure(Error error) { return Result(std::move(error)); }

    [[nodiscard]] bool has_value() const noexcept { return std::holds_alternative<T>(value_); }

    [[nodiscard]] explicit operator bool() const noexcept { return has_value(); }

    [[nodiscard]] T& value() & {
        assert(has_value());
        return std::get<T>(value_);
    }

    [[nodiscard]] const T& value() const& {
        assert(has_value());
        return std::get<T>(value_);
    }

    [[nodiscard]] T&& value() && {
        assert(has_value());
        return std::get<T>(std::move(value_));
    }

    [[nodiscard]] Error& error() & {
        assert(!has_value());
        return std::get<Error>(value_);
    }

    [[nodiscard]] const Error& error() const& {
        assert(!has_value());
        return std::get<Error>(value_);
    }

  private:
    explicit Result(T value) : value_(std::move(value)) {}
    explicit Result(Error error) : value_(std::move(error)) {}

    std::variant<T, Error> value_;
};

template <> class [[nodiscard]] Result<std::monostate> final {
  public:
    static Result success() { return Result(std::monostate{}); }
    static Result failure(Error error) { return Result(std::move(error)); }

    [[nodiscard]] bool has_value() const noexcept {
        return std::holds_alternative<std::monostate>(value_);
    }

    [[nodiscard]] explicit operator bool() const noexcept { return has_value(); }

    [[nodiscard]] const Error& error() const& {
        assert(!has_value());
        return std::get<Error>(value_);
    }

  private:
    explicit Result(std::monostate value) : value_(value) {}
    explicit Result(Error error) : value_(std::move(error)) {}

    std::variant<std::monostate, Error> value_;
};

} // namespace portemon::runtime
