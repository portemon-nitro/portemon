// Small value-based errors shared across the native runtime.
#pragma once

#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <new>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>

#if defined(__clang__)
#define PORTEMON_GUARDED_BY(x) __attribute__((guarded_by(x)))
#define PORTEMON_REQUIRES_CAPABILITY(...) __attribute__((requires_capability(__VA_ARGS__)))
#else
#define PORTEMON_GUARDED_BY(x)
#define PORTEMON_REQUIRES_CAPABILITY(...)
#endif

namespace portemon::runtime {

// The one allocation-failure path for non-recoverable allocations:
// writes a fixed message without allocating, then aborts. Thread entry
// points catch std::bad_alloc and call this (see
// .agents/docs/adr/native-allocation-failure.md).
[[noreturn]] inline void allocation_fatal() noexcept {
    static constexpr char message[] = "portemon: allocation failed\n";
    std::fputs(message, stderr);
    std::fflush(stderr);
    std::abort();
}

[[noreturn]] inline void result_misuse_fatal() noexcept {
    static constexpr char message[] = "portemon: Result accessed without a value\n";
    std::fputs(message, stderr);
    std::fflush(stderr);
    std::abort();
}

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

// Convertible to any Result<T>: `return Failure{error};` forwards an
// error from a different Result type without rewriting it.
struct Failure final {
    Error error;
};

template <typename T> class [[nodiscard]] Result final {
  public:
    Result(Failure failure) : value_(std::move(failure.error)) {}

    static Result success(T value) { return Result(std::move(value)); }
    static Result failure(Error error) { return Result(std::move(error)); }

    [[nodiscard]] bool has_value() const noexcept { return std::holds_alternative<T>(value_); }

    [[nodiscard]] explicit operator bool() const noexcept { return has_value(); }

    [[nodiscard]] T& value() & noexcept {
        T* result = std::get_if<T>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] const T& value() const& noexcept {
        const T* result = std::get_if<T>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] T&& value() && noexcept {
        T* result = std::get_if<T>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return std::move(*result);
    }

    // A const rvalue result cannot move out of its value; doing so
    // silently copies instead. Make it a compile error.
    const T&& value() const&& = delete;

    [[nodiscard]] Error& error() & noexcept {
        Error* result = std::get_if<Error>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] const Error& error() const& noexcept {
        const Error* result = std::get_if<Error>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] Error&& error() && noexcept {
        Error* result = std::get_if<Error>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return std::move(*result);
    }

  private:
    explicit Result(T value) : value_(std::move(value)) {}
    explicit Result(Error error) : value_(std::move(error)) {}

    std::variant<T, Error> value_;
};

template <> class [[nodiscard]] Result<std::monostate> final {
  public:
    Result(Failure failure) : value_(std::move(failure.error)) {}

    static Result success() { return Result(std::monostate{}); }
    static Result failure(Error error) { return Result(std::move(error)); }

    [[nodiscard]] bool has_value() const noexcept {
        return std::holds_alternative<std::monostate>(value_);
    }

    [[nodiscard]] explicit operator bool() const noexcept { return has_value(); }

    [[nodiscard]] std::monostate& value() & noexcept {
        std::monostate* result = std::get_if<std::monostate>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] const Error& error() const& noexcept {
        const Error* result = std::get_if<Error>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return *result;
    }

    [[nodiscard]] Error&& error() && noexcept {
        Error* result = std::get_if<Error>(&value_);
        if (result == nullptr)
            result_misuse_fatal();
        return std::move(*result);
    }

  private:
    explicit Result(std::monostate value) : value_(value) {}
    explicit Result(Error error) : value_(std::move(error)) {}

    std::variant<std::monostate, Error> value_;
};

namespace detail {

template <class R> decltype(auto) try_unwrap(R&& result) {
    if constexpr (requires { std::move(result).value(); }) {
        return std::move(result).value();
    } else {
        return std::monostate{};
    }
}

template <class T> struct allocate_result {
    using type = Result<T>;
};

template <> struct allocate_result<void> {
    using type = Result<std::monostate>;
};

} // namespace detail

// Unwraps `expr` into `var`, forwarding its error unchanged from a
// function returning any Result<U>. Use unique variable names per
// scope; each evaluation declares temporaries named after `var`.
#define PORTEMON_TRY(var, expr)                                                                    \
    auto&& portemon_try_result_##var = (expr);                                                     \
    if (!portemon_try_result_##var)                                                                \
        return ::portemon::runtime::Failure{std::move(portemon_try_result_##var).error()};         \
    auto var = ::portemon::runtime::detail::try_unwrap(std::move(portemon_try_result_##var))

// The one shared helper for input-sized buffers: runs `allocate`,
// which returns a value, and turns std::bad_alloc and
// std::length_error into a failed Result. A callable returning void
// yields Result<std::monostate>. All other allocation failures are
// fatal (allocation_fatal), never caught here.
template <class F>
auto allocate_or_error(F&& allocate, const char* context = "input buffer allocation failed") ->
    typename detail::allocate_result<std::decay_t<std::invoke_result_t<F&>>>::type {
    using return_type = std::decay_t<std::invoke_result_t<F&>>;
    using result_type = typename detail::allocate_result<return_type>::type;
    try {
        if constexpr (std::is_void_v<return_type>) {
            std::invoke(allocate);
            return result_type::success();
        } else {
            return result_type::success(std::invoke(allocate));
        }
    } catch (const std::bad_alloc&) {
        return result_type::failure(Error{ErrorCode::allocation_failed, context});
    } catch (const std::length_error&) {
        return result_type::failure(Error{ErrorCode::allocation_failed, context});
    }
}

} // namespace portemon::runtime
