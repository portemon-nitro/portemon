// Catalog-resource profile validation and hashing arms.
#include "runtime/src/producer/battle/catalog_operation.hpp"

#include "runtime/src/codec/hash.hpp"

#include <set>
#include <string>

namespace portemon::runtime::producer::operation_detail {

bool valid_g2d_catalog_resource_configuration(const G2dCatalogResourceOperation& configuration) {
    const bool publishing_valid =
        (!configuration.resources_output ||
         ((configuration.resources_output->directory.starts_with("assets/generated/") ||
           configuration.resources_output->directory.starts_with("data/generated/")) &&
          configuration.resources_output->directory.ends_with('/') &&
          !configuration.resources_output->suffix.empty() &&
          configuration.resources_output->suffix.front() == '.' &&
          configuration.resources_output->suffix.find('/') == std::string::npos &&
          valid_generated_file_path(configuration.resources_output->directory + "key" +
                                    configuration.resources_output->suffix))) &&
        (configuration.selections.empty()
             ? configuration.resources_output.has_value() == configuration.resource_key.has_value()
             : !configuration.resource_key.has_value());
    if (!publishing_valid)
        return false;
    if (!configuration.selections.empty()) {
        if (!configuration.resource.rom_source || configuration.resource.rom_source->member_id ||
            configuration.selections.size() > 512U)
            return false;
        std::set<std::string> keys;
        for (const G2dCatalogSelection& selection : configuration.selections) {
            if (selection.key.empty() || !keys.insert(selection.key).second ||
                (selection.normalize_depth &&
                 (selection.kind != G2dCatalogKind::cell ||
                  (*selection.normalize_depth != 3U && *selection.normalize_depth != 4U))) ||
                (selection.normalize_depth && selection.normalize_sibling_key) ||
                (selection.normalize_sibling_key && (selection.kind != G2dCatalogKind::cell ||
                                                     selection.normalize_sibling_key->empty())))
                return false;
        }
        return true;
    }
    return valid_raster_source(configuration.resource) &&
           (!configuration.normalize_depth ||
            (configuration.kind == G2dCatalogKind::cell &&
             (*configuration.normalize_depth == 3U || *configuration.normalize_depth == 4U)));
}

void hash_g2d_catalog_resource_configuration(codec::Sha256& producer_context,
                                             const G2dCatalogResourceOperation& configuration) {
    if (!configuration.selections.empty()) {
        producer_context.update_u64(0xCA7A1006U);
        producer_context.update_string(configuration.resource.rom_source->path);
        producer_context.update_u64(
            static_cast<std::uint64_t>(configuration.resource.rom_source->lz10_mode));
        producer_context.update_u64(configuration.selections.size());
        for (const G2dCatalogSelection& selection : configuration.selections) {
            producer_context.update_string(selection.key);
            producer_context.update_u64(static_cast<std::uint64_t>(selection.kind));
            producer_context.update_u64(selection.member_id);
            producer_context.update_u64(selection.normalize_depth ? 1U : 0U);
            if (selection.normalize_depth)
                producer_context.update_u64(*selection.normalize_depth);
            producer_context.update_u64(selection.normalize_sibling_key ? 1U : 0U);
            if (selection.normalize_sibling_key)
                producer_context.update_string(*selection.normalize_sibling_key);
            producer_context.update_u64(selection.publish_content_key ? 1U : 0U);
        }
        if (configuration.resources_output) {
            producer_context.update_u64(77040U);
            producer_context.update_string(configuration.resources_output->directory);
            producer_context.update_string(configuration.resources_output->suffix);
        }
        return;
    }
    producer_context.update_u64(configuration.resource.bytes ? 0U : 1U);
    if (configuration.resource.bytes)
        producer_context.update_bytes(configuration.resource.bytes->bytes());
    else {
        producer_context.update_string(configuration.resource.rom_source->path);
        producer_context.update_u64(configuration.resource.rom_source->member_id ? 1U : 0U);
        if (configuration.resource.rom_source->member_id)
            producer_context.update_u64(*configuration.resource.rom_source->member_id);
        producer_context.update_u64(
            static_cast<std::uint64_t>(configuration.resource.rom_source->lz10_mode));
    }
    producer_context.update_u64(static_cast<std::uint64_t>(configuration.kind));
    producer_context.update_u64(configuration.normalize_depth ? 1U : 0U);
    if (configuration.normalize_depth)
        producer_context.update_u64(*configuration.normalize_depth);
    if (configuration.resources_output) {
        producer_context.update_u64(77040U);
        producer_context.update_string(configuration.resources_output->directory);
        producer_context.update_string(configuration.resources_output->suffix);
        producer_context.update_string(*configuration.resource_key);
    }
}

} // namespace portemon::runtime::producer::operation_detail
