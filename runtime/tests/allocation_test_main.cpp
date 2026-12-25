// Allocation-failure scenarios for the seam executable (see CMakeLists).
// Only the owning test functions that contain seam-guarded blocks run
// here; the main test binary links the no-op stub and skips them.
#include "runtime/tests/test_support.hpp"

#include <array>
#include <exception>
#include <utility>

namespace portemon::runtime::tests {
void storage_store_tests();
void bundle_operation_tests();
void retired_store_release_allocation_free_tests();
} // namespace portemon::runtime::tests

int main() {
    using namespace portemon::runtime::tests;
    const std::array suites = {
        std::pair<const char*, void (*)()>{"storage_store", storage_store_tests},
        std::pair<const char*, void (*)()>{"bundle_operation", bundle_operation_tests},
        std::pair<const char*, void (*)()>{"retired_store_release_allocation_free",
                                           retired_store_release_allocation_free_tests},
    };
    for (const auto& [name, run] : suites) {
        try {
            run();
        } catch (const RequireFailure&) {
            std::cerr << name << ": stopped at failed require\n";
        } catch (const std::exception& error) {
            ++failures;
            std::cerr << name << ": exception: " << error.what() << '\n';
        } catch (...) {
            ++failures;
            std::cerr << name << ": unknown exception\n";
        }
    }
    if (failures != 0) {
        std::cerr << failures << " native check(s) failed\n";
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
