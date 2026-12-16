// Field camera/weather/emotes operation decode arms.
#include "runtime/src/producer/field/field_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/field/cameras.hpp"
#include "runtime/src/producer/field/weather.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <cstdint>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

Result<Operation> decode_field_camera(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    if (!exact_fields(sources, {"overlay"}) ||
        !exact_fields(parameters, {"pointerFileOffsets", "recordCount", "recordSize",
                                   "expectedTableRamAddress"}) ||
        !exact_fields(outputs, {"profiles", "provenance", "marker"}))
        return Result<Operation>::failure(invalid("field-camera profile is invalid"));
    const InputValue* overlay = field(sources.as_table(), "overlay");
    if (overlay == nullptr || !exact_fields(*overlay, {"kind", "cpu", "overlayId"}))
        return Result<Operation>::failure(invalid("field-camera overlay source is invalid"));
    FieldCameraOperation operation{};
    const auto& source = overlay->as_table();
    const InputValue* kind = field(source, "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "overlay" ||
        !input_string(field(source, "cpu"), operation.cpu) ||
        (operation.cpu != "arm9" && operation.cpu != "arm7") ||
        !input_u32(field(source, "overlayId"), operation.overlay_id))
        return Result<Operation>::failure(invalid("field-camera overlay source is invalid"));
    std::vector<const InputValue*> offsets;
    if (!input_array(field(parameters.as_table(), "pointerFileOffsets"), offsets) ||
        offsets.empty())
        return Result<Operation>::failure(invalid("field-camera pointers are invalid"));
    for (const InputValue* value : offsets) {
        std::uint32_t offset = 0;
        if (!input_u32(value, offset))
            return Result<Operation>::failure(invalid("field-camera pointer offset is invalid"));
        operation.pointer_file_offsets.push_back(offset);
    }
    if (!input_u32(field(parameters.as_table(), "recordCount"), operation.record_count) ||
        operation.record_count == 0 ||
        !input_u32(field(parameters.as_table(), "recordSize"), operation.record_size) ||
        operation.record_size != 0x24 ||
        !input_u32(field(parameters.as_table(), "expectedTableRamAddress"),
                   operation.expected_table_ram_address))
        return Result<Operation>::failure(invalid("field-camera table parameters are invalid"));
    const auto read_camera_output = [&](std::string_view role, std::string_view expected,
                                        FileOutput& output) {
        const InputValue* descriptor = field(outputs.as_table(), role);
        if (descriptor == nullptr || !exact_fields(*descriptor, {"kind", "path"}))
            return false;
        const auto& binding = descriptor->as_table();
        const InputValue* kind_value = field(binding, "kind");
        const InputValue* path_value = field(binding, "path");
        if (kind_value == nullptr || !kind_value->is_string() ||
            kind_value->as_string() != "file" || path_value == nullptr ||
            !path_value->is_string() || path_value->as_string() != expected ||
            !valid_generated_file_path(path_value->as_string()))
            return false;
        output.path = path_value->as_string();
        return true;
    };
    if (!read_camera_output("profiles", "data/generated/field/camera/profiles.lua",
                            operation.profiles) ||
        !read_camera_output("provenance", "data/generated/field/camera/provenance.lua",
                            operation.provenance) ||
        !read_camera_output("marker", "data/generated/field/camera/complete", operation.marker))
        return Result<Operation>::failure(invalid("field-camera outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_field_weather(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!empty_record(sources) ||
        !exact_fields(parameters, {"diamondDustDates", "mtSilverSummitMapId", "lakeOfRageMapId",
                                   "defogFlagId", "flashFlagId"}) ||
        !exact_fields(outputs, {"catalog", "provenance", "marker"}))
        return Result<Operation>::failure(invalid("field-weather profile is invalid"));
    FieldWeatherOperation operation{};
    std::vector<const InputValue*> dates;
    if (!input_array(field(parameters.as_table(), "diamondDustDates"), dates) || dates.empty())
        return Result<Operation>::failure(invalid("field-weather calendar dates are invalid"));
    for (const InputValue* value : dates) {
        if (!exact_fields(*value, {"month", "day"}))
            return Result<Operation>::failure(invalid("field-weather calendar date is invalid"));
        FieldWeatherDate date{};
        if (!input_u32(field(value->as_table(), "month"), date.month) || date.month < 1 ||
            date.month > 12 || !input_u32(field(value->as_table(), "day"), date.day) ||
            date.day < 1 || date.day > 31)
            return Result<Operation>::failure(
                invalid("field-weather calendar date is out of range"));
        operation.diamond_dust_dates.push_back(date);
    }
    if (!input_u32(field(parameters.as_table(), "mtSilverSummitMapId"),
                   operation.mt_silver_summit_map_id) ||
        !input_u32(field(parameters.as_table(), "lakeOfRageMapId"),
                   operation.lake_of_rage_map_id) ||
        !input_u32(field(parameters.as_table(), "defogFlagId"), operation.defog_flag_id) ||
        operation.defog_flag_id > 65535 ||
        !input_u32(field(parameters.as_table(), "flashFlagId"), operation.flash_flag_id) ||
        operation.flash_flag_id > 65535)
        return Result<Operation>::failure(invalid("field-weather source identities are invalid"));
    const auto read_output = [&](std::string_view role, std::string_view path, FileOutput& output) {
        const InputValue* descriptor = field(outputs.as_table(), role);
        if (descriptor == nullptr || !exact_fields(*descriptor, {"kind", "path"}))
            return false;
        const auto& binding = descriptor->as_table();
        const InputValue* kind = field(binding, "kind");
        const InputValue* destination = field(binding, "path");
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
            destination == nullptr || !destination->is_string() ||
            destination->as_string() != path || !valid_generated_file_path(path))
            return false;
        output.path = destination->as_string();
        return true;
    };
    if (!read_output("catalog", "data/generated/field/weather/catalog.lua", operation.catalog) ||
        !read_output("provenance", "data/generated/field/weather/provenance.lua",
                     operation.provenance) ||
        !read_output("marker", "data/generated/field/weather/complete", operation.marker))
        return Result<Operation>::failure(invalid("field-weather outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_field_emotes(const InputValue& sources, const InputValue& parameters,
                                      const InputValue& outputs) {
    if (!exact_fields(sources, {"fieldStaticModels"}) ||
        !exact_fields(parameters, {"exclamationMemberId"}) ||
        !exact_fields(outputs, {"model", "marker", "geometry", "textures"}))
        return Result<Operation>::failure(invalid("field-emotes profile is invalid"));
    FieldEmotesOperation operation{};
    if (!input_source_path(field(sources.as_table(), "fieldStaticModels"),
                           operation.field_static_models_path) ||
        !input_u32(field(parameters.as_table(), "exclamationMemberId"),
                   operation.exclamation_member_id))
        return Result<Operation>::failure(invalid("field-emotes source selection is invalid"));
    const auto read_file = [&](std::string_view role, std::string_view expected,
                               FileOutput& destination) {
        const InputValue* value = field(outputs.as_table(), role);
        if (value == nullptr || !exact_fields(*value, {"kind", "path"}))
            return false;
        const InputValue* kind = field(value->as_table(), "kind");
        const InputValue* path = field(value->as_table(), "path");
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "file" ||
            path == nullptr || !path->is_string() || path->as_string() != expected ||
            !valid_generated_file_path(expected))
            return false;
        destination.path = path->as_string();
        return true;
    };
    const auto read_key = [&](std::string_view role, std::string_view directory,
                              std::string_view suffix, SelectorIdOutput& destination) {
        const InputValue* value = field(outputs.as_table(), role);
        if (value == nullptr || !exact_fields(*value, {"kind", "directory", "suffix"}))
            return false;
        const InputValue* kind = field(value->as_table(), "kind");
        const InputValue* path = field(value->as_table(), "directory");
        const InputValue* extension = field(value->as_table(), "suffix");
        if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
            path == nullptr || !path->is_string() || path->as_string() != directory ||
            extension == nullptr || !extension->is_string() || extension->as_string() != suffix ||
            !valid_generated_file_path(std::string(directory) + "key" + std::string(suffix)))
            return false;
        destination = SelectorIdOutput{path->as_string(), extension->as_string()};
        return true;
    };
    if (!read_file("model", "data/generated/field/emotes/exclamation_model.lua", operation.model) ||
        !read_file("marker", "data/generated/field/emotes/complete", operation.marker) ||
        !read_key("geometry", "assets/generated/field/emotes/geometry/", ".g4gx",
                  operation.geometry) ||
        !read_key("textures", "assets/generated/field/emotes/textures/", ".g4tx",
                  operation.textures))
        return Result<Operation>::failure(invalid("field-emotes outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<PreparedArtifact> execute_field_camera(const FieldCameraOperation& camera_operation,
                                              OperationExecutionContext context) {
    return field_camera::compile_cameras(camera_operation, context.job, std::move(context.depends),
                                         context.source_owner, context.accounting);
}

Result<PreparedArtifact> execute_field_weather(const FieldWeatherOperation& weather_operation,
                                               OperationExecutionContext context) {
    return field_weather::compile_weather(weather_operation, context.job,
                                          std::move(context.depends), context.source_owner,
                                          context.accounting);
}

Result<PreparedArtifact> execute_field_emotes(const FieldEmotesOperation& emotes_operation,
                                              OperationExecutionContext context) {
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("field-emotes compilation requires a verified ROM"));
    auto member =
        rom::read_narc_member(context.source_owner, emotes_operation.field_static_models_path,
                              emotes_operation.exclamation_member_id, context.accounting);
    if (!member)
        return Result<PreparedArtifact>::failure(member.error());
    auto texture_pack = nitro::g3d::decode_model_texture_pack(member.value()->bytes());
    if (!texture_pack)
        return Result<PreparedArtifact>::failure(texture_pack.error());
    auto projection = model::compile_static_model_projection(
        member.value()->bytes(), texture_pack.value(), emotes_operation.geometry.directory,
        emotes_operation.geometry.suffix, emotes_operation.textures.directory,
        emotes_operation.textures.suffix);
    if (!projection)
        return Result<PreparedArtifact>::failure(projection.error());
    const LiteralValue descriptor =
        model::static_model_descriptor("field-emote:exclamation", projection.value(), false);
    auto descriptor_source = codec::encode_lua_data(
        literal_record({{"schema", literal_string("g4-field-emote-v3")}, {"model", descriptor}}));
    if (!descriptor_source)
        return Result<PreparedArtifact>::failure(descriptor_source.error());
    const std::string member_sha1 = codec::sha1_hex(member.value()->bytes());
    auto identity_source = codec::encode_lua_data(
        literal_record({{"memberSha1", literal_string(member_sha1)}, {"model", descriptor}}));
    if (!identity_source)
        return Result<PreparedArtifact>::failure(identity_source.error());
    const std::string marker = "field-emotes-cache-v4:" + context.source_owner->sha1() + ":" +
                               codec::sha1_hex(std::as_bytes(std::span(identity_source.value())));

    std::set<std::string> model_paths;
    for (const auto& [path, _] : projection.value().model_banks)
        model_paths.insert(path);
    std::set<std::string> texture_paths;
    for (const auto& [path, _] : projection.value().texture_banks)
        texture_paths.insert(path);
    for (const FieldCellBatch& batch : projection.value().batches) {
        if (!model_paths.contains(batch.geometry.file))
            return Result<PreparedArtifact>::failure(
                invalid("field-emote descriptor references a missing geometry bank"));
    }
    for (const FieldCellMaterial& material : projection.value().materials) {
        if (!material.texture)
            continue;
        const std::string* texture_path = std::get_if<std::string>(&*material.texture);
        if (texture_path == nullptr)
            texture_path = &std::get<FieldCellTextureReference>(*material.texture).file;
        if (!texture_paths.contains(*texture_path))
            return Result<PreparedArtifact>::failure(
                invalid("field-emote descriptor references a missing texture bank"));
    }

    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const auto add_output = [&](const std::string& path,
                                std::string_view bytes) -> Result<std::monostate> {
        if (!valid_generated_file_path(path) ||
            std::find(output_paths.begin(), output_paths.end(), path) != output_paths.end())
            return Result<std::monostate>::failure(
                invalid("field-emote output path is invalid or duplicated"));
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<std::monostate>::failure(packed.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
        return Result<std::monostate>::success();
    };
    auto added = add_output(emotes_operation.model.path, descriptor_source.value());
    if (!added)
        return Result<PreparedArtifact>::failure(added.error());
    for (const auto& [path, bytes] : projection.value().model_banks) {
        const std::string_view view(
            static_cast<const char*>(static_cast<const void*>(bytes.data())), bytes.size());
        added = add_output(path, view);
        if (!added)
            return Result<PreparedArtifact>::failure(added.error());
    }
    for (const auto& [path, bytes] : projection.value().texture_banks) {
        added = add_output(path, bytes);
        if (!added)
            return Result<PreparedArtifact>::failure(added.error());
    }
    added = add_output(emotes_operation.marker.path, marker);
    if (!added)
        return Result<PreparedArtifact>::failure(added.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::monostate{}}});
}
} // namespace portemon::runtime::producer::operation_detail
