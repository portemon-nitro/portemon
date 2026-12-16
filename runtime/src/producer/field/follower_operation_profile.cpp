// Follower-interactions profile validation and hashing arms.
#include "runtime/src/producer/field/follower_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_follower_interactions_configuration(const FollowerInteractionsOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return true;
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.rules) && archive_valid(configuration.programs) &&
           archive_valid(configuration.motions) && archive_valid(configuration.species_classes) &&
           archive_valid(configuration.messages) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.schema.empty() && !configuration.charmap_version.empty() &&
           configuration.rule_size >= 20U && configuration.rule_size <= 1024U &&
           configuration.common_rule_count > 0U && configuration.common_rule_count <= 4096U &&
           configuration.section_rule_count > 0U && configuration.section_rule_count <= 4096U &&
           configuration.map_section_count > 0U && configuration.map_section_count <= 65536U &&
           configuration.program_size >= 52U && configuration.program_size <= 4096U &&
           configuration.program_count > 0U && configuration.program_count <= 1048576U &&
           configuration.motion_size >= 80U && configuration.motion_size <= 4096U &&
           configuration.motion_count > 0U && configuration.motion_count <= 1048576U &&
           configuration.species_class_size > 0U && configuration.species_class_size <= 1048576U &&
           configuration.species_class_count > 0U && configuration.species_class_count <= 4096U &&
           configuration.max_species > 0U &&
           configuration.max_species <= configuration.species_class_size &&
           configuration.accessory_count > 0U && configuration.accessory_count <= 100U &&
           !configuration.reactions.empty() && !configuration.glyphs.empty() &&
           !configuration.control_names.empty();
}

void hash_follower_interactions_configuration(codec::Sha256& producer_context,
                                              const FollowerInteractionsOperation& configuration) {
    const auto hash_archive = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive(configuration.rules);
    hash_archive(configuration.programs);
    hash_archive(configuration.motions);
    hash_archive(configuration.species_classes);
    hash_archive(configuration.messages);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.schema);
    producer_context.update_string(configuration.charmap_version);
    for (const std::uint32_t value :
         {configuration.rule_size, configuration.common_rule_count,
          configuration.section_rule_count, configuration.map_section_count,
          configuration.program_size, configuration.program_count, configuration.motion_size,
          configuration.motion_count, configuration.species_class_size,
          configuration.species_class_count, configuration.max_species,
          configuration.accessory_count, configuration.plain_accessory_bank,
          configuration.article_accessory_bank, configuration.location_bank,
          configuration.origin_location_bank})
        producer_context.update_u64(value);
    producer_context.update_u64(configuration.section_ids.size());
    for (const std::uint32_t section_id : configuration.section_ids)
        producer_context.update_u64(section_id);
    producer_context.update_u64(configuration.reactions.size());
    for (const FollowerReactionDefinition& reaction : configuration.reactions) {
        producer_context.update_string(reaction.definition);
        producer_context.update_string(reaction.resource_key);
    }
    producer_context.update_u64(configuration.glyphs.size());
    for (const FieldMessageGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    producer_context.update_u64(configuration.control_names.size());
    for (const FieldMessageControlName& control : configuration.control_names) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
}

} // namespace portemon::runtime::producer::operation_detail
