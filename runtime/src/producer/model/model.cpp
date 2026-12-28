// Shared static model compilation for field and map producers.
#include "runtime/src/producer/model/model.hpp"
#include <cmath>

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/producer/map/terrain_conformer.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/operation_support.hpp"

#include <algorithm>
#include <bit>
#include <cassert>
#include <limits>
#include <map>
#include <set>
#include <string>
#include <unordered_map>
#include <utility>

namespace portemon::runtime::producer::model {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

// Shared literal builders from operation_support.
using operation_detail::literal_array;
using operation_detail::literal_boolean;
using operation_detail::literal_number;
using operation_detail::literal_record;
using operation_detail::literal_string;

LiteralValue signed_number_value(std::int16_t value) {
    return literal_number(static_cast<std::int64_t>(value));
}
// Draw matrices enter display-list decoding rounded to single precision.
nitro::gx::Matrix single_precision(const std::array<double, 16>& matrix) {
    nitro::gx::Matrix rounded{};
    std::ranges::transform(matrix, rounded.begin(), [](double value) {
        return static_cast<double>(static_cast<float>(value));
    });
    return rounded;
}

LiteralValue double_value(double value) { return literal_number(value); }

LiteralValue names_array(std::span<const std::string> values) {
    std::vector<LiteralValue> names;
    names.reserve(values.size());
    for (const std::string& value : values)
        names.push_back(literal_string(value));
    return literal_array(std::move(names));
}

LiteralValue double_array(std::span<const double> values) {
    std::vector<LiteralValue> elements;
    elements.reserve(values.size());
    for (const double value : values)
        elements.push_back(double_value(value));
    return literal_array(std::move(elements));
}

// Node SRT vectors cross the descriptor boundary as {x, y, z} records;
// only rotation stays a positional array.
LiteralValue double_xyz(std::span<const double> values) {
    return literal_record({{"x", double_value(values[0])},
                           {"y", double_value(values[1])},
                           {"z", double_value(values[2])}});
}

// Typed view of one compiled animation clip crossing into the
// dynamic projection. Pattern clips carry their texture/palette
// name tables and per-target keys; material/joint clips carry their
// track targets for bindability checks. Malformed pattern data is
// an error here instead of a silently dropped variant later.
struct CompiledClip final {
    std::string kind;
    std::string category;
    bool roled = false;
    std::vector<std::string> texture_names;
    std::vector<std::string> palette_names;
    struct PatternKey final {
        std::size_t texture_index;
        std::optional<std::size_t> palette_index;
    };
    struct PatternTarget final {
        std::string name;
        std::vector<PatternKey> keys;
    };
    std::vector<PatternTarget> pattern_targets;
    std::vector<std::string> material_track_targets;
    std::vector<double> joint_track_targets;
};

using PatternVariantSets =
    std::map<std::string,
             std::map<std::string, std::pair<std::string, std::optional<std::string>>>>;

const std::vector<LiteralEntry>* clip_entries_of(const LiteralValue* value) {
    if (value == nullptr)
        return nullptr;
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value->value);
    if (table == nullptr || !*table)
        return nullptr;
    return &(*table)->entries;
}

std::optional<std::string> clip_string_of(const LiteralValue* value) {
    if (value == nullptr)
        return std::nullopt;
    const auto* text = std::get_if<std::string>(&value->value);
    if (text == nullptr)
        return std::nullopt;
    return *text;
}

std::optional<double> clip_number_of(const LiteralValue* value) {
    if (value == nullptr)
        return std::nullopt;
    const auto* number = std::get_if<double>(&value->value);
    if (number == nullptr)
        return std::nullopt;
    return *number;
}

std::optional<std::vector<std::string>> clip_name_list(const LiteralValue* value) {
    const auto* entries = clip_entries_of(value);
    if (entries == nullptr)
        return std::nullopt;
    std::vector<std::string> names;
    names.reserve(entries->size());
    for (const LiteralEntry& entry : *entries) {
        const auto name = clip_string_of(&entry.value);
        if (!name)
            return std::nullopt;
        names.push_back(*name);
    }
    return names;
}

std::optional<std::size_t> clip_integral_index(std::optional<double> value) {
    if (!value || *value < 0.0 || std::floor(*value) != *value ||
        *value > static_cast<double>(std::numeric_limits<std::size_t>::max()))
        return std::nullopt;
    return static_cast<std::size_t>(*value);
}

Result<std::monostate> parse_pattern_targets(CompiledClip& parsed, const LiteralValue& compiled) {
    using operation_detail::literal_field_value;
    const auto* targets = clip_entries_of(literal_field_value(compiled, "targets"));
    if (targets == nullptr)
        return Result<std::monostate>::failure(invalid("dynamic pattern clip has no targets"));
    for (const LiteralEntry& target_entry : *targets) {
        const auto target_name = clip_string_of(literal_field_value(target_entry.value, "name"));
        const auto* keys = clip_entries_of(literal_field_value(target_entry.value, "keys"));
        if (!target_name || keys == nullptr)
            return Result<std::monostate>::failure(
                invalid("dynamic pattern clip target is malformed"));
        CompiledClip::PatternTarget target{*target_name, {}};
        for (const LiteralEntry& key_entry : *keys) {
            const auto tex_index =
                clip_integral_index(clip_number_of(literal_field_value(key_entry.value, "texIdx")));
            if (!tex_index || *tex_index >= parsed.texture_names.size())
                return Result<std::monostate>::failure(
                    invalid("dynamic pattern clip texture index is out of range"));
            std::optional<std::size_t> pltt_index;
            if (const auto raw = clip_number_of(literal_field_value(key_entry.value, "plttIdx"))) {
                if (*raw == 255.0)
                    pltt_index = std::nullopt;
                else if (const auto index = clip_integral_index(*raw);
                         index && *index < parsed.palette_names.size())
                    pltt_index = index;
                else
                    return Result<std::monostate>::failure(
                        invalid("dynamic pattern clip palette index is out of range"));
            }
            target.keys.push_back(CompiledClip::PatternKey{*tex_index, pltt_index});
        }
        parsed.pattern_targets.push_back(std::move(target));
    }
    return Result<std::monostate>::success();
}

Result<CompiledClip> parse_compiled_clip(const LiteralValue& clip) {
    using operation_detail::literal_field_value;
    CompiledClip parsed{};
    parsed.kind = clip_string_of(literal_field_value(clip, "kind")).value_or("");
    parsed.category = clip_string_of(literal_field_value(clip, "category")).value_or("");
    const auto* semantic_names = clip_entries_of(literal_field_value(clip, "semanticNames"));
    parsed.roled = (semantic_names != nullptr && !semantic_names->empty()) ||
                   literal_field_value(clip, "timeBand") != nullptr;
    if (const auto* tracks = clip_entries_of(literal_field_value(clip, "tracks"))) {
        for (const LiteralEntry& track : *tracks) {
            const LiteralValue* target = literal_field_value(track.value, "target");
            if (const auto name = clip_string_of(target))
                parsed.material_track_targets.push_back(*name);
            else if (const auto number = clip_number_of(target))
                parsed.joint_track_targets.push_back(*number);
        }
    }
    if (parsed.kind != "pattern")
        return Result<CompiledClip>::success(std::move(parsed));
    const LiteralValue* compiled = literal_field_value(clip, "compiled");
    const auto texture_names = compiled == nullptr
                                   ? std::nullopt
                                   : clip_name_list(literal_field_value(*compiled, "textureNames"));
    if (!texture_names)
        return Result<CompiledClip>::failure(invalid("dynamic pattern clip has no texture names"));
    parsed.texture_names = *texture_names;
    parsed.palette_names = clip_name_list(literal_field_value(*compiled, "paletteNames"))
                               .value_or(std::vector<std::string>{});
    if (auto step = parse_pattern_targets(parsed, *compiled); !step)
        return Result<CompiledClip>::failure(step.error());
    return Result<CompiledClip>::success(std::move(parsed));
}

PatternVariantSets collect_pattern_variant_sets(std::span<const CompiledClip> clips,
                                                const std::set<std::string>& material_names) {
    PatternVariantSets variant_sets;
    for (const CompiledClip& clip : clips) {
        if (clip.kind != "pattern")
            continue;
        for (const CompiledClip::PatternTarget& target : clip.pattern_targets) {
            if (material_names.count(target.name) == 0U)
                continue;
            for (const CompiledClip::PatternKey& key : target.keys) {
                const std::string& tex_name = clip.texture_names[key.texture_index];
                std::optional<std::string> pltt_name;
                std::string variant_name = tex_name;
                if (key.palette_index) {
                    pltt_name = clip.palette_names[*key.palette_index];
                    variant_name += "+" + *pltt_name;
                }
                variant_sets[target.name].emplace(variant_name, std::pair{tex_name, pltt_name});
            }
        }
    }
    return variant_sets;
}

// Resolves and encodes every variant of one material. The pack the
// model is bound to (the area pack for buildings) wins; the model's
// embedded pack is the next fallback, then the caller's selector
// pack when one is bound. A variant present in none of them, or
// failing to decode or encode, fails the whole projection.
Result<std::monostate> append_pattern_variants(
    const std::map<std::string, std::pair<std::string, std::optional<std::string>>>& variants,
    const nitro::g3d::TexturePack& bound_pack,
    const std::optional<nitro::g3d::TexturePack>& embedded_pack,
    const nitro::g3d::TexturePack* selector_pack, std::string_view texture_directory,
    std::string_view texture_suffix, std::map<std::string, std::string>& texture_banks,
    std::vector<std::pair<std::string, LiteralValue>>& fields) {
    using namespace nitro::g3d;
    using operation_detail::literal_array;
    using operation_detail::literal_boolean;
    using operation_detail::literal_number;
    using operation_detail::literal_record;
    using operation_detail::literal_string;
    std::vector<LiteralValue> variant_values;
    variant_values.reserve(variants.size());
    for (const auto& [variant_name, pair] : variants) {
        const std::string& tex_name = pair.first;
        const std::optional<std::string>& pltt_name = pair.second;
        const auto find_record = [](const TexturePack& pack,
                                    const std::string& name) -> const TextureRecord* {
            for (const TextureRecord& candidate : pack.textures)
                if (candidate.name == name)
                    return &candidate;
            return nullptr;
        };
        const TexturePack* pack = &bound_pack;
        const TextureRecord* record_ptr = find_record(bound_pack, tex_name);
        if (record_ptr == nullptr && embedded_pack) {
            pack = &*embedded_pack;
            record_ptr = find_record(*embedded_pack, tex_name);
        }
        if (record_ptr == nullptr && selector_pack != nullptr) {
            pack = selector_pack;
            record_ptr = find_record(*selector_pack, tex_name);
        }
        if (record_ptr == nullptr)
            return Result<std::monostate>::failure(
                invalid("dynamic pattern variant texture is absent from both packs"));
        const std::optional<std::string_view> palette_arg =
            pltt_name ? std::optional<std::string_view>{*pltt_name} : std::nullopt;
        auto decoded = decode_texture(*pack, tex_name, palette_arg);
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        auto encoded = encode_texture_bank(tex_name, palette_arg, decoded.value());
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        const std::string path =
            std::string(texture_directory) + encoded.value().key + std::string(texture_suffix);
        const auto [bank_it, bank_inserted] = texture_banks.emplace(path, encoded.value().bytes);
        if (!bank_inserted && bank_it->second != encoded.value().bytes)
            return Result<std::monostate>::failure(invalid("dynamic texture bank path collision"));
        std::vector<std::pair<std::string, LiteralValue>> texture_fields{
            {"file", literal_string(path)}, {"textureName", literal_string(tex_name)}};
        if (pltt_name)
            texture_fields.emplace_back("paletteName", literal_string(*pltt_name));
        variant_values.push_back(literal_record({
            {"name", literal_string(variant_name)},
            {"texture", literal_record(std::move(texture_fields))},
            {"width", literal_number(record_ptr->width)},
            {"height", literal_number(record_ptr->height)},
            {"textureFormat", literal_number(record_ptr->format)},
            {"alphaUsage",
             literal_record({{"hasZero", literal_boolean(decoded.value().has_zero_alpha)},
                             {"hasPartial", literal_boolean(decoded.value().has_partial_alpha)},
                             {"hasOpaque", literal_boolean(decoded.value().has_opaque_alpha)}})},
        }));
    }
    fields.emplace_back("variants", literal_array(std::move(variant_values)));
    return Result<std::monostate>::success();
}

LiteralValue command_array(std::span<const std::uint8_t> values) {
    std::vector<LiteralValue> elements;
    elements.reserve(values.size());
    for (const std::uint8_t value : values)
        elements.push_back(literal_number(value));
    return literal_array(std::move(elements));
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

Result<std::vector<nitro::g3d::InverseBindMatrix>> static decode_inverse_bind_block(
    const nitro::g3d::ModelReference& model, const nitro::g3d::ModelHeaderInfo& header,
    const nitro::g3d::ModelInfo& info, const nitro::g3d::Sbc& sbc) {
    using namespace nitro::g3d;
    std::vector<InverseBindMatrix> inverse_bind_matrices;
    if (sbc.opcode_counts[0x09] != 0U) {
        const std::size_t offset = header.envelope_matrix_offset;
        const std::size_t count = info.node_count;
        constexpr std::size_t matrix_size = 84U;
        if (offset == 0U || offset > model.bytes.size() ||
            count > (model.bytes.size() - offset) / matrix_size)
            return Result<std::vector<nitro::g3d::InverseBindMatrix>>::failure(
                invalid("dynamic NODEMIX inverse bind block is out of bounds"));
        auto decoded =
            decode_inverse_bind_matrices(model.bytes.subspan(offset, count * matrix_size));
        if (!decoded)
            return Result<std::vector<nitro::g3d::InverseBindMatrix>>::failure(decoded.error());
        inverse_bind_matrices = std::move(decoded).value();
    }
    return Result<std::vector<InverseBindMatrix>>::success(std::move(inverse_bind_matrices));
}

static std::vector<LiteralValue> node_literal_values(std::span<const nitro::g3d::Node> nodes) {
    using namespace nitro::g3d;
    std::vector<LiteralValue> node_values;
    node_values.reserve(nodes.size());
    for (const Node& node : nodes) {
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"index", literal_number(node.index)},
            {"name", literal_string(node.name)},
            {"flagsRaw", literal_number(node.flags)},
            {"matrixStackIndex", literal_number(node.matrix_stack_index)},
            {"translation", double_xyz(node.translation)},
            {"rotation", double_array(node.rotation)},
            {"scale", double_xyz(node.scale)}};
        if (node.inverse_scale)
            fields.emplace_back("inverseScale", double_xyz(*node.inverse_scale));
        fields.emplace_back("transZero", literal_boolean((node.flags & 1U) != 0U));
        fields.emplace_back("rotZero", literal_boolean((node.flags & 2U) != 0U));
        fields.emplace_back("scaleOne", literal_boolean((node.flags & 4U) != 0U));
        node_values.push_back(literal_record(std::move(fields)));
    }
    return node_values;
}

static Result<std::vector<LiteralValue>>
sbc_command_values(const nitro::g3d::ModelReference& model,
                   const nitro::g3d::ModelHeaderInfo& header, const nitro::g3d::Sbc& sbc) {
    using namespace nitro::g3d;
    constexpr std::array<std::string_view, 14> opcode_names{
        "NOP", "RET", "NODE",    "MTX",    "MAT",      "SHP",    "NODEDESC",
        "BB",  "BBY", "NODEMIX", "CALLDL", "POSSCALE", "ENVMAP", "PRJMAP"};
    std::vector<LiteralValue> commands;
    commands.reserve(sbc.commands.size());
    for (const SbcCommand& command : sbc.commands) {
        if (command.opcode >= opcode_names.size())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("dynamic SBC opcode is unsupported"));
        const std::uint8_t command_byte =
            static_cast<std::uint8_t>(command.opcode | (command.option << 5U));
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"opcode", literal_number(command.opcode)},
            {"command", literal_number(command_byte)},
            {"option", literal_number(command.option)},
            {"optionBits", literal_number(static_cast<std::uint32_t>(command.option) << 5U)},
            {"offset", literal_number(static_cast<std::uint32_t>(model.offset + header.sbc_offset +
                                                                 command.offset))},
            {"name", literal_string(std::string(opcode_names[command.opcode]))},
            {"args", command_array(command.arguments)}};
        const auto arg = [&command](std::size_t index) -> std::optional<std::uint8_t> {
            return index < command.arguments.size()
                       ? std::optional<std::uint8_t>{command.arguments[index]}
                       : std::nullopt;
        };
        const auto add_arg = [&fields, &arg](std::string name, std::size_t index) {
            if (const auto value = arg(index))
                fields.emplace_back(std::move(name), literal_number(*value));
        };
        switch (command.opcode) {
        case 0x02:
            add_arg("nodeIndex", 0);
            if (const auto visible = arg(1))
                fields.emplace_back("visible", literal_boolean((*visible & 1U) != 0U));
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
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("dynamic NODEMIX operands are malformed"));
            const std::size_t term_count = command.arguments[1];
            if (term_count < 2U || command.arguments.size() != 2U + term_count * 3U)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("dynamic NODEMIX terms are malformed"));
            add_arg("storeSlot", 0);
            std::vector<LiteralValue> terms;
            terms.reserve(term_count);
            for (std::size_t index = 0; index < term_count; ++index) {
                const std::size_t arg_index = 2U + index * 3U;
                terms.push_back(literal_record(
                    {{"matrixSlot", literal_number(command.arguments[arg_index])},
                     {"nodeIndex", literal_number(command.arguments[arg_index + 1U])},
                     {"ratio", literal_number(command.arguments[arg_index + 2U])}}));
            }
            fields.emplace_back("terms", literal_array(std::move(terms)));
            break;
        }
        case 0x0a: {
            if (command.arguments.size() != 8U)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("dynamic CALLDL operands are malformed"));
            const auto word = [&command](std::size_t offset) {
                return static_cast<std::uint32_t>(command.arguments[offset]) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 1]) << 8U) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 2]) << 16U) |
                       (static_cast<std::uint32_t>(command.arguments[offset + 3]) << 24U);
            };
            fields.emplace_back("displayListOffset", literal_number(word(0)));
            fields.emplace_back("displayListSize", literal_number(word(4)));
            break;
        }
        case 0x0b:
            fields.emplace_back("inverse", literal_boolean(command.option == 1U));
            break;
        default:
            break;
        }
        commands.push_back(literal_record(std::move(fields)));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(commands));
}

LiteralValue static evp_matrices_value(
    std::span<const nitro::g3d::InverseBindMatrix> inverse_bind_matrices) {
    using namespace nitro::g3d;
    auto entries = std::make_shared<LiteralValue::Table>();
    entries->entries.reserve(inverse_bind_matrices.size());
    for (std::size_t index = 0; index < inverse_bind_matrices.size(); ++index) {
        const auto& matrices = inverse_bind_matrices[index];
        entries->entries.push_back(
            {LiteralKey{static_cast<std::int64_t>(index)},
             literal_record({{"invM", double_array(matrices.inverse_position)},
                             {"invN", double_array(matrices.inverse_normal)}})});
    }
    return LiteralValue{LiteralValue::TableOwner(std::move(entries))};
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
    auto inverse_bind_matrices =
        decode_inverse_bind_block(model, header.value(), info, sbc.value());
    if (!inverse_bind_matrices)
        return Result<LiteralValue>::failure(inverse_bind_matrices.error());

    auto node_values = node_literal_values(nodes.value());

    auto commands = sbc_command_values(model, header.value(), sbc.value());
    if (!commands)
        return Result<LiteralValue>::failure(commands.error());
    std::vector<std::pair<std::string, LiteralValue>> program_fields{
        {"name", literal_string(model.name)},
        {"scalingRule", literal_number(info.scaling_rule)},
        {"posScale", double_value(info.position_scale)},
        {"invPosScale", double_value(info.inverse_position_scale)},
        {"tileScale", LiteralValue{1.0 / 16.0}},
        {"nodes", literal_array(std::move(node_values))},
        {"commands", literal_array(std::move(commands).value())}};
    if (!inverse_bind_matrices.value().empty())
        program_fields.emplace_back("evpMatrices",
                                    evp_matrices_value(inverse_bind_matrices.value()));
    return Result<LiteralValue>::success(literal_record(std::move(program_fields)));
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
    auto materials = decode_model_materials(model, header.value().material_offset);
    if (!materials)
        return Result<std::vector<DynamicDrawBatch>>::failure(materials.error());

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
    std::optional<nitro::gx::EngineState> carried;
    for (std::size_t draw_index = 0; draw_index < draws.value().size(); ++draw_index) {
        const EvaluatedDraw& draw = draws.value()[draw_index];
        const auto shape = std::find_if(
            shapes.value().begin(), shapes.value().end(),
            [&draw](const ShapeSource& candidate) { return candidate.index == draw.shape_index; });
        if (shape == shapes.value().end())
            return Result<std::vector<DynamicDrawBatch>>::failure(
                invalid("dynamic SBC draw references an absent shape"));
        const auto material = std::find_if(materials.value().begin(), materials.value().end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        if (material == materials.value().end())
            return Result<std::vector<DynamicDrawBatch>>::failure(
                invalid("dynamic SBC draw references an absent material"));
        // A billboard draw's pose-independent matrix bakes into its
        // vertices; every other draw keeps its pose-dependent matrix out
        // of the geometry.
        nitro::gx::DecodeStart start;
        start.state = draw_start_state(*material, draw.material_reapplied, carried);
        if (draw.billboard)
            start.matrix = single_precision(draw.matrix);
        auto decoded = nitro::gx::decode_dynamic_display_list(shape->display_list, start);
        if (!decoded)
            return Result<std::vector<DynamicDrawBatch>>::failure(decoded.error());
        carried = decoded.value().final_state;
        auto& segments = decoded.value().segments;
        for (std::size_t segment_index = 0; segment_index < segments.size(); ++segment_index) {
            auto& segment = segments[segment_index];
            if (segment.geometry.indices.empty())
                continue;
            batches.push_back(DynamicDrawBatch{
                static_cast<std::uint32_t>(draw_index), static_cast<std::uint32_t>(segment_index),
                static_cast<std::uint8_t>(draw.shape_index), draw.node_index, draw.material_index,
                draw.billboard, draw.base_transform, segment.restore_slot,
                std::move(segment.straddle_sources), std::move(segment.geometry)});
        }
    }
    return Result<std::vector<DynamicDrawBatch>>::success(std::move(batches));
}

static std::array<std::uint8_t, 3> material_rgb(std::uint16_t value) {
    const auto channel = [](unsigned component) {
        return static_cast<std::uint8_t>((component * 255U + 15U) / 31U);
    };
    return std::array<std::uint8_t, 3>{channel(value & 31U), channel((value >> 5U) & 31U),
                                       channel((value >> 10U) & 31U)};
}
static std::uint16_t material_read_u16(std::span<const std::byte> source, std::size_t offset) {
    return static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset])) |
           static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset + 1U]) << 8U);
}
static std::uint32_t material_read_u32(std::span<const std::byte> source, std::size_t offset) {
    std::uint32_t value = 0;
    for (std::size_t index = 0; index < 4; ++index)
        value |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[offset + index]))
                 << (index * 8U);
    return value;
}

static Result<DynamicMaterial> compile_dynamic_material(const nitro::g3d::MaterialRecord& source,
                                                        std::uint8_t texture_matrix_mode) {
    using namespace nitro::g3d;
    const std::uint32_t polygon = source.polygon_attribute_raw & source.polygon_attribute_mask;
    const std::uint32_t texture =
        source.texture_image_parameter_raw & source.texture_image_parameter_mask;
    const std::uint8_t polygon_mode = static_cast<std::uint8_t>((polygon >> 4U) & 3U);
    if (polygon_mode > 1U)
        return Result<DynamicMaterial>::failure(
            invalid("dynamic model uses an unsupported polygon mode"));
    const std::uint8_t alpha = static_cast<std::uint8_t>((polygon >> 16U) & 31U);
    const auto diffuse =
        material_rgb(static_cast<std::uint16_t>(source.diffuse_ambient_raw & 0x7fffU));
    const std::array<std::array<std::uint8_t, 3>, 4> colors{
        diffuse,
        material_rgb(static_cast<std::uint16_t>((source.diffuse_ambient_raw >> 16U) & 0x7fffU)),
        material_rgb(static_cast<std::uint16_t>(source.specular_emission_raw & 0x7fffU)),
        material_rgb(static_cast<std::uint16_t>((source.specular_emission_raw >> 16U) & 0x7fffU))};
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
        texture_matrix_mode,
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
            return Result<DynamicMaterial>::failure(
                invalid("dynamic material texture matrix is truncated"));
        std::array<std::uint32_t, 16> matrix{};
        for (std::size_t index = 0; index < matrix.size(); ++index)
            matrix[index] = material_read_u32(source.extra, index * 4U);
        material.srt_matrix = matrix;
        // The matrix form carries the identity components alongside the matrix.
        material.srt =
            DynamicMaterial::Srt{0.0, 0.0, 0.0, 0.0, 4096.0, 4096.0, false, true, true, true};
    } else {
        const bool scale_absent = (source.flags & 0x002U) != 0U;
        const bool rotation_absent = (source.flags & 0x004U) != 0U;
        const bool translation_absent = (source.flags & 0x008U) != 0U;
        if (!source.extra.empty() && (!scale_absent || !rotation_absent || !translation_absent)) {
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
                    return Result<DynamicMaterial>::failure(
                        invalid("dynamic material texture scale is truncated"));
                srt.scale_s = material_read_u32(source.extra, offset);
                srt.scale_t = material_read_u32(source.extra, offset + 4U);
                offset += 8U;
            }
            if (!rotation_absent) {
                if (source.extra.size() - offset < 4U)
                    return Result<DynamicMaterial>::failure(
                        invalid("dynamic material texture rotation is truncated"));
                srt.rotation_sin = material_read_u16(source.extra, offset);
                srt.rotation_cos = material_read_u16(source.extra, offset + 2U);
                offset += 4U;
            }
            if (!translation_absent) {
                if (source.extra.size() - offset < 8U)
                    return Result<DynamicMaterial>::failure(
                        invalid("dynamic material texture translation is truncated"));
                srt.trans_s = material_read_u32(source.extra, offset);
                srt.trans_t = material_read_u32(source.extra, offset + 4U);
            }
            material.srt = srt;
        }
    }
    return Result<DynamicMaterial>::success(std::move(material));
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

    std::vector<DynamicMaterial> result;
    result.reserve(materials.value().size());
    for (const MaterialRecord& source : materials.value()) {
        auto material = compile_dynamic_material(source, header.value().info.texture_matrix_mode);
        if (!material)
            return Result<std::vector<DynamicMaterial>>::failure(material.error());
        result.push_back(std::move(material).value());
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

    std::vector<DecodedDraw> bank_draws;
    DynamicGeometryBank result{};
    result.draw_indices.reserve(dynamic_batches.value().size());
    bank_draws.reserve(dynamic_batches.value().size());
    for (std::size_t index = 0; index < dynamic_batches.value().size(); ++index) {
        DynamicDrawBatch& batch = dynamic_batches.value()[index];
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
        result.draw_indices.push_back(static_cast<std::uint32_t>(bank_draws.size()));
        bank_draws.push_back(DecodedDraw{std::move(batch.geometry), batch.material_index});
    }
    auto bytes = compile_static_model_bank(bank_draws, materials.value(), decoded_textures.value());
    if (!bytes)
        return Result<DynamicGeometryBank>::failure(bytes.error());
    result.bytes = std::move(bytes).value();
    return Result<DynamicGeometryBank>::success(std::move(result));
}

static Result<std::vector<CompiledClip>>
parse_dynamic_clips(std::span<const LiteralValue> animations) {
    std::vector<CompiledClip> compiled_clips;
    compiled_clips.reserve(animations.size());
    for (const LiteralValue& clip : animations) {
        auto parsed = parse_compiled_clip(clip);
        if (!parsed)
            return Result<std::vector<CompiledClip>>::failure(parsed.error());
        compiled_clips.push_back(std::move(parsed).value());
    }
    return Result<std::vector<CompiledClip>>::success(std::move(compiled_clips));
}

Result<std::optional<nitro::g3d::TexturePack>> static decode_embedded_texture_pack(
    std::span<const nitro::g3d::Section> sections) {
    using namespace nitro::g3d;
    std::optional<TexturePack> embedded_pack;
    {
        const auto tex0 =
            std::find_if(sections.begin(), sections.end(),
                         [](const Section& section) { return section.magic == "TEX0"; });
        if (tex0 != sections.end()) {
            auto decoded_pack = decode_tex0(tex0->bytes);
            if (!decoded_pack)
                return Result<std::optional<nitro::g3d::TexturePack>>::failure(
                    decoded_pack.error());
            embedded_pack = std::move(decoded_pack).value();
        }
    }
    return Result<std::optional<TexturePack>>::success(std::move(embedded_pack));
}

Result<std::vector<LiteralValue>> static dynamic_material_values(
    std::span<const DynamicMaterial> dynamic_materials,
    std::span<const std::optional<nitro::g3d::DecodedTexture>> decoded_textures,
    const nitro::g3d::TexturePack& texture_pack,
    const std::optional<nitro::g3d::TexturePack>& embedded_pack,
    const nitro::g3d::TexturePack* selector_pack, const PatternVariantSets& variant_sets,
    std::string_view texture_directory, std::string_view texture_suffix,
    std::map<std::string, std::string>& texture_banks) {
    using namespace nitro::g3d;
    const auto& literal_array = operation_detail::literal_array;
    const auto& literal_object = operation_detail::literal_record;
    const auto n = [](std::uint32_t value) { return operation_detail::literal_number(value); };
    const auto b = [](bool value) { return operation_detail::literal_boolean(value); };
    const auto s = [](std::string value) {
        return operation_detail::literal_string(std::move(value));
    };
    std::vector<LiteralValue> material_values;
    material_values.reserve(dynamic_materials.size());
    for (std::size_t index = 0; index < dynamic_materials.size(); ++index) {
        const DynamicMaterial& material = dynamic_materials[index];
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
        if (material.texture_name && decoded_textures[index]) {
            const TextureRecord* texture_record = nullptr;
            for (const TextureRecord& candidate : texture_pack.textures)
                if (candidate.name == *material.texture_name) {
                    texture_record = &candidate;
                    break;
                }
            if (texture_record == nullptr)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("dynamic material texture record is absent"));
            const std::optional<std::string_view> palette_name =
                material.palette_name ? std::optional<std::string_view>{*material.palette_name}
                                      : std::nullopt;
            auto encoded =
                encode_texture_bank(*material.texture_name, palette_name, *decoded_textures[index]);
            if (!encoded)
                return Result<std::vector<LiteralValue>>::failure(encoded.error());
            const std::string texture_path =
                std::string(texture_directory) + encoded.value().key + std::string(texture_suffix);
            const auto [texture_it, inserted] =
                texture_banks.emplace(texture_path, encoded.value().bytes);
            if (!inserted && texture_it->second != encoded.value().bytes)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("dynamic texture bank path collision"));
            fields.emplace_back("texture",
                                literal_object({{"file", s(texture_path)},
                                                {"textureName", s(*material.texture_name)}}));
            if (material.palette_name)
                fields.back().second = literal_object({{"file", s(texture_path)},
                                                       {"textureName", s(*material.texture_name)},
                                                       {"paletteName", s(*material.palette_name)}});
            fields.emplace_back("textureFormat", n(texture_record->format));
            const DecodedTexture& decoded = *decoded_textures[index];
            fields.emplace_back("alphaUsage",
                                literal_object({{"hasZero", b(decoded.has_zero_alpha)},
                                                {"hasPartial", b(decoded.has_partial_alpha)},
                                                {"hasOpaque", b(decoded.has_opaque_alpha)}}));
        }
        if (variant_sets.contains(material.name)) {
            auto variants = append_pattern_variants(variant_sets.at(material.name), texture_pack,
                                                    embedded_pack, selector_pack, texture_directory,
                                                    texture_suffix, texture_banks, fields);
            if (!variants)
                return Result<std::vector<LiteralValue>>::failure(variants.error());
        }
        material_values.push_back(literal_object(std::move(fields)));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(material_values));
}

Result<std::vector<LiteralValue>> static dynamic_batch_values(
    std::span<const DynamicDrawBatch> dynamic_batches, const DynamicGeometryBank& geometry,
    const std::string& geometry_path,
    std::span<const nitro::g3d::MaterialRecord> source_materials) {
    using namespace nitro::g3d;
    const auto& literal_array = operation_detail::literal_array;
    const auto& literal_object = operation_detail::literal_record;
    const auto n = [](std::uint32_t value) { return operation_detail::literal_number(value); };
    const auto b = [](bool value) { return operation_detail::literal_boolean(value); };
    const auto s = [](std::string value) {
        return operation_detail::literal_string(std::move(value));
    };
    std::vector<LiteralValue> batch_values;
    batch_values.reserve(dynamic_batches.size());
    const auto material_for = [&source_materials](std::uint32_t index) -> const MaterialRecord* {
        for (const MaterialRecord& material : source_materials)
            if (material.index == index)
                return &material;
        return nullptr;
    };
    for (std::size_t index = 0; index < dynamic_batches.size(); ++index) {
        const DynamicDrawBatch& batch = dynamic_batches[index];
        if (index >= geometry.draw_indices.size())
            return Result<std::vector<LiteralValue>>::failure(
                invalid("dynamic geometry mapping is incomplete"));
        if (!geometry.draw_indices[index])
            continue;
        const MaterialRecord* material = material_for(batch.material_index);
        if (material == nullptr)
            return Result<std::vector<LiteralValue>>::failure(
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
                                         {"drawIndex", n(*geometry.draw_indices[index])}})},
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
    return Result<std::vector<LiteralValue>>::success(std::move(batch_values));
}

static std::vector<LiteralValue>
dynamic_animation_values(std::span<const LiteralValue> animations,
                         std::span<const CompiledClip> compiled_clips,
                         const std::set<std::string>& material_names, const LiteralValue* nodes,
                         std::vector<LiteralValue>& unbound_clips) {
    std::vector<LiteralValue> animation_values;
    std::size_t node_count = 0;
    if (const auto* table = std::get_if<LiteralValue::TableOwner>(&nodes->value);
        table != nullptr && *table)
        node_count = (*table)->entries.size();
    for (std::size_t index = 0; index < animations.size(); ++index) {
        const CompiledClip& clip = compiled_clips[index];
        bool bindable = true;
        if (!clip.roled && clip.kind != "pattern" && clip.category == "material") {
            bindable =
                std::any_of(clip.material_track_targets.begin(), clip.material_track_targets.end(),
                            [&material_names](const std::string& target) {
                                return material_names.contains(target);
                            });
        } else if (!clip.roled && clip.kind != "pattern" && clip.category == "joint") {
            bindable = std::any_of(clip.joint_track_targets.begin(), clip.joint_track_targets.end(),
                                   [node_count](double target) {
                                       return target >= 0 && target == std::floor(target) &&
                                              target < static_cast<double>(node_count);
                                   });
        }
        (bindable ? animation_values : unbound_clips).push_back(animations[index]);
    }
    return animation_values;
}

Result<DynamicModelProjection> compile_dynamic_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, std::string_view geometry_directory,
    std::string_view texture_directory, std::string_view geometry_suffix,
    std::string_view texture_suffix, std::span<const LiteralValue> animations,
    const nitro::g3d::TexturePack* selector_pack) {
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
    const LiteralValue* nodes =
        operation_detail::literal_field_value(transform_program.value(), "nodes");
    if (nodes == nullptr)
        return Result<DynamicModelProjection>::failure(
            invalid("dynamic transform program has no nodes"));
    // Typed clip view: malformed pattern data (including out-of-range
    // texture indices) fails here instead of dropping variants.
    auto compiled_clips = parse_dynamic_clips(animations);
    if (!compiled_clips)
        return Result<DynamicModelProjection>::failure(compiled_clips.error());

    std::set<std::string> material_names;
    for (const MaterialRecord& material : source_materials.value())
        material_names.insert(material.name);
    const PatternVariantSets variant_sets =
        collect_pattern_variant_sets(compiled_clips.value(), material_names);
    auto embedded_pack = decode_embedded_texture_pack(file.value().sections);
    if (!embedded_pack)
        return Result<DynamicModelProjection>::failure(embedded_pack.error());

    const auto& literal_array = operation_detail::literal_array;
    const auto& literal_object = operation_detail::literal_record;
    const auto n = [](std::uint32_t value) { return operation_detail::literal_number(value); };
    const auto s = [](std::string value) {
        return operation_detail::literal_string(std::move(value));
    };
    DynamicModelProjection result{};
    auto material_values = dynamic_material_values(
        dynamic_materials.value(), decoded_textures.value(), texture_pack, embedded_pack.value(),
        selector_pack, variant_sets, texture_directory, texture_suffix, result.texture_banks);
    if (!material_values)
        return Result<DynamicModelProjection>::failure(material_values.error());

    const std::string geometry_sha1 = codec::sha1_hex(geometry.value().bytes);
    const std::string geometry_path =
        std::string(geometry_directory) + geometry_sha1 + std::string(geometry_suffix);
    result.geometry_banks.emplace(geometry_path, geometry.value().bytes);
    auto dynamic_batches = compile_dynamic_draw_batches(model_bytes);
    if (!dynamic_batches)
        return Result<DynamicModelProjection>::failure(dynamic_batches.error());
    auto batch_values = dynamic_batch_values(dynamic_batches.value(), geometry.value(),
                                             geometry_path, source_materials.value());
    if (!batch_values)
        return Result<DynamicModelProjection>::failure(batch_values.error());

    // Omit clips that bind zero elements of this model (oracle
    // DynamicModelCompiler.bindableClips): a material clip needs a
    // track target naming a model material, a joint clip a track
    // target naming a valid node index. Roled clips (semantic names
    // or a time band) and pattern clips are never dropped here: a
    // zero-binding roled clip is a malformed association that must
    // fail loudly at play.
    auto animation_values = dynamic_animation_values(animations, compiled_clips.value(),
                                                     material_names, nodes, result.unbound_clips);

    result.descriptor = literal_object(
        {{"schema", s(std::string(schema_ids::model_schema))},
         {"key", s(std::string(key))},
         {"memberId", n(member_id)},
         {"kind", s("nitro-dynamic")},
         {"dynamic", literal_object({{"nodes", *nodes},
                                     {"transformProgram", transform_program.value()},
                                     {"batches", literal_array(std::move(batch_values).value())}})},
         {"materials", literal_array(std::move(material_values).value())},
         {"animations", literal_array(std::move(animation_values))}});
    return Result<DynamicModelProjection>::success(std::move(result));
}

static bool static_bit(std::uint32_t word, unsigned index) { return ((word >> index) & 1U) != 0; }
static std::uint32_t static_field(std::uint32_t word, unsigned shift, unsigned width) {
    return (word >> shift) & ((1U << width) - 1U);
}
static std::string static_wrap_mode(std::uint32_t parameter, unsigned repeat_bit) {
    if (!static_bit(parameter, repeat_bit))
        return std::string("clamp");
    return std::string("repeat");
}
static std::string static_cull_mode(std::uint32_t attr) {
    const bool back = static_bit(attr, 6);
    const bool front = static_bit(attr, 7);
    if (front && back)
        return std::string("none");
    if (front)
        return std::string("back");
    if (back)
        return std::string("front");
    return std::string("all");
}
static std::string static_polygon_mode_name(std::uint32_t attr) {
    switch (static_field(attr, 4, 2)) {
    case 0:
        return std::string("modulation");
    case 1:
        return std::string("decal");
    case 2:
        return std::string("toon");
    default:
        return std::string("shadow");
    }
}

// Indices of the draws the field draws at all: a material that culls both
// faces contributes no geometry.
Result<std::vector<std::size_t>> static static_bank_draws(
    std::span<const nitro::g3d::EvaluatedDraw> evaluated,
    std::span<const nitro::g3d::MaterialRecord> materials) {
    using namespace nitro::g3d;
    std::vector<std::size_t> drawn;
    drawn.reserve(evaluated.size());
    for (std::size_t index = 0; index < evaluated.size(); ++index) {
        const EvaluatedDraw& draw = evaluated[index];
        const auto material = std::find_if(materials.begin(), materials.end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        if (material == materials.end())
            return Result<std::vector<std::size_t>>::failure(
                invalid("field-cell draw material is absent"));
        if (static_cull_mode(material->polygon_attribute_raw & material->polygon_attribute_mask) !=
            "all")
            drawn.push_back(index);
    }
    return Result<std::vector<std::size_t>>::success(std::move(drawn));
}

Result<std::optional<FieldCellSrt>> static static_material_srt(
    const nitro::g3d::MaterialRecord& source_material) {
    using ResultType = Result<std::optional<FieldCellSrt>>;
    // Static material SRT: the same authored texture-matrix inputs the
    // dynamic material decoder reads (scale/rotation/translation
    // presence flags over the material extra block). The explicit
    // matrix form carries the identity components.
    if ((source_material.flags & 0x2000U) != 0U)
        return ResultType::success(std::optional<FieldCellSrt>{
            FieldCellSrt{0, 0, 4096, 4096, std::nullopt, true, true, true}});
    const bool scale_absent = (source_material.flags & 0x002U) != 0U;
    const bool rotation_absent = (source_material.flags & 0x004U) != 0U;
    const bool translation_absent = (source_material.flags & 0x008U) != 0U;
    if (source_material.extra.empty() || (scale_absent && rotation_absent && translation_absent))
        return ResultType::success(std::nullopt);
    const auto read_u16 = [](std::span<const std::byte> source, std::size_t offset) {
        return static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset])) |
               static_cast<std::uint16_t>(std::to_integer<std::uint8_t>(source[offset + 1U]) << 8U);
    };
    const auto read_u32 = [](std::span<const std::byte> source, std::size_t offset) {
        std::uint32_t value = 0;
        for (std::size_t i = 0; i < 4; ++i)
            value |= static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(source[offset + i]))
                     << (i * 8U);
        return value;
    };
    FieldCellSrt srt{
        0, 0, 4096, 4096, std::nullopt, scale_absent, translation_absent, rotation_absent};
    std::size_t offset = 0;
    if (!scale_absent) {
        if (source_material.extra.size() - offset < 8U)
            return ResultType::failure(invalid("static material texture scale is truncated"));
        srt.scale_s = static_cast<std::int32_t>(read_u32(source_material.extra, offset));
        srt.scale_t = static_cast<std::int32_t>(read_u32(source_material.extra, offset + 4U));
        offset += 8U;
    }
    if (!rotation_absent) {
        if (source_material.extra.size() - offset < 4U)
            return ResultType::failure(invalid("static material texture rotation is truncated"));
        srt.rot = FieldCellSrtRotation{
            static_cast<std::int32_t>(read_u16(source_material.extra, offset)),
            static_cast<std::int32_t>(read_u16(source_material.extra, offset + 2U))};
        offset += 4U;
    }
    if (!translation_absent) {
        if (source_material.extra.size() - offset < 8U)
            return ResultType::failure(invalid("static material texture translation is truncated"));
        srt.trans_s = static_cast<std::int32_t>(read_u32(source_material.extra, offset));
        srt.trans_t = static_cast<std::int32_t>(read_u32(source_material.extra, offset + 4U));
    }
    return ResultType::success(std::optional<FieldCellSrt>{srt});
}

Result<std::vector<FieldCellMaterial>> static static_material_values(
    std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const std::optional<nitro::g3d::DecodedTexture>> decoded_textures,
    const nitro::g3d::TexturePack& texture_pack, std::uint8_t texture_matrix_mode,
    std::string_view texture_bank_directory, std::string_view texture_bank_suffix,
    std::map<std::string, std::string>& texture_banks) {
    using namespace nitro::g3d;
    std::vector<FieldCellMaterial> compiled_materials;
    for (std::size_t index = 0; index < materials.size(); ++index) {
        const MaterialRecord& source_material = materials[index];
        FieldCellMaterial material{};
        material.id = source_material.index;
        material.name = source_material.name;
        material.wrap =
            source_material.texture_name
                ? FieldCellWrap{static_wrap_mode(source_material.texture_image_parameter_raw, 16),
                                static_wrap_mode(source_material.texture_image_parameter_raw, 17)}
                : FieldCellWrap{"clamp", "clamp"};
        material.flip =
            source_material.texture_name
                ? FieldCellFlip{static_bit(source_material.texture_image_parameter_raw, 18),
                                static_bit(source_material.texture_image_parameter_raw, 19)}
                : FieldCellFlip{false, false};
        material.diffuse = {255, 255, 255, 255};
        material.tex_width = source_material.original_width;
        material.tex_height = source_material.original_height;
        material.tex_mtx_mode = texture_matrix_mode;
        {
            auto srt = static_material_srt(source_material);
            if (!srt)
                return Result<std::vector<FieldCellMaterial>>::failure(srt.error());
            const std::optional<FieldCellSrt> maybe_srt = srt.value();
            if (maybe_srt)
                material.srt = *maybe_srt;
        }
        const auto& texture_name_opt = source_material.texture_name;
        const auto& decoded_texture_opt = decoded_textures[index];
        if (texture_name_opt && decoded_texture_opt) {
            const DecodedTexture& texture = *decoded_texture_opt;
            const std::string& texture_name = *texture_name_opt;
            const auto record =
                std::find_if(texture_pack.textures.begin(), texture_pack.textures.end(),
                             [&texture_name](const TextureRecord& candidate) {
                                 return candidate.name == texture_name;
                             });
            if (record == texture_pack.textures.end())
                return Result<std::vector<FieldCellMaterial>>::failure(
                    invalid("field-cell texture record is absent"));
            const std::optional<std::string_view> palette_name =
                source_material.palette_name
                    ? std::optional<std::string_view>(*source_material.palette_name)
                    : std::nullopt;
            auto encoded =
                encode_texture_bank(*source_material.texture_name, palette_name, texture);
            if (!encoded)
                return Result<std::vector<FieldCellMaterial>>::failure(encoded.error());
            const std::string texture_path = std::string(texture_bank_directory) +
                                             encoded.value().key + std::string(texture_bank_suffix);
            texture_banks.try_emplace(texture_path, std::move(encoded.value().bytes));
            material.texture = FieldCellTextureReference{
                texture_path, *source_material.texture_name, source_material.palette_name};
            material.texture_format = record->format;
            material.alpha_usage = FieldCellAlphaUsage{
                texture.has_zero_alpha, texture.has_partial_alpha, texture.has_opaque_alpha};
            material.tex_width = texture.width;
            material.tex_height = texture.height;
        }
        compiled_materials.push_back(std::move(material));
    }
    return Result<std::vector<FieldCellMaterial>>::success(std::move(compiled_materials));
}

Result<std::vector<FieldCellBatch>> static static_batch_values(
    std::span<const nitro::g3d::EvaluatedDraw> bank_draws,
    std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const FieldCellMaterial> compiled_materials, const std::string& bank_path) {
    using namespace nitro::g3d;
    std::vector<FieldCellBatch> batches;
    for (std::size_t draw_index = 0; draw_index < bank_draws.size(); ++draw_index) {
        const EvaluatedDraw& draw = bank_draws[draw_index];
        const auto material = std::find_if(materials.begin(), materials.end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        assert(material != materials.end());
        const std::uint32_t attr =
            material->polygon_attribute_raw & material->polygon_attribute_mask;
        const std::uint32_t mode = static_field(attr, 4, 2);
        if (mode > 1)
            return Result<std::vector<FieldCellBatch>>::failure(
                invalid("field-cell polygon mode is unsupported"));
        const std::uint32_t alpha = static_field(attr, 16, 5);
        std::string alpha_class = alpha == 0 ? "wireframe" : alpha < 31 ? "translucent" : "opaque";
        const auto compiled_material =
            std::find_if(compiled_materials.begin(), compiled_materials.end(),
                         [&draw](const FieldCellMaterial& candidate) {
                             return candidate.id == draw.material_index;
                         });
        if (alpha == 31 && mode == 0 && compiled_material != compiled_materials.end()) {
            if (const auto& usage_opt = compiled_material->alpha_usage) {
                const auto& usage = *usage_opt;
                if (usage.has_partial)
                    alpha_class = usage.has_opaque ? "mixed" : "translucent";
                else if (usage.has_zero)
                    alpha_class = "cutout";
            }
        }
        std::optional<std::vector<double>> base_transform;
        if (draw.base_transform) {
            base_transform.emplace(draw.base_transform->begin(), draw.base_transform->end());
            // Billboard base transforms are authored in model units;
            // the descriptor carries tiles, like the geometry.
            if (draw.billboard) {
                (*base_transform)[12] /= 16.0;
                (*base_transform)[13] /= 16.0;
                (*base_transform)[14] /= 16.0;
            }
        }
        batches.push_back(FieldCellBatch{
            FieldCellGeometryReference{bank_path, static_cast<std::uint32_t>(draw_index)},
            draw.material_index, draw.node_index,
            draw.billboard ? std::optional<std::string>{"billboard"} : std::nullopt,
            std::move(base_transform), std::move(alpha_class), static_cull_mode(attr),
            static_polygon_mode_name(attr), static_cast<std::uint8_t>(static_field(attr, 24, 6)),
            static_bit(attr, 11), static_bit(attr, 14), static_cast<std::uint8_t>(alpha),
            static_cast<std::uint8_t>(static_field(attr, 0, 4)), static_bit(attr, 15),
            static_bit(attr, 12), static_bit(attr, 13)});
    }
    return Result<std::vector<FieldCellBatch>>::success(std::move(batches));
}

namespace {

// X and Z extent of every shape's display list decoded standalone, before
// any node or position-scale transform (0 when no shape has a vertex).
Result<std::array<double, 2>> shape_extent(std::span<const nitro::g3d::ShapeSource> shapes) {
    nitro::gx::DecodeStart start;
    start.state.color_source = 0;
    bool any = false;
    std::array<double, 6> box{};
    for (const nitro::g3d::ShapeSource& shape : shapes) {
        auto decoded = nitro::gx::decode_display_list(shape.display_list, start);
        if (!decoded)
            return Result<std::array<double, 2>>::failure(decoded.error());
        const nitro::gx::Geometry& geometry = decoded.value().geometry;
        if (geometry.vertices.empty())
            continue;
        for (std::size_t axis = 0; axis < 3; ++axis) {
            box[axis] = any ? std::min(box[axis], geometry.bounds[axis]) : geometry.bounds[axis];
            box[axis + 3U] = any ? std::max(box[axis + 3U], geometry.bounds[axis + 3U])
                                 : geometry.bounds[axis + 3U];
        }
        any = true;
    }
    return Result<std::array<double, 2>>::success(
        std::array<double, 2>{box[3] - box[0], box[5] - box[2]});
}

} // namespace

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
    auto shapes = decode_model_shape_sources(model, header.value().shape_offset);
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

    auto decoded_draws = decode_static_draws(shapes.value(), evaluated.value(), materials.value());
    if (!decoded_draws)
        return Result<StaticModelProjection>::failure(decoded_draws.error());
    auto bank_draws = static_bank_draws(evaluated.value(), materials.value());
    if (!bank_draws)
        return Result<StaticModelProjection>::failure(bank_draws.error());
    std::vector<DecodedDraw> bank_inputs;
    bank_inputs.reserve(bank_draws.value().size());
    for (const std::size_t draw_index : bank_draws.value())
        bank_inputs.push_back(std::move(decoded_draws.value()[draw_index]));

    auto bank = compile_static_model_bank(bank_inputs, materials.value(), decoded_textures.value(),
                                          terrain_boundary_repair);
    if (!bank)
        return Result<StaticModelProjection>::failure(bank.error());
    const std::string bank_key = codec::sha1_hex(bank.value());
    const std::string bank_path =
        std::string(model_bank_directory) + bank_key + std::string(model_bank_suffix);
    StaticModelProjection projection{};
    projection.model_banks.emplace(bank_path, std::move(bank).value());
    projection.position_scale = header.value().info.position_scale;
    const auto extent = shape_extent(shapes.value());
    if (!extent)
        return Result<StaticModelProjection>::failure(extent.error());
    projection.model_extent_tiles_x = extent.value()[0] * projection.position_scale / 16.0;
    projection.model_extent_tiles_z = extent.value()[1] * projection.position_scale / 16.0;

    auto compiled_materials =
        static_material_values(materials.value(), decoded_textures.value(), texture_pack,
                               header.value().info.texture_matrix_mode, texture_bank_directory,
                               texture_bank_suffix, projection.texture_banks);
    if (!compiled_materials)
        return Result<StaticModelProjection>::failure(compiled_materials.error());
    projection.materials = std::move(compiled_materials).value();
    for (const MaterialRecord& material : materials.value()) {
        projection.material_colors.push_back(
            {static_cast<std::uint16_t>(material.diffuse_ambient_raw & 0x7fffU),
             static_cast<std::uint16_t>((material.diffuse_ambient_raw >> 16U) & 0x7fffU),
             static_cast<std::uint16_t>(material.specular_emission_raw & 0x7fffU),
             static_cast<std::uint16_t>((material.specular_emission_raw >> 16U) & 0x7fffU)});
    }

    std::vector<EvaluatedDraw> batch_draws;
    batch_draws.reserve(bank_draws.value().size());
    for (const std::size_t draw_index : bank_draws.value())
        batch_draws.push_back(evaluated.value()[draw_index]);
    auto batches =
        static_batch_values(batch_draws, materials.value(), projection.materials, bank_path);
    if (!batches)
        return Result<StaticModelProjection>::failure(batches.error());
    projection.batches = std::move(batches).value();

    return Result<StaticModelProjection>::success(std::move(projection));
}

LiteralValue static_model_batch(const FieldCellBatch& batch) {
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"geometry", literal_record({{"file", literal_string(batch.geometry.file)},
                                     {"drawIndex", literal_number(batch.geometry.draw_index)}})},
        {"material", literal_number(batch.material)},
        {"node", literal_number(batch.node)},
        {"alphaClass", literal_string(batch.alpha_class)},
        {"cullMode", literal_string(batch.cull_mode)},
        {"polygonMode", literal_string(batch.polygon_mode)},
        {"polygonId", literal_number(batch.polygon_id)},
        {"translucentDepthWrite", literal_boolean(batch.translucent_depth_write)},
        {"depthEqual", literal_boolean(batch.depth_equal)},
        {"polygonAlpha", literal_number(batch.polygon_alpha)},
        {"lightMask", literal_number(batch.light_mask)},
        {"fogEnabled", literal_boolean(batch.fog_enabled)},
        {"farClipEnabled", literal_boolean(batch.far_clip_enabled)},
        {"oneDotEnabled", literal_boolean(batch.one_dot_enabled)}};
    if (batch.transform_mode)
        fields.emplace_back("transformMode", literal_string(*batch.transform_mode));
    if (batch.base_transform) {
        std::vector<LiteralValue> values;
        values.reserve(batch.base_transform->size());
        for (double value : *batch.base_transform)
            values.push_back(LiteralValue{value});
        fields.emplace_back("baseTransform", literal_array(std::move(values)));
    }
    return literal_record(std::move(fields));
}

LiteralValue static_model_material(const FieldCellMaterial& material, bool terrain) {
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"id", literal_number(material.id)},
        {"name", literal_string(material.name)},
        {"wrap", literal_record({{"x", literal_string(material.wrap.x)},
                                 {"y", literal_string(material.wrap.y)}})},
        {"flip", literal_record({{"x", literal_boolean(material.flip.x)},
                                 {"y", literal_boolean(material.flip.y)}})},
        {"diffuse", literal_record({{"r", literal_number(material.diffuse.r)},
                                    {"g", literal_number(material.diffuse.g)},
                                    {"b", literal_number(material.diffuse.b)},
                                    {"a", literal_number(material.diffuse.a)}})}};
    // Terrain scene materials carry the texture-matrix fields; building and
    // field-effect static materials never gain them (oracle sceneMaterials).
    if (terrain) {
        fields.emplace_back("texWidth", literal_number(material.tex_width));
        fields.emplace_back("texHeight", literal_number(material.tex_height));
        fields.emplace_back("texMtxMode", literal_number(material.tex_mtx_mode));
    }
    if (material.texture) {
        if (const auto* path = std::get_if<std::string>(&*material.texture)) {
            fields.emplace_back("texture", literal_string(*path));
        } else {
            const auto& texture = std::get<FieldCellTextureReference>(*material.texture);
            std::vector<std::pair<std::string, LiteralValue>> texture_fields{
                {"file", literal_string(texture.file)},
                {"textureName", literal_string(texture.texture_name)}};
            if (texture.palette_name)
                texture_fields.emplace_back("paletteName", literal_string(*texture.palette_name));
            fields.emplace_back("texture", literal_record(std::move(texture_fields)));
        }
    }
    if (material.texture_format)
        fields.emplace_back("textureFormat", literal_number(*material.texture_format));
    if (material.alpha_usage) {
        fields.emplace_back(
            "alphaUsage",
            literal_record({{"hasZero", literal_boolean(material.alpha_usage->has_zero)},
                            {"hasPartial", literal_boolean(material.alpha_usage->has_partial)},
                            {"hasOpaque", literal_boolean(material.alpha_usage->has_opaque)}}));
    }
    if (material.srt) {
        const FieldCellSrt& srt = *material.srt;
        std::vector<std::pair<std::string, LiteralValue>> srt_fields{
            {"transS", literal_number(static_cast<std::uint32_t>(srt.trans_s))},
            {"transT", literal_number(static_cast<std::uint32_t>(srt.trans_t))},
            {"scaleS", literal_number(static_cast<std::uint32_t>(srt.scale_s))},
            {"scaleT", literal_number(static_cast<std::uint32_t>(srt.scale_t))},
            {"transOne", literal_boolean(srt.trans_one)},
            {"rotOne", literal_boolean(srt.rot_one)},
            {"scaleOne", literal_boolean(srt.scale_one)}};
        if (srt.rot)
            srt_fields.emplace_back(
                "rot", literal_record(
                           {{"sin", literal_number(static_cast<std::uint32_t>(srt.rot->sin))},
                            {"cos", literal_number(static_cast<std::uint32_t>(srt.rot->cos))}}));
        fields.emplace_back("srt", literal_record(std::move(srt_fields)));
    }
    if (material.texture_swap) {
        std::vector<LiteralValue> steps;
        steps.reserve(material.texture_swap->steps.size());
        for (const FieldCellTextureSwapStep& step : material.texture_swap->steps) {
            LiteralValue texture;
            if (const auto* path = std::get_if<std::string>(&step.texture)) {
                texture = literal_string(*path);
            } else {
                const auto& reference = std::get<FieldCellTextureReference>(step.texture);
                std::vector<std::pair<std::string, LiteralValue>> texture_fields{
                    {"file", literal_string(reference.file)},
                    {"textureName", literal_string(reference.texture_name)}};
                if (reference.palette_name)
                    texture_fields.emplace_back("paletteName",
                                                literal_string(*reference.palette_name));
                texture = literal_record(std::move(texture_fields));
            }
            steps.push_back(
                literal_record({{"texture", std::move(texture)},
                                {"durationTicks", literal_number(step.duration_ticks)}}));
        }
        fields.emplace_back("textureSwap",
                            literal_record({{"name", literal_string(material.texture_swap->name)},
                                            {"steps", literal_array(std::move(steps))}}));
    }
    return literal_record(std::move(fields));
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
    return literal_record({{"schema", literal_string(std::string(schema_ids::model_schema))},
                           {"key", literal_string(std::string(key))},
                           {"kind", literal_string("static")},
                           {"batches", literal_array(std::move(batches))},
                           {"materials", literal_array(std::move(materials))}});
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
        tracks.push_back(literal_record({{"target", literal_string(target.name)},
                                         {"targetIndex", literal_number(target.index)}}));
        std::vector<LiteralValue> keys;
        keys.reserve(target.keys.size());
        for (const nitro::g3d::PatternKey& key : target.keys)
            keys.push_back(literal_record({{"frame", literal_number(key.frame)},
                                           {"texIdx", literal_number(key.texture_index)},
                                           {"plttIdx", literal_number(key.palette_index)}}));
        targets.push_back(literal_record({{"index", literal_number(target.index)},
                                          {"name", literal_string(target.name)},
                                          {"rate", signed_number_value(target.rate)},
                                          {"keys", literal_array(std::move(keys))}}));
    }
    std::vector<LiteralValue> texture_names;
    texture_names.reserve(animation.texture_names.size());
    for (const std::string& name : animation.texture_names)
        texture_names.push_back(literal_string(name));
    std::vector<LiteralValue> palette_names;
    palette_names.reserve(animation.palette_names.size());
    for (const std::string& name : animation.palette_names)
        palette_names.push_back(literal_string(name));
    return literal_record(
        {{"id", literal_string(std::string(id))},
         {"name", literal_string(animation.name)},
         {"category", literal_string("material")},
         {"kind", literal_string("pattern")},
         {"frameCount", literal_number(animation.frame_count)},
         {"tracks", literal_array(std::move(tracks))},
         {"semanticNames", names_array(semantic_names)},
         {"source", literal_record({{"type", literal_string(source.type)},
                                    {"format", literal_string(source.format)},
                                    {"archive", literal_string(source.archive)},
                                    {"memberId", literal_number(source.member_id)},
                                    {"sha1", literal_string(source.sha1)}})},
         {"compiled", literal_record({{"textureNames", literal_array(std::move(texture_names))},
                                      {"paletteNames", literal_array(std::move(palette_names))},
                                      {"targets", literal_array(std::move(targets))}})}});
}

Result<DynamicModelProjection> compile_pattern_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, const nitro::g3d::PatternAnimation& animation,
    std::string_view clip_id, const AnimationClipSource& clip_source,
    std::string_view geometry_directory, std::string_view texture_directory,
    std::string_view geometry_suffix, std::string_view texture_suffix,
    const nitro::g3d::TexturePack* selector_pack) {
    const LiteralValue clip = compile_pattern_clip(animation, clip_id, clip_source);
    const std::array<LiteralValue, 1> clips{clip};
    return compile_dynamic_model_projection(model_bytes, key, member_id, texture_pack,
                                            geometry_directory, texture_directory, geometry_suffix,
                                            texture_suffix, clips, selector_pack);
}

Result<LiteralValue> compile_srt_clip(const nitro::g3d::SrtAnimation& animation,
                                      std::string_view id, const AnimationClipSource& source,
                                      std::span<const std::string> semantic_names) {
    const auto channel_value =
        [&animation](const nitro::g3d::SrtChannel& channel) -> Result<LiteralValue> {
        if (const auto* constant = std::get_if<std::uint32_t>(&channel))
            return Result<LiteralValue>::success(literal_record(
                {{"source", literal_string("constant")}, {"value", literal_number(*constant)}}));
        const auto& curve = std::get<nitro::g3d::SrtCurve>(channel);
        if (curve.limit != animation.frame_count)
            return Result<LiteralValue>::failure(
                invalid("NSBTA curve limit differs from frame count"));
        std::vector<LiteralValue> keys;
        keys.reserve(curve.keys.size());
        for (std::int64_t key : curve.keys)
            keys.push_back(LiteralValue{static_cast<double>(key)});
        return Result<LiteralValue>::success(
            literal_record({{"source", literal_string("curve")},
                            {"rate", literal_number(curve.rate)},
                            {"limit", literal_number(curve.limit)},
                            {"storage", literal_string(curve.storage)},
                            {"keys", literal_array(std::move(keys))}}));
    };

    std::vector<LiteralValue> tracks;
    std::vector<LiteralValue> targets;
    tracks.reserve(animation.targets.size());
    targets.reserve(animation.targets.size());
    for (const nitro::g3d::SrtTarget& target : animation.targets) {
        tracks.push_back(literal_record({{"target", literal_string(target.name)},
                                         {"targetIndex", literal_number(target.index)}}));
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
        targets.push_back(
            literal_record({{"index", literal_number(target.index)},
                            {"name", literal_string(target.name)},
                            {"channels", literal_record(std::move(channel_fields))}}));
    }
    return Result<LiteralValue>::success(literal_record(
        {{"id", literal_string(std::string(id))},
         {"name", literal_string(animation.name)},
         {"category", literal_string("material")},
         {"kind", literal_string("texsrt")},
         {"frameCount", literal_number(animation.frame_count)},
         {"tracks", literal_array(std::move(tracks))},
         {"semanticNames", names_array(semantic_names)},
         {"source", literal_record({{"type", literal_string(source.type)},
                                    {"format", literal_string(source.format)},
                                    {"archive", literal_string(source.archive)},
                                    {"memberId", literal_number(source.member_id)},
                                    {"sha1", literal_string(source.sha1)}})},
         {"compiled", literal_record({{"targets", literal_array(std::move(targets))}})}}));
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
            return Result<LiteralValue>::success(
                literal_record({{"source", literal_string("model")}}));
        case JointChannelSource::identity:
            return Result<LiteralValue>::success(
                literal_record({{"source", literal_string("identity")}}));
        case JointChannelSource::constant: {
            std::vector<std::pair<std::string, LiteralValue>> fields{
                {"source", literal_string("constant")}, {"value", literal_number(channel.value)}};
            if (scale)
                fields.emplace_back("inverse", literal_number(channel.inverse));
            return Result<LiteralValue>::success(literal_record(std::move(fields)));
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
                keys.push_back(literal_array(std::move(pair)));
            }
            return Result<LiteralValue>::success(literal_record(
                {{"source", literal_string("curve")},
                 {"rate", literal_number(channel.curve->rate)},
                 {"limit", literal_number(channel.curve->limit)},
                 {"storage", literal_string(rotation ? "fx16" : channel.curve->storage)},
                 {"keys", literal_array(std::move(keys))}}));
        }
        }
        return Result<LiteralValue>::failure(invalid("NSBCA channel source is unknown"));
    };
    std::vector<LiteralValue> tracks;
    std::vector<LiteralValue> targets;
    tracks.reserve(animation.targets.size());
    targets.reserve(animation.targets.size());
    for (const nitro::g3d::JointTarget& target : animation.targets) {
        tracks.push_back(literal_record({{"target", literal_number(target.node_index)},
                                         {"targetIndex", literal_number(target.index)}}));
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
        targets.push_back(literal_record(
            {{"nodeIndex", literal_number(target.node_index)},
             {"channels", literal_record({{"trans", literal_record(std::move(translation))},
                                          {"rot", std::move(rotation).value()},
                                          {"scale", literal_record(std::move(scale))}})}}));
    }
    std::vector<LiteralValue> rot_data;
    rot_data.reserve(animation.rot_data.size());
    for (const auto& row : animation.rot_data)
        rot_data.push_back(literal_record({{"control", literal_number(row.control)},
                                           {"a", LiteralValue{static_cast<double>(row.a)}},
                                           {"b", LiteralValue{static_cast<double>(row.b)}}}));
    std::vector<LiteralValue> pivot_data;
    for (const auto& row : animation.pivot_data) {
        std::vector<LiteralValue> values;
        values.reserve(row.size());
        for (const std::int16_t value : row)
            values.push_back(signed_number_value(value));
        pivot_data.push_back(literal_array(std::move(values)));
    }
    return Result<LiteralValue>::success(literal_record(
        {{"id", literal_string(std::string(id))},
         {"name", literal_string(animation.name)},
         {"category", literal_string("joint")},
         {"kind", literal_string("trs")},
         {"frameCount", literal_number(animation.frame_count)},
         {"tracks", literal_array(std::move(tracks))},
         {"semanticNames", names_array(semantic_names)},
         {"source", literal_record({{"type", literal_string(source.type)},
                                    {"format", literal_string(source.format)},
                                    {"archive", literal_string(source.archive)},
                                    {"memberId", literal_number(source.member_id)},
                                    {"sha1", literal_string(source.sha1)}})},
         {"compiled", literal_record({{"anmFlags", literal_number(animation.animation_flags)},
                                      {"rotData", literal_array(std::move(rot_data))},
                                      {"pivotData", literal_array(std::move(pivot_data))},
                                      {"targets", literal_array(std::move(targets))}})}}));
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
        tracks.push_back(literal_record({{"target", literal_string(target.name)},
                                         {"targetIndex", literal_number(target.index)}}));
        std::vector<std::pair<std::string, LiteralValue>> channels;
        channels.reserve(names.size());
        for (std::size_t index = 0; index < names.size(); ++index) {
            const nitro::g3d::MaterialChannel& channel = target.channels[index];
            LiteralValue projected;
            if (channel.source == nitro::g3d::MaterialChannelSource::constant) {
                projected = literal_record({{"source", literal_string("constant")},
                                            {"value", literal_number(channel.value)}});
            } else {
                if (channel.value == 0)
                    return Result<LiteralValue>::failure(
                        invalid("NSBMA curve has a zero key offset"));
                std::vector<LiteralValue> keys;
                keys.reserve(channel.keys.size());
                for (std::uint16_t key : channel.keys)
                    keys.push_back(literal_number(key));
                projected = literal_record({{"source", literal_string("curve")},
                                            {"rate", literal_number(channel.rate)},
                                            {"limit", literal_number(channel.limit)},
                                            {"isAlpha", literal_boolean(channel.alpha)},
                                            {"keys", literal_array(std::move(keys))}});
            }
            channels.emplace_back(names[index], std::move(projected));
        }
        targets.push_back(literal_record({{"index", literal_number(target.index)},
                                          {"name", literal_string(target.name)},
                                          {"channels", literal_record(std::move(channels))}}));
    }
    return Result<LiteralValue>::success(literal_record(
        {{"id", literal_string(std::string(id))},
         {"name", literal_string(animation.name)},
         {"category", literal_string("material")},
         {"kind", literal_string("color")},
         {"frameCount", literal_number(animation.frame_count)},
         {"tracks", literal_array(std::move(tracks))},
         {"semanticNames", names_array(semantic_names)},
         {"source", literal_record({{"type", literal_string(source.type)},
                                    {"format", literal_string(source.format)},
                                    {"archive", literal_string(source.archive)},
                                    {"memberId", literal_number(source.member_id)},
                                    {"sha1", literal_string(source.sha1)}})},
         {"compiled", literal_record({{"targets", literal_array(std::move(targets))}})}}));
}

// Project-owned bank encoders (moved from the Nitro layer):
// texture banks and static-model GX banks are portemon formats,
// not Nintendo formats.
Result<nitro::g3d::EncodedTextureBank>
encode_texture_bank(std::string_view texture_name, std::optional<std::string_view> palette_name,
                    const nitro::g3d::DecodedTexture& texture) {
    using namespace nitro::g3d;
    if (texture_name.empty() || texture_name.size() > 0xffffU ||
        texture_name.find('\0') != std::string_view::npos ||
        (palette_name && (palette_name->empty() || palette_name->size() > 0xffffU ||
                          palette_name->find('\0') != std::string_view::npos)) ||
        texture.width == 0 || texture.height == 0 ||
        texture.rgba.size() != static_cast<std::size_t>(texture.width) * texture.height * 4U)
        return Result<EncodedTextureBank>::failure(
            Error{ErrorCode::invalid_input, "NATIVE_TEXTURE_BANK_BAD_FIELD"});
    const auto u16 = [](std::string& out, std::uint16_t value) {
        out.push_back(static_cast<char>(value & 0xffU));
        out.push_back(static_cast<char>(value >> 8U));
    };
    const auto u32 = [](std::string& out, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            out.push_back(static_cast<char>((value >> (index * 8U)) & 0xffU));
    };
    const std::size_t pixels = static_cast<std::size_t>(texture.width) * texture.height;
    std::unordered_map<std::uint32_t, std::uint8_t> palette_indices;
    std::vector<std::array<std::byte, 4>> palette;
    std::vector<std::byte> indices(pixels);
    bool indexed = true;
    for (std::size_t pixel = 0; pixel < pixels; ++pixel) {
        const std::size_t offset = pixel * 4U;
        const std::uint32_t word =
            std::to_integer<std::uint8_t>(texture.rgba[offset]) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 1U]))
             << 8U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 2U]))
             << 16U) |
            (static_cast<std::uint32_t>(std::to_integer<std::uint8_t>(texture.rgba[offset + 3U]))
             << 24U);
        auto found = palette_indices.find(word);
        if (found == palette_indices.end()) {
            if (palette.size() == 256U) {
                indexed = false;
                break;
            }
            const auto index = static_cast<std::uint8_t>(palette.size());
            palette_indices.emplace(word, index);
            palette.push_back({texture.rgba[offset], texture.rgba[offset + 1U],
                               texture.rgba[offset + 2U], texture.rgba[offset + 3U]});
            found = palette_indices.find(word);
        }
        indices[pixel] = static_cast<std::byte>(found->second);
    }
    std::string raster{"G4IM", 4};
    u16(raster, 1);
    u16(raster, indexed ? 1 : 2);
    u32(raster, texture.width);
    u32(raster, texture.height);
    u32(raster, indexed ? static_cast<std::uint32_t>(palette.size()) : 0U);
    const std::uint32_t payload_size =
        indexed ? static_cast<std::uint32_t>(palette.size() * 4U + pixels)
                : static_cast<std::uint32_t>(pixels * 4U);
    u32(raster, payload_size);
    if (indexed) {
        for (const auto& color : palette)
            for (const std::byte channel : color)
                raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(channel)));
        for (const std::byte index : indices)
            raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(index)));
    } else {
        for (const std::byte channel : texture.rgba)
            raster.push_back(static_cast<char>(std::to_integer<std::uint8_t>(channel)));
    }
    std::string bytes{"G4TX", 4};
    u16(bytes, 2);
    u16(bytes, 0);
    u16(bytes, static_cast<std::uint16_t>(texture_name.size()));
    u16(bytes, static_cast<std::uint16_t>(palette_name ? palette_name->size() : 0));
    u32(bytes, static_cast<std::uint32_t>(raster.size()));
    bytes.append(texture_name);
    if (palette_name)
        bytes.append(*palette_name);
    bytes.append(raster);
    std::string identity{"texdec-v4"};
    identity.append(bytes);
    const auto identity_bytes = std::as_bytes(std::span(identity.data(), identity.size()));
    return Result<EncodedTextureBank>::success(
        EncodedTextureBank{std::move(bytes), codec::sha1_hex(identity_bytes)});
}

template <typename T> static Result<T> bank_failure(std::string code) {
    return Result<T>::failure(Error{ErrorCode::invalid_input, std::move(code)});
}

static void bank_append_u16(std::vector<std::byte>& output, std::uint16_t value) {
    output.push_back(static_cast<std::byte>(value & 0xffU));
    output.push_back(static_cast<std::byte>(value >> 8U));
}

static void bank_append_u32(std::vector<std::byte>& output, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        output.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
}

static void bank_append_u64(std::vector<std::byte>& output, std::uint64_t value) {
    for (std::size_t index = 0; index < 8; ++index)
        output.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
}

static std::size_t bank_align4(std::size_t value) { return (value + 3U) & ~std::size_t{3}; }

struct BankDraw final {
    std::vector<std::byte> vertices;
    std::vector<std::byte> indices;
    std::uint32_t vertex_count;
    std::uint32_t index_count;
    std::uint32_t index_width;
    std::array<double, 9> bounds;
    std::size_t vertex_offset;
    std::size_t index_offset;
};

struct BankTransformedDraw final {
    nitro::gx::Geometry geometry;
    // Reciprocal texel extent applied to the texel-unit UVs when packing.
    std::array<double, 2> uv_scale;
    bool terrain_eligible;
};

nitro::gx::EngineState draw_start_state(const nitro::g3d::MaterialRecord& material,
                                        bool material_reapplied,
                                        const std::optional<nitro::gx::EngineState>& carried) {
    if (carried && !material_reapplied) {
        nitro::gx::EngineState state = *carried;
        for (double& component : state.normal)
            component = static_cast<double>(static_cast<float>(component));
        return state;
    }
    nitro::gx::EngineState seed;
    if ((material.diffuse_ambient_raw & 0x8000U) != 0U) {
        // The field policy clears diffuse ownership, so the seed source is
        // the field diffuse and the bytes come from the raw diffuse word.
        const std::uint16_t diffuse = static_cast<std::uint16_t>(material.diffuse_ambient_raw);
        seed.color = nitro::gx::rgb555_to_rgb888(diffuse);
        seed.color_source = 2;
    }
    return seed;
}

Result<std::vector<DecodedDraw>>
decode_static_draws(std::span<const nitro::g3d::ShapeSource> shapes,
                    std::span<const nitro::g3d::EvaluatedDraw> draws,
                    std::span<const nitro::g3d::MaterialRecord> materials) {
    using namespace nitro::g3d;
    std::vector<DecodedDraw> decoded;
    decoded.reserve(draws.size());
    std::optional<nitro::gx::EngineState> carried;
    for (const EvaluatedDraw& draw : draws) {
        const auto shape =
            std::find_if(shapes.begin(), shapes.end(), [&](const ShapeSource& candidate) {
                return candidate.index == draw.shape_index;
            });
        if (shape == shapes.end())
            return bank_failure<std::vector<DecodedDraw>>("NATIVE_GX_DRAW_SHAPE_NOT_FOUND");
        const auto material =
            std::find_if(materials.begin(), materials.end(), [&](const MaterialRecord& candidate) {
                return candidate.index == draw.material_index;
            });
        if (material == materials.end())
            return bank_failure<std::vector<DecodedDraw>>("NATIVE_GX_DRAW_MATERIAL_NOT_FOUND");
        nitro::gx::DecodeStart start;
        start.state = draw_start_state(*material, draw.material_reapplied, carried);
        start.matrix = single_precision(draw.matrix);
        auto list = nitro::gx::decode_display_list(shape->display_list, start);
        if (!list)
            return Result<std::vector<DecodedDraw>>::failure(list.error());
        carried = list.value().final_state;
        decoded.push_back(DecodedDraw{std::move(list.value().geometry), draw.material_index});
    }
    return Result<std::vector<DecodedDraw>>::success(std::move(decoded));
}

static Result<std::vector<BankTransformedDraw>> transform_bank_draws(
    std::span<const DecodedDraw> draws, std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const std::optional<nitro::g3d::DecodedTexture>> textures, bool conform_terrain) {
    using namespace nitro::g3d;
    std::vector<BankTransformedDraw> transformed_draws;
    transformed_draws.reserve(draws.size());
    for (const DecodedDraw& draw : draws) {
        const auto material =
            std::find_if(materials.begin(), materials.end(), [&](const MaterialRecord& candidate) {
                return candidate.index == draw.material_index;
            });
        if (material == materials.end())
            return bank_failure<std::vector<BankTransformedDraw>>(
                "NATIVE_GX_DRAW_MATERIAL_NOT_FOUND");
        if (draw.material_index >= textures.size())
            return bank_failure<std::vector<BankTransformedDraw>>(
                "NATIVE_GX_TEXTURE_MATERIAL_INDEX_OUT_OF_RANGE");
        const auto& texture_slot = textures[draw.material_index];
        const DecodedTexture* texture = texture_slot ? &*texture_slot : nullptr;
        if (texture && (texture->width == 0 || texture->height == 0))
            return bank_failure<std::vector<BankTransformedDraw>>(
                "NATIVE_GX_TEXTURE_DIMENSIONS_INVALID");
        const std::size_t vertex_count = draw.geometry.vertices.size();
        const std::size_t index_count = draw.geometry.indices.size();
        if (vertex_count == 0 || index_count == 0 || index_count % 3U != 0 ||
            vertex_count > std::numeric_limits<std::uint32_t>::max() ||
            index_count > std::numeric_limits<std::uint32_t>::max())
            return bank_failure<std::vector<BankTransformedDraw>>(
                "NATIVE_GX_DRAW_GEOMETRY_INVALID");
        for (const std::uint32_t index : draw.geometry.indices) {
            if (index >= vertex_count)
                return bank_failure<std::vector<BankTransformedDraw>>(
                    "NATIVE_GX_INDEX_OUT_OF_RANGE");
        }
        nitro::gx::Geometry geometry = draw.geometry;
        // Model units to tiles.
        for (nitro::gx::Vertex& vertex : geometry.vertices)
            for (double& coordinate : vertex.position)
                coordinate *= 1.0 / 16.0;
        const std::uint32_t polygon_attr =
            material->polygon_attribute_raw & material->polygon_attribute_mask;
        const bool terrain_eligible = conform_terrain && ((polygon_attr >> 6U) & 3U) != 0U &&
                                      ((polygon_attr >> 16U) & 31U) != 0U;
        const std::array<double, 2> uv_scale =
            texture ? std::array<double, 2>{1.0 / static_cast<double>(texture->width),
                                            1.0 / static_cast<double>(texture->height)}
                    : std::array<double, 2>{1.0, 1.0};
        transformed_draws.push_back(
            BankTransformedDraw{std::move(geometry), uv_scale, terrain_eligible});
    }
    return Result<std::vector<BankTransformedDraw>>::success(std::move(transformed_draws));
}

Result<std::vector<BankDraw>> static pack_bank_draws(
    std::span<const BankTransformedDraw> transformed_draws) {
    using namespace nitro::g3d;
    std::vector<BankDraw> bank_draws;
    bank_draws.reserve(transformed_draws.size());
    for (const BankTransformedDraw& draw : transformed_draws) {
        const nitro::gx::Geometry& geometry = draw.geometry;
        const std::size_t vertex_count = geometry.vertices.size();
        BankDraw packed{
            {},
            {},
            static_cast<std::uint32_t>(vertex_count),
            static_cast<std::uint32_t>(geometry.indices.size()),
            vertex_count <= 65535U ? 2U : 4U,
            {std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
             std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
             std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(), 0,
             0, 0},
            0,
            0};
        packed.vertices.reserve(vertex_count * 13U * 4U);
        for (const nitro::gx::Vertex& vertex : geometry.vertices) {
            const auto emit_float = [&packed](double value) {
                bank_append_u32(packed.vertices,
                                std::bit_cast<std::uint32_t>(static_cast<float>(value)));
            };
            for (const double value :
                 {vertex.position[0], vertex.position[1], vertex.position[2],
                  vertex.texture_coordinate[0] * draw.uv_scale[0],
                  vertex.texture_coordinate[1] * draw.uv_scale[1], vertex.normal[0],
                  vertex.normal[1], vertex.normal[2], static_cast<double>(vertex.color[0]) / 255.0,
                  static_cast<double>(vertex.color[1]) / 255.0,
                  static_cast<double>(vertex.color[2]) / 255.0,
                  static_cast<double>(vertex.color[3]) / 255.0,
                  static_cast<double>(vertex.color_source)})
                emit_float(value);
            for (std::size_t axis = 0; axis < 3; ++axis) {
                packed.bounds[axis * 2U] =
                    std::min(packed.bounds[axis * 2U], vertex.position[axis]);
                packed.bounds[axis * 2U + 1U] =
                    std::max(packed.bounds[axis * 2U + 1U], vertex.position[axis]);
            }
        }
        for (const std::uint32_t index : geometry.indices) {
            if (index >= vertex_count)
                return bank_failure<std::vector<BankDraw>>("NATIVE_GX_INDEX_OUT_OF_RANGE");
            if (packed.index_width == 2U)
                bank_append_u16(packed.indices, static_cast<std::uint16_t>(index));
            else
                bank_append_u32(packed.indices, index);
        }
        for (std::size_t axis = 0; axis < 3; ++axis)
            packed.bounds[6U + axis] =
                (packed.bounds[axis * 2U] + packed.bounds[axis * 2U + 1U]) / 2.0;
        bank_draws.push_back(std::move(packed));
    }
    return Result<std::vector<BankDraw>>::success(std::move(bank_draws));
}

Result<std::vector<std::byte>> compile_static_model_bank(
    std::span<const DecodedDraw> draws, std::span<const nitro::g3d::MaterialRecord> materials,
    std::span<const std::optional<nitro::g3d::DecodedTexture>> textures, bool conform_terrain) {
    using namespace nitro::g3d;
    auto transformed_draws = transform_bank_draws(draws, materials, textures, conform_terrain);
    if (!transformed_draws)
        return bank_failure<std::vector<std::byte>>(transformed_draws.error().context);
    if (conform_terrain) {
        std::vector<nitro::gx::Geometry*> eligible;
        for (BankTransformedDraw& draw : transformed_draws.value())
            if (draw.terrain_eligible)
                eligible.push_back(&draw.geometry);
        if (eligible.size() > 1) {
            auto conformed =
                ::portemon::runtime::producer::map::conform_terrain_boundaries(eligible);
            if (!conformed)
                return bank_failure<std::vector<std::byte>>(conformed.error().context);
        }
    }
    auto bank_draws = pack_bank_draws(transformed_draws.value());
    if (!bank_draws)
        return bank_failure<std::vector<std::byte>>(bank_draws.error().context);
    std::size_t cursor = bank_align4(16U + bank_draws.value().size() * 92U);
    for (BankDraw& draw : bank_draws.value()) {
        draw.vertex_offset = cursor;
        cursor = bank_align4(cursor + draw.vertices.size());
        draw.index_offset = cursor;
        cursor = bank_align4(cursor + draw.indices.size());
    }
    if (cursor > std::numeric_limits<std::uint32_t>::max())
        return bank_failure<std::vector<std::byte>>("NATIVE_GX_BANK_TOO_LARGE");
    std::vector<std::byte> output;
    output.reserve(cursor);
    output.insert(output.end(), {std::byte{'G'}, std::byte{'4'}, std::byte{'G'}, std::byte{'X'}});
    bank_append_u16(output, 3);
    bank_append_u16(output, 0);
    bank_append_u32(output, static_cast<std::uint32_t>(cursor));
    bank_append_u32(output, static_cast<std::uint32_t>(bank_draws.value().size()));
    for (const BankDraw& draw : bank_draws.value()) {
        bank_append_u32(output, draw.vertex_count);
        bank_append_u32(output, draw.index_count);
        bank_append_u32(output, draw.index_width);
        bank_append_u32(output, static_cast<std::uint32_t>(draw.vertex_offset));
        bank_append_u32(output, static_cast<std::uint32_t>(draw.index_offset));
        for (const double bound : draw.bounds)
            bank_append_u64(output, std::bit_cast<std::uint64_t>(bound));
    }
    output.resize(bank_align4(output.size()));
    for (const BankDraw& draw : bank_draws.value()) {
        output.insert(output.end(), draw.vertices.begin(), draw.vertices.end());
        output.resize(bank_align4(output.size()));
        output.insert(output.end(), draw.indices.begin(), draw.indices.end());
        output.resize(bank_align4(output.size()));
    }
    assert(output.size() == cursor);
    return Result<std::vector<std::byte>>::success(std::move(output));
}

} // namespace portemon::runtime::producer::model
