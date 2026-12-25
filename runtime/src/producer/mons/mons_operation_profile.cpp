// Mon operation profile validation.
#include "runtime/src/producer/mons/mons_operation.hpp"

#include <set>

namespace portemon::runtime::producer::operation_detail {
namespace {

bool distinct_sources_valid(const auto& paths) {
    return std::all_of(paths.begin(), paths.end(), valid_rom_file_path) &&
           std::set<std::string>(paths.begin(), paths.end()).size() == paths.size();
}

bool id_output_valid(const SelectorIdOutput& output) {
    return valid_generated_file_path(output.directory + "0" + output.suffix);
}

} // namespace

bool valid_mon_catalog_configuration(const MonCatalogOperation& configuration) {
    return distinct_sources_valid(configuration.source_paths) &&
           !configuration.version_id.empty() && !configuration.config.language.empty() &&
           valid_generated_file_path(configuration.catalog.path) &&
           valid_generated_file_path(configuration.marker.path);
}

bool valid_mon_layout_configuration(const MonLayoutOperation& configuration) {
    return distinct_sources_valid(configuration.source_paths) &&
           !configuration.version_id.empty() && !configuration.config.language.empty() &&
           valid_generated_file_path(configuration.icons.path) &&
           valid_generated_file_path(configuration.portraits.path) &&
           valid_generated_file_path(configuration.marker.path);
}

bool valid_mon_icon_visual_configuration(const MonIconVisualOperation& configuration) {
    return valid_rom_file_path(configuration.icon_archive_path) &&
           id_output_valid(configuration.frames);
}

bool valid_mon_portrait_visual_configuration(const MonPortraitVisualOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]) &&
           id_output_valid(configuration.frames) && id_output_valid(configuration.indices) &&
           id_output_valid(configuration.palettes);
}

bool valid_mon_indexed_portrait_configuration(const MonIndexedPortraitOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]);
}

bool valid_mon_page_pack_configuration(const MonPagePackOperation& configuration) {
    if (configuration.portraits)
        return valid_rom_file_path(configuration.archive_paths[0]) &&
               valid_rom_file_path(configuration.archive_paths[1]) &&
               id_output_valid(configuration.images) && id_output_valid(configuration.indices) &&
               id_output_valid(configuration.palettes);
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           id_output_valid(configuration.images);
}

} // namespace portemon::runtime::producer::operation_detail
