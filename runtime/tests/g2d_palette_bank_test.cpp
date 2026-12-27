// Strict typed support for source-selected G2D palette-bank remapping.
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstdint>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {
namespace {

using producer::InputKey;
using producer::InputValue;

InputValue table(std::vector<InputKey> keys, std::vector<InputValue> values) {
    auto result = InputValue::table(std::move(keys), std::move(values));
    PORTEMON_CHECK(result);
    return std::move(result).value();
}

InputValue number(double value) {
    auto result = InputValue::number(value);
    PORTEMON_CHECK(result);
    return std::move(result).value();
}

InputValue member(std::uint32_t member_id) {
    std::vector<InputValue> values;
    values.push_back(InputValue::string("narc_member"));
    values.push_back(InputValue::string("data/ui/touch_subwindow.narc"));
    values.push_back(number(static_cast<double>(member_id)));
    return table({InputKey{std::string("kind")}, InputKey{std::string("path")},
                  InputKey{std::string("memberId")}},
                 std::move(values));
}

} // namespace

void g2d_palette_bank_tests() {
    std::vector<InputValue> source_values;
    source_values.push_back(member(1));
    source_values.push_back(member(0));
    source_values.push_back(member(4));
    auto sources = table({InputKey{std::string("character")}, InputKey{std::string("palette")},
                          InputKey{std::string("screen")}},
                         std::move(source_values));

    std::vector<InputValue> parameter_values;
    parameter_values.push_back(InputValue::boolean(true));
    parameter_values.push_back(InputValue::boolean(false));
    parameter_values.push_back(number(1));
    auto parameters =
        table({InputKey{std::string("transparentZero")}, InputKey{std::string("backdrop")},
               InputKey{std::string("paletteBank")}},
              std::move(parameter_values));

    std::vector<InputValue> image_values;
    image_values.push_back(InputValue::string("file"));
    image_values.push_back(InputValue::string("assets/generated/ui/no-normal.g4im"));
    auto image = table({InputKey{std::string("kind")}, InputKey{std::string("path")}},
                       std::move(image_values));
    std::vector<InputValue> output_values;
    output_values.push_back(std::move(image));
    auto outputs = table({InputKey{std::string("image")}}, std::move(output_values));

    auto decoded = producer::decode_operation("nitro.g2d.screen", sources, parameters, outputs);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    if (decoded)
        PORTEMON_CHECK(std::holds_alternative<producer::G2dScreen>(decoded.value()));

    std::vector<InputValue> grid_source_values;
    grid_source_values.push_back(member(0));
    grid_source_values.push_back(member(1));
    auto grid_sources =
        table({InputKey{std::string("character")}, InputKey{std::string("palette")}},
              std::move(grid_source_values));
    std::vector<InputValue> grid_parameter_values;
    grid_parameter_values.push_back(number(3));
    grid_parameter_values.push_back(number(6));
    grid_parameter_values.push_back(number(1));
    grid_parameter_values.push_back(number(2));
    auto grid_parameters =
        table({InputKey{std::string("firstTile")}, InputKey{std::string("columns")},
               InputKey{std::string("rows")}, InputKey{std::string("paletteBank")}},
              std::move(grid_parameter_values));
    std::vector<InputValue> grid_image_values;
    grid_image_values.push_back(InputValue::string("file"));
    grid_image_values.push_back(InputValue::string("assets/generated/ui/tile-grid.g4im"));
    auto grid_image = table({InputKey{std::string("kind")}, InputKey{std::string("path")}},
                            std::move(grid_image_values));
    std::vector<InputValue> grid_outputs_values;
    grid_outputs_values.push_back(std::move(grid_image));
    auto grid_outputs = table({InputKey{std::string("image")}}, std::move(grid_outputs_values));
    auto grid_decoded = producer::decode_operation("nitro.g2d.tile_grid", grid_sources,
                                                   grid_parameters, grid_outputs);
    PORTEMON_CHECK(grid_decoded);
    if (grid_decoded) {
        const auto* grid = std::get_if<producer::G2dTileGrid>(&grid_decoded.value());
        PORTEMON_CHECK(grid != nullptr);
        if (grid != nullptr) {
            PORTEMON_CHECK(grid->character_path && grid->character_path->member_id == 0U);
            PORTEMON_CHECK(grid->palette_path && grid->palette_path->member_id == 1U);
            PORTEMON_CHECK(grid->first_tile == 3U);
            PORTEMON_CHECK(grid->columns == 6U);
            PORTEMON_CHECK(grid->rows == 1U);
            PORTEMON_CHECK(grid->palette_bank == 2U);
        }
    }
}

} // namespace portemon::runtime::tests
