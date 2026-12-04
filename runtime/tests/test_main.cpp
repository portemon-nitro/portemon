// Explicit deterministic suite runner for native runtime tests.
#include "runtime/tests/test_support.hpp"

#include <array>
#include <string_view>
#include <utility>

namespace portemon::runtime::tests {
void buffer_tests();
void host_tests();
void value_tests();
} // namespace portemon::runtime::tests

int main(int argc, char** argv) {
    using namespace portemon::runtime::tests;
    const std::array suites = {
        std::pair<std::string_view, void (*)()>{"buffer", buffer_tests},
        std::pair<std::string_view, void (*)()>{"host", host_tests},
        std::pair<std::string_view, void (*)()>{"value", value_tests},
    };
    const std::string_view filter = argc == 2 ? argv[1] : "";
    std::size_t selected = 0;
    for (const auto& [name, run] : suites) {
        if (!filter.empty() && name.find(filter) == std::string_view::npos) {
            continue;
        }
        ++selected;
        run();
    }
    if (selected == 0) {
        std::cerr << "no native test suite matches filter\n";
        return EXIT_FAILURE;
    }
    if (failures != 0) {
        std::cerr << failures << " native check(s) failed\n";
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
