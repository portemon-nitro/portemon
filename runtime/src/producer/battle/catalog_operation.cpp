// Catalog-resource operation arms: closed-kind decode of one member
// into its staged payload, format and geometry records.
#include "runtime/src/producer/battle/catalog_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/particle.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <map>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {
namespace {

const char* catalog_kind_name(G2dCatalogKind kind) {
    switch (kind) {
    case G2dCatalogKind::palette:
        return "palette";
    case G2dCatalogKind::texture:
        return "texture";
    case G2dCatalogKind::map:
        return "map";
    case G2dCatalogKind::cell:
        return "cell";
    case G2dCatalogKind::animation:
        return "animation";
    case G2dCatalogKind::particle:
        return "particle";
    case G2dCatalogKind::trainer_offsets:
        return "trainer-offsets";
    case G2dCatalogKind::trainer_pairs:
        return "trainer-pairs";
    }
    return "palette";
}

using Literal = LiteralValue;

[[nodiscard]] Literal catalog_obj_mode_name(std::uint8_t mode) {
    switch (mode) {
    case 0U:
        return literal_string("normal");
    case 1U:
        return literal_string("translucent");
    case 2U:
        return literal_string("window");
    default:
        return literal_string("bitmap");
    }
}

[[nodiscard]] Literal catalog_cell_table(const g2d::CellBank& bank) {
    std::vector<Literal> cells;
    for (const g2d::Cell& cell : bank.cells) {
        std::vector<Literal> objs;
        objs.reserve(cell.objects.size());
        for (const g2d::CellObject& obj : cell.objects)
            objs.push_back(literal_record(
                {{"x", literal_number(obj.x)},
                 {"y", literal_number(obj.y)},
                 {"tile", literal_number(obj.tile)},
                 {"flipH", literal_boolean(obj.flip_h)},
                 {"flipV", literal_boolean(obj.flip_v)},
                 {"palette", literal_number(obj.palette)},
                 {"shape", literal_number(obj.shape)},
                 {"size", literal_number(obj.size)},
                 {"width", literal_number(obj.width)},
                 {"height", literal_number(obj.height)},
                 {"affine", literal_boolean(obj.affine)},
                 {"disabled", literal_boolean(obj.disabled)},
                 {"objMode", catalog_obj_mode_name(obj.mode)},
                 {"mosaic", literal_boolean(obj.mosaic)},
                 {"colorMode", literal_string(obj.color_256 ? "256-color" : "16-color")},
                 {"priority", literal_number(obj.priority)}}));
        cells.push_back(literal_record({{"objs", literal_array(std::move(objs))}}));
    }
    return literal_array(std::move(cells));
}

[[nodiscard]] Literal catalog_cell_bounds_geometry(const g2d::CellBank& bank) {
    std::vector<Literal> bounds;
    for (const g2d::Cell& cell : bank.cells) {
        bool first = true;
        std::int32_t min_x = 0;
        std::int32_t min_y = 0;
        std::int32_t max_x = 0;
        std::int32_t max_y = 0;
        for (const g2d::CellObject& obj : cell.objects) {
            const std::int32_t x0 = obj.x;
            const std::int32_t y0 = obj.y;
            const std::int32_t x1 = obj.x + static_cast<std::int32_t>(obj.width);
            const std::int32_t y1 = obj.y + static_cast<std::int32_t>(obj.height);
            if (first) {
                min_x = x0;
                min_y = y0;
                max_x = x1;
                max_y = y1;
                first = false;
            } else {
                min_x = std::min(min_x, x0);
                min_y = std::min(min_y, y0);
                max_x = std::max(max_x, x1);
                max_y = std::max(max_y, y1);
            }
        }
        if (first) {
            bounds.push_back(literal_record({{"x", literal_number(0)},
                                             {"y", literal_number(0)},
                                             {"width", literal_number(0)},
                                             {"height", literal_number(0)}}));
        } else {
            bounds.push_back(literal_record({{"x", literal_number(min_x)},
                                             {"y", literal_number(min_y)},
                                             {"width", literal_number(max_x - min_x)},
                                             {"height", literal_number(max_y - min_y)}}));
        }
    }
    return literal_record(
        {{"cellCount", literal_number(static_cast<std::uint32_t>(bank.cells.size()))},
         {"bounds", literal_array(std::move(bounds))}});
}

// Transition cell normalization: source 32-byte NCER OBJ tile units
// convert to decoded character-tile indices at the sibling character
// depth's scale; scaled tiles past the u16 range reject.
[[nodiscard]] Result<std::monostate> normalize_catalog_cells(g2d::CellBank& cells,
                                                             std::uint32_t depth) {
    const std::uint32_t mapping = cells.mapping;
    if (mapping > 3U || (depth != 3U && depth != 4U))
        return Result<std::monostate>::failure(
            invalid("catalog-resource transition cell mapping is invalid"));
    const std::uint32_t scale =
        depth == 3U ? (1U << mapping) : (mapping >= 1U ? (1U << (mapping - 1U)) : 1U);
    for (g2d::Cell& cell : cells.cells) {
        for (g2d::CellObject& obj : cell.objects) {
            const std::uint32_t scaled = static_cast<std::uint32_t>(obj.tile) * scale;
            if (scaled > 65535U)
                return Result<std::monostate>::failure(
                    invalid("catalog-resource transition cell tile is out of range"));
            obj.tile = static_cast<std::uint16_t>(scaled);
        }
    }
    return Result<std::monostate>::success();
}

struct DecodedCatalog final {
    std::string format;
    Literal geometry;
    Literal payload;
};

} // namespace

namespace {

[[nodiscard]] bool catalog_kind_from_name(const std::string& kind, G2dCatalogKind& parsed) {
    if (kind == "palette")
        parsed = G2dCatalogKind::palette;
    else if (kind == "texture")
        parsed = G2dCatalogKind::texture;
    else if (kind == "map")
        parsed = G2dCatalogKind::map;
    else if (kind == "cell")
        parsed = G2dCatalogKind::cell;
    else if (kind == "animation")
        parsed = G2dCatalogKind::animation;
    else if (kind == "particle")
        parsed = G2dCatalogKind::particle;
    else if (kind == "trainer-offsets")
        parsed = G2dCatalogKind::trainer_offsets;
    else if (kind == "trainer-pairs")
        parsed = G2dCatalogKind::trainer_pairs;
    else
        return false;
    return true;
}

} // namespace

namespace {

[[nodiscard]] Result<std::optional<SelectorIdOutput>>
decode_catalog_resources_binding(const InputValue& outputs) {
    if (empty_record(outputs))
        return Result<std::optional<SelectorIdOutput>>::success(std::nullopt);
    if (!exact_fields(outputs, {"resources"}))
        return Result<std::optional<SelectorIdOutput>>::failure(
            invalid("catalog-resource outputs are invalid"));
    const InputValue* binding = field(outputs.as_table(), "resources");
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}))
        return Result<std::optional<SelectorIdOutput>>::failure(
            invalid("catalog-resource outputs are invalid"));
    const auto& binding_table = binding->as_table();
    const InputValue* kind = field(binding_table, "kind");
    SelectorIdOutput parsed;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
        !input_string(field(binding_table, "directory"), parsed.directory) ||
        !input_string(field(binding_table, "suffix"), parsed.suffix) ||
        !(parsed.directory.starts_with("assets/generated/") ||
          parsed.directory.starts_with("data/generated/")) ||
        !parsed.directory.ends_with('/') || parsed.suffix.empty() || parsed.suffix.front() != '.' ||
        parsed.suffix.find('/') != std::string::npos ||
        !valid_generated_file_path(parsed.directory + "key" + parsed.suffix))
        return Result<std::optional<SelectorIdOutput>>::failure(
            invalid("catalog-resource outputs are invalid"));
    return Result<std::optional<SelectorIdOutput>>::success(std::move(parsed));
}

} // namespace

Result<Operation> decode_g2d_catalog_resource(const InputValue& sources,
                                              const InputValue& parameters,
                                              const InputValue& outputs) {
    auto resources_binding = decode_catalog_resources_binding(outputs);
    if (!resources_binding)
        return Result<Operation>::failure(resources_binding.error());
    if (field(parameters.as_table(), "selections") != nullptr) {
        if (!exact_fields(sources, {"archive"}) || !exact_fields(parameters, {"selections"}))
            return Result<Operation>::failure(invalid("catalog-resource inputs are invalid"));
        G2dCatalogResourceOperation operation;
        auto archive = decode_raster_source(*field(sources.as_table(), "archive"));
        if (!archive || !archive.value().rom_source || archive.value().rom_source->member_id)
            return Result<Operation>::failure(
                invalid("catalog-resource archive source is invalid"));
        operation.resource = std::move(archive).value();
        std::vector<const InputValue*> selection_values;
        if (!input_array(field(parameters.as_table(), "selections"), selection_values) ||
            selection_values.empty() || selection_values.size() > 512U)
            return Result<Operation>::failure(invalid("catalog-resource selections are invalid"));
        std::set<std::string> keys;
        for (const InputValue* selection_value : selection_values) {
            if (!optional_fields(*selection_value,
                                 {"key", "kind", "memberId", "normalizeDepth", "normalizeSibling",
                                  "publishContentKey"},
                                 {"key", "kind", "memberId"}))
                return Result<Operation>::failure(
                    invalid("catalog-resource selection fields are invalid"));
            G2dCatalogSelection selection;
            const InputValue* key_value = field(selection_value->as_table(), "key");
            const InputValue* kind_value = field(selection_value->as_table(), "kind");
            if (key_value == nullptr || !key_value->is_string() || key_value->as_string().empty() ||
                !keys.insert(key_value->as_string()).second || kind_value == nullptr ||
                !kind_value->is_string() ||
                !catalog_kind_from_name(kind_value->as_string(), selection.kind) ||
                !input_u32(field(selection_value->as_table(), "memberId"), selection.member_id))
                return Result<Operation>::failure(invalid("catalog-resource selection is invalid"));
            selection.key = key_value->as_string();
            if (const InputValue* depth_value =
                    field(selection_value->as_table(), "normalizeDepth")) {
                std::uint32_t depth = 0;
                if (!input_u32(depth_value, depth) || (depth != 3U && depth != 4U) ||
                    selection.kind != G2dCatalogKind::cell ||
                    field(selection_value->as_table(), "normalizeSibling") != nullptr)
                    return Result<Operation>::failure(
                        invalid("catalog-resource normalize depth is invalid"));
                selection.normalize_depth = depth;
            }
            if (const InputValue* publish_value =
                    field(selection_value->as_table(), "publishContentKey")) {
                if (!input_boolean(publish_value, selection.publish_content_key) ||
                    !selection.publish_content_key)
                    return Result<Operation>::failure(
                        invalid("catalog-resource publish content key is invalid"));
            }
            if (const InputValue* sibling_value =
                    field(selection_value->as_table(), "normalizeSibling")) {
                std::string sibling;
                if (!input_string(sibling_value, sibling) || sibling.empty() ||
                    selection.kind != G2dCatalogKind::cell)
                    return Result<Operation>::failure(
                        invalid("catalog-resource normalize sibling is invalid"));
                selection.normalize_sibling_key = std::move(sibling);
            }
            operation.selections.push_back(std::move(selection));
        }
        operation.resources_output = std::move(resources_binding).value();
        return Result<Operation>::success(Operation{std::move(operation)});
    }
    if (!exact_fields(sources, {"resource"}) ||
        !optional_fields(parameters, {"kind", "normalizeDepth", "resourceKey"}, {"kind"}))
        return Result<Operation>::failure(invalid("catalog-resource inputs are invalid"));
    G2dCatalogResourceOperation operation;
    auto resource = decode_raster_source(*field(sources.as_table(), "resource"));
    if (!resource)
        return Result<Operation>::failure(resource.error());
    operation.resource = std::move(resource).value();
    const InputValue* kind_value = field(parameters.as_table(), "kind");
    if (kind_value == nullptr || !kind_value->is_string())
        return Result<Operation>::failure(invalid("catalog-resource kind is invalid"));
    const std::string& kind = kind_value->as_string();
    if (!catalog_kind_from_name(kind, operation.kind))
        return Result<Operation>::failure(invalid("catalog-resource kind is unknown"));
    if (const InputValue* depth_value = field(parameters.as_table(), "normalizeDepth")) {
        std::uint32_t depth = 0;
        if (!input_u32(depth_value, depth) || (depth != 3U && depth != 4U) ||
            operation.kind != G2dCatalogKind::cell)
            return Result<Operation>::failure(
                invalid("catalog-resource normalize depth is invalid"));
        operation.normalize_depth = depth;
    }
    if (const InputValue* key_value = field(parameters.as_table(), "resourceKey")) {
        std::string key;
        if (!input_string(key_value, key) || key.empty() || key.size() > 512U)
            return Result<Operation>::failure(invalid("catalog-resource key is invalid"));
        operation.resource_key = std::move(key);
    }
    operation.resources_output = std::move(resources_binding).value();
    if (operation.resources_output.has_value() != operation.resource_key.has_value())
        return Result<Operation>::failure(invalid("catalog-resource inputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate>
validate_g2d_catalog_resource_result(const G2dCatalogResourceOperation& catalog_operation,
                                     const OperationResult& result) {
    const auto identity_ok = [](const std::string& identity) {
        return identity.size() == 40U &&
               std::all_of(identity.begin(), identity.end(), [](unsigned char character) {
                   return (character >= '0' && character <= '9') ||
                          (character >= 'a' && character <= 'f');
               });
    };
    const auto is_table_value = [](const LiteralValue& value) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        return table != nullptr && *table != nullptr;
    };
    if (!catalog_operation.selections.empty()) {
        const auto* multi = std::get_if<G2dCatalogResourcesResult>(&result);
        if (multi == nullptr || multi->resources.size() != catalog_operation.selections.size())
            return Result<std::monostate>::failure(invalid("catalog-resource result is invalid"));
        for (std::size_t index = 0; index < multi->resources.size(); ++index) {
            const auto& entry = multi->resources[index];
            const auto& selection = catalog_operation.selections[index];
            if (entry.key != selection.key || entry.kind != catalog_kind_name(selection.kind) ||
                !identity_ok(entry.content_identity) || entry.format.empty() ||
                !is_table_value(entry.geometry) || !is_table_value(entry.payload))
                return Result<std::monostate>::failure(
                    invalid("catalog-resource result is invalid"));
        }
        return Result<std::monostate>::success();
    }
    const auto* catalog_result = std::get_if<G2dCatalogResourceResult>(&result);
    const auto is_table = [](const LiteralValue& value) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
        return table != nullptr && *table != nullptr;
    };
    const bool identity_valid =
        catalog_result != nullptr && catalog_result->content_identity.size() == 40U &&
        std::all_of(catalog_result->content_identity.begin(),
                    catalog_result->content_identity.end(), [](unsigned char character) {
                        return (character >= '0' && character <= '9') ||
                               (character >= 'a' && character <= 'f');
                    });
    if (catalog_result == nullptr ||
        catalog_result->kind != catalog_kind_name(catalog_operation.kind) || !identity_valid ||
        catalog_result->format.empty() || !is_table(catalog_result->geometry) ||
        !is_table(catalog_result->payload))
        return Result<std::monostate>::failure(invalid("catalog-resource result is invalid"));
    return Result<std::monostate>::success();
}

[[nodiscard]] Result<DecodedCatalog>
decode_catalog_member(G2dCatalogKind kind, const std::span<const std::byte> bytes,
                      const std::optional<std::uint32_t>& normalize_depth) {
    DecodedCatalog decoded;
    switch (kind) {
    case G2dCatalogKind::palette: {
        auto palette = nitro::g2d::decode_nclr(bytes);
        if (!palette)
            return Result<DecodedCatalog>::failure(palette.error());
        std::vector<Literal> colors;
        for (const nitro::g2d::RgbColor& color : palette.value().colors)
            colors.push_back(
                literal_record({{"r", literal_number(static_cast<std::uint8_t>(color.r))},
                                {"g", literal_number(static_cast<std::uint8_t>(color.g))},
                                {"b", literal_number(static_cast<std::uint8_t>(color.b))}}));
        decoded =
            DecodedCatalog{"nitro-palette-rgb888-v1",
                           literal_record({{"colorCount", literal_number(static_cast<std::uint32_t>(
                                                              palette.value().colors.size()))}}),
                           literal_record({{"colors", literal_array(std::move(colors))}})};
        break;
    }
    case G2dCatalogKind::texture: {
        auto characters = nitro::g2d::decode_ncgr(bytes);
        if (!characters)
            return Result<DecodedCatalog>::failure(characters.error());
        const std::uint32_t tile_bytes = characters.value().depth == 3U ? 32U : 64U;
        std::string tiles(
            static_cast<const char*>(static_cast<const void*>(characters.value().tiles.data())),
            characters.value().tiles.size());
        decoded = DecodedCatalog{
            characters.value().depth == 3U ? "nitro-char-4bpp-v1" : "nitro-char-8bpp-v1",
            literal_record({{"depth", literal_number(characters.value().depth)},
                            {"tileCount", literal_number(static_cast<std::uint32_t>(tiles.size() /
                                                                                    tile_bytes))}}),
            literal_record({{"depth", literal_number(characters.value().depth)},
                            {"tiles", literal_string(std::move(tiles))}})};
        break;
    }
    case G2dCatalogKind::map: {
        auto screen = nitro::g2d::decode_nscr(bytes);
        if (!screen)
            return Result<DecodedCatalog>::failure(screen.error());
        std::vector<Literal> entries;
        for (const nitro::g2d::NscrEntry& entry : screen.value().entries)
            entries.push_back(literal_record({{"tile", literal_number(entry.tile)},
                                              {"flipH", literal_boolean(entry.flip_h)},
                                              {"flipV", literal_boolean(entry.flip_v)},
                                              {"palette", literal_number(entry.palette)}}));
        decoded = DecodedCatalog{
            "nitro-bg-map-v1",
            literal_record({{"width", literal_number(screen.value().width)},
                            {"height", literal_number(screen.value().height)},
                            {"entryCount", literal_number(static_cast<std::uint32_t>(
                                               screen.value().entries.size()))}}),
            literal_record({{"width", literal_number(screen.value().width)},
                            {"height", literal_number(screen.value().height)},
                            {"entries", literal_array(std::move(entries))},
                            {"colorMode", literal_number(screen.value().color_mode)}})};
        break;
    }
    case G2dCatalogKind::cell: {
        auto cells = g2d::decode_cell_bank(bytes);
        if (!cells)
            return Result<DecodedCatalog>::failure(cells.error());
        if (normalize_depth) {
            auto normalized = normalize_catalog_cells(cells.value(), *normalize_depth);
            if (!normalized)
                return Result<DecodedCatalog>::failure(normalized.error());
        }
        decoded = DecodedCatalog{"nitro-obj-cells-v1", catalog_cell_bounds_geometry(cells.value()),
                                 literal_record({{"cells", catalog_cell_table(cells.value())}})};
        break;
    }
    case G2dCatalogKind::animation: {
        auto bank = g2d::decode_animation_bank(bytes);
        if (!bank)
            return Result<DecodedCatalog>::failure(bank.error());
        std::vector<Literal> anims;
        std::uint64_t frame_count = 0;
        for (const g2d::AnimationSequence& animation : bank.value()) {
            frame_count += animation.frames.size();
            std::vector<Literal> frames;
            frames.reserve(animation.frames.size());
            for (const g2d::AnimationFrame& frame : animation.frames)
                frames.push_back(literal_record({{"cell", literal_number(frame.cell)},
                                                 {"duration", literal_number(frame.duration)},
                                                 {"element", literal_string(frame.element)},
                                                 {"translateX", literal_number(frame.translate_x)},
                                                 {"translateY", literal_number(frame.translate_y)},
                                                 {"scaleX", literal_number(frame.scale_x)},
                                                 {"scaleY", literal_number(frame.scale_y)},
                                                 {"rotation", literal_number(frame.rotation)}}));
            anims.push_back(literal_record(
                {{"frames", literal_array(std::move(frames))},
                 {"animationType", literal_number(animation.animation_type)},
                 {"cellType", literal_number(animation.cell_type)},
                 {"playMode", literal_string(animation.play_mode)},
                 {"loopStartFrameIdx", literal_number(animation.loop_start_frame_idx)}}));
        }
        decoded = DecodedCatalog{
            "nitro-obj-animation-v1",
            literal_record({{"animationCount",
                             literal_number(static_cast<std::uint32_t>(bank.value().size()))},
                            {"frameCount", literal_number(static_cast<double>(frame_count))},
                            {"durationUnit", literal_string("native-frame")}}),
            literal_record({{"anims", literal_array(std::move(anims))}})};
        break;
    }
    case G2dCatalogKind::particle: {
        auto compiled = particle::compile_embedded(bytes);
        if (!compiled)
            return Result<DecodedCatalog>::failure(compiled.error());
        const auto table_size = [](const Literal& value) {
            const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
            return table != nullptr && *table != nullptr
                       ? static_cast<std::uint32_t>((*table)->entries.size())
                       : 0U;
        };
        decoded = DecodedCatalog{
            "spl-emitter-set-v1",
            literal_record(
                {{"emitterCount", literal_number(table_size(compiled.value().emitters))},
                 {"textureCount", literal_number(table_size(compiled.value().textures))}}),
            literal_record({{"emitters", std::move(compiled.value().emitters)},
                            {"textures", std::move(compiled.value().textures)}})};
        break;
    }
    case G2dCatalogKind::trainer_offsets: {
        if (bytes.size() % 2U != 0U)
            return Result<DecodedCatalog>::failure(
                invalid("catalog trainer offsets have an invalid record width"));
        std::vector<Literal> offsets;
        for (std::size_t at = 0; at + 1U < bytes.size(); at += 2U) {
            const std::uint32_t value = std::to_integer<unsigned>(bytes[at]) |
                                        (std::to_integer<unsigned>(bytes[at + 1U]) << 8U);
            offsets.push_back(literal_number(value));
        }
        const std::uint32_t count = static_cast<std::uint32_t>(offsets.size());
        decoded = DecodedCatalog{
            "hgss-trainer-message-offsets-v1",
            literal_record({{"recordCount", literal_number(count)}}),
            literal_record({{"format", literal_string("HGSS_TRAINER_MESSAGE_OFFSETS")},
                            {"offsets", literal_array(std::move(offsets))}})};
        break;
    }
    case G2dCatalogKind::trainer_pairs: {
        if (bytes.size() % 4U != 0U)
            return Result<DecodedCatalog>::failure(
                invalid("catalog trainer pairs have an invalid record width"));
        std::vector<Literal> records;
        for (std::size_t at = 0; at + 3U < bytes.size(); at += 4U) {
            const auto word = [&bytes](std::size_t offset) {
                return std::to_integer<unsigned>(bytes[offset]) |
                       (std::to_integer<unsigned>(bytes[offset + 1U]) << 8U);
            };
            records.push_back(literal_record({{"trainerIndex", literal_number(word(at))},
                                              {"messageKind", literal_number(word(at + 2U))}}));
        }
        const std::uint32_t count = static_cast<std::uint32_t>(records.size());
        decoded =
            DecodedCatalog{"hgss-trainer-message-pairs-v1",
                           literal_record({{"recordCount", literal_number(count)}}),
                           literal_record({{"format", literal_string("HGSS_TRAINER_MESSAGE_PAIRS")},
                                           {"records", literal_array(std::move(records))}})};
        break;
    }
    }
    return Result<DecodedCatalog>::success(std::move(decoded));
}

Result<PreparedArtifact>
execute_g2d_catalog_resource(const G2dCatalogResourceOperation& catalog_operation,
                             OperationExecutionContext context) {
    if (!catalog_operation.selections.empty()) {
        if (!catalog_operation.resource.rom_source ||
            catalog_operation.resource.rom_source->member_id)
            return Result<PreparedArtifact>::failure(
                invalid("catalog-resource source owner is unavailable"));
        G2dCatalogResourcesResult multi_result;
        std::map<std::string, std::uint32_t> sibling_depths;
        for (const G2dCatalogSelection& selection : catalog_operation.selections) {
            auto read = rom::read_narc_member(context.source_owner,
                                              catalog_operation.resource.rom_source->path,
                                              selection.member_id, context.accounting);
            if (!read)
                return Result<PreparedArtifact>::failure(read.error());
            const std::string identity = codec::sha1_hex(read.value()->bytes());
            auto plain_result = decompress_g2d_source(
                read.value(), catalog_operation.resource.rom_source->lz10_mode, context.accounting);
            if (!plain_result)
                return Result<PreparedArtifact>::failure(plain_result.error());
            const storage::ImmutableBuffer plain = std::move(plain_result).value();
            std::optional<std::uint32_t> effective_depth = selection.normalize_depth;
            if (selection.normalize_sibling_key) {
                const auto found = sibling_depths.find(*selection.normalize_sibling_key);
                if (found == sibling_depths.end())
                    return Result<PreparedArtifact>::failure(
                        invalid("catalog-resource normalize sibling is unavailable"));
                effective_depth = found->second;
            }
            auto decoded_result =
                decode_catalog_member(selection.kind, plain->bytes(), effective_depth);
            if (!decoded_result)
                return Result<PreparedArtifact>::failure(decoded_result.error());
            if (selection.kind == G2dCatalogKind::texture) {
                const auto* depth_field =
                    literal_field_value(decoded_result.value().geometry, "depth");
                if (depth_field == nullptr || !std::holds_alternative<double>(depth_field->value))
                    return Result<PreparedArtifact>::failure(
                        invalid("catalog-resource texture depth is unavailable"));
                sibling_depths[selection.key] =
                    static_cast<std::uint32_t>(std::get<double>(depth_field->value));
            }
            DecodedCatalog decoded = std::move(decoded_result).value();
            multi_result.resources.push_back(G2dCatalogResourceEntryResult{
                selection.key, catalog_kind_name(selection.kind), identity,
                std::move(decoded.format), std::move(decoded.geometry),
                std::move(decoded.payload)});
        }
        std::vector<PreparedOutput> outputs;
        std::vector<std::string> published_paths;
        if (catalog_operation.resources_output) {
            for (std::size_t entry_index = 0; entry_index < multi_result.resources.size();
                 ++entry_index) {
                const G2dCatalogResourceEntryResult& entry = multi_result.resources[entry_index];
                auto encoded = codec::encode_lua_data(entry.payload);
                if (!encoded)
                    return Result<PreparedArtifact>::failure(encoded.error());
                auto buffer = make_buffer(encoded.value(), context.accounting);
                if (!buffer)
                    return Result<PreparedArtifact>::failure(buffer.error());
                auto blob =
                    storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
                if (!blob)
                    return Result<PreparedArtifact>::failure(blob.error());
                const G2dCatalogSelection& published_selection =
                    catalog_operation.selections[entry_index];
                std::string path = catalog_operation.resources_output->directory +
                                   (published_selection.publish_content_key
                                        ? entry.kind + "/" + entry.content_identity
                                        : entry.key) +
                                   catalog_operation.resources_output->suffix;
                published_paths.push_back(path);
                outputs.push_back(PreparedOutput{std::move(path), std::move(blob).value()});
            }
        }
        OperationResult operation_result{std::move(multi_result)};
        auto valid_result = validate_operation_result(context.operation, operation_result);
        if (!valid_result)
            return Result<PreparedArtifact>::failure(valid_result.error());
        auto valid_paths = validate_operation_result_paths(operation_result, published_paths);
        if (!valid_paths)
            return Result<PreparedArtifact>::failure(valid_paths.error());
        return Result<PreparedArtifact>::success(
            PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                             std::move(operation_result)});
    }
    storage::ImmutableBuffer stored;
    if (catalog_operation.resource.rom_source) {
        auto read =
            catalog_operation.resource.rom_source->member_id
                ? rom::read_narc_member(
                      context.source_owner, catalog_operation.resource.rom_source->path,
                      *catalog_operation.resource.rom_source->member_id, context.accounting)
                : rom::read_file(context.source_owner, catalog_operation.resource.rom_source->path,
                                 context.accounting);
        if (!read)
            return Result<PreparedArtifact>::failure(read.error());
        stored = std::move(read).value();
    } else if (catalog_operation.resource.bytes) {
        stored = catalog_operation.resource.bytes;
    } else {
        return Result<PreparedArtifact>::failure(
            invalid("catalog-resource source owner is unavailable"));
    }
    const std::string identity = codec::sha1_hex(stored->bytes());
    auto plain_result =
        catalog_operation.resource.rom_source
            ? decompress_g2d_source(stored, catalog_operation.resource.rom_source->lz10_mode,
                                    context.accounting)
            : Result<storage::ImmutableBuffer>::success(stored);
    if (!plain_result)
        return Result<PreparedArtifact>::failure(plain_result.error());
    const storage::ImmutableBuffer plain = std::move(plain_result).value();
    const std::span<const std::byte> bytes = plain->bytes();
    auto decoded_result =
        decode_catalog_member(catalog_operation.kind, bytes, catalog_operation.normalize_depth);
    if (!decoded_result)
        return Result<PreparedArtifact>::failure(decoded_result.error());
    DecodedCatalog decoded = std::move(decoded_result).value();
    G2dCatalogResourceResult result{catalog_kind_name(catalog_operation.kind), identity,
                                    std::move(decoded.format), std::move(decoded.geometry),
                                    std::move(decoded.payload)};
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> published_paths;
    if (catalog_operation.resources_output) {
        auto encoded = codec::encode_lua_data(result.payload);
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        auto buffer = make_buffer(encoded.value(), context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        std::string path = catalog_operation.resources_output->directory +
                           *catalog_operation.resource_key +
                           catalog_operation.resources_output->suffix;
        published_paths.push_back(path);
        outputs.push_back(PreparedOutput{std::move(path), std::move(blob).value()});
    }
    OperationResult operation_result{std::move(result)};
    auto valid_result = validate_operation_result(context.operation, operation_result);
    if (!valid_result)
        return Result<PreparedArtifact>::failure(valid_result.error());
    auto valid_paths = validate_operation_result_paths(operation_result, published_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

} // namespace portemon::runtime::producer::operation_detail
