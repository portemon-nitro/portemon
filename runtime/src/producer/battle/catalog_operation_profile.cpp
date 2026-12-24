// Catalog-resource profile validation.
#include "runtime/src/producer/battle/catalog_operation.hpp"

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

} // namespace portemon::runtime::producer::operation_detail
