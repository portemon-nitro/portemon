// Test-executable-only control for deterministic native allocation failure.
#pragma once

#include <cstddef>

namespace portemon::runtime::tests {

class AllocationFailureSeam final {
  public:
    static void fail_after(std::size_t successful_allocations) noexcept;
    static void disable() noexcept;
    [[nodiscard]] static bool triggered() noexcept;
};

} // namespace portemon::runtime::tests
