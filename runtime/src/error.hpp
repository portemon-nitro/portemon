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
    session_not_ready,
    persistence,
    terminal,
    source_required,
    source_mismatch,
    source_busy,
    source_state,
    source_consumed,
    stale_permit,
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

    [[nodiscard]] T& value() & noexcept {
        assert(has_value());
        T* result = std::get_if<T>(&value_);
        assert(result != nullptr);
        return *result;
    }

    [[nodiscard]] const T& value() const& noexcept {
        assert(has_value());
        const T* result = std::get_if<T>(&value_);
        assert(result != nullptr);
        return *result;
    }

    [[nodiscard]] T&& value() && noexcept {
        assert(has_value());
        T* result = std::get_if<T>(&value_);
        assert(result != nullptr);
        return std::move(*result);
    }

    [[nodiscard]] Error& error() & noexcept {
        assert(!has_value());
        Error* result = std::get_if<Error>(&value_);
        assert(result != nullptr);
        return *result;
    }

    [[nodiscard]] const Error& error() const& noexcept {
        assert(!has_value());
        const Error* result = std::get_if<Error>(&value_);
        assert(result != nullptr);
        return *result;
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

    [[nodiscard]] const Error& error() const& noexcept {
        assert(!has_value());
        const Error* result = std::get_if<Error>(&value_);
        assert(result != nullptr);
        return *result;
    }

  private:
    explicit Result(std::monostate value) : value_(value) {}
    explicit Result(Error error) : value_(std::move(error)) {}

    std::variant<std::monostate, Error> value_;
};

} // namespace portemon::runtime
