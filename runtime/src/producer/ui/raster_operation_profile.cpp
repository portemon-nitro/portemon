// Raster operation profile validation and identity hashing.
#include "runtime/src/producer/ui/raster_operation.hpp"

#include "runtime/src/codec/hash.hpp"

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

void hash_raster_compose_configuration(codec::Sha256& producer_context,
                                       const RasterComposeOperation& configuration) {
    producer_context.update_u64(configuration.width);
    producer_context.update_u64(configuration.height);
    producer_context.update_string(configuration.output.path);
    producer_context.update_u64(configuration.layers.size());
    for (const RasterLayer& layer : configuration.layers)
        hash_raster_layer(producer_context, layer);
}

void hash_raster_metrics_configuration(codec::Sha256& producer_context,
                                       const RasterMetricsOperation& configuration) {
    producer_context.update_u64(configuration.opaque_bounds ? 1U : 0U);
    producer_context.update_u64(configuration.bottom_edge_colors ? 1U : 0U);
    producer_context.update_u64(configuration.images.size());
    for (const RasterLayer& layer : configuration.images)
        hash_raster_layer(producer_context, layer);
}

void hash_raster_pack_configuration(codec::Sha256& producer_context,
                                    const RasterPackOperation& configuration) {
    producer_context.update_u64(configuration.width);
    producer_context.update_string(configuration.output.path);
    producer_context.update_u64(configuration.images.size());
    for (const RasterLayer& layer : configuration.images)
        hash_raster_layer(producer_context, layer);
}

void hash_raster_indexed_highlights_configuration(
    codec::Sha256& producer_context, const RasterIndexedHighlightsOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character);
    hash_raster_source(configuration.palette);
    hash_raster_source(configuration.base_screen);
    hash_raster_source(configuration.overlay_screen);
    producer_context.update_u64(configuration.palette_copies.size());
    for (const PaletteBankCopy& copy : configuration.palette_copies) {
        producer_context.update_u64(copy.dest_bank);
        producer_context.update_u64(copy.source_bank);
        producer_context.update_u64(copy.from_alternate ? 1U : 0U);
    }
    producer_context.update_u64(configuration.entry_base);
    producer_context.update_u64(configuration.entry_count);
    producer_context.update_u64(configuration.level_max);
    producer_context.update_u64(configuration.blend_ev_a);
    producer_context.update_u64(configuration.blend_ev_b);
    producer_context.update_u64(configuration.blend_divisor);
    producer_context.update_u64(configuration.touch_reject_index);
    producer_context.update_u64(configuration.controls.size());
    for (const RasterHighlightControl& control : configuration.controls) {
        producer_context.update_u64(control.x);
        producer_context.update_u64(control.y);
        producer_context.update_u64(control.width);
        producer_context.update_u64(control.height);
    }
    producer_context.update_string(configuration.frames_directory);
    producer_context.update_string(configuration.frames_separator);
    producer_context.update_string(configuration.frames_suffix);
    producer_context.update_u64(configuration.frames_min_digits);
    producer_context.update_u64(configuration.frames_id_base);
}

} // namespace portemon::runtime::producer::operation_detail
