// Small Release-active assertions for native runtime tests.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/producer/profile.hpp"

#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>
#include <string_view>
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

inline producer::LiteralValue native_definitions() { return producer::native_definition_values(); }

} // namespace portemon::runtime::tests

#define PORTEMON_CHECK(expression)                                                                 \
    ::portemon::runtime::tests::check(static_cast<bool>(expression), #expression, __FILE__,        \
                                      __LINE__)

#define PORTEMON_REQUIRE(expression)                                                               \
    ::portemon::runtime::tests::require(static_cast<bool>(expression), #expression, __FILE__,      \
                                        __LINE__)
