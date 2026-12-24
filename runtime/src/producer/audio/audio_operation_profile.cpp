// Audio operation profile validation.
#include "runtime/src/producer/audio/audio_operation.hpp"

namespace portemon::runtime::producer::operation_detail {
namespace {

template <typename Output> bool valid_id_output_shape(const Output& output) {
    return (output.directory.starts_with("data/generated/") ||
            output.directory.starts_with("assets/generated/")) &&
           output.directory.ends_with('/') && !output.suffix.empty() &&
           output.suffix.front() == '.' && output.suffix.find('/') == std::string::npos;
}

bool valid_id_output_shape(const IdOutput& output) {
    return (output.directory.starts_with("data/generated/") ||
            output.directory.starts_with("assets/generated/")) &&
           output.directory.ends_with('/') && !output.suffix.empty() &&
           output.suffix.front() == '.' && output.suffix.find('/') == std::string::npos &&
           output.min_digits <= 10U;
}

} // namespace

bool valid_audio_bank_configuration(const AudioBankOperation& configuration) {
    return valid_rom_file_path(configuration.sound_path) &&
           valid_id_output_shape(configuration.bank_output) &&
           valid_id_output_shape(configuration.sequences_output) &&
           valid_id_output_shape(configuration.samples_output) &&
           valid_id_output_shape(configuration.sample_metadata_output);
}

bool valid_audio_catalog_configuration(const AudioCatalogOperation& configuration) {
    return valid_rom_file_path(configuration.sound_path) &&
           valid_output_path(configuration.output.path);
}

bool valid_audio_summary_configuration(const AudioSummaryOperation&) { return true; }

} // namespace portemon::runtime::producer::operation_detail
