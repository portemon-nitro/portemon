// G3D, pattern and building model operation profile validation and identity hashing.
#include "runtime/src/producer/model/model_operation.hpp"

#include "runtime/src/codec/hash.hpp"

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
    const bool paths_valid =
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    [](const std::string& path) { return valid_rom_file_path(path); });
    return paths_valid && selections_valid && !configuration.map_record.symbol.empty() &&
           !configuration.map_record.map_code.empty() &&
           !configuration.map_record.map_section.empty() &&
           !configuration.map_record.follow_mode.empty() &&
           valid_output_path(configuration.geometry_banks.directory + "key" +
                             configuration.geometry_banks.suffix) &&
           valid_output_path(configuration.texture_banks.directory + "key" +
                             configuration.texture_banks.suffix);
}

void hash_g3d_model_configuration(codec::Sha256& producer_context,
                                  const G3dModelOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.model);
    producer_context.update_string(configuration.key);
    producer_context.update_string(configuration.archive_alias);
    producer_context.update_u64(configuration.member_id);
    producer_context.update_u64(configuration.static_model ? 1U : 0U);
    producer_context.update_u64(configuration.clips.size());
    for (const G3dModelClip& clip : configuration.clips) {
        producer_context.update_string(clip.id);
        producer_context.update_string(clip.semantic_name);
        producer_context.update_u64(clip.member_id);
        hash_raster_source(clip.source);
        // Non-default clip forms only, so existing
        // consumer identities stay unchanged.
        if (clip.name || clip.strip_source || clip.drop_empty || clip.name_from_source ||
            clip.full_source || clip.source_type || clip.no_semantic_names) {
            producer_context.update_u64(77001U);
            producer_context.update_u64(clip.name ? 1U : 0U);
            if (clip.name)
                producer_context.update_string(*clip.name);
            producer_context.update_u64(clip.strip_source ? 1U : 0U);
            producer_context.update_u64(clip.drop_empty ? 1U : 0U);
            producer_context.update_u64(clip.name_from_source ? 1U : 0U);
            producer_context.update_u64(clip.full_source ? 1U : 0U);
            producer_context.update_u64(clip.no_semantic_names ? 1U : 0U);
            producer_context.update_u64(clip.source_type ? 1U : 0U);
            if (clip.source_type)
                producer_context.update_string(*clip.source_type);
        }
    }
    if (configuration.compressed)
        producer_context.update_u64(77002U);
    producer_context.update_string(configuration.geometry_banks.directory);
    producer_context.update_string(configuration.geometry_banks.suffix);
    producer_context.update_string(configuration.texture_banks.directory);
    producer_context.update_string(configuration.texture_banks.suffix);
}

void hash_pattern_model_configuration(codec::Sha256& producer_context,
                                      const PatternModelOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes) {
            producer_context.update_bytes(input.bytes->bytes());
        } else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.model);
    hash_raster_source(configuration.pattern);
    producer_context.update_u64(configuration.base_pattern ? 1U : 0U);
    if (configuration.base_pattern)
        hash_raster_source(*configuration.base_pattern);
    producer_context.update_u64(configuration.texture_pack ? 1U : 0U);
    if (configuration.texture_pack)
        hash_raster_source(*configuration.texture_pack);
    producer_context.update_u64(configuration.selector_pack ? 1U : 0U);
    if (configuration.selector_pack)
        hash_raster_source(*configuration.selector_pack);
    producer_context.update_string(configuration.key);
    producer_context.update_string(configuration.archive_alias);
    producer_context.update_u64(configuration.member_id);
    producer_context.update_string(configuration.num_frame_mode);
    producer_context.update_u64(configuration.num_frame);
    producer_context.update_u64(configuration.hold_frame);
    producer_context.update_u64(configuration.play_speeds.size());
    for (const std::uint32_t speed : configuration.play_speeds)
        producer_context.update_u64(speed);
    producer_context.update_u64(configuration.sequence_end ? 1U : 0U);
    if (configuration.sequence_end)
        producer_context.update_u64(*configuration.sequence_end);
    producer_context.update_u64(configuration.material_index);
    producer_context.update_string(configuration.clip_id);
    producer_context.update_string(configuration.clip_name);
    producer_context.update_string(configuration.clip_source_type);
    producer_context.update_string(configuration.clip_source_format);
    producer_context.update_string(configuration.clip_source_archive);
    producer_context.update_string(configuration.geometry_banks.directory);
    producer_context.update_string(configuration.geometry_banks.suffix);
    producer_context.update_string(configuration.texture_banks.directory);
    producer_context.update_string(configuration.texture_banks.suffix);
}

void hash_building_model_configuration(codec::Sha256& producer_context,
                                       const BuildingModelOperation& configuration) {
    for (const std::string& path : configuration.source_paths)
        producer_context.update_string(path);
    producer_context.update_u64(configuration.map_record.id);
    producer_context.update_string(configuration.map_record.symbol);
    producer_context.update_string(configuration.map_record.map_code);
    producer_context.update_u64(configuration.map_record.matrix_member_id);
    producer_context.update_u64(configuration.map_record.area_data_member_id);
    producer_context.update_string(configuration.map_record.map_section);
    producer_context.update_u64(configuration.map_record.map_section_native_id);
    producer_context.update_string(configuration.map_record.follow_mode);
    producer_context.update_u64(configuration.selections.size());
    for (const BuildingModelSelection& selection : configuration.selections) {
        producer_context.update_u64(selection.model_member_id);
        producer_context.update_u64(selection.placed ? 1U : 0U);
        producer_context.update_u64(selection.descriptor_key ? 1U : 0U);
        if (selection.descriptor_key)
            producer_context.update_string(*selection.descriptor_key);
        producer_context.update_u64(selection.require_loaded ? 1U : 0U);
    }
    producer_context.update_string(configuration.geometry_banks.directory);
    producer_context.update_string(configuration.geometry_banks.suffix);
    producer_context.update_string(configuration.texture_banks.directory);
    producer_context.update_string(configuration.texture_banks.suffix);
}

} // namespace portemon::runtime::producer::operation_detail
