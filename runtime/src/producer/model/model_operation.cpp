// G3D, pattern and building model operation decode arms.
#include "runtime/src/producer/model/model_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/model/building.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <cstdint>
#include <map>
#include <set>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

static bool read_model_key_output(const InputValue* value, SelectorIdOutput& output) {
    if (value == nullptr || !exact_fields(*value, {"kind", "directory", "suffix"}))
        return false;
    const InputValue* kind = field(value->as_table(), "kind");
    const InputValue* directory = field(value->as_table(), "directory");
    const InputValue* suffix = field(value->as_table(), "suffix");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
        !input_string(directory, output.directory) || !input_string(suffix, output.suffix) ||
        !valid_generated_file_path(output.directory + "key" + output.suffix))
        return false;
    return true;
}

static bool read_model_member_source(const InputValue* value, RasterSourceInput& target) {
    auto decoded = decode_raster_source(*value);
    if (!decoded)
        return false;
    const auto& rom_source = decoded.value().rom_source;
    if (!rom_source)
        return false;
    if (!rom_source->member_id)
        return false;
    target = std::move(decoded).value();
    return true;
}
static Result<G3dModelClip> decode_g3d_model_clip(const InputValue* clip_value,
                                                  std::set<std::string>& clip_ids) {
    const auto& clip_table = clip_value->as_table();
    G3dModelClip clip;
    if (!input_string(field(clip_table, "id"), clip.id) || clip.id.empty() ||
        !clip_ids.insert(clip.id).second ||
        !input_string(field(clip_table, "semanticName"), clip.semantic_name) ||
        clip.semantic_name.empty())
        return Result<G3dModelClip>::failure(invalid("dynamic model clip is invalid"));
    auto source = decode_raster_source(*field(clip_table, "source"));
    if (!source)
        return Result<G3dModelClip>::failure(invalid("dynamic model clip source is invalid"));
    const auto& rom_source = source.value().rom_source;
    if (!rom_source)
        return Result<G3dModelClip>::failure(invalid("dynamic model clip source is invalid"));
    if (!rom_source->member_id)
        return Result<G3dModelClip>::failure(invalid("dynamic model clip source is invalid"));
    clip.member_id = *rom_source->member_id;
    clip.source = std::move(source).value();
    if (const InputValue* name_value = field(clip_table, "name")) {
        if (!input_string(name_value, clip.name.emplace()) || clip.name->empty())
            return Result<G3dModelClip>::failure(invalid("dynamic model clip name is invalid"));
    }
    if (const InputValue* strip_value = field(clip_table, "stripSource")) {
        if (!strip_value->is_boolean())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip source form is invalid"));
        clip.strip_source = strip_value->as_boolean();
    }
    if (const InputValue* drop_value = field(clip_table, "dropEmpty")) {
        if (!drop_value->is_boolean())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip drop form is invalid"));
        clip.drop_empty = drop_value->as_boolean();
    }
    if (const InputValue* flag_value = field(clip_table, "nameFromSource")) {
        if (!flag_value->is_boolean())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip name form is invalid"));
        clip.name_from_source = flag_value->as_boolean();
    }
    if (const InputValue* flag_value = field(clip_table, "fullSource")) {
        if (!flag_value->is_boolean())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip source form is invalid"));
        clip.full_source = flag_value->as_boolean();
    }
    if (const InputValue* flag_value = field(clip_table, "noSemanticNames")) {
        if (!flag_value->is_boolean())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip name form is invalid"));
        clip.no_semantic_names = flag_value->as_boolean();
    }
    if (const InputValue* type_value = field(clip_table, "sourceType")) {
        if (!input_string(type_value, clip.source_type.emplace()) || clip.source_type->empty())
            return Result<G3dModelClip>::failure(
                invalid("dynamic model clip source form is invalid"));
    }
    return Result<G3dModelClip>::success(std::move(clip));
}

static Result<std::monostate> decode_pattern_play_speeds(const InputValue& parameters,
                                                         PatternModelOperation& operation) {
    const auto& parameter_table = parameters.as_table();
    if (const InputValue* speeds_value = field(parameter_table, "playSpeeds")) {
        std::vector<const InputValue*> speed_values;
        if (operation.num_frame_mode != "fixed" || !input_array(speeds_value, speed_values) ||
            speed_values.empty())
            return Result<std::monostate>::failure(
                invalid("pattern model play speeds are invalid"));
        std::uint32_t sequence_end = 0;
        if (!field(parameter_table, "sequenceEnd") ||
            !input_u32(field(parameter_table, "sequenceEnd"), sequence_end))
            return Result<std::monostate>::failure(
                invalid("pattern model sequence end is invalid"));
        operation.sequence_end = sequence_end;
        for (const InputValue* speed : speed_values) {
            std::uint32_t value = 0;
            if (!input_u32(speed, value) || value == 0U || value > 65535U)
                return Result<std::monostate>::failure(
                    invalid("pattern model play speeds are invalid"));
            operation.play_speeds.push_back(value);
        }
    } else if (field(parameter_table, "sequenceEnd") != nullptr) {
        return Result<std::monostate>::failure(invalid("pattern model sequence end is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_building_sources(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      BuildingModelOperation& operation,
                                                      bool explicit_mode) {
    {
        const auto& source_table = sources.as_table();
        const std::array<std::string_view, 10> roles{"mapMatrices",
                                                     "areaData",
                                                     "landData",
                                                     "areaBuildConfig",
                                                     "buildingTextures",
                                                     "interiorBuildModels",
                                                     "interiorBuildAnimList",
                                                     "exteriorBuildModels",
                                                     "exteriorBuildAnimList",
                                                     "buildAnim"};
        if (!explicit_mode) {
            for (std::size_t index = 0; index < roles.size(); ++index) {
                if (!input_source_path(field(source_table, roles[index]),
                                       operation.source_paths[index]))
                    return Result<std::monostate>::failure(
                        invalid("building model source is invalid"));
            }
        } else {
            if (!input_source_path(field(source_table, "explicitModel"),
                                   operation.explicit_model.emplace()) ||
                !input_source_path(field(source_table, "explicitAnimList"),
                                   operation.explicit_anim_list.emplace()) ||
                !input_source_path(field(source_table, "buildAnim"), operation.source_paths[9]))
                return Result<std::monostate>::failure(invalid("building model source is invalid"));
            if (const InputValue* pack = field(source_table, "explicitTexturePack")) {
                if (!input_source_path(pack, operation.explicit_texture_pack.emplace()))
                    return Result<std::monostate>::failure(
                        invalid("building model source is invalid"));
            }
            if (field(parameters.as_table(), "mapRecord") != nullptr)
                return Result<std::monostate>::failure(
                    invalid("building model inputs are invalid"));
            if (operation.explicit_texture_pack) {
                std::uint32_t member_id = 0;
                if (!input_u32(field(parameters.as_table(), "texturePackMemberId"), member_id))
                    return Result<std::monostate>::failure(
                        invalid("building model inputs are invalid"));
                operation.explicit_texture_pack_member_id = member_id;
            } else if (field(parameters.as_table(), "texturePackMemberId") != nullptr) {
                return Result<std::monostate>::failure(
                    invalid("building model inputs are invalid"));
            }
        }
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_building_map_record(const InputValue& parameters,
                                                         BuildingModelOperation& operation,
                                                         bool explicit_mode) {
    const auto& parameter_table = parameters.as_table();
    if (!explicit_mode) {
        operation.has_map_record = true;
        const InputValue* record = field(parameter_table, "mapRecord");
        std::uint32_t section_id = 0;
        if (record == nullptr ||
            !optional_fields(*record,
                             {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                              "mapSection", "mapSectionNativeId", "followMode", "momCallIntroParam",
                              "outgoingCalls", "incomingCalls"},
                             {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                              "mapSection", "mapSectionNativeId", "followMode"}) ||
            !input_u32(field(record->as_table(), "id"), operation.map_record.id) ||
            !input_string(field(record->as_table(), "symbol"), operation.map_record.symbol) ||
            operation.map_record.symbol.empty() ||
            !input_string(field(record->as_table(), "mapCode"), operation.map_record.map_code) ||
            operation.map_record.map_code.empty() ||
            !input_u32(field(record->as_table(), "matrixMemberId"),
                       operation.map_record.matrix_member_id) ||
            !input_u32(field(record->as_table(), "areaDataMemberId"),
                       operation.map_record.area_data_member_id) ||
            !input_string(field(record->as_table(), "mapSection"),
                          operation.map_record.map_section) ||
            operation.map_record.map_section.empty() ||
            !input_u32(field(record->as_table(), "mapSectionNativeId"), section_id) ||
            section_id > 65535U ||
            !input_string(field(record->as_table(), "followMode"),
                          operation.map_record.follow_mode) ||
            operation.map_record.follow_mode.empty())
            return Result<std::monostate>::failure(invalid("building model map record is invalid"));
        operation.map_record.map_section_native_id = static_cast<std::uint16_t>(section_id);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_building_selections(const InputValue& parameters,
                                                         BuildingModelOperation& operation) {
    const auto& parameter_table = parameters.as_table();
    {
        std::vector<const InputValue*> selection_values;
        if (!input_array(field(parameter_table, "selections"), selection_values) ||
            selection_values.empty() || selection_values.size() > 64U)
            return Result<std::monostate>::failure(
                invalid("building model selections are invalid"));
        std::set<std::uint32_t> seen_members;
        for (const InputValue* selection_value : selection_values) {
            if (!optional_fields(*selection_value,
                                 {"modelMemberId", "placed", "descriptorKey", "requireLoaded"},
                                 {"modelMemberId", "placed"}))
                return Result<std::monostate>::failure(
                    invalid("building model selections are invalid"));
            BuildingModelSelection selection;
            const auto& selection_table = selection_value->as_table();
            if (!input_u32(field(selection_table, "modelMemberId"), selection.model_member_id) ||
                !seen_members.insert(selection.model_member_id).second ||
                !field(selection_table, "placed")->is_boolean())
                return Result<std::monostate>::failure(
                    invalid("building model selections are invalid"));
            selection.placed = field(selection_table, "placed")->as_boolean();
            if (const InputValue* key_value = field(selection_table, "descriptorKey")) {
                if (!input_string(key_value, selection.descriptor_key.emplace()) ||
                    selection.descriptor_key->empty())
                    return Result<std::monostate>::failure(
                        invalid("building model selections are invalid"));
            }
            if (const InputValue* loaded_value = field(selection_table, "requireLoaded")) {
                if (!loaded_value->is_boolean())
                    return Result<std::monostate>::failure(
                        invalid("building model selections are invalid"));
                selection.require_loaded = loaded_value->as_boolean();
            }
            operation.selections.push_back(std::move(selection));
        }
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_g3d_model(const InputValue& sources, const InputValue& parameters,
                                   const InputValue& outputs) {
    if (!exact_fields(sources, {"model"}) ||
        !optional_fields(parameters,
                         {"key", "archiveAlias", "memberId", "clips", "static", "compressed"},
                         {"key", "archiveAlias", "memberId", "clips"}) ||
        !exact_fields(outputs, {"geometryBanks", "textureBanks"}))
        return Result<Operation>::failure(invalid("dynamic model inputs are invalid"));
    G3dModelOperation operation;
    if (!read_model_key_output(field(outputs.as_table(), "geometryBanks"),
                               operation.geometry_banks) ||
        !read_model_key_output(field(outputs.as_table(), "textureBanks"), operation.texture_banks))
        return Result<Operation>::failure(invalid("dynamic model bank outputs are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "key"), operation.key) || operation.key.empty() ||
        !input_string(field(parameter_table, "archiveAlias"), operation.archive_alias) ||
        operation.archive_alias.empty() || operation.archive_alias.find('/') != std::string::npos ||
        operation.archive_alias.find('\\') != std::string::npos ||
        !input_u32(field(parameter_table, "memberId"), operation.member_id))
        return Result<Operation>::failure(invalid("dynamic model identity is invalid"));
    if (const InputValue* static_value = field(parameter_table, "static")) {
        if (!static_value->is_boolean())
            return Result<Operation>::failure(invalid("dynamic model static form is invalid"));
        operation.static_model = static_value->as_boolean();
    }
    if (const InputValue* compressed_value = field(parameter_table, "compressed")) {
        if (!compressed_value->is_boolean())
            return Result<Operation>::failure(invalid("dynamic model compressed form is invalid"));
        operation.compressed = compressed_value->as_boolean();
    }
    std::vector<const InputValue*> clip_values;
    if (!input_array(field(parameter_table, "clips"), clip_values) || clip_values.size() > 64U ||
        (operation.static_model && !clip_values.empty()))
        return Result<Operation>::failure(invalid("dynamic model clips are invalid"));
    std::set<std::string> clip_ids;
    for (const InputValue* clip_value : clip_values) {
        auto clip = decode_g3d_model_clip(clip_value, clip_ids);
        if (!clip)
            return Result<Operation>::failure(clip.error());
        operation.clips.push_back(std::move(clip).value());
    }

    auto model_words = decode_raster_source(*field(sources.as_table(), "model"));
    if (!model_words)
        return Result<Operation>::failure(invalid("dynamic model source is invalid"));
    const auto& model_rom_source = model_words.value().rom_source;
    if (!model_rom_source)
        return Result<Operation>::failure(invalid("dynamic model source is invalid"));
    if (!model_rom_source->member_id || *model_rom_source->member_id != operation.member_id)
        return Result<Operation>::failure(invalid("dynamic model source is invalid"));
    operation.model = std::move(model_words).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_pattern_model(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!optional_fields(sources,
                         {"model", "pattern", "basePattern", "texturePack", "selectorPack"},
                         {"model", "pattern"}) ||
        !optional_fields(parameters,
                         {"key", "archiveAlias", "memberId", "numFrameMode", "numFrame",
                          "holdFrame", "playSpeeds", "sequenceEnd", "materialIndex", "clipId",
                          "clipName", "clipSourceType", "clipSourceFormat", "clipSourceArchive"},
                         {"key", "archiveAlias", "memberId", "clipId", "clipName", "clipSourceType",
                          "clipSourceFormat", "clipSourceArchive"}) ||
        !exact_fields(outputs, {"geometryBanks", "textureBanks"}))
        return Result<Operation>::failure(invalid("pattern model inputs are invalid"));
    PatternModelOperation operation;
    if (!read_model_key_output(field(outputs.as_table(), "geometryBanks"),
                               operation.geometry_banks) ||
        !read_model_key_output(field(outputs.as_table(), "textureBanks"), operation.texture_banks))
        return Result<Operation>::failure(invalid("pattern model bank outputs are invalid"));
    const auto& parameter_table = parameters.as_table();
    if (!input_string(field(parameter_table, "key"), operation.key) || operation.key.empty() ||
        !input_string(field(parameter_table, "archiveAlias"), operation.archive_alias) ||
        operation.archive_alias.empty() || operation.archive_alias.find('/') != std::string::npos ||
        operation.archive_alias.find('\\') != std::string::npos ||
        !input_u32(field(parameter_table, "memberId"), operation.member_id) ||
        !input_string(field(parameter_table, "clipId"), operation.clip_id) ||
        operation.clip_id.empty() ||
        !input_string(field(parameter_table, "clipName"), operation.clip_name) ||
        operation.clip_name.empty() ||
        !input_string(field(parameter_table, "clipSourceType"), operation.clip_source_type) ||
        operation.clip_source_type.empty() ||
        !input_string(field(parameter_table, "clipSourceFormat"), operation.clip_source_format) ||
        operation.clip_source_format.empty() ||
        !input_string(field(parameter_table, "clipSourceArchive"), operation.clip_source_archive) ||
        operation.clip_source_archive.empty() ||
        operation.clip_source_archive.find('/') != std::string::npos ||
        operation.clip_source_archive.find('\\') != std::string::npos)
        return Result<Operation>::failure(invalid("pattern model identity is invalid"));
    if (const InputValue* mode_value = field(parameter_table, "numFrameMode")) {
        if (!input_string(mode_value, operation.num_frame_mode) ||
            (operation.num_frame_mode != "fixed" && operation.num_frame_mode != "hold"))
            return Result<Operation>::failure(invalid("pattern model frame mode is invalid"));
    }
    if (const InputValue* frame_value = field(parameter_table, "numFrame")) {
        if (!input_u32(frame_value, operation.num_frame) || operation.num_frame == 0U ||
            operation.num_frame > 65535U)
            return Result<Operation>::failure(invalid("pattern model frame count is invalid"));
    }
    if (const InputValue* hold_value = field(parameter_table, "holdFrame")) {
        if (!input_u32(hold_value, operation.hold_frame) || operation.hold_frame > 65535U)
            return Result<Operation>::failure(invalid("pattern model hold frame is invalid"));
    }
    if (operation.num_frame_mode == "hold" && field(parameter_table, "holdFrame") == nullptr)
        return Result<Operation>::failure(invalid("pattern model hold frame is invalid"));
    if (auto step = decode_pattern_play_speeds(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (const InputValue* material_value = field(parameter_table, "materialIndex")) {
        if (!input_u32(material_value, operation.material_index))
            return Result<Operation>::failure(invalid("pattern model material is invalid"));
    }
    if (!read_model_member_source(field(sources.as_table(), "model"), operation.model))
        return Result<Operation>::failure(invalid("pattern model source is invalid"));
    if (!operation.model.rom_source || !operation.model.rom_source->member_id ||
        *operation.model.rom_source->member_id != operation.member_id)
        return Result<Operation>::failure(invalid("pattern model source is invalid"));
    if (!read_model_member_source(field(sources.as_table(), "pattern"), operation.pattern))
        return Result<Operation>::failure(invalid("pattern model source is invalid"));
    if (const InputValue* value = field(sources.as_table(), "basePattern")) {
        RasterSourceInput parsed;
        if (!read_model_member_source(value, parsed))
            return Result<Operation>::failure(invalid("pattern model source is invalid"));
        operation.base_pattern = std::move(parsed);
    }
    if (const InputValue* value = field(sources.as_table(), "texturePack")) {
        RasterSourceInput parsed;
        if (!read_model_member_source(value, parsed))
            return Result<Operation>::failure(invalid("pattern model source is invalid"));
        operation.texture_pack = std::move(parsed);
    }
    if (const InputValue* value = field(sources.as_table(), "selectorPack")) {
        RasterSourceInput parsed;
        if (!read_model_member_source(value, parsed))
            return Result<Operation>::failure(invalid("pattern model source is invalid"));
        operation.selector_pack = std::move(parsed);
    }
    if (!operation.base_pattern && operation.num_frame_mode == "fixed" && operation.num_frame == 0U)
        return Result<Operation>::failure(invalid("pattern model frame count is invalid"));
    if (operation.base_pattern && !operation.selector_pack)
        return Result<Operation>::failure(invalid("pattern model inputs are invalid"));
    if (operation.base_pattern && operation.num_frame_mode != "fixed")
        return Result<Operation>::failure(invalid("pattern model frame mode is invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_building_model(const InputValue& sources, const InputValue& parameters,
                                        const InputValue& outputs) {
    if (!optional_fields(sources,
                         {"mapMatrices", "areaData", "landData", "areaBuildConfig",
                          "buildingTextures", "interiorBuildModels", "interiorBuildAnimList",
                          "exteriorBuildModels", "exteriorBuildAnimList", "buildAnim",
                          "explicitModel", "explicitAnimList", "explicitTexturePack"},
                         {"buildAnim"}) ||
        !optional_fields(parameters, {"mapRecord", "selections", "texturePackMemberId"},
                         {"selections"}) ||
        !exact_fields(outputs, {"geometryBanks", "textureBanks"}))
        return Result<Operation>::failure(invalid("building model inputs are invalid"));
    BuildingModelOperation operation;
    const bool explicit_mode = field(sources.as_table(), "explicitModel") != nullptr;
    if (auto step = decode_building_sources(sources, parameters, operation, explicit_mode); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_building_map_record(parameters, operation, explicit_mode); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_building_selections(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_model_key_output(field(outputs.as_table(), "geometryBanks"),
                               operation.geometry_banks) ||
        !read_model_key_output(field(outputs.as_table(), "textureBanks"), operation.texture_banks))
        return Result<Operation>::failure(invalid("building model bank outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_g3d_model_result(const G3dModelOperation& model_operation,
                                                 const OperationResult& result) {
    const auto* model_result = std::get_if<G3dModelResult>(&result);
    bool valid = model_result != nullptr && !model_result->geometry_paths.empty() &&
                 model_result->geometry_paths.size() <= 4096U &&
                 model_result->texture_paths.size() <= 4096U;
    if (valid) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&model_result->descriptor.value);
        valid = table != nullptr && *table != nullptr && !(*table)->entries.empty();
    }
    if (valid && model_result != nullptr) {
        const auto sha1_valid = [](std::string_view value) {
            return value.size() == 40U &&
                   std::all_of(value.begin(), value.end(), [](unsigned char character) {
                       return (character >= '0' && character <= '9') ||
                              (character >= 'a' && character <= 'f');
                   });
        };
        if (!sha1_valid(model_result->model_sha1) || model_result->clip_sha1s.size() > 64U ||
            std::any_of(
                model_result->clip_sha1s.begin(), model_result->clip_sha1s.end(),
                [&sha1_valid](const G3dModelClipHash& hash) { return !sha1_valid(hash.sha1); }))
            valid = false;
    }
    if (valid) {
        std::set<std::string> dropped_ids;
        for (const G3dModelDroppedClip& dropped : model_result->dropped_clips) {
            const auto clip_found =
                std::find_if(model_operation.clips.begin(), model_operation.clips.end(),
                             [&dropped](const G3dModelClip& clip) {
                                 return clip.id == dropped.id && clip.drop_empty &&
                                        dropped.frame_count > 0U && !dropped.name.empty() &&
                                        (clip.name_from_source ||
                                         dropped.name == (clip.name ? *clip.name : clip.id));
                             });
            if (clip_found == model_operation.clips.end() || !dropped_ids.insert(dropped.id).second)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("g3d model result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_pattern_model_result(const PatternModelOperation& pattern_operation,
                                                     const OperationResult& result) {
    const auto* pattern_result = std::get_if<PatternModelResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    bool valid =
        pattern_result != nullptr && !pattern_result->geometry_paths.empty() &&
        pattern_result->geometry_paths.size() <= 4096U &&
        pattern_result->texture_paths.size() <= 4096U && pattern_result->clip_frame_count > 0U &&
        (pattern_operation.base_pattern.has_value() || pattern_operation.num_frame_mode == "fixed"
             ? pattern_operation.base_pattern.has_value() ||
                   pattern_result->clip_frame_count == pattern_operation.num_frame
             : pattern_result->clip_frame_count >= pattern_operation.hold_frame + 1U) &&
        sha1_valid(pattern_result->model_sha1) &&
        (pattern_operation.texture_pack ? sha1_valid(pattern_result->texture_pack_sha1)
                                        : pattern_result->texture_pack_sha1.empty()) &&
        (pattern_operation.selector_pack ? sha1_valid(pattern_result->selector_pack_sha1)
                                         : pattern_result->selector_pack_sha1.empty());
    if (valid) {
        const auto* table =
            std::get_if<LiteralValue::TableOwner>(&pattern_result->descriptor.value);
        valid = table != nullptr && *table != nullptr && !(*table)->entries.empty();
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("pattern model result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_building_model_result(const BuildingModelOperation& building_operation,
                               const OperationResult& result) {
    const auto* building_result = std::get_if<BuildingModelResult>(&result);
    const auto sha1_valid = [](std::string_view value) {
        return value.size() == 40U &&
               std::all_of(value.begin(), value.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    bool valid = building_result != nullptr &&
                 building_result->selections.size() == building_operation.selections.size() &&
                 !building_result->selections.empty() &&
                 building_result->geometry_paths.size() <= 4096U &&
                 building_result->texture_paths.size() <= 4096U &&
                 sha1_valid(building_result->texture_pack_sha1);
    if (valid) {
        for (std::size_t index = 0; index < building_result->selections.size(); ++index) {
            const BuildingSelectionResult& selection = building_result->selections[index];
            const auto* table = std::get_if<LiteralValue::TableOwner>(&selection.descriptor.value);
            if (selection.model_member_id != building_operation.selections[index].model_member_id ||
                selection.identity_key.empty() || !sha1_valid(selection.model_sha1) ||
                selection.source_hashes.size() < 3U ||
                std::any_of(selection.source_hashes.begin(), selection.source_hashes.end(),
                            [&sha1_valid](const BuildingSourceHashResult& hash) {
                                return !sha1_valid(hash.sha1);
                            }) ||
                !sha1_valid(selection.anim_list_sha1) || table == nullptr || !*table ||
                (*table)->entries.empty() ||
                std::any_of(selection.clip_frame_counts.begin(), selection.clip_frame_counts.end(),
                            [](const BuildingClipFrameCountResult& clip) {
                                return clip.name.empty() || clip.frame_count == 0U;
                            }))
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("building model result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_g3d_model_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths) {
    const auto* model_result = std::get_if<G3dModelResult>(&result);
    std::set<std::string> expected(model_result->geometry_paths.begin(),
                                   model_result->geometry_paths.end());
    expected.insert(model_result->texture_paths.begin(), model_result->texture_paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("dynamic model output paths are invalid"));
}

Result<std::monostate>
validate_pattern_model_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths) {
    const auto* pattern_result = std::get_if<PatternModelResult>(&result);
    std::set<std::string> expected(pattern_result->geometry_paths.begin(),
                                   pattern_result->geometry_paths.end());
    expected.insert(pattern_result->texture_paths.begin(), pattern_result->texture_paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("pattern model output paths are invalid"));
}

Result<std::monostate>
validate_building_model_result_paths(const OperationResult& result,
                                     const std::vector<std::string>& output_paths) {
    const auto* building_result = std::get_if<BuildingModelResult>(&result);
    std::set<std::string> expected(building_result->geometry_paths.begin(),
                                   building_result->geometry_paths.end());
    expected.insert(building_result->texture_paths.begin(), building_result->texture_paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == expected.size() && actual == expected &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid("building model output paths are invalid"));
}
static Result<PreparedArtifact> finish_model_artifact(OperationExecutionContext context,
                                                      std::vector<PreparedOutput> outputs,
                                                      OperationResult result) {
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    auto valid_paths = validate_operation_result_paths(result, paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<std::monostate> static pack_geometry_outputs(
    const std::map<std::string, std::vector<std::byte>>& banks, std::vector<std::string>& paths,
    std::vector<PreparedOutput>& outputs,
    const std::shared_ptr<storage::ByteAccounting>& accounting) {
    for (const auto& [path, bytes] : banks) {
        auto logical = make_buffer(
            std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                             bytes.size()),
            accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> static pack_texture_outputs(
    const std::map<std::string, std::string>& banks, std::vector<std::string>& paths,
    std::vector<PreparedOutput>& outputs,
    const std::shared_ptr<storage::ByteAccounting>& accounting) {
    for (const auto& [path, bytes] : banks) {
        auto logical = make_buffer(bytes, accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    return Result<std::monostate>::success();
}
static Result<PreparedArtifact> execute_static_g3d_model(const G3dModelOperation& model_operation,
                                                         OperationExecutionContext context,
                                                         std::span<const std::byte> model_data,
                                                         const nitro::g3d::TexturePack& pack,
                                                         const std::string& model_name,
                                                         const std::string& model_sha1) {
    auto projection = model::compile_static_model_projection(
        model_data, pack, model_operation.geometry_banks.directory,
        model_operation.geometry_banks.suffix, model_operation.texture_banks.directory,
        model_operation.texture_banks.suffix);
    if (!projection)
        return Result<PreparedArtifact>::failure(projection.error());
    std::vector<PreparedOutput> outputs;
    G3dModelResult model_result;
    model_result.model_sha1 = model_sha1;
    model_result.model_name = model_name;
    model_result.descriptor =
        model::static_model_descriptor(model_operation.key, projection.value(), false);
    if (auto step = pack_geometry_outputs(projection.value().model_banks,
                                          model_result.geometry_paths, outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    if (auto step = pack_texture_outputs(projection.value().texture_banks,
                                         model_result.texture_paths, outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    return finish_model_artifact(std::move(context), std::move(outputs),
                                 OperationResult{std::move(model_result)});
}

static Result<std::monostate>
load_g3d_clip(const G3dModelClip& clip, bool compressed, const std::string& archive_alias,
              const OperationExecutionContext& context, std::vector<std::byte>& clip_storage,
              std::span<const std::byte>& clip_data, std::string& format,
              std::string& clip_source_type, model::AnimationClipSource& source,
              std::string& clip_raw_sha1, storage::ImmutableBuffer& clip_bytes_out) {
    auto clip_bytes = resolve_raster_source(clip.source, context.source_owner, context.accounting);
    if (!clip_bytes)
        return Result<std::monostate>::failure(clip_bytes.error());
    clip_raw_sha1 = codec::sha1_hex(clip_bytes.value()->bytes());
    clip_bytes_out = clip_bytes.value();
    clip_data = clip_bytes_out->bytes();
    if (compressed) {
        auto decompressed = codec::decode_lz11(clip_data);
        if (!decompressed)
            return Result<std::monostate>::failure(decompressed.error());
        clip_storage = std::move(decompressed).value();
        clip_data = clip_storage;
    }
    auto clip_file = nitro::g3d::decode_file(clip_data);
    if (!clip_file)
        return Result<std::monostate>::failure(clip_file.error());
    const std::string& magic = clip_file.value().magic;
    if (magic == "BCA0")
        format = "NSBCA";
    else if (magic == "BTA0")
        format = "NSBTA";
    else if (magic == "BTP0")
        format = "NSBTP";
    else if (magic == "BMA0")
        format = "NSBMA";
    else
        return Result<std::monostate>::failure(
            invalid("dynamic model animation format is unsupported"));
    clip_source_type = clip.source_type ? *clip.source_type : "nitro";
    source = model::AnimationClipSource{clip_source_type, format, archive_alias, clip.member_id,
                                        clip_raw_sha1};
    return Result<std::monostate>::success();
}

template <typename Decode, typename Compile>
static Result<std::monostate>
compile_single_g3d_clip(Decode decode, Compile compile, std::span<const std::byte> clip_data,
                        const G3dModelClip& clip, std::string& decoded_name,
                        std::uint32_t& decoded_frames, LiteralValue& compiled_clip,
                        bool& clip_dropped) {
    auto decoded = decode(clip_data);
    if (!decoded || decoded.value().size() != 1U)
        return Result<std::monostate>::failure(
            !decoded ? decoded.error()
                     : invalid("dynamic model animation carries an unexpected clip count"));
    decoded_name = decoded.value().front().name;
    decoded_frames = decoded.value().front().frame_count;
    if (clip.drop_empty && decoded.value().front().targets.empty()) {
        clip_dropped = true;
    } else {
        auto compiled = compile(decoded.value().front());
        if (!compiled)
            return Result<std::monostate>::failure(compiled.error());
        compiled_clip = std::move(compiled).value();
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
compile_g3d_clip_format(const std::string& format, std::span<const std::byte> clip_data,
                        const G3dModelClip& clip, const model::AnimationClipSource& source,
                        const std::array<std::string, 1>& names, std::string& decoded_name,
                        std::uint32_t& decoded_frames, LiteralValue& compiled_clip,
                        bool& clip_dropped) {
    if (format == "NSBCA")
        return compile_single_g3d_clip(
            [](std::span<const std::byte> data) { return nitro::g3d::decode_nsbca(data); },
            [&clip, &source, &names](const auto& item) {
                return model::compile_joint_clip(item, clip.id, source, names);
            },
            clip_data, clip, decoded_name, decoded_frames, compiled_clip, clip_dropped);
    if (format == "NSBTA")
        return compile_single_g3d_clip(
            [](std::span<const std::byte> data) { return nitro::g3d::decode_nsbta(data); },
            [&clip, &source, &names](const auto& item) {
                return model::compile_srt_clip(item, clip.id, source, names);
            },
            clip_data, clip, decoded_name, decoded_frames, compiled_clip, clip_dropped);
    if (format == "NSBTP")
        return compile_single_g3d_clip(
            [](std::span<const std::byte> data) { return nitro::g3d::decode_nsbtp(data); },
            [&clip, &source, &names](const auto& item) {
                return Result<LiteralValue>::success(
                    model::compile_pattern_clip(item, clip.id, source, names));
            },
            clip_data, clip, decoded_name, decoded_frames, compiled_clip, clip_dropped);
    return compile_single_g3d_clip(
        [](std::span<const std::byte> data) { return nitro::g3d::decode_nsbma(data); },
        [&clip, &source, &names](const auto& item) {
            return model::compile_material_clip(item, clip.id, source, names);
        },
        clip_data, clip, decoded_name, decoded_frames, compiled_clip, clip_dropped);
}

static Result<LiteralValue> stamp_g3d_clip(const LiteralValue& compiled_clip, bool strip_source,
                                           std::map<std::string, LiteralValue> replacements) {
    const auto* table = std::get_if<LiteralValue::TableOwner>(&compiled_clip.value);
    if (table == nullptr || !*table)
        return Result<LiteralValue>::failure(invalid("dynamic model clip is malformed"));
    std::vector<std::pair<std::string, LiteralValue>> fields;
    for (const LiteralEntry& entry : (*table)->entries) {
        const auto* name = std::get_if<std::string>(&entry.key.value);
        if (name == nullptr || (strip_source && *name == "source"))
            continue;
        auto found = replacements.find(*name);
        if (found != replacements.end()) {
            fields.emplace_back(*name, std::move(found->second));
            replacements.erase(found);
        } else {
            fields.emplace_back(*name, entry.value);
        }
    }
    for (auto& [name, replacement] : replacements)
        fields.emplace_back(name, std::move(replacement));
    return Result<LiteralValue>::success(literal_record(std::move(fields)));
}

static Result<std::monostate>
compile_g3d_model_clips(const G3dModelOperation& model_operation,
                        const OperationExecutionContext& context, std::vector<LiteralValue>& clips,
                        std::vector<G3dModelDroppedClip>& dropped_clips,
                        std::vector<G3dModelClipHash>& clip_sha1s) {
    clips.reserve(model_operation.clips.size());
    for (const G3dModelClip& clip : model_operation.clips) {
        std::vector<std::byte> clip_storage;
        storage::ImmutableBuffer clip_bytes_buffer;
        std::span<const std::byte> clip_data;
        std::string format;
        std::string clip_source_type;
        std::string clip_raw_sha1;
        model::AnimationClipSource source;
        PORTEMON_RETURN_IF_ERROR(load_g3d_clip(
            clip, model_operation.compressed, model_operation.archive_alias, context, clip_storage,
            clip_data, format, clip_source_type, source, clip_raw_sha1, clip_bytes_buffer));
        std::string decoded_name;
        std::uint32_t decoded_frames = 0;
        const std::array<std::string, 1> names{clip.semantic_name};
        LiteralValue compiled_clip;
        bool clip_dropped = false;
        PORTEMON_RETURN_IF_ERROR(compile_g3d_clip_format(format, clip_data, clip, source, names,
                                                         decoded_name, decoded_frames,
                                                         compiled_clip, clip_dropped));
        const std::string effective_name =
            clip.name_from_source ? decoded_name : (clip.name ? *clip.name : clip.id);
        if (clip_dropped) {
            dropped_clips.push_back(G3dModelDroppedClip{clip.id, effective_name, decoded_frames});
            continue;
        }
        clip_sha1s.push_back(G3dModelClipHash{clip.member_id, clip_raw_sha1});
        // Stamp the semantic clip identity over the shared compiled
        // shape: name is the clip id, semanticNames carries the one
        // recipe-selected name, source keeps type/format only (the
        // dynamic descriptor contract).
        std::map<std::string, LiteralValue> replacements;
        replacements.emplace("name", literal_string(effective_name));
        replacements.emplace("semanticNames",
                             clip.no_semantic_names
                                 ? literal_array({})
                                 : literal_array({literal_string(clip.semantic_name)}));
        if (!clip.strip_source && !clip.full_source)
            replacements.emplace("source",
                                 literal_record({{"type", literal_string(clip_source_type)},
                                                 {"format", literal_string(format)}}));
        auto stamped = stamp_g3d_clip(compiled_clip, clip.strip_source, std::move(replacements));
        if (!stamped)
            return Result<std::monostate>::failure(stamped.error());
        clips.push_back(std::move(stamped).value());
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_g3d_model(const G3dModelOperation& model_operation,
                                           OperationExecutionContext context) {
    auto model_bytes =
        resolve_raster_source(model_operation.model, context.source_owner, context.accounting);
    if (!model_bytes)
        return Result<PreparedArtifact>::failure(model_bytes.error());
    std::vector<std::byte> model_storage;
    std::span<const std::byte> model_data = model_bytes.value()->bytes();
    if (model_operation.compressed) {
        auto decompressed = codec::decode_lz11(model_data);
        if (!decompressed)
            return Result<PreparedArtifact>::failure(decompressed.error());
        model_storage = std::move(decompressed).value();
        model_data = model_storage;
    }
    auto model_file = nitro::g3d::decode_file(model_data, "BMD0");
    if (!model_file)
        return Result<PreparedArtifact>::failure(model_file.error());
    auto models = nitro::g3d::decode_mdl0_models(model_file.value());
    if (!models)
        return Result<PreparedArtifact>::failure(models.error());
    if (models.value().size() != 1U)
        return Result<PreparedArtifact>::failure(
            invalid("dynamic model carries an unexpected model count"));
    nitro::g3d::TexturePack pack{};
    auto texture_pack = nitro::g3d::decode_model_texture_pack(model_data);
    if (!texture_pack) {
        return Result<PreparedArtifact>::failure(texture_pack.error());
    }
    auto& texture_pack_value = texture_pack.value();
    if (texture_pack_value) {
        pack = std::move(*texture_pack_value);
    }
    if (model_operation.static_model) {
        const std::string model_sha1 = codec::sha1_hex(model_bytes.value()->bytes());
        return execute_static_g3d_model(model_operation, std::move(context), model_data, pack,
                                        models.value().front().name, model_sha1);
    }

    std::vector<LiteralValue> clips;
    std::vector<G3dModelDroppedClip> dropped_clips;
    std::vector<G3dModelClipHash> clip_sha1s;
    if (auto step =
            compile_g3d_model_clips(model_operation, context, clips, dropped_clips, clip_sha1s);
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    auto projection = model::compile_dynamic_model_projection(
        model_data, model_operation.key, model_operation.member_id, pack,
        model_operation.geometry_banks.directory, model_operation.texture_banks.directory,
        model_operation.geometry_banks.suffix, model_operation.texture_banks.suffix, clips);
    if (!projection)
        return Result<PreparedArtifact>::failure(projection.error());
    std::vector<PreparedOutput> outputs;
    G3dModelResult model_result;
    model_result.descriptor = std::move(projection.value().descriptor);
    model_result.dropped_clips = std::move(dropped_clips);
    model_result.model_sha1 = codec::sha1_hex(model_bytes.value()->bytes());
    model_result.model_name = models.value().front().name;
    model_result.clip_sha1s = std::move(clip_sha1s);
    if (auto step = pack_geometry_outputs(projection.value().geometry_banks,
                                          model_result.geometry_paths, outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    if (auto step = pack_texture_outputs(projection.value().texture_banks,
                                         model_result.texture_paths, outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    return finish_model_artifact(std::move(context), std::move(outputs),
                                 OperationResult{std::move(model_result)});
}
static Result<std::monostate> resolve_pattern_pack(const RasterSourceInput& input,
                                                   const OperationExecutionContext& context,
                                                   nitro::g3d::TexturePack& pack_out,
                                                   std::string& sha1_out,
                                                   storage::ImmutableBuffer& pack_bytes_out) {
    storage::ImmutableBuffer& pack_bytes_buffer = pack_bytes_out;
    nitro::g3d::TexturePack texture_pack_local;
    std::string texture_pack_sha1_local;
    auto pack_bytes = resolve_raster_source(input, context.source_owner, context.accounting);
    if (!pack_bytes)
        return Result<std::monostate>::failure(pack_bytes.error());
    pack_bytes_buffer = pack_bytes.value();
    auto decoded = nitro::g3d::decode_btx0(pack_bytes_buffer->bytes());
    if (!decoded)
        return Result<std::monostate>::failure(decoded.error());
    texture_pack_local = std::move(decoded).value();
    texture_pack_sha1_local = codec::sha1_hex(pack_bytes_buffer->bytes());
    pack_out = std::move(texture_pack_local);
    sha1_out = texture_pack_sha1_local;
    return Result<std::monostate>::success();
}
static Result<std::monostate>
expand_pattern_play_speeds(const PatternModelOperation& pattern_operation,
                           nitro::g3d::PatternAnimation& animation) {
    // Expand the per-play speed schedule into pattern keys over
    // the whole once lifecycle, mirroring the retail billboard
    // replay: each play advances by its speed and finishes on
    // the advance that would pass the sequence end.
    if (!pattern_operation.sequence_end)
        return Result<std::monostate>::failure(invalid("pattern model sequence end is invalid"));
    const std::uint32_t sequence_end = *pattern_operation.sequence_end;
    auto& keys = animation.targets.front().keys;
    std::vector<nitro::g3d::PatternKey> expanded;
    std::uint32_t tick = 0;
    bool have_previous = false;
    nitro::g3d::PatternKey previous{0U, 0U, 0U};
    for (const std::uint32_t speed : pattern_operation.play_speeds) {
        std::uint32_t frame = 0;
        while (true) {
            bool finished = false;
            if (sequence_end < frame + speed) {
                finished = true;
                frame = sequence_end;
            } else {
                frame += speed;
            }
            const nitro::g3d::PatternKey* selected = &keys.front();
            for (const nitro::g3d::PatternKey& candidate : keys) {
                if (candidate.frame > frame)
                    break;
                selected = &candidate;
            }
            if (!have_previous || selected->texture_index != previous.texture_index ||
                selected->palette_index != previous.palette_index) {
                expanded.push_back({static_cast<std::uint16_t>(tick), selected->texture_index,
                                    selected->palette_index});
                previous = expanded.back();
                have_previous = true;
            }
            ++tick;
            if (tick > 65535U)
                return Result<std::monostate>::failure(
                    invalid("pattern model played schedule is invalid"));
            if (finished)
                break;
        }
    }
    keys = std::move(expanded);
    animation.frame_count = tick;
    return Result<std::monostate>::success();
}

static Result<nitro::g3d::PatternAnimation> compile_base_pattern_animation(
    const PatternModelOperation& pattern_operation, const RasterSourceInput& base_pattern,
    const OperationExecutionContext& context, std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const std::string> texture_names, std::span<const std::string> palette_names,
    std::span<const std::byte> pattern_bytes) {
    if (materials.size() != 1U)
        return Result<nitro::g3d::PatternAnimation>::failure(
            invalid("pattern model must have one material"));
    auto base_bytes = resolve_raster_source(base_pattern, context.source_owner, context.accounting);
    if (!base_bytes)
        return Result<nitro::g3d::PatternAnimation>::failure(base_bytes.error());
    auto synthesized = field_effects::compile_follower_reaction_pattern(
        base_bytes.value()->bytes(), pattern_bytes, materials.front().name, texture_names,
        palette_names);
    if (!synthesized)
        return Result<nitro::g3d::PatternAnimation>::failure(synthesized.error());
    nitro::g3d::PatternAnimation animation = std::move(synthesized).value();
    animation.name = pattern_operation.clip_name;
    return Result<nitro::g3d::PatternAnimation>::success(std::move(animation));
}

static Result<nitro::g3d::PatternAnimation> compile_decoded_pattern_animation(
    const PatternModelOperation& pattern_operation, std::span<const std::string> texture_names,
    std::span<const std::string> palette_names, const std::string& material_name,
    std::span<const std::byte> pattern_bytes) {
    auto decoded_keys = field_effects::decode_pattern_animation(pattern_bytes);
    if (!decoded_keys)
        return Result<nitro::g3d::PatternAnimation>::failure(decoded_keys.error());
    const std::uint32_t last_frame = decoded_keys.value().back().frame;
    std::uint32_t frame_count = pattern_operation.num_frame;
    if (pattern_operation.num_frame_mode == "hold") {
        frame_count = std::max(pattern_operation.hold_frame + 1U, last_frame + 1U);
    } else if (pattern_operation.play_speeds.empty() && last_frame + 1U < frame_count) {
        return Result<nitro::g3d::PatternAnimation>::failure(
            invalid("pattern model frame count exceeds its pattern keys"));
    }
    nitro::g3d::PatternAnimation animation;
    animation.name = pattern_operation.clip_name;
    animation.texture_names.assign(texture_names.begin(), texture_names.end());
    animation.palette_names.assign(palette_names.begin(), palette_names.end());
    animation.targets.push_back(nitro::g3d::PatternTarget{0U, material_name, 1, {}});
    for (const field_effects::PatternAnimationKey& row : decoded_keys.value()) {
        if (row.texture_index >= texture_names.size() || row.palette_index >= palette_names.size())
            return Result<nitro::g3d::PatternAnimation>::failure(
                invalid("pattern model row selector is out of range"));
        animation.targets.front().keys.push_back({row.frame, row.texture_index, row.palette_index});
    }
    if (!pattern_operation.play_speeds.empty())
        PORTEMON_RETURN_IF_ERROR(expand_pattern_play_speeds(pattern_operation, animation));
    else
        animation.frame_count = frame_count;
    return Result<nitro::g3d::PatternAnimation>::success(std::move(animation));
}

static Result<nitro::g3d::PatternAnimation> compile_pattern_animation(
    const PatternModelOperation& pattern_operation, const OperationExecutionContext& context,
    std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const std::string> texture_names, std::span<const std::string> palette_names,
    const std::string& material_name, std::span<const std::byte> pattern_bytes) {
    if (pattern_operation.base_pattern)
        return compile_base_pattern_animation(pattern_operation, *pattern_operation.base_pattern,
                                              context, materials, texture_names, palette_names,
                                              pattern_bytes);
    return compile_decoded_pattern_animation(pattern_operation, texture_names, palette_names,
                                             material_name, pattern_bytes);
}

Result<PreparedArtifact> execute_pattern_model(const PatternModelOperation& pattern_operation,
                                               OperationExecutionContext context) {
    auto model_bytes =
        resolve_raster_source(pattern_operation.model, context.source_owner, context.accounting);
    if (!model_bytes)
        return Result<PreparedArtifact>::failure(model_bytes.error());
    auto model_file = nitro::g3d::decode_file(model_bytes.value()->bytes(), "BMD0");
    if (!model_file)
        return Result<PreparedArtifact>::failure(model_file.error());
    auto models = nitro::g3d::decode_mdl0_models(model_file.value());
    if (!models || models.value().size() != 1U)
        return Result<PreparedArtifact>::failure(
            !models ? models.error() : invalid("pattern model carries an unexpected model count"));
    auto header = nitro::g3d::decode_model_header_info(models.value().front());
    if (!header)
        return Result<PreparedArtifact>::failure(header.error());
    auto materials =
        nitro::g3d::decode_model_materials(models.value().front(), header.value().material_offset);
    if (!materials || pattern_operation.material_index >= materials.value().size())
        return Result<PreparedArtifact>::failure(
            !materials ? materials.error() : invalid("pattern model material is out of range"));
    const std::string& material_name = materials.value()[pattern_operation.material_index].name;
    nitro::g3d::TexturePack texture_pack;
    storage::ImmutableBuffer texture_pack_bytes;
    std::string texture_pack_sha1;
    if (pattern_operation.texture_pack) {
        if (auto step = resolve_pattern_pack(*pattern_operation.texture_pack, context, texture_pack,
                                             texture_pack_sha1, texture_pack_bytes);
            !step)
            return Result<PreparedArtifact>::failure(step.error());
    } else {
        auto decoded = nitro::g3d::decode_model_texture_pack(model_bytes.value()->bytes());
        if (!decoded)
            return Result<PreparedArtifact>::failure(decoded.error());
        auto& decoded_pack = decoded.value();
        if (!decoded_pack)
            return Result<PreparedArtifact>::failure(
                Error{ErrorCode::invalid_input, "NSBMD_TEX0_SECTION_MISSING"});
        texture_pack = std::move(*decoded_pack);
    }
    nitro::g3d::TexturePack selector_pack;
    storage::ImmutableBuffer selector_pack_bytes;
    std::string selector_pack_sha1;
    if (pattern_operation.selector_pack) {
        if (auto step =
                resolve_pattern_pack(*pattern_operation.selector_pack, context, selector_pack,
                                     selector_pack_sha1, selector_pack_bytes);
            !step)
            return Result<PreparedArtifact>::failure(step.error());
    }

    auto pattern_bytes =
        resolve_raster_source(pattern_operation.pattern, context.source_owner, context.accounting);
    if (!pattern_bytes)
        return Result<PreparedArtifact>::failure(pattern_bytes.error());
    const std::string pattern_sha1 = codec::sha1_hex(pattern_bytes.value()->bytes());
    std::uint32_t pattern_member_id = 0;
    if (pattern_operation.pattern.rom_source && pattern_operation.pattern.rom_source->member_id)
        pattern_member_id = *pattern_operation.pattern.rom_source->member_id;
    const nitro::g3d::TexturePack& names_pack =
        pattern_operation.selector_pack ? selector_pack : texture_pack;
    std::vector<std::string> texture_names, palette_names;
    for (const nitro::g3d::TextureRecord& texture : names_pack.textures)
        texture_names.push_back(texture.name);
    for (const nitro::g3d::PaletteRecord& palette : names_pack.palettes)
        palette_names.push_back(palette.name);
    if (pattern_operation.selector_pack && palette_names.empty())
        return Result<PreparedArtifact>::failure(
            invalid("pattern model selector pack has no palette"));
    auto compiled_animation =
        compile_pattern_animation(pattern_operation, context, materials.value(), texture_names,
                                  palette_names, material_name, pattern_bytes.value()->bytes());
    if (!compiled_animation)
        return Result<PreparedArtifact>::failure(compiled_animation.error());
    nitro::g3d::PatternAnimation animation = std::move(compiled_animation).value();

    const model::AnimationClipSource clip_source{
        pattern_operation.clip_source_type, pattern_operation.clip_source_format,
        pattern_operation.clip_source_archive, pattern_member_id, pattern_sha1};
    auto projection = model::compile_pattern_model_projection(
        model_bytes.value()->bytes(), pattern_operation.key, pattern_operation.member_id,
        texture_pack, animation, pattern_operation.clip_id, clip_source,
        pattern_operation.geometry_banks.directory, pattern_operation.texture_banks.directory,
        pattern_operation.geometry_banks.suffix, pattern_operation.texture_banks.suffix,
        pattern_operation.selector_pack ? &selector_pack : nullptr);
    if (!projection)
        return Result<PreparedArtifact>::failure(projection.error());
    PatternModelResult pattern_result;
    pattern_result.descriptor = projection.value().descriptor;
    pattern_result.model_sha1 = codec::sha1_hex(model_bytes.value()->bytes());
    pattern_result.texture_pack_sha1 = texture_pack_sha1;
    pattern_result.selector_pack_sha1 = selector_pack_sha1;
    pattern_result.clip_frame_count = animation.frame_count;
    if (pattern_operation.selector_pack) {
        auto variants_applied = apply_pattern_selector_variants(
            pattern_result.descriptor, projection.value().texture_banks, selector_pack, animation,
            pattern_operation.texture_banks.directory, pattern_operation.texture_banks.suffix);
        if (!variants_applied)
            return Result<PreparedArtifact>::failure(variants_applied.error());
    }
    std::vector<PreparedOutput> outputs;
    if (auto step =
            pack_geometry_outputs(projection.value().geometry_banks, pattern_result.geometry_paths,
                                  outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    if (auto step = pack_texture_outputs(projection.value().texture_banks,
                                         pattern_result.texture_paths, outputs, context.accounting);
        !step)
        return Result<PreparedArtifact>::failure(step.error());
    return finish_model_artifact(std::move(context), std::move(outputs),
                                 OperationResult{std::move(pattern_result)});
}

Result<PreparedArtifact> execute_building_model(const BuildingModelOperation& building_operation,
                                                OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("building model requires a verified ROM"));
    model::BuildingArchives archives{building_operation.source_paths[0],
                                     building_operation.source_paths[1],
                                     building_operation.source_paths[2],
                                     building_operation.source_paths[3],
                                     building_operation.source_paths[4],
                                     building_operation.source_paths[5],
                                     building_operation.source_paths[6],
                                     building_operation.source_paths[7],
                                     building_operation.source_paths[8],
                                     building_operation.source_paths[9],
                                     {},
                                     {},
                                     {},
                                     {},
                                     false};
    archives.explicit_model = building_operation.explicit_model;
    archives.explicit_anim_list = building_operation.explicit_anim_list;
    archives.explicit_texture_pack = building_operation.explicit_texture_pack;
    archives.explicit_texture_pack_member_id = building_operation.explicit_texture_pack_member_id;
    archives.preview_static_policy = building_operation.explicit_model.has_value();
    // Explicit-archive mode borrows no map: a synthesized exterior area
    // selects the explicit archives and the embedded texture pack.
    map::AreaData explicit_area{};
    explicit_area.area_type_raw = 1;
    explicit_area.building_texture_pack_id = 0;
    auto building_context =
        !building_operation.explicit_model.has_value()
            ? model::resolve_building_map(context.source_owner, archives,
                                          building_operation.map_record, context.accounting)
            : Result<model::BuildingMapContext>::success(
                  model::BuildingMapContext{explicit_area, {}, "outdoor"});
    if (!building_context)
        return Result<PreparedArtifact>::failure(building_context.error());
    BuildingModelResult building_result;
    building_result.texture_pack_member_id =
        building_operation.explicit_texture_pack_member_id.value_or(
            building_context.value().area.building_texture_pack_id);
    std::map<std::string, std::vector<std::byte>> geometry_banks;
    std::map<std::string, std::string> texture_banks;
    // The area texture pack is read, hashed and decoded once for the
    // whole area instead of once per building.
    std::optional<model::BuildingTexturePack> shared_pack;
    const bool embedded_only = archives.explicit_model && !archives.explicit_texture_pack;
    if (!embedded_only) {
        const std::string& pack_path =
            archives.explicit_texture_pack.value_or(archives.building_textures);
        const std::uint32_t pack_member_id = archives.explicit_texture_pack_member_id.value_or(
            building_context.value().area.building_texture_pack_id);
        auto member = rom::read_narc_member(context.source_owner, pack_path, pack_member_id,
                                            context.accounting);
        if (!member)
            return Result<PreparedArtifact>::failure(member.error());
        auto decoded = nitro::g3d::decode_btx0(member.value()->bytes());
        if (!decoded)
            return Result<PreparedArtifact>::failure(decoded.error());
        model::BuildingTexturePack pack;
        pack.sha1 = codec::sha1_hex(member.value()->bytes());
        pack.buffer = member.value();
        pack.pack = std::move(decoded).value();
        shared_pack = std::move(pack);
    }
    for (const BuildingModelSelection& selection : building_operation.selections) {
        auto compiled = model::compile_building_model(
            context.source_owner, archives, building_context.value().area,
            &building_context.value().land, selection.model_member_id, selection.descriptor_key,
            selection.require_loaded, building_operation.geometry_banks.directory,
            building_operation.geometry_banks.suffix, building_operation.texture_banks.directory,
            building_operation.texture_banks.suffix, context.accounting, {},
            shared_pack ? &*shared_pack : nullptr);
        if (!compiled)
            return Result<PreparedArtifact>::failure(compiled.error());
        for (auto& [path, bytes] : compiled.value().geometry_banks) {
            const auto [found, inserted] = geometry_banks.emplace(path, bytes);
            if (!inserted && found->second != bytes)
                return Result<PreparedArtifact>::failure(
                    invalid("building model geometry bank path collision"));
        }
        for (auto& [path, bytes] : compiled.value().texture_banks) {
            const auto [found, inserted] = texture_banks.emplace(path, bytes);
            if (!inserted && found->second != bytes)
                return Result<PreparedArtifact>::failure(
                    invalid("building model texture bank path collision"));
        }
        if (building_result.texture_pack_sha1.empty())
            building_result.texture_pack_sha1 = compiled.value().source_hashes.back().sha1;
        BuildingSelectionResult selection_result;
        selection_result.model_member_id = selection.model_member_id;
        selection_result.identity_key = compiled.value().identity_key;
        selection_result.descriptor = std::move(compiled.value().descriptor);
        for (const model::BuildingClipFrameCount& clip : compiled.value().clip_frame_counts)
            selection_result.clip_frame_counts.push_back(
                BuildingClipFrameCountResult{clip.name, clip.frame_count});
        selection_result.model_sha1 = compiled.value().model_sha1;
        selection_result.anim_list_sha1 = compiled.value().anim_list_sha1;
        selection_result.placement_indices = compiled.value().placement_indices;
        for (const auto& hash : compiled.value().source_hashes)
            selection_result.source_hashes.push_back(
                BuildingSourceHashResult{hash.member_id, hash.sha1});
        building_result.selections.push_back(std::move(selection_result));
    }
    std::vector<PreparedOutput> outputs;
    for (auto& [path, bytes] : geometry_banks) {
        auto logical = make_buffer(
            std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                             bytes.size()),
            context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        building_result.geometry_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    for (auto& [path, bytes] : texture_banks) {
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto blob = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        building_result.texture_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(blob).value()});
    }
    OperationResult result{std::move(building_result)};
    std::vector<std::string> paths;
    paths.reserve(outputs.size());
    for (const PreparedOutput& output : outputs)
        paths.push_back(output.path);
    auto valid_paths = validate_operation_result_paths(result, paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}
} // namespace portemon::runtime::producer::operation_detail
