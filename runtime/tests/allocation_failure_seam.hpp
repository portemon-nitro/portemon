// Test-executable-only control for deterministic native allocation failure.
#pragma once

#include <cstddef>

namespace portemon::runtime::tests {

class AllocationFailureSeam final {
  public:
    static void fail_after(std::size_t successful_allocations) noexcept;
    // Fail the next `count` allocation requests outright (repeated
    // pressure, unlike the single failure fail_after produces).
    static void fail_next(std::size_t count) noexcept;
    static void disable() noexcept;
    [[nodiscard]] static bool triggered() noexcept;
};

} // namespace portemon::runtime::tests
