// Audio operation profile validation and identity hashing.
#include "runtime/src/producer/audio/audio_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_audio_bank_configuration(const AudioBankOperation& configuration) {
    return configuration.sound_path == "data/sound/gs_sound_data.sdat" &&
           configuration.bank_output.directory == "data/generated/audio/banks/" &&
           configuration.bank_output.suffix == ".lua" &&
           configuration.bank_output.min_digits == 4U &&
           configuration.sequences_output.directory == "data/generated/audio/sequences/" &&
           configuration.sequences_output.suffix == ".lua" &&
           configuration.sequences_output.min_digits == 4U &&
           configuration.samples_output.directory == "data/generated/audio/samples/" &&
           configuration.samples_output.suffix == ".pcm16le" &&
           configuration.sample_metadata_output.directory ==
               "data/generated/audio/sample-metadata/" &&
           configuration.sample_metadata_output.suffix == ".lua";
}

bool valid_audio_catalog_configuration(const AudioCatalogOperation& configuration) {
    return configuration.sound_path == "data/sound/gs_sound_data.sdat" &&
           configuration.output.path == "data/generated/audio/index.lua";
}

bool valid_audio_summary_configuration(const AudioSummaryOperation&) { return true; }

void hash_audio_bank_configuration(codec::Sha256& producer_context,
                                   const AudioBankOperation& configuration) {
    producer_context.update_string(configuration.sound_path);
    for (const IdOutput* output : {&configuration.bank_output, &configuration.sequences_output}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
        producer_context.update_u64(output->min_digits);
    }
    for (const SelectorIdOutput* output :
         {&configuration.samples_output, &configuration.sample_metadata_output}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
    }
}

void hash_audio_catalog_configuration(codec::Sha256& producer_context,
                                      const AudioCatalogOperation& configuration) {
    producer_context.update_string(configuration.sound_path);
    producer_context.update_string(configuration.output.path);
}

} // namespace portemon::runtime::producer::operation_detail
