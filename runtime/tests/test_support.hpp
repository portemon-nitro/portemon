// Small Release-active assertions for native runtime tests.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/producer/profile.hpp"

#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {

inline int failures = 0;

inline void check(bool condition, std::string_view expression, std::string_view file, int line) {
    if (condition) {
        return;
    }
    ++failures;
    std::cerr << file << ':' << line << ": check failed: " << expression << '\n';
}

// Thrown by PORTEMON_REQUIRE so a failed precondition stops the current
// suite instead of dereferencing a failed Result on the next line.
struct RequireFailure final {};

inline void require(bool condition, std::string_view expression, std::string_view file, int line) {
    if (condition) {
        return;
    }
    ++failures;
    std::cerr << file << ':' << line << ": require failed: " << expression << '\n';
    throw RequireFailure{};
}

// Polls the predicate until it holds or a single generous deadline
// expires, so a passing test never waits on wall-clock timing and a
// slow machine only fails after 30 s rather than at a tight 1 s bound.
template <typename Predicate> bool eventually(Predicate&& predicate) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
    while (std::chrono::steady_clock::now() < deadline) {
        if (predicate()) {
            return true;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return predicate();
}

inline producer::LiteralValue native_definitions() { return producer::native_definition_values(); }

} // namespace portemon::runtime::tests

#define PORTEMON_CHECK(expression)                                                                 \
    ::portemon::runtime::tests::check(static_cast<bool>(expression), #expression, __FILE__,        \
                                      __LINE__)

#define PORTEMON_REQUIRE(expression)                                                               \
    ::portemon::runtime::tests::require(static_cast<bool>(expression), #expression, __FILE__,      \
                                        __LINE__)
