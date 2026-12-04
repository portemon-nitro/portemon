// Small Release-active assertions for native runtime tests.
#pragma once

#include <cstdlib>
#include <iostream>
#include <string_view>

namespace portemon::runtime::tests {

inline int failures = 0;

inline void check(bool condition, std::string_view expression, std::string_view file, int line) {
    if (condition) {
        return;
    }
    ++failures;
    std::cerr << file << ':' << line << ": check failed: " << expression << '\n';
}

} // namespace portemon::runtime::tests

#define PORTEMON_CHECK(expression)                                                                 \
    ::portemon::runtime::tests::check(static_cast<bool>(expression), #expression, __FILE__,        \
                                      __LINE__)
