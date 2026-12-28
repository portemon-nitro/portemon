// Small value-based errors shared across the native runtime.
#pragma once

// backtrace() is available on glibc and Apple libc, but not on Android
// (bionic does not declare it here) or MSVC (no <execinfo.h> at all);
// the misuse path still prints its message and aborts without frames.
#if defined(__APPLE__) || (defined(__linux__) && !defined(__ANDROID__))
#define PORTEMON_HAS_BACKTRACE 1
#include <execinfo.h>
#else
#define PORTEMON_HAS_BACKTRACE 0
#endif

#include <cassert>
#include <concepts>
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
#if PORTEMON_HAS_BACKTRACE
    void* frames[48];
    const int count = backtrace(frames, 48);
    backtrace_symbols_fd(frames, count, 2);
#endif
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
    not_found,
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
    static Result success()
        requires std::same_as<T, std::monostate>
    {
        return Result(std::monostate{});
    }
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
    [[nodiscard]] const T&& value() const&& = delete;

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

namespace detail {

template <class R> decltype(auto) try_unwrap(R&& result) { return std::move(result).value(); }

template <class T> struct AllocateResult {
    using type = Result<T>;
};

template <> struct AllocateResult<void> {
    using type = Result<std::monostate>;
};

} // namespace detail

// Unwraps `expr` into `var`, forwarding its error unchanged from a
// function returning any Result<U>. `expr` must be an rvalue: an
// lvalue would be silently moved from, emptying the caller's result.
// Use unique variable names per scope; each evaluation declares
// temporaries named after `var`.
#define PORTEMON_TRY(var, expr)                                                                    \
    static_assert(                                                                                 \
        !std::is_lvalue_reference_v<decltype((expr))>,                                             \
        "PORTEMON_TRY requires an rvalue Result; pass std::move(...) for named results");          \
    auto&& portemon_try_result_##var = (expr);                                                     \
    if (!portemon_try_result_##var)                                                                \
        return ::portemon::runtime::Failure{std::move(portemon_try_result_##var).error()};         \
    auto var = ::portemon::runtime::detail::try_unwrap(std::move(portemon_try_result_##var))

// Statement form for Result<std::monostate> checks: forwards the
// error unchanged without declaring a named value.
#define PORTEMON_RETURN_IF_ERROR(expr)                                                             \
    do {                                                                                           \
        auto&& portemon_return_result = (expr);                                                    \
        if (!portemon_return_result)                                                               \
            return ::portemon::runtime::Failure{std::move(portemon_return_result).error()};        \
    } while (false)

// The one shared helper for input-sized buffers: runs `allocate`,
// which returns a value, and turns std::bad_alloc and
// std::length_error into a failed Result. A callable returning void
// yields Result<std::monostate>. All other allocation failures are
// fatal (allocation_fatal), never caught here.
template <class F>
auto allocate_or_error(F&& allocate, const char* context = "input buffer allocation failed") ->
    typename detail::AllocateResult<std::decay_t<std::invoke_result_t<F&>>>::type {
    using return_type = std::decay_t<std::invoke_result_t<F&>>;
    using result_type = typename detail::AllocateResult<return_type>::type;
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
