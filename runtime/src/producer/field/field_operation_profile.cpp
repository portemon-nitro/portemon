// Field camera/weather/emotes operation profile validation and identity hashing.
#include "runtime/src/producer/field/field_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_field_camera_configuration(const FieldCameraOperation& configuration) {
    return (configuration.cpu == "arm9" || configuration.cpu == "arm7") &&
           !configuration.pointer_file_offsets.empty() && configuration.record_count > 0 &&
           configuration.record_size == 0x24 &&
           configuration.profiles.path == "data/generated/field/camera/profiles.lua" &&
           configuration.provenance.path == "data/generated/field/camera/provenance.lua" &&
           configuration.marker.path == "data/generated/field/camera/complete";
}

bool valid_field_weather_configuration(const FieldWeatherOperation& configuration) {
    return !configuration.diamond_dust_dates.empty() &&
           configuration.catalog.path == "data/generated/field/weather/catalog.lua" &&
           configuration.provenance.path == "data/generated/field/weather/provenance.lua" &&
           configuration.marker.path == "data/generated/field/weather/complete";
}

bool valid_field_emotes_configuration(const FieldEmotesOperation& configuration) {
    return valid_rom_file_path(configuration.field_static_models_path) &&
           configuration.model.path == "data/generated/field/emotes/exclamation_model.lua" &&
           configuration.marker.path == "data/generated/field/emotes/complete" &&
           configuration.geometry.directory == "assets/generated/field/emotes/geometry/" &&
           configuration.geometry.suffix == ".g4gx" &&
           configuration.textures.directory == "assets/generated/field/emotes/textures/" &&
           configuration.textures.suffix == ".g4tx";
}

void hash_field_camera_configuration(codec::Sha256& producer_context,
                                     const FieldCameraOperation& configuration) {
    producer_context.update_string(configuration.cpu);
    producer_context.update_u64(configuration.overlay_id);
    for (const std::uint32_t offset : configuration.pointer_file_offsets)
        producer_context.update_u64(offset);
    producer_context.update_u64(configuration.record_count);
    producer_context.update_u64(configuration.record_size);
    producer_context.update_u64(configuration.expected_table_ram_address);
    producer_context.update_string(configuration.profiles.path);
    producer_context.update_string(configuration.provenance.path);
    producer_context.update_string(configuration.marker.path);
}

void hash_field_weather_configuration(codec::Sha256& producer_context,
                                      const FieldWeatherOperation& configuration) {
    for (const FieldWeatherDate& date : configuration.diamond_dust_dates) {
        producer_context.update_u64(date.month);
        producer_context.update_u64(date.day);
    }
    producer_context.update_u64(configuration.mt_silver_summit_map_id);
    producer_context.update_u64(configuration.lake_of_rage_map_id);
    producer_context.update_u64(configuration.defog_flag_id);
    producer_context.update_u64(configuration.flash_flag_id);
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.provenance.path);
    producer_context.update_string(configuration.marker.path);
}

} // namespace portemon::runtime::producer::operation_detail
