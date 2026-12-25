// Shared static model compilation for field and map producers.
#include "runtime/src/producer/model/model.hpp"
#include <cmath>

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/reader.hpp"

#include <algorithm>
#include <cassert>
#include <map>
#include <set>
#include <string>
#include <utility>

namespace portemon::runtime::producer::model {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

LiteralValue string_value(std::string value) { return LiteralValue{std::move(value)}; }
LiteralValue number_value(std::uint32_t value) { return LiteralValue{static_cast<double>(value)}; }
LiteralValue signed_number_value(std::int16_t value) {
    return LiteralValue{static_cast<double>(value)};
}
LiteralValue float_value(float value) { return LiteralValue{static_cast<double>(value)}; }
LiteralValue boolean_value(bool value) { return LiteralValue{value}; }

LiteralValue record(std::vector<std::pair<std::string, LiteralValue>> fields) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(fields.size());
    for (auto& [key, value] : fields)
        table->entries.push_back({LiteralKey{std::move(key)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue array(std::vector<LiteralValue> values) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        table->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index + 1)}, std::move(values[index])});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

LiteralValue names_array(std::span<const std::string> values) {
    std::vector<LiteralValue> names;
    names.reserve(values.size());
    for (const std::string& value : values)
        names.push_back(string_value(value));
    return array(std::move(names));
}

LiteralValue float_array(std::span<const float> values) {
    std::vector<LiteralValue> elements;
    elements.reserve(values.size());
    for (const float value : values)
        elements.push_back(float_value(value));
    return array(std::move(elements));
}

// Node SRT vectors cross the descriptor boundary as {x, y, z} records;
// only rotation stays a positional array.
LiteralValue float_xyz(std::span<const float> values) {
    return record({{"x", float_value(values[0])},
                   {"y", float_value(values[1])},
                   {"z", float_value(values[2])}});
}

LiteralValue command_array(std::span<const std::uint8_t> values) {
    std::vector<LiteralValue> elements;
    elements.reserve(values.size());
    for (const std::uint8_t value : values)
        elements.push_back(number_value(value));
    return array(std::move(elements));
}

} // namespace

Result<BuildModelAnimationList>
decode_build_model_animation_list(std::span<const std::byte> source) {
    constexpr std::size_t record_size = 0x18;
    if (source.size() != record_size)
        return Result<BuildModelAnimationList>::failure(
            invalid("build-model animation list has an invalid size"));
    const codec::Reader reader(source);
    const auto no_animation = reader.u16le(0);
    const auto registration = reader.u8(0);
    const auto policy = reader.u8(1);
    const auto control = reader.u8(2);
    const auto area_gate = reader.u8(3);
    const auto door_sound = reader.u8(4);
    if (!no_animation || !registration || !policy || !control || !area_gate || !door_sound)
        return Result<BuildModelAnimationList>::failure(
            invalid("build-model animation list header is truncated"));
    BuildModelAnimationList decoded{{},
                                    registration.value(),
                                    policy.value(),
                                    control.value(),
                                    area_gate.value(),
                                    door_sound.value(),
                                    policy.value() == 0x08U};
    if (no_animation.value() == 0xffffU)
        return Result<BuildModelAnimationList>::success(std::move(decoded));
    for (std::size_t offset = 8; offset < record_size; offset += 4) {
        const auto resource_id = reader.u32le(offset);
        if (!resource_id)
            return Result<BuildModelAnimationList>::failure(resource_id.error());
        if (resource_id.value() == 0xffffffffU)
            break;
        decoded.resource_ids.push_back(resource_id.value());
    }
    return Result<BuildModelAnimationList>::success(std::move(decoded));
}

Result<LiteralValue> compile_transform_program(std::span<const std::byte> model_bytes) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<LiteralValue>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<LiteralValue>::failure(models.error());
    if (models.value().empty())
        return Result<LiteralValue>::failure(invalid("dynamic model has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<LiteralValue>::failure(header.error());
    const ModelInfo& info = header.value().info;
    if (info.scaling_rule > 1U)
        return Result<LiteralValue>::failure(invalid("dynamic model scaling rule is unsupported"));
    auto nodes = decode_model_nodes(model, info.scaling_rule);
    if (!nodes)
        return Result<LiteralValue>::failure(nodes.error());
    auto sbc = decode_model_sbc(model, header.value().sbc_offset, header.value().material_offset);
    if (!sbc)
        return Result<LiteralValue>::failure(sbc.error());
    std::vector<InverseBindMatrix> inverse_bind_matrices;
    if (sbc.value().opcode_counts[0x09] != 0U) {
        const std::size_t offset = header.value().envelope_matrix_offset;
        const std::size_t count = info.node_count;
        constexpr std::size_t matrix_size = 84U;
        if (offset == 0U || offset > model.bytes.size() ||
            count > (model.bytes.size() - offset) / matrix_size)
            return Result<LiteralValue>::failure(
                invalid("dynamic NODEMIX inverse bind block is out of bounds"));
        auto decoded =
            decode_inverse_bind_matrices(model.bytes.subspan(offset, count * matrix_size));
        if (!decoded)
            return Result<LiteralValue>::failure(decoded.error());
        inverse_bind_matrices = std::move(decoded).value();
    }

    std::vector<LiteralValue> node_values;
    node_values.reserve(nodes.value().size());
    for (const Node& node : nodes.value()) {
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"index", number_value(node.index)},
            {"name", string_value(node.name)},
            {"flagsRaw", number_value(node.flags)},
            {"matrixStackIndex", number_value(node.matrix_stack_index)},
            {"translation", float_xyz(node.translation)},
            {"rotation", float_array(node.rotation)},
            {"scale", float_xyz(node.scale)}};
        if (node.inverse_scale)
            fields.emplace_back("inverseScale", float_xyz(*node.inverse_scale));
        fields.emplace_back("transZero", boolean_value((node.flags & 1U) != 0U));
        fields.emplace_back("rotZero", boolean_value((node.flags & 2U) != 0U));
        fields.emplace_back("scaleOne", boolean_value((node.flags & 4U) != 0U));
        node_values.push_back(record(std::move(fields)));
    }

    constexpr std::array<std::string_view, 14> opcode_names{
        "NOP", "RET", "NODE",    "MTX",    "MAT",      "SHP",    "NODEDESC",
        "BB",  "BBY", "NODEMIX", "CALLDL", "POSSCALE", "ENVMAP", "PRJMAP"};
    std::vector<LiteralValue> commands;
    commands.reserve(sbc.value().commands.size());
    for (const SbcCommand& command : sbc.value().commands) {
        if (command.opcode >= opcode_names.size())
            return Result<LiteralValue>::failure(invalid("dynamic SBC opcode is unsupported"));
        const std::uint8_t command_byte =
            static_cast<std::uint8_t>(command.opcode | (command.option << 5U));
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"opcode", number_value(command.opcode)},
            {"command", number_value(command_byte)},
            {"option", number_value(command.option)},
            {"optionBits", number_value(static_cast<std::uint32_t>(command.option) << 5U)},
            {"offset", number_value(static_cast<std::uint32_t>(
                           model.offset + header.value().sbc_offset + command.offset))},
            {"name", string_value(std::string(opcode_names[command.opcode]))},
            {"args", command_array(command.arguments)}};
        const auto arg = [&command](std::size_t index) -> std::optional<std::uint8_t> {
            return index < command.arguments.size()
                       ? std::optional<std::uint8_t>{command.arguments[index]}
                       : std::nullopt;
        };
        const auto add_arg = [&fields, &arg](std::string name, std::size_t index) {
            if (const auto value = arg(index))
                fields.emplace_back(std::move(name), number_value(*value));
        };
        switch (command.opcode) {
        case 0x02:
            add_arg("nodeIndex", 0);
            if (const auto visible = arg(1))
                fields.emplace_back("visible", boolean_value((*visible & 1U) != 0U));
            break;
        case 0x03:
            add_arg("matrixSlot", 0);
            break;
        case 0x04:
            add_arg("materialIndex", 0);
            break;
        case 0x05:
            add_arg("shapeIndex", 0);
            break;
        case 0x06:
            add_arg("nodeIndex", 0);
            add_arg("parentIndex", 1);
            add_arg("flags", 2);
            if (command.option == 1U || command.option == 3U)
                add_arg("storeSlot", 3);
            if (command.option == 2U)
                add_arg("restoreSlot", 3);
            else if (command.option == 3U)
                add_arg("restoreSlot", 4);
            break;
        case 0x07:
        case 0x08:
            add_arg("nodeIndex", 0);
            if (command.option == 1U || command.option == 3U)
                add_arg("storeSlot", 1);
            if (command.option == 2U)
                add_arg("restoreSlot", 1);
            else if (command.option == 3U)
                add_arg("restoreSlot", 2);
            break;
        case 0x09: {
            if (command.arguments.size() < 2U)
                return Result<LiteralValue>::failure(
                    invalid("dynamic NODEMIX operands are malformed"));
            const std::size_t term_count = command.arguments[1];
            if (term_count < 2U || command.arguments.size() != 2U + term_count * 3U)
                return Result<LiteralValue>::failure(
                    invalid("dynamic NODEMIX terms are malformed"));
            add_arg("storeSlot", 0);
            std::vector<LiteralValue> terms;
            terms.reserve(term_count);
            for (std::size_t index = 0; index < term_count; ++index) {
                const std::size_t arg_index = 2U + index * 3U;
                terms.push_back(
                    record({{"matrixSlot", number_value(command.arguments[arg_index])},
                            {"nodeIndex", number_value(command.arguments[arg_index + 1U])},
                            {"ratio", number_value(command.arguments[arg_index + 2U])}}));
            }
            fields.emplace_back("terms", array(std::move(terms)));
            break;
        }
        case 0x0a: {
            if (command.arguments.size() != 8U)
                return Result<LiteralValue>::failure(
                    invalid("dynamic CALLDL operands are malformed"));
            const auto word = [&command](std::size_t offset) {
                return static_cast<std::uint32_t>(command.arguments[offset]) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 1]) << 8U) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 2]) << 16U) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 3]) << 24U);
            };
            fields.emplace_back("displayListOffset", number_value(word(0)));
            fields.emplace_back("displayListSize", number_value(word(4)));
            break;
        }
        case 0x0b:
            fields.emplace_back("inverse", boolean_value(command.option == 1U));
            break;
        default:
            break;
        }
        commands.push_back(record(std::move(fields)));
    }
    std::vector<std::pair<std::string, LiteralValue>> program_fields{
        {"name", string_value(model.name)},
        {"scalingRule", number_value(info.scaling_rule)},
        {"posScale", float_value(info.position_scale)},
        {"invPosScale", float_value(info.inverse_position_scale)},
        {"tileScale", LiteralValue{1.0 / 16.0}},
        {"nodes", array(std::move(node_values))},
        {"commands", array(std::move(commands))}};
    if (!inverse_bind_matrices.empty()) {
        auto entries = std::make_shared<LiteralValue::Table>();
        entries->entries.reserve(inverse_bind_matrices.size());
        for (std::size_t index = 0; index < inverse_bind_matrices.size(); ++index) {
            const auto& matrices = inverse_bind_matrices[index];
            entries->entries.push_back({LiteralKey{static_cast<std::int64_t>(index)},
                                        record({{"invM", float_array(matrices.inverse_position)},
                                                {"invN", float_array(matrices.inverse_normal)}})});
        }
        program_fields.emplace_back("evpMatrices",
                                    LiteralValue{LiteralValue::TableOwner(std::move(entries))});
    }
    return Result<LiteralValue>::success(record(std::move(program_fields)));
}

Result<std::vector<DynamicDrawBatch>>
compile_dynamic_draw_batches(std::span<const std::byte> model_bytes) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<std::vector<DynamicDrawBatch>>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<std::vector<DynamicDrawBatch>>::failure(models.error());
    if (models.value().empty())
        return Result<std::vector<DynamicDrawBatch>>::failure(
            invalid("dynamic model has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<std::vector<DynamicDrawBatch>>::failure(header.error());
    auto nodes = decode_model_nodes(model, header.value().info.scaling_rule);
    if (!nodes)
        return Result<std::vector<DynamicDrawBatch>>::failure(nodes.error());
    auto shapes = decode_model_shape_sources(model, header.value().shape_offset);
    if (!shapes)
        return Result<std::vector<DynamicDrawBatch>>::failure(shapes.error());
    auto sbc = decode_model_sbc(model, header.value().sbc_offset, header.value().material_offset);
    if (!sbc)
        return Result<std::vector<DynamicDrawBatch>>::failure(sbc.error());

    std::vector<InverseBindMatrix> inverse_bind_matrices;
    if (sbc.value().opcode_counts[0x09] != 0U) {
        const std::size_t offset = header.value().envelope_matrix_offset;
        const std::size_t count = header.value().info.node_count;
        constexpr std::size_t matrix_size = 84U;
        if (offset == 0U || offset > model.bytes.size() ||
            count > (model.bytes.size() - offset) / matrix_size)
            return Result<std::vector<DynamicDrawBatch>>::failure(
                invalid("dynamic NODEMIX inverse bind block is out of bounds"));
        auto decoded =
            decode_inverse_bind_matrices(model.bytes.subspan(offset, count * matrix_size));
        if (!decoded)
            return Result<std::vector<DynamicDrawBatch>>::failure(decoded.error());
        inverse_bind_matrices = std::move(decoded).value();
    }
    auto draws = evaluate_static_draws(header.value().info, sbc.value(), nodes.value(),
                                       inverse_bind_matrices);
    if (!draws)
        return Result<std::vector<DynamicDrawBatch>>::failure(draws.error());

    std::vector<DynamicDrawBatch> batches;
    batches.reserve(draws.value().size());
    for (std::size_t draw_index = 0; draw_index < draws.value().size(); ++draw_index) {
        const EvaluatedDraw& draw = draws.value()[draw_index];
        const auto shape = std::find_if(
            shapes.value().begin(), shapes.value().end(),
            [&draw](const ShapeSource& candidate) { return candidate.index == draw.shape_index; });
        if (shape == shapes.value().end())
            return Result<std::vector<DynamicDrawBatch>>::failure(
                invalid("dynamic SBC draw references an absent shape"));
        auto segments = nitro::gx::decode_dynamic_display_list(shape->display_list);
        if (!segments)
            return Result<std::vector<DynamicDrawBatch>>::failure(segments.error());
        for (std::size_t segment_index = 0; segment_index < segments.value().size();
             ++segment_index) {
            auto& segment = segments.value()[segment_index];
            batches.push_back(DynamicDrawBatch{
                static_cast<std::uint32_t>(draw_index), static_cast<std::uint32_t>(segment_index),
                static_cast<std::uint8_t>(draw.shape_index), draw.node_index, draw.material_index,
                draw.material_reapplied, draw.billboard,
                draw.billboard ? std::optional{draw.matrix} : std::nullopt, draw.base_transform,
                segment.restore_slot, std::move(segment.straddle_sources),
                std::move(segment.geometry)});
        }
    }
    return Result<std::vector<DynamicDrawBatch>>::success(std::move(batches));
}

Result<std::vector<DynamicMaterial>>
compile_dynamic_materials(std::span<const std::byte> model_bytes) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<std::vector<DynamicMaterial>>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<std::vector<DynamicMaterial>>::failure(models.error());
    if (models.value().empty())
        return Result<std::vector<DynamicMaterial>>::failure(
            invalid("dynamic model has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<std::vector<DynamicMaterial>>::failure(header.error());
    auto materials = decode_model_materials(model, header.value().material_offset);
    if (!materials)
        return Result<std::vector<DynamicMaterial>>::failure(materials.error());

    const auto rgb = [](std::uint16_t value) {
        const auto channel = [](unsigned component) {
            return static_cast<std::uint8_t>((component * 255U + 15U) / 31U);
        };
        return std::array<std::uint8_t, 3>{channel(value & 31U), channel((value >> 5U) & 31U),
                                           channel((value >> 10U) & 31U)};
    };
    const auto read_u16 = [](std::span<const std::byte> source, std::size_t offset) {
        return static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset])) |
               static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset + 1U]) << 8U);
    };
    const auto read_u32 = [](std::span<const std::byte> source, std::size_t offset) {
        std::uint32_t value = 0;
        for (std::size_t index = 0; index < 4; ++index)
            value |=
                static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[offset + index]))
                << (index * 8U);
        return value;
    };
    std::vector<DynamicMaterial> result;
    result.reserve(materials.value().size());
    for (const MaterialRecord& source : materials.value()) {
        const std::uint32_t polygon = source.polygon_attribute_raw & source.polygon_attribute_mask;
        const std::uint32_t texture =
            source.texture_image_parameter_raw & source.texture_image_parameter_mask;
        const std::uint8_t polygon_mode = static_cast<std::uint8_t>((polygon >> 4U) & 3U);
        if (polygon_mode > 1U)
            return Result<std::vector<DynamicMaterial>>::failure(
                invalid("dynamic model uses an unsupported polygon mode"));
        const std::uint8_t alpha = static_cast<std::uint8_t>((polygon >> 16U) & 31U);
        const auto diffuse = rgb(static_cast<std::uint16_t>(source.diffuse_ambient_raw & 0x7fffU));
        const std::array<std::array<std::uint8_t, 3>, 4> colors{
            diffuse, rgb(static_cast<std::uint16_t>((source.diffuse_ambient_raw >> 16U) & 0x7fffU)),
            rgb(static_cast<std::uint16_t>(source.specular_emission_raw & 0x7fffU)),
            rgb(static_cast<std::uint16_t>((source.specular_emission_raw >> 16U) & 0x7fffU))};
        DynamicMaterial material{
            source.index,
            source.name,
            {diffuse[0], diffuse[1], diffuse[2],
             static_cast<std::uint8_t>((static_cast<unsigned>(alpha) * 255U + 15U) / 31U)},
            colors,
            {255U, 255U, 255U, 255U},
            alpha < 31U ? "blend" : "opaque",
            polygon_mode == 0U ? "modulation" : "decal",
            // doubleSided is cullMode ~= "back": only front-cull-only
            // materials discard the back face.
            ((polygon >> 7U) & 1U) == 0U || ((polygon >> 6U) & 1U) != 0U,
            alpha,
            header.value().info.texture_matrix_mode,
            source.original_width,
            source.original_height,
            {},
            {},
            {},
            {},
            source.texture_name,
            source.palette_name};
        // Wrap/flip bits describe texture sampling; a material with no
        // bound texture keeps the clamp/no-flip defaults regardless of
        // its stored parameter word (MaterialCompiler rule).
        material.wrap =
            source.texture_name
                ? std::array<std::string, 2>{((texture & (1U << 16U)) != 0U) ? "repeat" : "clamp",
                                             ((texture & (1U << 17U)) != 0U) ? "repeat" : "clamp"}
                : std::array<std::string, 2>{"clamp", "clamp"};
        material.flip = source.texture_name ? std::array<bool, 2>{(texture & (1U << 18U)) != 0U,
                                                                  (texture & (1U << 19U)) != 0U}
                                            : std::array<bool, 2>{false, false};
        if ((source.flags & 0x2000U) != 0U) {
            if (source.extra.size() < 64U)
                return Result<std::vector<DynamicMaterial>>::failure(
                    invalid("dynamic material texture matrix is truncated"));
            std::array<std::uint32_t, 16> matrix{};
            for (std::size_t index = 0; index < matrix.size(); ++index)
                matrix[index] = read_u32(source.extra, index * 4U);
            material.srt_matrix = matrix;
        } else {
            const bool scale_absent = (source.flags & 0x002U) != 0U;
            const bool rotation_absent = (source.flags & 0x004U) != 0U;
            const bool translation_absent = (source.flags & 0x008U) != 0U;
            if (!source.extra.empty() &&
                (!scale_absent || !rotation_absent || !translation_absent)) {
                DynamicMaterial::Srt srt{0.0,
                                         0.0,
                                         0.0,
                                         0.0,
                                         4096.0,
                                         4096.0,
                                         !rotation_absent,
                                         translation_absent,
                                         rotation_absent,
                                         scale_absent};
                std::size_t offset = 0;
                if (!scale_absent) {
                    if (source.extra.size() - offset < 8U)
                        return Result<std::vector<DynamicMaterial>>::failure(
                            invalid("dynamic material texture scale is truncated"));
                    srt.scale_s = read_u32(source.extra, offset);
                    srt.scale_t = read_u32(source.extra, offset + 4U);
                    offset += 8U;
                }
                if (!rotation_absent) {
                    if (source.extra.size() - offset < 4U)
                        return Result<std::vector<DynamicMaterial>>::failure(
                            invalid("dynamic material texture rotation is truncated"));
                    srt.rotation_sin = read_u16(source.extra, offset);
                    srt.rotation_cos = read_u16(source.extra, offset + 2U);
                    offset += 4U;
                }
                if (!translation_absent) {
                    if (source.extra.size() - offset < 8U)
                        return Result<std::vector<DynamicMaterial>>::failure(
                            invalid("dynamic material texture translation is truncated"));
                    srt.trans_s = read_u32(source.extra, offset);
                    srt.trans_t = read_u32(source.extra, offset + 4U);
                }
                material.srt = srt;
            }
        }
        result.push_back(std::move(material));
    }
    return Result<std::vector<DynamicMaterial>>::success(std::move(result));
}

Result<DynamicGeometryBank>
compile_dynamic_geometry_bank(std::span<const std::byte> model_bytes,
                              const nitro::g3d::TexturePack& texture_pack) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<DynamicGeometryBank>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<DynamicGeometryBank>::failure(models.error());
    if (models.value().empty())
        return Result<DynamicGeometryBank>::failure(invalid("dynamic model has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<DynamicGeometryBank>::failure(header.error());
    auto materials = decode_model_materials(model, header.value().material_offset);
    if (!materials)
        return Result<DynamicGeometryBank>::failure(materials.error());
    auto decoded_textures = decode_material_textures(materials.value(), texture_pack);
    if (!decoded_textures)
        return Result<DynamicGeometryBank>::failure(decoded_textures.error());
    auto dynamic_batches = compile_dynamic_draw_batches(model_bytes);
    if (!dynamic_batches)
        return Result<DynamicGeometryBank>::failure(dynamic_batches.error());

    constexpr std::array<float, 16> identity_matrix{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
    std::vector<ShapeReference> bank_shapes;
    std::vector<EvaluatedDraw> bank_draws;
    DynamicGeometryBank result{};
    result.draw_indices.reserve(dynamic_batches.value().size());
    bank_shapes.reserve(dynamic_batches.value().size());
    bank_draws.reserve(dynamic_batches.value().size());
    for (std::size_t index = 0; index < dynamic_batches.value().size(); ++index) {
        const DynamicDrawBatch& batch = dynamic_batches.value()[index];
        if (batch.material_index >= materials.value().size() ||
            materials.value()[batch.material_index].index != batch.material_index)
            return Result<DynamicGeometryBank>::failure(invalid("dynamic draw material is absent"));
        const std::uint32_t polygon =
            materials.value()[batch.material_index].polygon_attribute_raw &
            materials.value()[batch.material_index].polygon_attribute_mask;
        const bool front = ((polygon >> 6U) & 1U) != 0U;
        const bool back = ((polygon >> 7U) & 1U) != 0U;
        if (!front && !back) {
            result.draw_indices.push_back(std::nullopt);
            continue;
        }
        const std::uint32_t bank_shape_index = static_cast<std::uint32_t>(bank_shapes.size());
        bank_shapes.push_back(ShapeReference{bank_shape_index, {}, 0, {}, batch.geometry});
        const auto bank_draw_index = static_cast<std::uint32_t>(bank_draws.size());
        result.draw_indices.push_back(bank_draw_index);
        const auto& matrix = batch.billboard_matrix.value_or(identity_matrix);
        bank_draws.push_back(EvaluatedDraw{batch.node_index,
                                           batch.material_index,
                                           bank_shape_index,
                                           batch.material_reapplied,
                                           matrix,
                                           {},
                                           batch.billboard,
                                           batch.base_transform});
    }
    auto bytes = compile_static_model_bank(bank_shapes, bank_draws, materials.value(),
                                           decoded_textures.value());
    if (!bytes)
        return Result<DynamicGeometryBank>::failure(bytes.error());
    result.bytes = std::move(bytes).value();
    return Result<DynamicGeometryBank>::success(std::move(result));
}

Result<DynamicModelProjection> compile_dynamic_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, std::string_view geometry_directory,
    std::string_view texture_directory, std::string_view geometry_suffix,
    std::string_view texture_suffix, std::span<const LiteralValue> animations,
    bool drop_unbindable_clips) {
    using namespace nitro::g3d;
    if (key.empty() || geometry_directory.empty() || texture_directory.empty() ||
        geometry_suffix.empty() || texture_suffix.empty())
        return Result<DynamicModelProjection>::failure(
            invalid("dynamic model projection identity is invalid"));
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<DynamicModelProjection>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<DynamicModelProjection>::failure(models.error());
    if (models.value().empty())
        return Result<DynamicModelProjection>::failure(invalid("dynamic model has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<DynamicModelProjection>::failure(header.error());
    auto source_materials = decode_model_materials(model, header.value().material_offset);
    if (!source_materials)
        return Result<DynamicModelProjection>::failure(source_materials.error());
    auto dynamic_materials = compile_dynamic_materials(model_bytes);
    if (!dynamic_materials)
        return Result<DynamicModelProjection>::failure(dynamic_materials.error());
    auto decoded_textures = decode_material_textures(source_materials.value(), texture_pack);
    if (!decoded_textures)
        return Result<DynamicModelProjection>::failure(decoded_textures.error());
    auto geometry = compile_dynamic_geometry_bank(model_bytes, texture_pack);
    if (!geometry)
        return Result<DynamicModelProjection>::failure(geometry.error());
    auto transform_program = compile_transform_program(model_bytes);
    if (!transform_program)
        return Result<DynamicModelProjection>::failure(transform_program.error());
    const auto literal_field = [](const LiteralValue& value,
                                  std::string_view name) -> const LiteralValue* {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const LiteralEntry& entry : (*table)->entries) {
            const auto* field_name = std::get_if<std::string>(&entry.key.value);
            if (field_name != nullptr && *field_name == name)
                return &entry.value;
        }
        return nullptr;
    };
    const LiteralValue* nodes = literal_field(transform_program.value(), "nodes");
    if (nodes == nullptr)
        return Result<DynamicModelProjection>::failure(
            invalid("dynamic transform program has no nodes"));
    // Pattern variants resolve only against the model's embedded TEX0 pack
    // (oracle DynamicModelCompiler): collect per-material variant pairs from
    // pattern clips targeting model materials.
    std::optional<TexturePack> embedded_pack;
    std::map<std::string, std::map<std::string, std::pair<std::string, std::optional<std::string>>>>
        variant_sets;
    {
        const auto tex0 =
            std::find_if(file.value().sections.begin(), file.value().sections.end(),
                         [](const Section& section) { return section.magic == "TEX0"; });
        if (tex0 != file.value().sections.end()) {
            auto decoded_pack = decode_tex0(tex0->bytes);
            if (!decoded_pack)
                return Result<DynamicModelProjection>::failure(decoded_pack.error());
            embedded_pack = std::move(decoded_pack).value();
            const auto entries_of =
                [](const LiteralValue* value) -> const std::vector<LiteralEntry>* {
                if (value == nullptr)
                    return nullptr;
                const auto* table = std::get_if<LiteralValue::TableOwner>(&value->value);
                if (table == nullptr || !*table)
                    return nullptr;
                return &(*table)->entries;
            };
            const auto string_of = [](const LiteralValue* value) -> std::optional<std::string> {
                if (value == nullptr)
                    return std::nullopt;
                const auto* text = std::get_if<std::string>(&value->value);
                if (text == nullptr)
                    return std::nullopt;
                return *text;
            };
            const auto number_of = [](const LiteralValue* value) -> std::optional<double> {
                if (value == nullptr)
                    return std::nullopt;
                const auto* number = std::get_if<double>(&value->value);
                if (number == nullptr)
                    return std::nullopt;
                return *number;
            };
            std::set<std::string> material_names;
            for (const MaterialRecord& material : source_materials.value())
                material_names.insert(material.name);
            for (const LiteralValue& clip : animations) {
                const auto kind = string_of(literal_field(clip, "kind"));
                if (!kind || *kind != "pattern")
                    continue;
                const LiteralValue* compiled = literal_field(clip, "compiled");
                if (compiled == nullptr)
                    continue;
                std::vector<std::string> texture_names, palette_names;
                if (const auto* entries = entries_of(literal_field(*compiled, "textureNames"))) {
                    for (const LiteralEntry& entry : *entries) {
                        const auto* text = std::get_if<std::string>(&entry.value.value);
                        texture_names.push_back(text != nullptr ? *text : std::string{});
                    }
                }
                if (const auto* entries = entries_of(literal_field(*compiled, "paletteNames"))) {
                    for (const LiteralEntry& entry : *entries) {
                        const auto* text = std::get_if<std::string>(&entry.value.value);
                        palette_names.push_back(text != nullptr ? *text : std::string{});
                    }
                }
                const auto* targets = entries_of(literal_field(*compiled, "targets"));
                if (targets == nullptr)
                    continue;
                for (const LiteralEntry& target_entry : *targets) {
                    const auto target_name = string_of(literal_field(target_entry.value, "name"));
                    if (!target_name || material_names.count(*target_name) == 0U)
                        continue;
                    const auto* keys = entries_of(literal_field(target_entry.value, "keys"));
                    if (keys == nullptr)
                        continue;
                    for (const LiteralEntry& key_entry : *keys) {
                        const auto tex_index = number_of(literal_field(key_entry.value, "texIdx"));
                        const auto pltt_index =
                            number_of(literal_field(key_entry.value, "plttIdx"));
                        if (!tex_index || *tex_index < 0.0 ||
                            static_cast<std::size_t>(*tex_index) >= texture_names.size())
                            continue;
                        const std::string& tex_name =
                            texture_names[static_cast<std::size_t>(*tex_index)];
                        std::optional<std::string> pltt_name;
                        std::string variant_name = tex_name;
                        if (pltt_index && *pltt_index >= 0.0 && *pltt_index != 255.0 &&
                            static_cast<std::size_t>(*pltt_index) < palette_names.size()) {
                            pltt_name = palette_names[static_cast<std::size_t>(*pltt_index)];
                            variant_name += "+" + *pltt_name;
                        }
                        variant_sets[*target_name].emplace(variant_name,
                                                           std::pair{tex_name, pltt_name});
                    }
                }
            }
        }
    }
    const auto literal_array = [](std::vector<LiteralValue> values) {
        auto table = std::make_shared<LiteralValue::Table>();
        table->entries.reserve(values.size());
        for (std::size_t index = 0; index < values.size(); ++index)
            table->entries.push_back(
                {LiteralKey{static_cast<std::int64_t>(index + 1U)}, std::move(values[index])});
        return LiteralValue{LiteralValue::TableOwner(std::move(table))};
    };
    const auto literal_object = [](std::vector<std::pair<std::string, LiteralValue>> fields) {
        auto table = std::make_shared<LiteralValue::Table>();
        table->entries.reserve(fields.size());
        for (auto& [name, value] : fields)
            table->entries.push_back({LiteralKey{std::move(name)}, std::move(value)});
        return LiteralValue{LiteralValue::TableOwner(std::move(table))};
    };
    const auto n = [](std::uint32_t value) { return LiteralValue{static_cast<double>(value)}; };
    const auto b = [](bool value) { return LiteralValue{value}; };
    const auto s = [](std::string value) { return LiteralValue{std::move(value)}; };
    DynamicModelProjection result{};
    std::vector<LiteralValue> material_values;
    material_values.reserve(dynamic_materials.value().size());
    for (std::size_t index = 0; index < dynamic_materials.value().size(); ++index) {
        const DynamicMaterial& material = dynamic_materials.value()[index];
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", n(material.id)},
            {"name", s(material.name)},
            {"diffuse", literal_object({{"r", n(material.diffuse[0])},
                                        {"g", n(material.diffuse[1])},
                                        {"b", n(material.diffuse[2])},
                                        {"a", n(material.diffuse[3])}})},
            {"wrap", literal_object({{"x", s(material.wrap[0])}, {"y", s(material.wrap[1])}})},
            {"flip", literal_object({{"x", b(material.flip[0])}, {"y", b(material.flip[1])}})},
            {"baseColor", literal_object({{"r", n(material.base_color[0])},
                                          {"g", n(material.base_color[1])},
                                          {"b", n(material.base_color[2])},
                                          {"a", n(material.base_color[3])}})},
            {"colors",
             literal_object({{"diffuse", literal_object({{"r", n(material.colors[0][0])},
                                                         {"g", n(material.colors[0][1])},
                                                         {"b", n(material.colors[0][2])}})},
                             {"ambient", literal_object({{"r", n(material.colors[1][0])},
                                                         {"g", n(material.colors[1][1])},
                                                         {"b", n(material.colors[1][2])}})},
                             {"specular", literal_object({{"r", n(material.colors[2][0])},
                                                          {"g", n(material.colors[2][1])},
                                                          {"b", n(material.colors[2][2])}})},
                             {"emission", literal_object({{"r", n(material.colors[3][0])},
                                                          {"g", n(material.colors[3][1])},
                                                          {"b", n(material.colors[3][2])}})}})},
            {"alphaMode", s(material.alpha_mode)},
            {"polygonMode", s(material.polygon_mode)},
            {"doubleSided", b(material.double_sided)},
            {"polygonAlpha", n(material.polygon_alpha)},
            {"texMtxMode", n(material.texture_matrix_mode)},
            {"texWidth", LiteralValue{static_cast<double>(material.texture_width)}},
            {"texHeight", LiteralValue{static_cast<double>(material.texture_height)}}};
        if (material.srt) {
            const DynamicMaterial::Srt& srt = *material.srt;
            std::vector<std::pair<std::string, LiteralValue>> srt_fields{
                {"transS", LiteralValue{srt.trans_s}}, {"transT", LiteralValue{srt.trans_t}},
                {"scaleS", LiteralValue{srt.scale_s}}, {"scaleT", LiteralValue{srt.scale_t}},
                {"transOne", b(srt.trans_one)},        {"rotOne", b(srt.rot_one)},
                {"scaleOne", b(srt.scale_one)}};
            if (srt.has_rotation)
                srt_fields.emplace_back("rot",
                                        literal_object({{"sin", LiteralValue{srt.rotation_sin}},
                                                        {"cos", LiteralValue{srt.rotation_cos}}}));
            fields.emplace_back("srt", literal_object(std::move(srt_fields)));
        }
        if (material.srt_matrix) {
            std::vector<LiteralValue> matrix;
            matrix.reserve(material.srt_matrix->size());
            for (const std::uint32_t value : *material.srt_matrix)
                matrix.push_back(n(value));
            fields.emplace_back("srtMatrix", literal_array(std::move(matrix)));
        }
        if (material.texture_name && decoded_textures.value()[index]) {
            const TextureRecord* texture_record = nullptr;
            for (const TextureRecord& candidate : texture_pack.textures)
                if (candidate.name == *material.texture_name) {
                    texture_record = &candidate;
                    break;
                }
            if (texture_record == nullptr)
                return Result<DynamicModelProjection>::failure(
                    invalid("dynamic material texture record is absent"));
            const std::optional<std::string_view> palette_name =
                material.palette_name ? std::optional<std::string_view>{*material.palette_name}
                                      : std::nullopt;
            auto encoded = encode_texture_bank(*material.texture_name, palette_name,
                                               *decoded_textures.value()[index]);
            if (!encoded)
                return Result<DynamicModelProjection>::failure(encoded.error());
            const std::string texture_path =
                std::string(texture_directory) + encoded.value().key + std::string(texture_suffix);
            const auto [texture_it, inserted] =
                result.texture_banks.emplace(texture_path, encoded.value().bytes);
            if (!inserted && texture_it->second != encoded.value().bytes)
                return Result<DynamicModelProjection>::failure(
                    invalid("dynamic texture bank path collision"));
            fields.emplace_back("texture",
                                literal_object({{"file", s(texture_path)},
                                                {"textureName", s(*material.texture_name)}}));
            if (material.palette_name)
                fields.back().second = literal_object({{"file", s(texture_path)},
                                                       {"textureName", s(*material.texture_name)},
                                                       {"paletteName", s(*material.palette_name)}});
            fields.emplace_back("textureFormat", n(texture_record->format));
            const DecodedTexture& decoded = *decoded_textures.value()[index];
            fields.emplace_back("alphaUsage",
                                literal_object({{"hasZero", b(decoded.has_zero_alpha)},
                                                {"hasPartial", b(decoded.has_partial_alpha)},
                                                {"hasOpaque", b(decoded.has_opaque_alpha)}}));
        }
        if (embedded_pack && variant_sets.contains(material.name)) {
            std::vector<LiteralValue> variant_values;
            for (const auto& [variant_name, pair] : variant_sets.at(material.name)) {
                const std::string& tex_name = pair.first;
                const std::optional<std::string>& pltt_name = pair.second;
                std::vector<std::pair<std::string, LiteralValue>> variant_fields{
                    {"name", s(variant_name)}};
                const TextureRecord* record_ptr = nullptr;
                for (const TextureRecord& candidate : embedded_pack->textures)
                    if (candidate.name == tex_name) {
                        record_ptr = &candidate;
                        break;
                    }
                if (record_ptr != nullptr) {
                    const std::optional<std::string_view> palette_arg =
                        pltt_name ? std::optional<std::string_view>{*pltt_name} : std::nullopt;
                    auto decoded = decode_texture(*embedded_pack, tex_name, palette_arg);
                    if (decoded) {
                        auto encoded = encode_texture_bank(tex_name, palette_arg, decoded.value());
                        if (encoded) {
                            const std::string path = std::string(texture_directory) +
                                                     encoded.value().key +
                                                     std::string(texture_suffix);
                            const auto [bank_it, bank_inserted] =
                                result.texture_banks.emplace(path, encoded.value().bytes);
                            if (!bank_inserted && bank_it->second != encoded.value().bytes)
                                return Result<DynamicModelProjection>::failure(
                                    invalid("dynamic texture bank path collision"));
                            std::vector<std::pair<std::string, LiteralValue>> texture_fields{
                                {"file", s(path)}, {"textureName", s(tex_name)}};
                            if (pltt_name)
                                texture_fields.emplace_back("paletteName", s(*pltt_name));
                            variant_fields.emplace_back("texture",
                                                        literal_object(std::move(texture_fields)));
                            variant_fields.emplace_back("width", n(record_ptr->width));
                            variant_fields.emplace_back("height", n(record_ptr->height));
                            variant_fields.emplace_back("textureFormat", n(record_ptr->format));
                            variant_fields.emplace_back(
                                "alphaUsage",
                                literal_object(
                                    {{"hasZero", b(decoded.value().has_zero_alpha)},
                                     {"hasPartial", b(decoded.value().has_partial_alpha)},
                                     {"hasOpaque", b(decoded.value().has_opaque_alpha)}}));
                        }
                    }
                }
                variant_values.push_back(literal_object(std::move(variant_fields)));
            }
            fields.emplace_back("variants", literal_array(std::move(variant_values)));
        }
        material_values.push_back(literal_object(std::move(fields)));
    }
    const std::string geometry_sha1 = codec::sha1_hex(geometry.value().bytes);
    const std::string geometry_path =
        std::string(geometry_directory) + geometry_sha1 + std::string(geometry_suffix);
    result.geometry_banks.emplace(geometry_path, geometry.value().bytes);
    auto dynamic_batches = compile_dynamic_draw_batches(model_bytes);
    if (!dynamic_batches)
        return Result<DynamicModelProjection>::failure(dynamic_batches.error());
    std::vector<LiteralValue> batch_values;
    batch_values.reserve(dynamic_batches.value().size());
    const auto material_for = [&source_materials](std::uint32_t index) -> const MaterialRecord* {
        for (const MaterialRecord& material : source_materials.value())
            if (material.index == index)
                return &material;
        return nullptr;
    };
    for (std::size_t index = 0; index < dynamic_batches.value().size(); ++index) {
        const DynamicDrawBatch& batch = dynamic_batches.value()[index];
        if (index >= geometry.value().draw_indices.size())
            return Result<DynamicModelProjection>::failure(
                invalid("dynamic geometry mapping is incomplete"));
        if (!geometry.value().draw_indices[index])
            continue;
        const MaterialRecord* material = material_for(batch.material_index);
        if (material == nullptr)
            return Result<DynamicModelProjection>::failure(
                invalid("dynamic batch material is absent"));
        const std::uint32_t polygon =
            material->polygon_attribute_raw & material->polygon_attribute_mask;
        const bool front = ((polygon >> 7U) & 1U) != 0U;
        const bool back = ((polygon >> 6U) & 1U) != 0U;
        const std::uint32_t mode = (polygon >> 4U) & 3U;
        const std::string cull_mode = front && back ? "none"
                                      : front       ? "back"
                                      : back        ? "front"
                                                    : "all";
        const std::string polygon_mode = mode == 0U   ? "modulation"
                                         : mode == 1U ? "decal"
                                         : mode == 2U ? "toon"
                                                      : "shadow";
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", s("draw" + std::to_string(batch.draw_index) + ".seg" +
                     std::to_string(batch.segment_index))},
            {"drawIndex", n(batch.draw_index)},
            {"segmentIndex", n(batch.segment_index)},
            {"nodeIndex", n(batch.node_index)},
            {"materialIndex", n(batch.material_index)},
            {"transformMode", s(batch.billboard ? "billboard" : "static")},
            {"geometry", literal_object({{"file", s(geometry_path)},
                                         {"drawIndex", n(*geometry.value().draw_indices[index])}})},
            {"cullMode", s(cull_mode)},
            {"polygonMode", s(polygon_mode)},
            {"polygonId", n((polygon >> 24U) & 63U)},
            {"translucentDepthWrite", b(((polygon >> 11U) & 1U) != 0U)},
            {"depthEqual", b(((polygon >> 14U) & 1U) != 0U)},
            {"polygonAlpha", n((polygon >> 16U) & 31U)},
            {"lightMask", n(polygon & 15U)},
            {"fogEnabled", b(((polygon >> 15U) & 1U) != 0U)}};
        if (!batch.billboard) {
            if (batch.restore_slot)
                fields.emplace_back("positionSource",
                                    literal_object({{"slot", n(*batch.restore_slot)}}));
            else
                fields.emplace_back("positionSource", s("draw"));
        }
        if (!batch.straddle_sources.empty()) {
            std::vector<LiteralValue> sources;
            sources.reserve(batch.straddle_sources.size());
            for (const auto source : batch.straddle_sources)
                sources.push_back(source ? literal_object({{"slot", n(*source)}}) : s("draw"));
            fields.emplace_back("straddle",
                                literal_object({{"sources", literal_array(std::move(sources))}}));
        }
        batch_values.push_back(literal_object(std::move(fields)));
    }
    // Omit clips that bind zero elements of this model (oracle
    // DynamicModelCompiler.bindableClips): a material clip needs a
    // track target naming a model material, a joint clip a track
    // target naming a valid node index. Roled clips (semantic names
    // or a time band) and pattern clips are never dropped here: a
    // zero-binding roled clip is a malformed association that must
    // fail loudly at play.
    std::vector<LiteralValue> animation_values;
    if (!drop_unbindable_clips) {
        animation_values.assign(animations.begin(), animations.end());
    } else {
        std::set<std::string> model_material_names;
        for (const auto& material : source_materials.value())
            model_material_names.insert(material.name);
        std::size_t node_count = 0;
        if (const auto* table = std::get_if<LiteralValue::TableOwner>(&nodes->value);
            table != nullptr && *table)
            node_count = (*table)->entries.size();
        const auto field_of = [](const LiteralValue& value,
                                 std::string_view name) -> const LiteralValue* {
            const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
            if (table == nullptr || !*table)
                return nullptr;
            for (const LiteralEntry& entry : (*table)->entries) {
                const auto* field_name = std::get_if<std::string>(&entry.key.value);
                if (field_name != nullptr && *field_name == name)
                    return &entry.value;
            }
            return nullptr;
        };
        const auto entries_of = [](const LiteralValue* value) -> const std::vector<LiteralEntry>* {
            if (value == nullptr)
                return nullptr;
            const auto* table = std::get_if<LiteralValue::TableOwner>(&value->value);
            if (table == nullptr || !*table)
                return nullptr;
            return &(*table)->entries;
        };
        const auto string_of = [](const LiteralValue* value) -> std::optional<std::string> {
            if (value == nullptr)
                return std::nullopt;
            const auto* text = std::get_if<std::string>(&value->value);
            if (text == nullptr)
                return std::nullopt;
            return *text;
        };
        for (const LiteralValue& clip : animations) {
            const auto* semantic_names = field_of(clip, "semanticNames");
            const bool roled =
                (semantic_names != nullptr && entries_of(semantic_names) != nullptr &&
                 !entries_of(semantic_names)->empty()) ||
                field_of(clip, "timeBand") != nullptr;
            const auto kind = string_of(field_of(clip, "kind"));
            const auto category = string_of(field_of(clip, "category"));
            bool bindable = true;
            if (!roled && kind != "pattern" && category == "material") {
                bindable = false;
                if (const auto* tracks = entries_of(field_of(clip, "tracks"))) {
                    for (const LiteralEntry& track : *tracks) {
                        const auto target = string_of(field_of(track.value, "target"));
                        if (target && model_material_names.contains(*target)) {
                            bindable = true;
                            break;
                        }
                    }
                }
            } else if (!roled && kind != "pattern" && category == "joint") {
                bindable = false;
                if (const auto* tracks = entries_of(field_of(clip, "tracks"))) {
                    for (const LiteralEntry& track : *tracks) {
                        const auto* target_value = field_of(track.value, "target");
                        const auto* number =
                            target_value ? std::get_if<double>(&target_value->value) : nullptr;
                        if (number != nullptr) {
                            const double target = *number;
                            if (target >= 0 && target == std::floor(target) &&
                                target < static_cast<double>(node_count)) {
                                bindable = true;
                                break;
                            }
                        }
                    }
                }
            }
            if (bindable)
                animation_values.push_back(clip);
        }
    }
    result.descriptor = literal_object(
        {{"schema", s("g4-model-v7")},
         {"key", s(std::string(key))},
         {"memberId", n(member_id)},
         {"kind", s("nitro-dynamic")},
         {"dynamic", literal_object({{"nodes", *nodes},
                                     {"transformProgram", transform_program.value()},
                                     {"batches", literal_array(std::move(batch_values))}})},
         {"materials", literal_array(std::move(material_values))},
         {"animations", literal_array(std::move(animation_values))}});
    return Result<DynamicModelProjection>::success(std::move(result));
}

Result<StaticModelProjection> compile_static_model_projection(
    std::span<const std::byte> model_bytes, const nitro::g3d::TexturePack& texture_pack,
    std::string_view model_bank_directory, std::string_view model_bank_suffix,
    std::string_view texture_bank_directory, std::string_view texture_bank_suffix,
    bool terrain_boundary_repair) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<StaticModelProjection>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<StaticModelProjection>::failure(models.error());
    if (models.value().empty())
        return Result<StaticModelProjection>::failure(
            invalid("field-cell NSBMD has no MDL0 model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<StaticModelProjection>::failure(header.error());
    if (header.value().info.texture_matrix_mode != 0)
        return Result<StaticModelProjection>::failure(
            invalid("field-cell texture matrix mode is unsupported"));
    auto nodes = decode_model_nodes(model, header.value().info.scaling_rule);
    if (!nodes)
        return Result<StaticModelProjection>::failure(nodes.error());
    auto shapes = decode_model_shapes(model, header.value().shape_offset);
    if (!shapes)
        return Result<StaticModelProjection>::failure(shapes.error());
    auto materials = decode_model_materials(model, header.value().material_offset);
    if (!materials)
        return Result<StaticModelProjection>::failure(materials.error());
    auto sbc = decode_model_sbc(model, header.value().sbc_offset, header.value().material_offset);
    if (!sbc)
        return Result<StaticModelProjection>::failure(sbc.error());
    auto evaluated = evaluate_static_draws(header.value().info, sbc.value(), nodes.value());
    if (!evaluated)
        return Result<StaticModelProjection>::failure(evaluated.error());
    auto decoded_textures = decode_material_textures(materials.value(), texture_pack);
    if (!decoded_textures)
        return Result<StaticModelProjection>::failure(decoded_textures.error());

    const auto bit = [](std::uint32_t word, unsigned index) { return ((word >> index) & 1U) != 0; };
    const auto field = [](std::uint32_t word, unsigned shift, unsigned width) {
        return (word >> shift) & ((1U << width) - 1U);
    };
    const auto wrap_mode = [&bit](std::uint32_t parameter, unsigned repeat_bit, unsigned flip_bit) {
        if (!bit(parameter, repeat_bit))
            return std::string("clamp");
        (void)flip_bit;
        return std::string("repeat");
    };
    const auto cull_mode = [&bit](std::uint32_t attr) {
        const bool back = bit(attr, 6);
        const bool front = bit(attr, 7);
        if (front && back)
            return std::string("none");
        if (front)
            return std::string("back");
        if (back)
            return std::string("front");
        return std::string("all");
    };
    const auto polygon_mode = [&field](std::uint32_t attr) {
        switch (field(attr, 4, 2)) {
        case 0:
            return std::string("modulation");
        case 1:
            return std::string("decal");
        case 2:
            return std::string("toon");
        default:
            return std::string("shadow");
        }
    };
    std::vector<EvaluatedDraw> bank_draws;
    bank_draws.reserve(evaluated.value().size());
    for (const EvaluatedDraw& draw : evaluated.value()) {
        const auto material = std::find_if(materials.value().begin(), materials.value().end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        if (material == materials.value().end())
            return Result<StaticModelProjection>::failure(
                invalid("field-cell draw material is absent"));
        if (cull_mode(material->polygon_attribute_raw & material->polygon_attribute_mask) != "all")
            bank_draws.push_back(draw);
    }
    auto bank = compile_static_model_bank(shapes.value(), bank_draws, materials.value(),
                                          decoded_textures.value(), terrain_boundary_repair);
    if (!bank)
        return Result<StaticModelProjection>::failure(bank.error());
    const std::string bank_key = codec::sha1_hex(bank.value());
    const std::string bank_path =
        std::string(model_bank_directory) + bank_key + std::string(model_bank_suffix);
    StaticModelProjection projection{};
    projection.model_banks.emplace(bank_path, std::move(bank).value());
    projection.position_scale = header.value().info.position_scale;
    projection.model_extent_tiles_x = (header.value().info.box[3] - header.value().info.box[0]) *
                                      projection.position_scale / 16.0;
    projection.model_extent_tiles_z = (header.value().info.box[5] - header.value().info.box[2]) *
                                      projection.position_scale / 16.0;

    for (std::size_t index = 0; index < materials.value().size(); ++index) {
        const MaterialRecord& source_material = materials.value()[index];
        FieldCellMaterial material{};
        material.id = source_material.index;
        material.name = source_material.name;
        material.wrap =
            source_material.texture_name
                ? FieldCellWrap{wrap_mode(source_material.texture_image_parameter_raw, 16, 18),
                                wrap_mode(source_material.texture_image_parameter_raw, 17, 19)}
                : FieldCellWrap{"clamp", "clamp"};
        material.flip = source_material.texture_name
                            ? FieldCellFlip{bit(source_material.texture_image_parameter_raw, 18),
                                            bit(source_material.texture_image_parameter_raw, 19)}
                            : FieldCellFlip{false, false};
        material.diffuse = {255, 255, 255, 255};
        {
            const auto channel = [](unsigned component) {
                return static_cast<std::uint8_t>((component * 255U + 15U) / 31U);
            };
            const auto rgb5 = [&channel](std::uint32_t value) {
                return std::array<std::uint8_t, 3>{channel(value & 31U),
                                                   channel((value >> 5U) & 31U),
                                                   channel((value >> 10U) & 31U)};
            };
            material.colors = std::array<std::array<std::uint8_t, 3>, 4>{
                rgb5(source_material.diffuse_ambient_raw & 0x7fffU),
                rgb5((source_material.diffuse_ambient_raw >> 16U) & 0x7fffU),
                rgb5(source_material.specular_emission_raw & 0x7fffU),
                rgb5((source_material.specular_emission_raw >> 16U) & 0x7fffU)};
        }
        material.tex_width = source_material.original_width;
        material.tex_height = source_material.original_height;
        material.tex_mtx_mode = header.value().info.texture_matrix_mode;
        // Static material SRT: the same authored texture-matrix inputs the
        // dynamic material decoder reads (scale/rotation/translation
        // presence flags over the material extra block). The explicit
        // matrix form has no static srt record and stays absent.
        if ((source_material.flags & 0x2000U) == 0U) {
            const bool scale_absent = (source_material.flags & 0x002U) != 0U;
            const bool rotation_absent = (source_material.flags & 0x004U) != 0U;
            const bool translation_absent = (source_material.flags & 0x008U) != 0U;
            if (!source_material.extra.empty() &&
                (!scale_absent || !rotation_absent || !translation_absent)) {
                const auto read_u16 = [](std::span<const std::byte> source, std::size_t offset) {
                    return static_cast<std::uint16_t>(
                               std::to_integer<std::uint8_t>(source[offset])) |
                           static_cast<std::uint16_t>(
                               std::to_integer<std::uint8_t>(source[offset + 1U]) << 8U);
                };
                const auto read_u32 = [](std::span<const std::byte> source, std::size_t offset) {
                    std::uint32_t value = 0;
                    for (std::size_t i = 0; i < 4; ++i)
                        value |= static_cast<std::uint32_t>(
                                     std::to_integer<std::uint8_t>(source[offset + i]))
                                 << (i * 8U);
                    return value;
                };
                FieldCellSrt srt{0,
                                 0,
                                 4096,
                                 4096,
                                 std::nullopt,
                                 scale_absent,
                                 translation_absent,
                                 rotation_absent};
                std::size_t offset = 0;
                if (!scale_absent) {
                    if (source_material.extra.size() - offset < 8U)
                        return Result<StaticModelProjection>::failure(
                            invalid("static material texture scale is truncated"));
                    srt.scale_s =
                        static_cast<std::int32_t>(read_u32(source_material.extra, offset));
                    srt.scale_t =
                        static_cast<std::int32_t>(read_u32(source_material.extra, offset + 4U));
                    offset += 8U;
                }
                if (!rotation_absent) {
                    if (source_material.extra.size() - offset < 4U)
                        return Result<StaticModelProjection>::failure(
                            invalid("static material texture rotation is truncated"));
                    srt.rot = FieldCellSrtRotation{
                        static_cast<std::int32_t>(read_u16(source_material.extra, offset)),
                        static_cast<std::int32_t>(read_u16(source_material.extra, offset + 2U))};
                    offset += 4U;
                }
                if (!translation_absent) {
                    if (source_material.extra.size() - offset < 8U)
                        return Result<StaticModelProjection>::failure(
                            invalid("static material texture translation is truncated"));
                    srt.trans_s =
                        static_cast<std::int32_t>(read_u32(source_material.extra, offset));
                    srt.trans_t =
                        static_cast<std::int32_t>(read_u32(source_material.extra, offset + 4U));
                }
                material.srt = srt;
            }
        }
        if (source_material.texture_name && decoded_textures.value()[index]) {
            const DecodedTexture& texture = *decoded_textures.value()[index];
            const auto record =
                std::find_if(texture_pack.textures.begin(), texture_pack.textures.end(),
                             [&source_material](const TextureRecord& candidate) {
                                 return candidate.name == *source_material.texture_name;
                             });
            if (record == texture_pack.textures.end())
                return Result<StaticModelProjection>::failure(
                    invalid("field-cell texture record is absent"));
            const std::optional<std::string_view> palette_name =
                source_material.palette_name
                    ? std::optional<std::string_view>(*source_material.palette_name)
                    : std::nullopt;
            auto encoded =
                encode_texture_bank(*source_material.texture_name, palette_name, texture);
            if (!encoded)
                return Result<StaticModelProjection>::failure(encoded.error());
            const std::string texture_path = std::string(texture_bank_directory) +
                                             encoded.value().key + std::string(texture_bank_suffix);
            projection.texture_banks.try_emplace(texture_path, std::move(encoded.value().bytes));
            material.texture = FieldCellTextureReference{
                texture_path, *source_material.texture_name, source_material.palette_name};
            material.texture_format = record->format;
            material.alpha_usage = FieldCellAlphaUsage{
                texture.has_zero_alpha, texture.has_partial_alpha, texture.has_opaque_alpha};
            material.tex_width = texture.width;
            material.tex_height = texture.height;
        }
        projection.materials.push_back(std::move(material));
    }
    for (std::size_t draw_index = 0; draw_index < bank_draws.size(); ++draw_index) {
        const EvaluatedDraw& draw = bank_draws[draw_index];
        const auto material = std::find_if(materials.value().begin(), materials.value().end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        assert(material != materials.value().end());
        const std::uint32_t attr =
            material->polygon_attribute_raw & material->polygon_attribute_mask;
        const std::uint32_t mode = field(attr, 4, 2);
        if (mode > 1)
            return Result<StaticModelProjection>::failure(
                invalid("field-cell polygon mode is unsupported"));
        const std::uint32_t alpha = field(attr, 16, 5);
        std::string alpha_class = alpha == 0 ? "wireframe" : alpha < 31 ? "translucent" : "opaque";
        const auto compiled_material =
            std::find_if(projection.materials.begin(), projection.materials.end(),
                         [&draw](const FieldCellMaterial& candidate) {
                             return candidate.id == draw.material_index;
                         });
        if (alpha == 31 && mode == 0 && compiled_material != projection.materials.end() &&
            compiled_material->alpha_usage) {
            const auto usage = *compiled_material->alpha_usage;
            if (usage.has_partial)
                alpha_class = usage.has_opaque ? "mixed" : "translucent";
            else if (usage.has_zero)
                alpha_class = "cutout";
        }
        std::optional<std::vector<double>> base_transform;
        if (draw.base_transform) {
            base_transform.emplace(draw.base_transform->begin(), draw.base_transform->end());
        }
        projection.batches.push_back(FieldCellBatch{
            FieldCellGeometryReference{bank_path, static_cast<std::uint32_t>(draw_index)},
            draw.material_index, draw.node_index,
            draw.billboard ? std::optional<std::string>{"billboard"} : std::nullopt,
            std::move(base_transform), std::move(alpha_class), cull_mode(attr), polygon_mode(attr),
            static_cast<std::uint8_t>(field(attr, 24, 6)), bit(attr, 11), bit(attr, 14),
            static_cast<std::uint8_t>(alpha), static_cast<std::uint8_t>(field(attr, 0, 4)),
            bit(attr, 15), bit(attr, 12), bit(attr, 13)});
    }
    return Result<StaticModelProjection>::success(std::move(projection));
}

LiteralValue static_model_batch(const FieldCellBatch& batch) {
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"geometry", record({{"file", string_value(batch.geometry.file)},
                             {"drawIndex", number_value(batch.geometry.draw_index)}})},
        {"material", number_value(batch.material)},
        {"node", number_value(batch.node)},
        {"alphaClass", string_value(batch.alpha_class)},
        {"cullMode", string_value(batch.cull_mode)},
        {"polygonMode", string_value(batch.polygon_mode)},
        {"polygonId", number_value(batch.polygon_id)},
        {"translucentDepthWrite", boolean_value(batch.translucent_depth_write)},
        {"depthEqual", boolean_value(batch.depth_equal)},
        {"polygonAlpha", number_value(batch.polygon_alpha)},
        {"lightMask", number_value(batch.light_mask)},
        {"fogEnabled", boolean_value(batch.fog_enabled)},
        {"farClipEnabled", boolean_value(batch.far_clip_enabled)},
        {"oneDotEnabled", boolean_value(batch.one_dot_enabled)}};
    if (batch.transform_mode)
        fields.emplace_back("transformMode", string_value(*batch.transform_mode));
    if (batch.base_transform) {
        std::vector<LiteralValue> values;
        values.reserve(batch.base_transform->size());
        for (double value : *batch.base_transform)
            values.push_back(LiteralValue{value});
        fields.emplace_back("baseTransform", array(std::move(values)));
    }
    return record(std::move(fields));
}

LiteralValue static_model_material(const FieldCellMaterial& material, bool terrain) {
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"id", number_value(material.id)},
        {"name", string_value(material.name)},
        {"wrap",
         record({{"x", string_value(material.wrap.x)}, {"y", string_value(material.wrap.y)}})},
        {"flip",
         record({{"x", boolean_value(material.flip.x)}, {"y", boolean_value(material.flip.y)}})},
        {"diffuse", record({{"r", number_value(material.diffuse.r)},
                            {"g", number_value(material.diffuse.g)},
                            {"b", number_value(material.diffuse.b)},
                            {"a", number_value(material.diffuse.a)}})}};
    if (material.colors) {
        const auto color_object = [](const std::array<std::uint8_t, 3>& color) {
            return record({{"r", number_value(color[0])},
                           {"g", number_value(color[1])},
                           {"b", number_value(color[2])}});
        };
        fields.emplace_back("colors", record({{"diffuse", color_object((*material.colors)[0])},
                                              {"ambient", color_object((*material.colors)[1])},
                                              {"specular", color_object((*material.colors)[2])},
                                              {"emission", color_object((*material.colors)[3])}}));
    }
    // Terrain scene materials carry the texture-matrix fields; building and
    // field-effect static materials never gain them (oracle sceneMaterials).
    if (terrain) {
        fields.emplace_back("texWidth", number_value(material.tex_width));
        fields.emplace_back("texHeight", number_value(material.tex_height));
        fields.emplace_back("texMtxMode", number_value(material.tex_mtx_mode));
    }
    if (material.texture) {
        if (const auto* path = std::get_if<std::string>(&*material.texture)) {
            fields.emplace_back("texture", string_value(*path));
        } else {
            const auto& texture = std::get<FieldCellTextureReference>(*material.texture);
            std::vector<std::pair<std::string, LiteralValue>> texture_fields{
                {"file", string_value(texture.file)},
                {"textureName", string_value(texture.texture_name)}};
            if (texture.palette_name)
                texture_fields.emplace_back("paletteName", string_value(*texture.palette_name));
            fields.emplace_back("texture", record(std::move(texture_fields)));
        }
    }
    if (material.texture_format)
        fields.emplace_back("textureFormat", number_value(*material.texture_format));
    if (material.alpha_usage) {
        fields.emplace_back(
            "alphaUsage", record({{"hasZero", boolean_value(material.alpha_usage->has_zero)},
                                  {"hasPartial", boolean_value(material.alpha_usage->has_partial)},
                                  {"hasOpaque", boolean_value(material.alpha_usage->has_opaque)}}));
    }
    if (material.srt) {
        const FieldCellSrt& srt = *material.srt;
        std::vector<std::pair<std::string, LiteralValue>> srt_fields{
            {"transS", number_value(static_cast<std::uint32_t>(srt.trans_s))},
            {"transT", number_value(static_cast<std::uint32_t>(srt.trans_t))},
            {"scaleS", number_value(static_cast<std::uint32_t>(srt.scale_s))},
            {"scaleT", number_value(static_cast<std::uint32_t>(srt.scale_t))},
            {"transOne", boolean_value(srt.trans_one)},
            {"rotOne", boolean_value(srt.rot_one)},
            {"scaleOne", boolean_value(srt.scale_one)}};
        if (srt.rot)
            srt_fields.emplace_back(
                "rot", record({{"sin", number_value(static_cast<std::uint32_t>(srt.rot->sin))},
                               {"cos", number_value(static_cast<std::uint32_t>(srt.rot->cos))}}));
        fields.emplace_back("srt", record(std::move(srt_fields)));
    }
    if (material.texture_swap) {
        std::vector<LiteralValue> steps;
        steps.reserve(material.texture_swap->steps.size());
        for (const FieldCellTextureSwapStep& step : material.texture_swap->steps) {
            LiteralValue texture;
            if (const auto* path = std::get_if<std::string>(&step.texture)) {
                texture = string_value(*path);
            } else {
                const auto& reference = std::get<FieldCellTextureReference>(step.texture);
                std::vector<std::pair<std::string, LiteralValue>> texture_fields{
                    {"file", string_value(reference.file)},
                    {"textureName", string_value(reference.texture_name)}};
                if (reference.palette_name)
                    texture_fields.emplace_back("paletteName",
                                                string_value(*reference.palette_name));
                texture = record(std::move(texture_fields));
            }
            steps.push_back(record({{"texture", std::move(texture)},
                                    {"durationTicks", number_value(step.duration_ticks)}}));
        }
        fields.emplace_back("textureSwap",
                            record({{"name", string_value(material.texture_swap->name)},
                                    {"steps", array(std::move(steps))}}));
    }
    return record(std::move(fields));
}

LiteralValue static_model_descriptor(std::string_view key, const StaticModelProjection& projection,
                                     bool terrain) {
    std::vector<LiteralValue> batches;
    batches.reserve(projection.batches.size());
    for (const FieldCellBatch& batch : projection.batches)
        batches.push_back(static_model_batch(batch));
    std::vector<LiteralValue> materials;
    materials.reserve(projection.materials.size());
    for (const FieldCellMaterial& material : projection.materials)
        materials.push_back(static_model_material(material, terrain));
    return record({{"schema", string_value("g4-model-v7")},
                   {"key", string_value(std::string(key))},
                   {"kind", string_value("static")},
                   {"batches", array(std::move(batches))},
                   {"materials", array(std::move(materials))}});
}

Result<std::string> building_model_key(std::string_view area_type, std::uint32_t member_id,
                                       const LiteralValue& descriptor) {
    if ((area_type != "indoor" && area_type != "outdoor") || member_id > 65535U)
        return Result<std::string>::failure(invalid("building model identity is invalid"));
    const auto* table = std::get_if<LiteralValue::TableOwner>(&descriptor.value);
    if (table == nullptr || !*table)
        return Result<std::string>::failure(invalid("building model descriptor is malformed"));
    auto identity = std::make_shared<LiteralValue::Table>();
    identity->entries.reserve((*table)->entries.size());
    for (const LiteralEntry& entry : (*table)->entries) {
        const auto* field_name = std::get_if<std::string>(&entry.key.value);
        if (field_name != nullptr && *field_name == "key")
            continue;
        identity->entries.push_back(entry);
    }
    auto encoded =
        codec::encode_lua_data(LiteralValue{LiteralValue::TableOwner(std::move(identity))});
    if (!encoded)
        return Result<std::string>::failure(encoded.error());
    const auto bytes = std::as_bytes(std::span(encoded.value().data(), encoded.value().size()));
    return Result<std::string>::success(std::string(area_type) + ":" + std::to_string(member_id) +
                                        ":" + codec::sha1_hex(bytes).substr(0, 12));
}

LiteralValue compile_pattern_clip(const nitro::g3d::PatternAnimation& animation,
                                  std::string_view id, const AnimationClipSource& source,
                                  std::span<const std::string> semantic_names) {
    std::vector<LiteralValue> tracks;
    std::vector<LiteralValue> targets;
    tracks.reserve(animation.targets.size());
    targets.reserve(animation.targets.size());
    for (const nitro::g3d::PatternTarget& target : animation.targets) {
        tracks.push_back(record(
            {{"target", string_value(target.name)}, {"targetIndex", number_value(target.index)}}));
        std::vector<LiteralValue> keys;
        keys.reserve(target.keys.size());
        for (const nitro::g3d::PatternKey& key : target.keys)
            keys.push_back(record({{"frame", number_value(key.frame)},
                                   {"texIdx", number_value(key.texture_index)},
                                   {"plttIdx", number_value(key.palette_index)}}));
        targets.push_back(record({{"index", number_value(target.index)},
                                  {"name", string_value(target.name)},
                                  {"rate", signed_number_value(target.rate)},
                                  {"keys", array(std::move(keys))}}));
    }
    std::vector<LiteralValue> texture_names;
    texture_names.reserve(animation.texture_names.size());
    for (const std::string& name : animation.texture_names)
        texture_names.push_back(string_value(name));
    std::vector<LiteralValue> palette_names;
    palette_names.reserve(animation.palette_names.size());
    for (const std::string& name : animation.palette_names)
        palette_names.push_back(string_value(name));
    return record({{"id", string_value(std::string(id))},
                   {"name", string_value(animation.name)},
                   {"category", string_value("material")},
                   {"kind", string_value("pattern")},
                   {"frameCount", number_value(animation.frame_count)},
                   {"tracks", array(std::move(tracks))},
                   {"semanticNames", names_array(semantic_names)},
                   {"source", record({{"type", string_value(source.type)},
                                      {"format", string_value(source.format)},
                                      {"archive", string_value(source.archive)},
                                      {"memberId", number_value(source.member_id)},
                                      {"sha1", string_value(source.sha1)}})},
                   {"compiled", record({{"textureNames", array(std::move(texture_names))},
                                        {"paletteNames", array(std::move(palette_names))},
                                        {"targets", array(std::move(targets))}})}});
}

Result<DynamicModelProjection> compile_pattern_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, const nitro::g3d::PatternAnimation& animation,
    std::string_view clip_id, const AnimationClipSource& clip_source,
    std::string_view geometry_directory, std::string_view texture_directory,
    std::string_view geometry_suffix, std::string_view texture_suffix) {
    const LiteralValue clip = compile_pattern_clip(animation, clip_id, clip_source);
    const std::array<LiteralValue, 1> clips{clip};
    return compile_dynamic_model_projection(model_bytes, key, member_id, texture_pack,
                                            geometry_directory, texture_directory, geometry_suffix,
                                            texture_suffix, clips);
}

Result<LiteralValue> compile_srt_clip(const nitro::g3d::SrtAnimation& animation,
                                      std::string_view id, const AnimationClipSource& source,
                                      std::span<const std::string> semantic_names) {
    const auto channel_value =
        [&animation](const nitro::g3d::SrtChannel& channel) -> Result<LiteralValue> {
        if (const auto* constant = std::get_if<std::uint32_t>(&channel))
            return Result<LiteralValue>::success(
                record({{"source", string_value("constant")}, {"value", number_value(*constant)}}));
        const auto& curve = std::get<nitro::g3d::SrtCurve>(channel);
        if (curve.limit != animation.frame_count)
            return Result<LiteralValue>::failure(
                invalid("NSBTA curve limit differs from frame count"));
        std::vector<LiteralValue> keys;
        keys.reserve(curve.keys.size());
        for (std::int64_t key : curve.keys)
            keys.push_back(LiteralValue{static_cast<double>(key)});
        return Result<LiteralValue>::success(record({{"source", string_value("curve")},
                                                     {"rate", number_value(curve.rate)},
                                                     {"limit", number_value(curve.limit)},
                                                     {"storage", string_value(curve.storage)},
                                                     {"keys", array(std::move(keys))}}));
    };

    std::vector<LiteralValue> tracks;
    std::vector<LiteralValue> targets;
    tracks.reserve(animation.targets.size());
    targets.reserve(animation.targets.size());
    for (const nitro::g3d::SrtTarget& target : animation.targets) {
        tracks.push_back(record(
            {{"target", string_value(target.name)}, {"targetIndex", number_value(target.index)}}));
        const std::array<const nitro::g3d::SrtChannel*, 5> channels{
            &target.trans_s, &target.trans_t, &target.rot, &target.scale_s, &target.scale_t};
        constexpr std::array<std::string_view, 5> names{"transS", "transT", "rot", "scaleS",
                                                        "scaleT"};
        std::vector<std::pair<std::string, LiteralValue>> channel_fields;
        channel_fields.reserve(channels.size());
        for (std::size_t index = 0; index < channels.size(); ++index) {
            auto projected = channel_value(*channels[index]);
            if (!projected)
                return Result<LiteralValue>::failure(projected.error());
            channel_fields.emplace_back(names[index], std::move(projected).value());
        }
        targets.push_back(record({{"index", number_value(target.index)},
                                  {"name", string_value(target.name)},
                                  {"channels", record(std::move(channel_fields))}}));
    }
    return Result<LiteralValue>::success(
        record({{"id", string_value(std::string(id))},
                {"name", string_value(animation.name)},
                {"category", string_value("material")},
                {"kind", string_value("texsrt")},
                {"frameCount", number_value(animation.frame_count)},
                {"tracks", array(std::move(tracks))},
                {"semanticNames", names_array(semantic_names)},
                {"source", record({{"type", string_value(source.type)},
                                   {"format", string_value(source.format)},
                                   {"archive", string_value(source.archive)},
                                   {"memberId", number_value(source.member_id)},
                                   {"sha1", string_value(source.sha1)}})},
                {"compiled", record({{"targets", array(std::move(targets))}})}}));
}

Result<LiteralValue> compile_joint_clip(const nitro::g3d::JointAnimation& animation,
                                        std::string_view id, const AnimationClipSource& source,
                                        std::span<const std::string> semantic_names) {
    using nitro::g3d::JointChannel;
    using nitro::g3d::JointChannelSource;
    const auto channel_value = [&animation](const JointChannel& channel, bool scale,
                                            bool rotation) -> Result<LiteralValue> {
        switch (channel.source) {
        case JointChannelSource::model:
            return Result<LiteralValue>::success(record({{"source", string_value("model")}}));
        case JointChannelSource::identity:
            return Result<LiteralValue>::success(record({{"source", string_value("identity")}}));
        case JointChannelSource::constant: {
            std::vector<std::pair<std::string, LiteralValue>> fields{
                {"source", string_value("constant")}, {"value", number_value(channel.value)}};
            if (scale)
                fields.emplace_back("inverse", number_value(channel.inverse));
            return Result<LiteralValue>::success(record(std::move(fields)));
        }
        case JointChannelSource::curve: {
            if (!channel.curve || channel.curve->limit != animation.frame_count)
                return Result<LiteralValue>::failure(
                    invalid("NSBCA curve limit differs from frame count"));
            std::vector<LiteralValue> keys;
            keys.reserve(channel.curve->keys.size());
            for (const std::vector<std::int64_t>& key : channel.curve->keys) {
                if (key.size() == 1) {
                    keys.push_back(LiteralValue{static_cast<double>(key.front())});
                    continue;
                }
                std::vector<LiteralValue> pair;
                pair.reserve(key.size());
                for (std::int64_t value : key)
                    pair.push_back(LiteralValue{static_cast<double>(value)});
                keys.push_back(array(std::move(pair)));
            }
            return Result<LiteralValue>::success(
                record({{"source", string_value("curve")},
                        {"rate", number_value(channel.curve->rate)},
                        {"limit", number_value(channel.curve->limit)},
                        {"storage", string_value(rotation ? "fx16" : channel.curve->storage)},
                        {"keys", array(std::move(keys))}}));
        }
        }
        return Result<LiteralValue>::failure(invalid("NSBCA channel source is unknown"));
    };
    std::vector<LiteralValue> tracks;
    std::vector<LiteralValue> targets;
    tracks.reserve(animation.targets.size());
    targets.reserve(animation.targets.size());
    for (const nitro::g3d::JointTarget& target : animation.targets) {
        tracks.push_back(record({{"target", number_value(target.node_index)},
                                 {"targetIndex", number_value(target.index)}}));
        std::vector<std::pair<std::string, LiteralValue>> translation;
        std::vector<std::pair<std::string, LiteralValue>> scale;
        constexpr std::array<std::string_view, 3> axes{"x", "y", "z"};
        translation.reserve(axes.size());
        scale.reserve(axes.size());
        for (std::size_t axis = 0; axis < axes.size(); ++axis) {
            auto trans = channel_value(target.trans[axis], false, false);
            auto size = channel_value(target.scale[axis], true, false);
            if (!trans)
                return Result<LiteralValue>::failure(trans.error());
            if (!size)
                return Result<LiteralValue>::failure(size.error());
            translation.emplace_back(axes[axis], std::move(trans).value());
            scale.emplace_back(axes[axis], std::move(size).value());
        }
        auto rotation = channel_value(target.rot, false, true);
        if (!rotation)
            return Result<LiteralValue>::failure(rotation.error());
        targets.push_back(record({{"nodeIndex", number_value(target.node_index)},
                                  {"channels", record({{"trans", record(std::move(translation))},
                                                       {"rot", std::move(rotation).value()},
                                                       {"scale", record(std::move(scale))}})}}));
    }
    std::vector<LiteralValue> rot_data;
    rot_data.reserve(animation.rot_data.size());
    for (const auto& row : animation.rot_data)
        rot_data.push_back(record({{"control", number_value(row.control)},
                                   {"a", LiteralValue{static_cast<double>(row.a)}},
                                   {"b", LiteralValue{static_cast<double>(row.b)}}}));
    std::vector<LiteralValue> pivot_data;
    for (const auto& row : animation.pivot_data) {
        std::vector<LiteralValue> values;
        values.reserve(row.size());
        for (const std::int16_t value : row)
            values.push_back(signed_number_value(value));
        pivot_data.push_back(array(std::move(values)));
    }
    return Result<LiteralValue>::success(
        record({{"id", string_value(std::string(id))},
                {"name", string_value(animation.name)},
                {"category", string_value("joint")},
                {"kind", string_value("trs")},
                {"frameCount", number_value(animation.frame_count)},
                {"tracks", array(std::move(tracks))},
                {"semanticNames", names_array(semantic_names)},
                {"source", record({{"type", string_value(source.type)},
                                   {"format", string_value(source.format)},
                                   {"archive", string_value(source.archive)},
                                   {"memberId", number_value(source.member_id)},
                                   {"sha1", string_value(source.sha1)}})},
                {"compiled", record({{"anmFlags", number_value(animation.animation_flags)},
                                     {"rotData", array(std::move(rot_data))},
                                     {"pivotData", array(std::move(pivot_data))},
                                     {"targets", array(std::move(targets))}})}}));
}

Result<LiteralValue> compile_material_clip(const nitro::g3d::MaterialAnimation& animation,
                                           std::string_view id, const AnimationClipSource& source,
                                           std::span<const std::string> semantic_names) {
    constexpr std::array<std::string_view, 5> names{"diffuse", "ambient", "specular", "emission",
                                                    "alpha"};
    std::vector<LiteralValue> targets;
    std::vector<LiteralValue> tracks;
    targets.reserve(animation.targets.size());
    tracks.reserve(animation.targets.size());
    for (const nitro::g3d::MaterialTarget& target : animation.targets) {
        tracks.push_back(record(
            {{"target", string_value(target.name)}, {"targetIndex", number_value(target.index)}}));
        std::vector<std::pair<std::string, LiteralValue>> channels;
        channels.reserve(names.size());
        for (std::size_t index = 0; index < names.size(); ++index) {
            const nitro::g3d::MaterialChannel& channel = target.channels[index];
            LiteralValue projected;
            if (channel.source == nitro::g3d::MaterialChannelSource::constant) {
                projected = record(
                    {{"source", string_value("constant")}, {"value", number_value(channel.value)}});
            } else {
                if (channel.value == 0)
                    return Result<LiteralValue>::failure(
                        invalid("NSBMA curve has a zero key offset"));
                std::vector<LiteralValue> keys;
                keys.reserve(channel.keys.size());
                for (std::uint16_t key : channel.keys)
                    keys.push_back(number_value(key));
                projected = record({{"source", string_value("curve")},
                                    {"rate", number_value(channel.rate)},
                                    {"limit", number_value(channel.limit)},
                                    {"isAlpha", boolean_value(channel.alpha)},
                                    {"keys", array(std::move(keys))}});
            }
            channels.emplace_back(names[index], std::move(projected));
        }
        targets.push_back(record({{"index", number_value(target.index)},
                                  {"name", string_value(target.name)},
                                  {"channels", record(std::move(channels))}}));
    }
    return Result<LiteralValue>::success(
        record({{"id", string_value(std::string(id))},
                {"name", string_value(animation.name)},
                {"category", string_value("material")},
                {"kind", string_value("color")},
                {"frameCount", number_value(animation.frame_count)},
                {"tracks", array(std::move(tracks))},
                {"semanticNames", names_array(semantic_names)},
                {"source", record({{"type", string_value(source.type)},
                                   {"format", string_value(source.format)},
                                   {"archive", string_value(source.archive)},
                                   {"memberId", number_value(source.member_id)},
                                   {"sha1", string_value(source.sha1)}})},
                {"compiled", record({{"targets", array(std::move(targets))}})}}));
}

} // namespace portemon::runtime::producer::model
