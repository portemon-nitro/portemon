// Developer ROM inspection: cartridge, file, NARC member, overlay, and
// ARM9 projections over a verified source. Member summaries are derived
// from the detail structures decoded here, never decoded twice.
#include "runtime/src/rom/source.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/rom/overlay.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::rom {
namespace {
const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}

// A shape's display list decoded standalone, in model space, under a literal
// colour state: the inspection shows the geometry, not any field material's
// colouring.
struct InspectedShape final {
    std::uint32_t index;
    std::string name;
    nitro::gx::Geometry geometry;
};

Result<std::vector<InspectedShape>> inspect_shapes(const nitro::g3d::ModelReference& model,
                                                   std::uint32_t shape_offset) {
    auto sources = nitro::g3d::decode_model_shape_sources(model, shape_offset);
    if (!sources)
        return Result<std::vector<InspectedShape>>::failure(sources.error());
    nitro::gx::DecodeStart start;
    start.state.color_source = 0;
    std::vector<InspectedShape> shapes;
    shapes.reserve(sources.value().size());
    for (const auto& source : sources.value()) {
        auto decoded = nitro::gx::decode_display_list(source.display_list, start);
        if (!decoded)
            return Result<std::vector<InspectedShape>>::failure(decoded.error());
        shapes.push_back(
            InspectedShape{source.index, source.name, std::move(decoded.value().geometry)});
    }
    return Result<std::vector<InspectedShape>>::success(std::move(shapes));
}

struct NsbmdProjection final {
    MemberDetailInspection::NsbmdStructure structure;
    MemberInspection::NsbmdSummary summary;
};

Result<NsbmdProjection> project_nsbmd(std::span<const std::byte> bytes) {
    auto file = nitro::g3d::decode_file(bytes, "BMD0");
    if (!file)
        return Result<NsbmdProjection>::failure(file.error());
    auto model_refs = nitro::g3d::decode_mdl0_models(file.value());
    if (!model_refs)
        return Result<NsbmdProjection>::failure(model_refs.error());

    MemberDetailInspection::NsbmdStructure structure{
        static_cast<std::uint32_t>(model_refs.value().size()), {}};
    MemberInspection::NsbmdSummary summary{
        static_cast<std::uint32_t>(model_refs.value().size()), 0, 0, 0, 0, 0};
    structure.models.reserve(model_refs.value().size());
    for (const auto& reference : model_refs.value()) {
        auto header = nitro::g3d::decode_model_header_info(reference);
        if (!header)
            return Result<NsbmdProjection>::failure(header.error());
        auto nodes = nitro::g3d::decode_model_nodes(reference, header.value().info.scaling_rule);
        if (!nodes)
            return Result<NsbmdProjection>::failure(nodes.error());
        auto materials =
            nitro::g3d::decode_model_materials(reference, header.value().material_offset);
        if (!materials)
            return Result<NsbmdProjection>::failure(materials.error());
        auto shapes = inspect_shapes(reference, header.value().shape_offset);
        if (!shapes)
            return Result<NsbmdProjection>::failure(shapes.error());
        auto sbc = nitro::g3d::decode_model_sbc(reference, header.value().sbc_offset,
                                                header.value().material_offset);
        if (!sbc)
            return Result<NsbmdProjection>::failure(sbc.error());
        auto texture_associations = nitro::g3d::decode_model_material_associations(
            reference, header.value().material_offset, true);
        if (!texture_associations)
            return Result<NsbmdProjection>::failure(texture_associations.error());
        auto palette_associations = nitro::g3d::decode_model_material_associations(
            reference, header.value().material_offset, false);
        if (!palette_associations)
            return Result<NsbmdProjection>::failure(palette_associations.error());

        MemberDetailInspection::NsbmdModel model{
            reference.index, reference.name, {}, {}, {}, {}, {}, {}};
        MemberDetailInspection::NsbmdBounds model_bounds{};
        bool has_bounds = false;
        for (const auto& shape : shapes.value()) {
            if (shape.geometry.vertices.empty())
                continue;
            if (!has_bounds) {
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    model_bounds.min[axis] = static_cast<float>(shape.geometry.bounds[axis]);
                    model_bounds.max[axis] = static_cast<float>(shape.geometry.bounds[axis + 3U]);
                }
                has_bounds = true;
            } else {
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    model_bounds.min[axis] = std::min(
                        model_bounds.min[axis], static_cast<float>(shape.geometry.bounds[axis]));
                    model_bounds.max[axis] =
                        std::max(model_bounds.max[axis],
                                 static_cast<float>(shape.geometry.bounds[axis + 3U]));
                }
            }
        }
        if (has_bounds)
            model.bounds = model_bounds;
        model.node_names.reserve(nodes.value().size());
        for (const auto& node : nodes.value())
            model.node_names.push_back(node.name);
        model.materials.reserve(materials.value().size());
        for (const auto& material : materials.value())
            model.materials.push_back(MemberDetailInspection::NsbmdMaterial{
                material.name, material.texture_name, material.palette_name});
        model.shapes.reserve(shapes.value().size());
        for (const auto& shape : shapes.value()) {
            model.shapes.push_back(MemberDetailInspection::NsbmdShape{
                shape.index, shape.name, static_cast<std::uint32_t>(shape.geometry.vertices.size()),
                static_cast<std::uint32_t>(shape.geometry.indices.size() / 3U),
                shape.geometry.vertices.empty()
                    ? std::nullopt
                    : std::optional<MemberDetailInspection::NsbmdBounds>(
                          {{{static_cast<float>(shape.geometry.bounds[0]),
                             static_cast<float>(shape.geometry.bounds[1]),
                             static_cast<float>(shape.geometry.bounds[2])}},
                           {{static_cast<float>(shape.geometry.bounds[3]),
                             static_cast<float>(shape.geometry.bounds[4]),
                             static_cast<float>(shape.geometry.bounds[5])}}})});
        }
        const auto project_associations = [](const auto& input, auto& output) {
            output.reserve(input.size());
            for (const auto& association : input)
                output.push_back(MemberDetailInspection::NsbmdAssociation{association.name,
                                                                          association.materials});
        };
        project_associations(texture_associations.value(), model.texture_associations);
        project_associations(palette_associations.value(), model.palette_associations);

        summary.node_count += static_cast<std::uint32_t>(nodes.value().size());
        summary.material_count += static_cast<std::uint32_t>(materials.value().size());
        summary.shape_count += static_cast<std::uint32_t>(shapes.value().size());
        for (const auto& shape : shapes.value()) {
            summary.total_vertices += static_cast<std::uint32_t>(shape.geometry.vertices.size());
            summary.total_triangles +=
                static_cast<std::uint32_t>(shape.geometry.indices.size() / 3U);
        }
        structure.models.push_back(std::move(model));
    }
    return Result<NsbmdProjection>::success(NsbmdProjection{std::move(structure), summary});
}

} // namespace

namespace {

struct NormalizedMember final {
    storage::ImmutableBuffer owner;
    std::span<const std::byte> bytes;
    std::string compression = "none";
    std::optional<std::string> compression_candidate;
    std::optional<std::uint32_t> decoded_size;
    std::optional<std::string> decoded_sha1;
    std::optional<std::string> decode_error;
    std::string status = "unknown";
};

Result<NormalizedMember>
normalize_member_bytes(const storage::ImmutableBuffer& member,
                       const std::shared_ptr<storage::ByteAccounting>& accounting) {
    NormalizedMember normalized{member,       member->bytes(), "none",       std::nullopt,
                                std::nullopt, std::nullopt,    std::nullopt, "unknown"};
    const std::span<const std::byte> raw_bytes = member->bytes();
    const codec::LzKind compression_kind = codec::lz_kind(raw_bytes);
    if (compression_kind == codec::LzKind::lz10) {
        auto decoded = codec::decode_lz10(raw_bytes);
        if (decoded) {
            auto builder = storage::BufferBuilder::create(decoded.value().size(), accounting,
                                                          storage::ByteCategory::prepared);
            if (!builder)
                return Result<NormalizedMember>::failure(builder.error());
            auto appended = builder.value().append(decoded.value());
            if (!appended)
                return Result<NormalizedMember>::failure(appended.error());
            auto sealed = std::move(builder).value().seal();
            if (!sealed)
                return Result<NormalizedMember>::failure(sealed.error());
            normalized.owner = std::move(sealed).value();
            normalized.bytes = normalized.owner->bytes();
            normalized.compression = "lz10";
            normalized.decoded_size = static_cast<std::uint32_t>(normalized.bytes.size());
            normalized.decoded_sha1 = codec::sha1_hex(normalized.bytes);
        } else {
            normalized.compression_candidate = "lz10";
            normalized.decode_error = decoded.error().context;
        }
    } else if (compression_kind == codec::LzKind::lz11) {
        normalized.compression = "lz11";
        normalized.status = "compression-unsupported";
    }
    return Result<NormalizedMember>::success(std::move(normalized));
}

Result<SourceInspectionResult>
inspect_cartridge(const std::vector<std::pair<std::uint32_t, std::uint32_t>>& fat,
                  const std::map<std::string, std::uint32_t>& file_ids,
                  const std::vector<OverlayTableEntry>& arm9_overlays,
                  const std::vector<OverlayTableEntry>& arm7_overlays,
                  std::span<const std::byte> bytes, const CartridgeVersion& version) {
    const auto image = [&](std::size_t offset) {
        return CartridgeImage{
            codec::read_zip_u32(bytes, offset), codec::read_zip_u32(bytes, offset + 4),
            codec::read_zip_u32(bytes, offset + 8), codec::read_zip_u32(bytes, offset + 12)};
    };
    const auto region = [&](std::size_t offset) {
        return CartridgeRegion{codec::read_zip_u32(bytes, offset),
                               codec::read_zip_u32(bytes, offset + 4)};
    };
    std::size_t title_size = 0;
    while (title_size < 12 && bytes[title_size] != std::byte{0})
        ++title_size;
    const CartridgeHeader header{std::string(as_chars(bytes.data()), title_size),
                                 std::string(as_chars(bytes.data() + 0x0c), 4),
                                 std::string(as_chars(bytes.data() + 0x10), 2),
                                 std::to_integer<std::uint32_t>(bytes[0x12]),
                                 std::to_integer<std::uint32_t>(bytes[0x14]),
                                 std::to_integer<std::uint32_t>(bytes[0x1e]),
                                 std::to_integer<std::uint32_t>(bytes[0x1f]),
                                 image(0x20),
                                 image(0x30),
                                 region(0x40),
                                 region(0x48),
                                 region(0x50),
                                 region(0x58),
                                 codec::read_zip_u32(bytes, 0x68),
                                 codec::read_zip_u32(bytes, 0x80),
                                 codec::read_zip_u32(bytes, 0x84)};

    std::map<std::uint32_t, const OverlayTableEntry*> overlays_by_file;
    for (const auto& overlay : arm9_overlays)
        overlays_by_file[overlay.file_id] = &overlay;
    for (const auto& overlay : arm7_overlays)
        overlays_by_file.try_emplace(overlay.file_id, &overlay);
    std::vector<CartridgeFile> files;
    files.reserve(fat.size());
    for (std::uint32_t file_id = 0; file_id < fat.size(); ++file_id) {
        const auto [start, end] = fat[file_id];
        const auto named = std::find_if(file_ids.begin(), file_ids.end(),
                                        [&](const auto& entry) { return entry.second == file_id; });
        const auto overlay = overlays_by_file.find(file_id);
        if (named != file_ids.end()) {
            files.push_back(CartridgeFile{file_id, "romfs/" + named->first, start, end - start,
                                          "nitrofs", std::nullopt});
        } else if (overlay != overlays_by_file.end()) {
            const auto* record = overlay->second;
            const bool arm9 = std::find_if(arm9_overlays.begin(), arm9_overlays.end(),
                                           [&](const auto& candidate) {
                                               return &candidate == record;
                                           }) != arm9_overlays.end();
            const std::string kind = arm9 ? "overlay9" : "overlay7";
            files.push_back(CartridgeFile{file_id,
                                          "system/" + kind + "/overlay_" +
                                              std::to_string(record->overlay_id) + ".bin",
                                          start, end - start, kind, record->overlay_id});
        } else {
            files.push_back(
                CartridgeFile{file_id, "system/unmapped/file_" + std::to_string(file_id) + ".bin",
                              start, end - start, "unmapped", std::nullopt});
        }
    }
    const auto project_overlays = [](const auto& entries) {
        std::vector<CartridgeOverlay> output;
        output.reserve(entries.size());
        for (const auto& entry : entries)
            output.push_back(CartridgeOverlay{
                entry.overlay_id, entry.file_id, entry.ram_address, entry.ram_size, entry.bss_size,
                entry.static_init_start, entry.static_init_end, entry.flags});
        return output;
    };
    return Result<SourceInspectionResult>::success(SourceInspectionResult{
        CartridgeInspection{header, std::move(files), project_overlays(arm9_overlays),
                            project_overlays(arm7_overlays), version}});
}

Result<SourceInspectionResult>
inspect_overlay(const SourceOwner& source, const SourceInspectionQuery& query,
                const std::vector<std::pair<std::uint32_t, std::uint32_t>>* fat,
                std::shared_ptr<storage::ByteAccounting> accounting) {
    if (!query.overlay_id)
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::invalid_input, "overlay inspection requires an overlay ID"});
    auto info = overlay_info(source, query.cpu, *query.overlay_id);
    if (!info)
        return Result<SourceInspectionResult>::failure(info.error());
    const OverlayTableEntry record = info.value().record;
    const std::string path = info.value().path;
    auto bytes = read_overlay(source, query.cpu, *query.overlay_id, std::move(accounting));
    if (!bytes)
        return Result<SourceInspectionResult>::failure(bytes.error());
    if (record.file_id >= fat->size())
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::codec, "NDS overlay file ID is outside the verified FAT"});
    const auto [start, end] = (*fat)[record.file_id];
    const auto cartridge = source->bytes()->bytes();
    const auto raw = cartridge.subspan(start, end - start);
    const auto decoded = bytes.value()->bytes();
    if (record.ram_address > std::numeric_limits<std::uint32_t>::max() - decoded.size())
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::invalid_input, "NDS overlay RAM range overflows"});
    return Result<SourceInspectionResult>::success(SourceInspectionResult{OverlayInspection{
        query.cpu, *query.overlay_id, record.file_id, path, bytes.value(), record.ram_address,
        static_cast<std::uint32_t>(raw.size()), static_cast<std::uint32_t>(decoded.size()),
        codec::sha1_hex(raw), codec::sha1_hex(decoded), record.compressed ? "backwards-lz" : "raw",
        record}});
}

Result<SourceInspectionResult> inspect_arm9(const SourceOwner& source,
                                            std::shared_ptr<storage::ByteAccounting> accounting) {
    if (source == nullptr)
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::invalid_input, "ARM9 inspection requires a verified source"});
    const auto cartridge = source->bytes()->bytes();
    const std::uint32_t source_offset = codec::read_zip_u32(cartridge, 0x20);
    const std::uint32_t ram_address = codec::read_zip_u32(cartridge, 0x28);
    const std::uint32_t raw_size = codec::read_zip_u32(cartridge, 0x2c);
    const std::uint32_t entry_address = codec::read_zip_u32(cartridge, 0x24);
    const auto raw = cartridge.subspan(source_offset, raw_size);
    std::vector<std::byte> normalized(raw.begin(), raw.end());
    std::string normalization = "raw";
    if (raw.size() >= 8) {
        const std::uint32_t added_size = codec::read_zip_u32(raw, raw.size() - 4);
        const std::uint64_t expected_size = static_cast<std::uint64_t>(raw.size()) + added_size;
        if (expected_size <= std::numeric_limits<std::uint32_t>::max()) {
            auto decoded = decode_backwards_overlay(raw, static_cast<std::size_t>(expected_size));
            if (decoded && decoded.value().size() > raw.size()) {
                normalized = std::move(decoded).value();
                normalization = "backwards-lz";
            }
        }
    }
    auto builder = storage::BufferBuilder::create(normalized.size(), std::move(accounting),
                                                  storage::ByteCategory::prepared);
    if (!builder)
        return Result<SourceInspectionResult>::failure(builder.error());
    auto appended = builder.value().append(normalized);
    if (!appended)
        return Result<SourceInspectionResult>::failure(appended.error());
    auto detached = std::move(builder).value().seal();
    if (!detached)
        return Result<SourceInspectionResult>::failure(detached.error());
    const auto decoded_bytes = detached.value()->bytes();
    return Result<SourceInspectionResult>::success(SourceInspectionResult{Arm9Inspection{
        detached.value(), ram_address, raw_size, static_cast<std::uint32_t>(decoded_bytes.size()),
        source_offset, entry_address, codec::sha1_hex(raw), codec::sha1_hex(decoded_bytes),
        std::move(normalization)}});
}

struct MemberDecodeOutcome final {
    std::string kind = "unknown";
    std::string status = "unknown";
    std::optional<std::string> member_error;
    std::optional<MemberDetailInspection::NcgrStructure> structure;
    std::optional<MemberDetailInspection::NclrStructure> nclr_structure;
    std::optional<MemberDetailInspection::NscrStructure> nscr_structure;
    std::optional<MemberDetailInspection::NcerStructure> ncer_structure;
    std::optional<MemberDetailInspection::NanrStructure> nanr_structure;
    std::optional<MemberDetailInspection::NsbtxStructure> nsbtx_structure;
    std::optional<MemberDetailInspection::NsbmdStructure> nsbmd_structure;
    std::optional<MemberDetailInspection::NitroAnimationStructure> animation_structure;
};
void decode_ncgr_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "ncgr";
    auto decoded = nitro::g2d::decode_ncgr(bytes);
    if (decoded) {
        const auto projected = nitro::g2d::project_ncgr(decoded.value());
        outcome.structure = MemberDetailInspection::NcgrStructure{
            projected.depth, projected.tile_byte_count, projected.tile_count};
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nclr_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nclr";
    auto decoded = nitro::g2d::decode_nclr(bytes);
    if (decoded) {
        MemberDetailInspection::NclrStructure projected{
            static_cast<std::uint32_t>(decoded.value().colors.size()), {}};
        projected.colors.reserve(decoded.value().colors.size());
        for (const auto& color : decoded.value().colors)
            projected.colors.push_back({color.r, color.g, color.b});
        outcome.nclr_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nscr_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nscr";
    auto decoded = nitro::g2d::decode_nscr(bytes);
    if (decoded) {
        MemberDetailInspection::NscrStructure projected{
            decoded.value().width, decoded.value().height, {}};
        projected.entries.reserve(decoded.value().entries.size());
        for (const auto& entry : decoded.value().entries)
            projected.entries.push_back(MemberDetailInspection::NscrEntry{
                entry.tile, entry.palette, entry.flip_h, entry.flip_v});
        outcome.nscr_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_ncer_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "ncer";
    auto decoded = nitro::g2d::decode_ncer(bytes);
    if (decoded) {
        MemberDetailInspection::NcerStructure projected{
            static_cast<std::uint32_t>(decoded.value().cells.size()), {}};
        projected.cells.reserve(decoded.value().cells.size());
        for (const auto& cell : decoded.value().cells) {
            MemberDetailInspection::NcerCell projected_cell;
            projected_cell.objects.reserve(cell.objects.size());
            for (const auto& object : cell.objects) {
                projected_cell.objects.push_back(MemberDetailInspection::NcerObject{
                    object.x, object.y, object.tile, object.palette, object.shape, object.size,
                    object.width, object.height, object.flip_h, object.flip_v});
            }
            projected.cells.push_back(std::move(projected_cell));
        }
        outcome.ncer_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nanr_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nanr";
    auto decoded = nitro::g2d::decode_nanr(bytes);
    if (decoded) {
        MemberDetailInspection::NanrStructure projected{
            static_cast<std::uint32_t>(decoded.value().animations.size()), {}};
        projected.animations.reserve(decoded.value().animations.size());
        for (const auto& animation : decoded.value().animations) {
            MemberDetailInspection::NanrAnimation projected_animation{
                animation.play_mode,
                animation.loop_start_frame_index,
                animation.total_duration,
                {}};
            projected_animation.frames.reserve(animation.frames.size());
            for (const auto& frame : animation.frames) {
                projected_animation.frames.push_back(MemberDetailInspection::NanrFrame{
                    frame.cell, frame.duration, frame.element, frame.translate_x, frame.translate_y,
                    frame.scale_x, frame.scale_y, frame.rotation});
            }
            projected.animations.push_back(std::move(projected_animation));
        }
        outcome.nanr_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nsbtx_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbtx";
    auto decoded = nitro::g3d::decode_btx0(bytes);
    if (decoded) {
        const auto& pack = decoded.value();
        MemberDetailInspection::NsbtxStructure projected{
            static_cast<std::uint32_t>(pack.textures.size()),
            static_cast<std::uint32_t>(pack.palettes.size()),
            {},
            {}};
        projected.textures.reserve(pack.textures.size());
        projected.palettes.reserve(pack.palettes.size());
        for (const auto& texture : pack.textures) {
            projected.textures.push_back(MemberDetailInspection::NsbtxTexture{
                texture.name, texture.format, texture.width, texture.height,
                texture.color0_transparent, texture.repeat_x, texture.repeat_y, texture.flip_x,
                texture.flip_y, texture.coordinate_transform_mode, texture.data_size});
        }
        for (const auto& palette : pack.palettes)
            projected.palettes.push_back(MemberDetailInspection::NsbtxPalette{palette.name});
        outcome.nsbtx_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nsbmd_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbmd";
    auto projected = project_nsbmd(bytes);
    if (projected) {
        outcome.nsbmd_structure = std::move(projected).value().structure;
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = projected.error().context;
    }
}

template <typename Animation>
void fill_animation_structure(Result<std::vector<Animation>>& decoded, const char* format,
                              MemberDecodeOutcome& outcome) {
    if (decoded) {
        MemberDetailInspection::NitroAnimationStructure projected{format, 0, {}};
        projected.animation_count = static_cast<std::uint32_t>(decoded.value().size());
        projected.animations.reserve(decoded.value().size());
        for (const auto& animation : decoded.value())
            projected.animations.push_back(MemberDetailInspection::NitroAnimation{
                animation.name, animation.frame_count,
                static_cast<std::uint32_t>(animation.targets.size())});
        outcome.animation_structure = std::move(projected);
        outcome.status = "decoded";
    } else {
        outcome.status = "decode-failed";
        outcome.member_error = decoded.error().context;
    }
}

void decode_nsbca_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbca";
    auto decoded = nitro::g3d::decode_nsbca(bytes);
    fill_animation_structure(decoded, "NSBCA", outcome);
}

void decode_nsbta_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbta";
    auto decoded = nitro::g3d::decode_nsbta(bytes);
    fill_animation_structure(decoded, "NSBTA", outcome);
}

void decode_nsbtp_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbtp";
    auto decoded = nitro::g3d::decode_nsbtp(bytes);
    fill_animation_structure(decoded, "NSBTP", outcome);
}

void decode_nsbma_structure(std::span<const std::byte> bytes, MemberDecodeOutcome& outcome) {
    outcome.kind = "nsbma";
    auto decoded = nitro::g3d::decode_nsbma(bytes);
    fill_animation_structure(decoded, "NSBMA", outcome);
}

MemberDecodeOutcome decode_member_structure(std::span<const std::byte> bytes) {
    MemberDecodeOutcome outcome;
    const std::string_view magic(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                                 4U);
    if (magic == "RGCN")
        decode_ncgr_structure(bytes, outcome);
    else if (magic == "RLCN")
        decode_nclr_structure(bytes, outcome);
    else if (magic == "RCSN")
        decode_nscr_structure(bytes, outcome);
    else if (magic == "RECN")
        decode_ncer_structure(bytes, outcome);
    else if (magic == "RNAN")
        decode_nanr_structure(bytes, outcome);
    else if (magic == "BTX0")
        decode_nsbtx_structure(bytes, outcome);
    else if (magic == "BMD0")
        decode_nsbmd_structure(bytes, outcome);
    else if (magic == "BCA0")
        decode_nsbca_structure(bytes, outcome);
    else if (magic == "BTA0")
        decode_nsbta_structure(bytes, outcome);
    else if (magic == "BTP0")
        decode_nsbtp_structure(bytes, outcome);
    else if (magic == "BMA0")
        decode_nsbma_structure(bytes, outcome);
    return outcome;
}

struct MemberSummaries final {
    std::optional<MemberInspection::NcgrSummary> summary;
    std::optional<MemberInspection::NclrSummary> nclr_summary;
    std::optional<MemberInspection::NscrSummary> nscr_summary;
    std::optional<MemberInspection::NcerSummary> ncer_summary;
    std::optional<MemberInspection::NanrSummary> nanr_summary;
    std::optional<MemberInspection::NsbtxSummary> nsbtx_summary;
    std::optional<MemberInspection::NsbmdSummary> nsbmd_summary;
    std::optional<MemberInspection::NitroAnimationSummary> animation_summary;
};

MemberSummaries summarize_member_structures(const MemberDecodeOutcome& outcome) {
    std::optional<MemberInspection::NcgrSummary> summary;
    std::optional<MemberInspection::NclrSummary> nclr_summary;
    std::optional<MemberInspection::NscrSummary> nscr_summary;
    std::optional<MemberInspection::NcerSummary> ncer_summary;
    std::optional<MemberInspection::NanrSummary> nanr_summary;
    std::optional<MemberInspection::NsbtxSummary> nsbtx_summary;
    std::optional<MemberInspection::NsbmdSummary> nsbmd_summary;
    std::optional<MemberInspection::NitroAnimationSummary> animation_summary;
    // Summaries are projections of the detail structures decoded above.
    if (outcome.structure)
        summary =
            MemberInspection::NcgrSummary{outcome.structure->depth, outcome.structure->tile_count};
    if (outcome.nclr_structure)
        nclr_summary = MemberInspection::NclrSummary{outcome.nclr_structure->color_count};
    if (outcome.nscr_structure) {
        MemberInspection::NscrSummary projected_summary{
            outcome.nscr_structure->width,
            outcome.nscr_structure->height,
            static_cast<std::uint32_t>(outcome.nscr_structure->entries.size()),
            0U,
            0U,
            0U,
            0U};
        for (const auto& entry : outcome.nscr_structure->entries) {
            projected_summary.max_referenced_tile =
                std::max(projected_summary.max_referenced_tile, entry.tile);
            projected_summary.max_referenced_palette =
                std::max(projected_summary.max_referenced_palette, entry.palette);
            projected_summary.h_flip_count += entry.flip_h ? 1U : 0U;
            projected_summary.v_flip_count += entry.flip_v ? 1U : 0U;
        }
        nscr_summary = projected_summary;
    }
    if (outcome.ncer_structure) {
        std::uint32_t object_count = 0;
        for (const auto& cell : outcome.ncer_structure->cells)
            object_count += static_cast<std::uint32_t>(cell.objects.size());
        ncer_summary = MemberInspection::NcerSummary{
            static_cast<std::uint32_t>(outcome.ncer_structure->cells.size()), object_count};
    }
    if (outcome.nanr_structure) {
        std::uint64_t frame_count = 0;
        std::uint64_t total_duration = 0;
        for (const auto& animation : outcome.nanr_structure->animations) {
            frame_count += animation.frames.size();
            total_duration += animation.total_duration;
        }
        nanr_summary = MemberInspection::NanrSummary{outcome.nanr_structure->animation_count,
                                                     frame_count, total_duration};
    }
    if (outcome.nsbtx_structure)
        nsbtx_summary = MemberInspection::NsbtxSummary{outcome.nsbtx_structure->texture_count,
                                                       outcome.nsbtx_structure->palette_count};
    if (outcome.nsbmd_structure) {
        MemberInspection::NsbmdSummary projected_summary{
            static_cast<std::uint32_t>(outcome.nsbmd_structure->models.size()), 0U, 0U, 0U, 0U, 0U};
        for (const auto& model : outcome.nsbmd_structure->models) {
            projected_summary.node_count += static_cast<std::uint32_t>(model.node_names.size());
            projected_summary.material_count += static_cast<std::uint32_t>(model.materials.size());
            projected_summary.shape_count += static_cast<std::uint32_t>(model.shapes.size());
            for (const auto& shape : model.shapes) {
                projected_summary.total_vertices += shape.vertex_count;
                projected_summary.total_triangles += shape.triangle_count;
            }
        }
        nsbmd_summary = projected_summary;
    }
    if (outcome.animation_structure) {
        std::uint64_t frame_count = 0;
        std::uint64_t target_count = 0;
        for (const auto& animation : outcome.animation_structure->animations) {
            frame_count += animation.frame_count;
            target_count += animation.target_count;
        }
        animation_summary = MemberInspection::NitroAnimationSummary{
            outcome.animation_structure->format, outcome.animation_structure->animation_count,
            frame_count, target_count};
    }
    return MemberSummaries{
        summary,      nclr_summary,  nscr_summary,  ncer_summary,
        nanr_summary, nsbtx_summary, nsbmd_summary, std::move(animation_summary)};
}

Result<SourceInspectionResult>
inspect_member(const SourceOwner& source, const SourceInspectionQuery& query,
               const std::map<std::string, std::uint32_t>* file_ids,
               const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!query.member_id)
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::invalid_input, "member inspection requires a member ID"});
    auto member = read_narc_member(source, query.file_id, *query.member_id, accounting);
    if (!member)
        return Result<SourceInspectionResult>::failure(member.error());
    const std::span<const std::byte> raw_bytes = member.value()->bytes();
    const std::string raw_sha1 = codec::sha1_hex(raw_bytes);
    auto normalized_result = normalize_member_bytes(member.value(), accounting);
    if (!normalized_result)
        return Result<SourceInspectionResult>::failure(normalized_result.error());
    NormalizedMember& normalized = normalized_result.value();
    std::optional<std::string> named_path;
    if (query.detail) {
        const auto named_file =
            std::find_if(file_ids->begin(), file_ids->end(),
                         [&query](const auto& entry) { return entry.second == query.file_id; });
        if (named_file == file_ids->end())
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::out_of_range, "NARC file ID has no verified FNT path"});
        named_path = named_file->first;
    }
    MemberDecodeOutcome outcome;
    outcome.status = normalized.status;
    outcome.member_error = normalized.decode_error;
    if (normalized.compression != "lz11" && normalized.bytes.size() >= 4U) {
        auto decoded_outcome = decode_member_structure(normalized.bytes);
        if (decoded_outcome.kind != "unknown") {
            if (!decoded_outcome.member_error && outcome.member_error &&
                decoded_outcome.status == "decoded")
                decoded_outcome.member_error = outcome.member_error;
            outcome = std::move(decoded_outcome);
        }
    }
    if (query.detail) {
        return Result<SourceInspectionResult>::success(SourceInspectionResult{
            MemberDetailInspection{query.file_id,
                                   *query.member_id,
                                   *named_path,
                                   std::move(outcome.kind),
                                   std::move(outcome.status),
                                   std::move(normalized.compression),
                                   std::move(normalized.compression_candidate),
                                   static_cast<std::uint32_t>(raw_bytes.size()),
                                   raw_sha1,
                                   normalized.decoded_size,
                                   normalized.decoded_sha1,
                                   normalized.decoded_size ? "lz10-decoded" : "raw",
                                   normalized.decoded_size ? normalized.owner : member.value(),
                                   normalized.decoded_sha1 ? *normalized.decoded_sha1 : raw_sha1,
                                   outcome.structure,
                                   std::move(outcome.nclr_structure),
                                   std::move(outcome.nscr_structure),
                                   std::move(outcome.ncer_structure),
                                   std::move(outcome.nanr_structure),
                                   std::move(outcome.nsbtx_structure),
                                   std::move(outcome.nsbmd_structure),
                                   std::move(outcome.animation_structure)}});
    }
    MemberSummaries summaries = summarize_member_structures(outcome);
    return Result<SourceInspectionResult>::success(SourceInspectionResult{MemberInspection{
        query.file_id,
        *query.member_id,
        static_cast<std::uint32_t>(raw_bytes.size()),
        raw_sha1,
        std::move(normalized.compression),
        std::move(normalized.compression_candidate),
        normalized.decoded_size,
        normalized.decoded_sha1,
        std::move(outcome.kind),
        std::move(outcome.status),
        summaries.summary,
        summaries.nclr_summary,
        summaries.nscr_summary,
        summaries.ncer_summary,
        summaries.nanr_summary,
        summaries.nsbtx_summary,
        summaries.nsbmd_summary,
        std::move(summaries.animation_summary),
        std::move(outcome.member_error),
    }});
}

} // namespace

Result<SourceInspectionResult> inspect_source(const SourceOwner& source,
                                              const SourceInspectionQuery& query,
                                              std::shared_ptr<storage::ByteAccounting> accounting) {
    if (query.kind == SourceInspectionQuery::Kind::cartridge) {
        if (source == nullptr || !source->version_)
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::invalid_input,
                      "cartridge inspection requires a verified catalog source"});
        return inspect_cartridge(source->fat_, source->file_ids_, source->arm9_overlays_,
                                 source->arm7_overlays_, source->bytes()->bytes(),
                                 *source->version_);
    }
    if (query.kind == SourceInspectionQuery::Kind::file) {
        auto file = inspect_file(source, query.file_id, std::move(accounting));
        if (!file)
            return Result<SourceInspectionResult>::failure(file.error());
        return Result<SourceInspectionResult>::success(
            SourceInspectionResult{std::move(file).value()});
    }
    if (query.kind == SourceInspectionQuery::Kind::narc) {
        auto directory = inspect_narc(source, query.file_id);
        if (!directory)
            return Result<SourceInspectionResult>::failure(directory.error());
        return Result<SourceInspectionResult>::success(
            SourceInspectionResult{NarcInspection{query.file_id, directory.value()->members}});
    }
    if (query.kind == SourceInspectionQuery::Kind::overlay)
        return inspect_overlay(source, query, source ? &source->fat_ : nullptr,
                               std::move(accounting));
    if (query.kind == SourceInspectionQuery::Kind::arm9)
        return inspect_arm9(source, std::move(accounting));
    return inspect_member(source, query, source ? &source->file_ids_ : nullptr, accounting);
}

} // namespace portemon::runtime::rom
