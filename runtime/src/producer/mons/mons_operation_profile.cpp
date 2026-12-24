// Mon operation profile validation.
#include "runtime/src/producer/mons/mons_operation.hpp"

#include <limits>
#include <set>

namespace portemon::runtime::producer::operation_detail {

bool valid_mon_catalog_configuration(const MonCatalogOperation& configuration) {
    const bool sources_valid =
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    valid_rom_file_path) &&
        std::set<std::string>(configuration.source_paths.begin(), configuration.source_paths.end())
                .size() == configuration.source_paths.size();
    return sources_valid &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.config.language == "english" &&
           configuration.catalog.path == "data/generated/mon/catalog.lua" &&
           configuration.marker.path == "data/generated/mon/catalog.complete";
}

bool valid_mon_layout_configuration(const MonLayoutOperation& configuration) {
    const bool sources_valid =
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    valid_rom_file_path) &&
        std::set<std::string>(configuration.source_paths.begin(), configuration.source_paths.end())
                .size() == configuration.source_paths.size();
    return sources_valid &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.config.language == "english" &&
           configuration.icons.path == "data/generated/mon/icons.lua" &&
           configuration.portraits.path == "data/generated/mon/portraits.lua" &&
           configuration.marker.path == "data/generated/mon/layout.complete" &&
           configuration.source_index.path == "data/generated/producer/mon-layout/index.lua" &&
           configuration.icon_pages.directory == "data/generated/producer/mon-layout/icons/" &&
           configuration.icon_pages.suffix == ".lua" &&
           configuration.portrait_pages.directory ==
               "data/generated/producer/mon-layout/portraits/" &&
           configuration.portrait_pages.suffix == ".lua";
}

bool valid_mon_icon_visual_configuration(const MonIconVisualOperation& configuration) {
    return valid_rom_file_path(configuration.icon_archive_path) &&
           valid_generated_file_path(configuration.frames.directory + "0" +
                                     configuration.frames.suffix) &&
           configuration.frames.suffix == ".g4im";
}

bool valid_mon_portrait_visual_configuration(const MonPortraitVisualOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]) &&
           configuration.frames.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.frames.suffix == ".g4im" &&
           configuration.indices.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.indices.suffix == ".r8" &&
           configuration.palettes.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.palettes.suffix == ".rgb555";
}

bool valid_mon_indexed_portrait_configuration(const MonIndexedPortraitOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]);
}

bool valid_mon_page_pack_configuration(const MonPagePackOperation& configuration) {
    if (configuration.portraits)
        return configuration.images.directory == "assets/generated/mon/portraits/" &&
               configuration.images.suffix == ".g4im" &&
               configuration.indices.directory == "assets/generated/mon/portraits/" &&
               configuration.indices.suffix == ".indices.r8" &&
               configuration.palettes.directory == "assets/generated/mon/portraits/" &&
               configuration.palettes.suffix == ".palettes.rgb555";
    return configuration.images.directory == "assets/generated/mon/icons/" &&
           configuration.images.suffix == ".g4im";
}

} // namespace portemon::runtime::producer::operation_detail
