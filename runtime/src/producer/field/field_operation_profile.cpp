// Field camera/weather/emotes operation profile validation.
#include "runtime/src/producer/field/field_operation.hpp"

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

} // namespace portemon::runtime::producer::operation_detail
