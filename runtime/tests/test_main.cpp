// Explicit deterministic suite runner for native runtime tests.
#include "runtime/tests/test_support.hpp"

#include <array>
#include <exception>
#include <string_view>
#include <utility>

namespace portemon::runtime::tests {
void buffer_tests();
void host_tests();
void value_tests();
void codec_tests();
void nitro_g3d_tests();
void nitro_spl_tests();
void nitro_g2d_tests();
void rom_source_tests();
void producer_session_tests();
void producer_operation_tests();
void g2d_palette_bank_tests();
void audio_sbnk_tests();
void mon_catalog_tests();
void producer_scheduler_tests();
void storage_store_tests();
void storage_snapshot_tests();
void storage_blob_tests();
} // namespace portemon::runtime::tests

int main(int argc, char** argv) {
    using namespace portemon::runtime::tests;
    const std::array suites = {
        std::pair<std::string_view, void (*)()>{"nitro_spl", nitro_spl_tests},
        std::pair<std::string_view, void (*)()>{"audio_sbnk", audio_sbnk_tests},
        std::pair<std::string_view, void (*)()>{"nitro_g3d", nitro_g3d_tests},
        std::pair<std::string_view, void (*)()>{"nitro_g2d", nitro_g2d_tests},
        std::pair<std::string_view, void (*)()>{"mon_catalog", mon_catalog_tests},
        std::pair<std::string_view, void (*)()>{"buffer", buffer_tests},
        std::pair<std::string_view, void (*)()>{"host", host_tests},
        std::pair<std::string_view, void (*)()>{"value", value_tests},
        std::pair<std::string_view, void (*)()>{"codec", codec_tests},
        std::pair<std::string_view, void (*)()>{"rom_source", rom_source_tests},
        std::pair<std::string_view, void (*)()>{"g2d_palette_bank", g2d_palette_bank_tests},
        std::pair<std::string_view, void (*)()>{"producer_operation", producer_operation_tests},
        std::pair<std::string_view, void (*)()>{"producer_session", producer_session_tests},
        std::pair<std::string_view, void (*)()>{"producer_scheduler", producer_scheduler_tests},
        std::pair<std::string_view, void (*)()>{"storage_store", storage_store_tests},
        std::pair<std::string_view, void (*)()>{"storage_snapshot", storage_snapshot_tests},
        std::pair<std::string_view, void (*)()>{"storage_blob", storage_blob_tests},
    };
    if (argc > 2) {
        std::cerr << "usage: portemon_runtime_tests [suite-substring]\n";
        return EXIT_FAILURE;
    }
    const std::string_view filter = argc == 2 ? argv[1] : "";
    std::size_t selected = 0;
    for (const auto& [name, run] : suites) {
        if (!filter.empty() && name.find(filter) == std::string_view::npos) {
            continue;
        }
        ++selected;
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
