// ThreadSanitizer-profile replacement for the allocation-failure seam:
// the real seam replaces global operator new, which collides with the
// TSan runtime at link time, so this profile links no-op controls
// instead. Allocation-failure checks cannot inject under TSan.
#include "runtime/tests/allocation_failure_seam.hpp"

namespace portemon::runtime::tests {

void AllocationFailureSeam::fail_after(std::size_t) noexcept {}
void AllocationFailureSeam::fail_next(std::size_t) noexcept {}
void AllocationFailureSeam::disable() noexcept {}
bool AllocationFailureSeam::triggered() noexcept { return false; }

} // namespace portemon::runtime::tests
