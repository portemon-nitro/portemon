// Raster operation profile validation.
#include "runtime/src/producer/ui/raster_operation.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_raster_compose_configuration(const RasterComposeOperation& configuration) {
    return configuration.width > 0U && configuration.width <= 4096U && configuration.height > 0U &&
           configuration.height <= 4096U && valid_output_path(configuration.output.path) &&
           valid_raster_layers(configuration.layers);
}

bool valid_raster_metrics_configuration(const RasterMetricsOperation& configuration) {
    return valid_raster_layers(configuration.images);
}

bool valid_raster_pack_configuration(const RasterPackOperation& configuration) {
    return configuration.width <= 4096U && valid_output_path(configuration.output.path) &&
           valid_raster_layers(configuration.images);
}

bool valid_raster_indexed_highlights_configuration(
    const RasterIndexedHighlightsOperation& configuration) {
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) &&
           valid_raster_source(configuration.base_screen) &&
           valid_raster_source(configuration.overlay_screen) &&
           valid_palette_copies(configuration.palette_copies, false) &&
           configuration.entry_base <= 65535U && configuration.entry_count > 0U &&
           configuration.entry_count <= 64U && configuration.level_max <= 255U &&
           configuration.blend_ev_a <= 255U && configuration.blend_ev_b <= 255U &&
           configuration.blend_divisor > 0U && configuration.blend_divisor <= 255U &&
           configuration.touch_reject_index <= 255U && !configuration.controls.empty() &&
           configuration.controls.size() <= 64U &&
           std::all_of(configuration.controls.begin(), configuration.controls.end(),
                       [](const RasterHighlightControl& control) {
                           return control.x <= 4096U && control.y <= 4096U && control.width > 0U &&
                                  control.width <= 4096U && control.height > 0U &&
                                  control.height <= 4096U;
                       }) &&
           configuration.frames_min_digits <= 10U && configuration.frames_id_base <= 4096U &&
           valid_output_path(configuration.frames_directory + "0" + configuration.frames_separator +
                             "0" + configuration.frames_suffix);
}

} // namespace portemon::runtime::producer::operation_detail
