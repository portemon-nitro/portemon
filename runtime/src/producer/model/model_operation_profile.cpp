// G3D, pattern and building model operation profile validation.
#include "runtime/src/producer/model/model_operation.hpp"

#include <set>
#include <string>

namespace portemon::runtime::producer::operation_detail {

bool valid_g3d_model_configuration(const G3dModelOperation& configuration) {
    std::set<std::string> clip_ids;
    bool clips_valid = configuration.clips.size() <= 64U;
    for (const G3dModelClip& clip : configuration.clips) {
        if (clip.id.empty() || clip.semantic_name.empty() || (clip.name && clip.name->empty()) ||
            !clip_ids.insert(clip.id).second || !valid_raster_source(clip.source) ||
            !clip.source.rom_source || !clip.source.rom_source->member_id ||
            *clip.source.rom_source->member_id != clip.member_id)
            clips_valid = false;
    }
    return valid_raster_source(configuration.model) && configuration.model.rom_source &&
           configuration.model.rom_source->member_id &&
           *configuration.model.rom_source->member_id == configuration.member_id &&
           !configuration.key.empty() && !configuration.archive_alias.empty() &&
           configuration.archive_alias.find('/') == std::string::npos &&
           configuration.archive_alias.find('\\') == std::string::npos &&
           (!configuration.static_model || configuration.clips.empty()) && clips_valid &&
           valid_output_path(configuration.geometry_banks.directory + "key" +
                             configuration.geometry_banks.suffix) &&
           valid_output_path(configuration.texture_banks.directory + "key" +
                             configuration.texture_banks.suffix);
}

bool valid_pattern_model_configuration(const PatternModelOperation& configuration) {
    const auto member_source_valid = [](const RasterSourceInput& input) {
        return valid_raster_source(input) && input.rom_source && input.rom_source->member_id;
    };
    const bool mode_valid = (configuration.num_frame_mode == "fixed" &&
                             (configuration.base_pattern || configuration.num_frame > 0U) &&
                             configuration.num_frame <= 65535U) ||
                            (configuration.num_frame_mode == "hold" &&
                             !configuration.base_pattern && configuration.hold_frame <= 65535U);
    const bool speeds_valid =
        configuration.play_speeds.empty()
            ? !configuration.sequence_end.has_value()
            : configuration.num_frame_mode == "fixed" && configuration.sequence_end.has_value() &&
                  std::all_of(configuration.play_speeds.begin(), configuration.play_speeds.end(),
                              [](std::uint32_t speed) { return speed >= 1U && speed <= 65535U; });
    return member_source_valid(configuration.model) &&
           *configuration.model.rom_source->member_id == configuration.member_id &&
           member_source_valid(configuration.pattern) &&
           (!configuration.base_pattern || member_source_valid(*configuration.base_pattern)) &&
           (!configuration.texture_pack || member_source_valid(*configuration.texture_pack)) &&
           (!configuration.selector_pack || member_source_valid(*configuration.selector_pack)) &&
           (!configuration.base_pattern || configuration.selector_pack) &&
           !configuration.key.empty() && !configuration.archive_alias.empty() &&
           configuration.archive_alias.find('/') == std::string::npos &&
           configuration.archive_alias.find('\\') == std::string::npos &&
           !configuration.clip_id.empty() && !configuration.clip_name.empty() &&
           !configuration.clip_source_type.empty() && !configuration.clip_source_format.empty() &&
           !configuration.clip_source_archive.empty() &&
           configuration.clip_source_archive.find('/') == std::string::npos &&
           configuration.clip_source_archive.find('\\') == std::string::npos && mode_valid &&
           speeds_valid &&
           valid_output_path(configuration.geometry_banks.directory + "key" +
                             configuration.geometry_banks.suffix) &&
           valid_output_path(configuration.texture_banks.directory + "key" +
                             configuration.texture_banks.suffix);
}

bool valid_building_model_configuration(const BuildingModelOperation& configuration) {
    std::set<std::uint32_t> members;
    bool selections_valid =
        !configuration.selections.empty() && configuration.selections.size() <= 64U;
    for (const BuildingModelSelection& selection : configuration.selections) {
        if (!members.insert(selection.model_member_id).second ||
            (selection.descriptor_key && selection.descriptor_key->empty()))
            selections_valid = false;
    }
    const bool explicit_valid = configuration.explicit_model && configuration.explicit_anim_list &&
                                valid_rom_file_path(*configuration.explicit_model) &&
                                valid_rom_file_path(*configuration.explicit_anim_list) &&
                                (!configuration.explicit_texture_pack ||
                                 (valid_rom_file_path(*configuration.explicit_texture_pack) &&
                                  configuration.explicit_texture_pack_member_id.has_value())) &&
                                valid_rom_file_path(configuration.source_paths[9]);
    const bool paths_valid =
        explicit_valid ||
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    [](const std::string& path) { return valid_rom_file_path(path); });
    return paths_valid && selections_valid &&
           (explicit_valid || (!configuration.map_record.symbol.empty() &&
                               !configuration.map_record.map_code.empty() &&
                               !configuration.map_record.map_section.empty() &&
                               !configuration.map_record.follow_mode.empty())) &&
           valid_output_path(configuration.geometry_banks.directory + "key" +
                             configuration.geometry_banks.suffix) &&
           valid_output_path(configuration.texture_banks.directory + "key" +
                             configuration.texture_banks.suffix);
}

} // namespace portemon::runtime::producer::operation_detail
