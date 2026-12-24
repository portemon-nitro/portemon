// Deterministic allocation failure control scoped to this test executable.
#include "runtime/tests/allocation_failure_seam.hpp"

#include <cstdlib>
#include <new>

namespace portemon::runtime::tests {
namespace {

thread_local std::size_t remaining_allocations = static_cast<std::size_t>(-1);
thread_local std::size_t failures_remaining = 0;
thread_local bool failure_triggered = false;

void release_allocation(void* memory) noexcept {
    std::free(memory); // NOLINT(cppcoreguidelines-owning-memory): matches global operator new.
}

} // namespace

void AllocationFailureSeam::fail_after(std::size_t successful_allocations) noexcept {
    remaining_allocations = successful_allocations;
    failure_triggered = false;
}

void AllocationFailureSeam::fail_next(std::size_t count) noexcept { failures_remaining = count; }

void AllocationFailureSeam::disable() noexcept {
    remaining_allocations = static_cast<std::size_t>(-1);
    failures_remaining = 0;
}

bool AllocationFailureSeam::triggered() noexcept { return failure_triggered; }

bool allocation_failure_requested() noexcept {
    if (failures_remaining != 0) {
        --failures_remaining;
        failure_triggered = true;
        return true;
    }
    if (remaining_allocations == static_cast<std::size_t>(-1)) {
        return false;
    }
    if (remaining_allocations != 0) {
        --remaining_allocations;
        return false;
    }
    remaining_allocations = static_cast<std::size_t>(-1);
    failure_triggered = true;
    return true;
}

} // namespace portemon::runtime::tests

void* operator new(std::size_t size) {
    if (portemon::runtime::tests::allocation_failure_requested()) {
        throw std::bad_alloc{};
    }
    // NOLINTNEXTLINE(cppcoreguidelines-owning-memory): returned to matching global operator delete.
    if (void* memory = std::malloc(size == 0 ? 1 : size); memory != nullptr) {
        return memory;
    }
    throw std::bad_alloc{};
}

void* operator new[](std::size_t size) { return ::operator new(size); }

void operator delete(void* memory) noexcept {
    portemon::runtime::tests::release_allocation(memory);
}
void operator delete[](void* memory) noexcept {
    portemon::runtime::tests::release_allocation(memory);
}
void operator delete(void* memory, std::size_t) noexcept {
    portemon::runtime::tests::release_allocation(memory);
}
void operator delete[](void* memory, std::size_t) noexcept {
    portemon::runtime::tests::release_allocation(memory);
}
