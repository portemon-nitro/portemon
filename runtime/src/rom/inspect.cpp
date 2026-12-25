// Developer ROM inspection: cartridge, file, NARC member, overlay, and
// ARM9 projections over a verified source. Member summaries are derived
// from the detail structures decoded here, never decoded twice.
#include "runtime/src/rom/source.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/nitro/g3d.hpp"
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
        auto shapes = nitro::g3d::decode_model_shapes(reference, header.value().shape_offset);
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
                    model_bounds.min[axis] = shape.geometry.bounds[axis];
                    model_bounds.max[axis] = shape.geometry.bounds[axis + 3U];
                }
                has_bounds = true;
            } else {
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    model_bounds.min[axis] =
                        std::min(model_bounds.min[axis], shape.geometry.bounds[axis]);
                    model_bounds.max[axis] =
                        std::max(model_bounds.max[axis], shape.geometry.bounds[axis + 3U]);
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
                          {{{shape.geometry.bounds[0], shape.geometry.bounds[1],
                             shape.geometry.bounds[2]}},
                           {{shape.geometry.bounds[3], shape.geometry.bounds[4],
                             shape.geometry.bounds[5]}}})});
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

bool plausible_lz10(std::span<const std::byte> bytes) noexcept {
    return bytes.size() >= 5U && (codec::read_zip_u32(bytes, 1U) & 0xffffffU) > 0U;
}

bool plausible_lz11(std::span<const std::byte> bytes) noexcept {
    if (bytes.size() < 4U)
        return false;
    const std::uint32_t short_size = (codec::read_zip_u32(bytes, 1U) & 0xffffffU);
    if (short_size > 0U)
        return bytes.size() >= 5U;
    return bytes.size() >= 9U && codec::read_zip_u32(bytes, 4U) > 0U;
}
} // namespace

Result<SourceInspectionResult> inspect_source(const SourceOwner& source,
                                              SourceInspectionQuery query,
                                              std::shared_ptr<storage::ByteAccounting> accounting) {
    if (query.kind == SourceInspectionQuery::Kind::cartridge) {
        if (source == nullptr || !source->version_)
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::invalid_input,
                      "cartridge inspection requires a verified catalog source"});
        const auto bytes = source->bytes()->bytes();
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
        for (const auto& overlay : source->arm9_overlays_)
            overlays_by_file[overlay.file_id] = &overlay;
        for (const auto& overlay : source->arm7_overlays_)
            overlays_by_file.try_emplace(overlay.file_id, &overlay);
        std::vector<CartridgeFile> files;
        files.reserve(source->fat_.size());
        for (std::uint32_t file_id = 0; file_id < source->fat_.size(); ++file_id) {
            const auto [start, end] = source->fat_[file_id];
            const auto named =
                std::find_if(source->file_ids_.begin(), source->file_ids_.end(),
                             [&](const auto& entry) { return entry.second == file_id; });
            const auto overlay = overlays_by_file.find(file_id);
            if (named != source->file_ids_.end()) {
                files.push_back(CartridgeFile{file_id, "romfs/" + named->first, start, end - start,
                                              "nitrofs", std::nullopt});
            } else if (overlay != overlays_by_file.end()) {
                const auto* record = overlay->second;
                const bool arm9 =
                    std::find_if(source->arm9_overlays_.begin(), source->arm9_overlays_.end(),
                                 [&](const auto& candidate) { return &candidate == record; }) !=
                    source->arm9_overlays_.end();
                const std::string kind = arm9 ? "overlay9" : "overlay7";
                files.push_back(CartridgeFile{file_id,
                                              "system/" + kind + "/overlay_" +
                                                  std::to_string(record->overlay_id) + ".bin",
                                              start, end - start, kind, record->overlay_id});
            } else {
                files.push_back(CartridgeFile{
                    file_id, "system/unmapped/file_" + std::to_string(file_id) + ".bin", start,
                    end - start, "unmapped", std::nullopt});
            }
        }
        const auto project_overlays = [](const auto& entries) {
            std::vector<CartridgeOverlay> output;
            output.reserve(entries.size());
            for (const auto& entry : entries)
                output.push_back(CartridgeOverlay{
                    entry.overlay_id, entry.file_id, entry.ram_address, entry.ram_size,
                    entry.bss_size, entry.static_init_start, entry.static_init_end, entry.flags});
            return output;
        };
        return Result<SourceInspectionResult>::success(SourceInspectionResult{
            CartridgeInspection{header, std::move(files), project_overlays(source->arm9_overlays_),
                                project_overlays(source->arm7_overlays_), *source->version_}});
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
    if (query.kind == SourceInspectionQuery::Kind::overlay) {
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
        if (record.file_id >= source->fat_.size())
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::codec, "NDS overlay file ID is outside the verified FAT"});
        const auto [start, end] = source->fat_[record.file_id];
        const auto cartridge = source->bytes()->bytes();
        const auto raw = cartridge.subspan(start, end - start);
        const auto decoded = bytes.value()->bytes();
        if (record.ram_address > std::numeric_limits<std::uint32_t>::max() - decoded.size())
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::invalid_input, "NDS overlay RAM range overflows"});
        return Result<SourceInspectionResult>::success(SourceInspectionResult{OverlayInspection{
            query.cpu, *query.overlay_id, record.file_id, path, bytes.value(), record.ram_address,
            static_cast<std::uint32_t>(raw.size()), static_cast<std::uint32_t>(decoded.size()),
            codec::sha1_hex(raw), codec::sha1_hex(decoded),
            record.compressed ? "backwards-lz" : "raw", record}});
    }
    if (query.kind == SourceInspectionQuery::Kind::arm9) {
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
                auto decoded =
                    decode_backwards_overlay(raw, static_cast<std::size_t>(expected_size));
                if (decoded && decoded.value().size() > raw.size()) {
                    normalized = std::move(decoded).value();
                    normalization = "backwards-lz";
                }
            }
        }
        auto builder = storage::BufferBuilder::create(normalized.size(), accounting,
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
            detached.value(), ram_address, raw_size,
            static_cast<std::uint32_t>(decoded_bytes.size()), source_offset, entry_address,
            codec::sha1_hex(raw), codec::sha1_hex(decoded_bytes), std::move(normalization)}});
    }
    if (!query.member_id)
        return Result<SourceInspectionResult>::failure(
            Error{ErrorCode::invalid_input, "member inspection requires a member ID"});
    auto member = read_narc_member(source, query.file_id, *query.member_id, accounting);
    if (!member)
        return Result<SourceInspectionResult>::failure(member.error());
    const auto raw_bytes = member.value()->bytes();
    const std::string raw_sha1 = codec::sha1_hex(raw_bytes);
    std::span<const std::byte> normalized_bytes = raw_bytes;
    storage::ImmutableBuffer normalized_owner = member.value();
    std::string compression = "none";
    std::optional<std::string> compression_candidate;
    std::optional<std::uint32_t> decoded_size;
    std::optional<std::string> decoded_sha1;
    std::optional<std::string> decode_error;
    std::string status = "unknown";
    if (!raw_bytes.empty() && raw_bytes.front() == std::byte{0x10} && plausible_lz10(raw_bytes)) {
        auto decoded = codec::decode_lz10(raw_bytes);
        if (decoded) {
            auto builder = storage::BufferBuilder::create(decoded.value().size(), accounting,
                                                          storage::ByteCategory::prepared);
            if (!builder)
                return Result<SourceInspectionResult>::failure(builder.error());
            auto appended = builder.value().append(decoded.value());
            if (!appended)
                return Result<SourceInspectionResult>::failure(appended.error());
            auto sealed = std::move(builder).value().seal();
            if (!sealed)
                return Result<SourceInspectionResult>::failure(sealed.error());
            normalized_owner = std::move(sealed).value();
            normalized_bytes = normalized_owner->bytes();
            compression = "lz10";
            decoded_size = static_cast<std::uint32_t>(normalized_bytes.size());
            decoded_sha1 = codec::sha1_hex(normalized_bytes);
        } else {
            compression_candidate = "lz10";
            decode_error = decoded.error().context;
        }
    } else if (!raw_bytes.empty() && raw_bytes.front() == std::byte{0x11} &&
               plausible_lz11(raw_bytes)) {
        compression = "lz11";
        status = "compression-unsupported";
    }
    std::optional<std::string> named_path;
    if (query.detail) {
        const auto named_file =
            std::find_if(source->file_ids_.begin(), source->file_ids_.end(),
                         [&query](const auto& entry) { return entry.second == query.file_id; });
        if (named_file == source->file_ids_.end())
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::out_of_range, "NARC file ID has no verified FNT path"});
        named_path = named_file->first;
    }
    std::optional<std::string> member_error = decode_error;
    std::string kind = "unknown";
    std::optional<MemberDetailInspection::NcgrStructure> structure;
    std::optional<MemberDetailInspection::NclrStructure> nclr_structure;
    std::optional<MemberDetailInspection::NscrStructure> nscr_structure;
    std::optional<MemberDetailInspection::NcerStructure> ncer_structure;
    std::optional<MemberDetailInspection::NanrStructure> nanr_structure;
    std::optional<MemberDetailInspection::NsbtxStructure> nsbtx_structure;
    std::optional<MemberDetailInspection::NsbmdStructure> nsbmd_structure;
    std::optional<MemberDetailInspection::NitroAnimationStructure> animation_structure;
    if (compression != "lz11" && normalized_bytes.size() >= 4U) {
        const std::string_view magic(
            static_cast<const char*>(static_cast<const void*>(normalized_bytes.data())), 4U);
        if (magic == "RGCN") {
            kind = "ncgr";
            auto decoded = nitro::g2d::decode_ncgr(normalized_bytes);
            if (decoded) {
                const auto projected = nitro::g2d::project_ncgr(decoded.value());
                structure = MemberDetailInspection::NcgrStructure{
                    projected.depth, projected.tile_byte_count, projected.tile_count};
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RLCN") {
            kind = "nclr";
            auto decoded = nitro::g2d::decode_nclr(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NclrStructure projected{
                    static_cast<std::uint32_t>(decoded.value().colors.size()), {}};
                projected.colors.reserve(decoded.value().colors.size());
                for (const auto& color : decoded.value().colors)
                    projected.colors.push_back({color.r, color.g, color.b});
                nclr_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RCSN") {
            kind = "nscr";
            auto decoded = nitro::g2d::decode_nscr(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NscrStructure projected{
                    decoded.value().width, decoded.value().height, {}};
                projected.entries.reserve(decoded.value().entries.size());
                for (const auto& entry : decoded.value().entries)
                    projected.entries.push_back(MemberDetailInspection::NscrEntry{
                        entry.tile, entry.palette, entry.flip_h, entry.flip_v});
                nscr_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RECN") {
            kind = "ncer";
            auto decoded = nitro::g2d::decode_ncer(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NcerStructure projected{
                    static_cast<std::uint32_t>(decoded.value().cells.size()), {}};
                projected.cells.reserve(decoded.value().cells.size());
                for (const auto& cell : decoded.value().cells) {
                    MemberDetailInspection::NcerCell projected_cell;
                    projected_cell.objects.reserve(cell.objects.size());
                    for (const auto& object : cell.objects) {
                        projected_cell.objects.push_back(MemberDetailInspection::NcerObject{
                            object.x, object.y, object.tile, object.palette, object.shape,
                            object.size, object.width, object.height, object.flip_h,
                            object.flip_v});
                    }
                    projected.cells.push_back(std::move(projected_cell));
                }
                ncer_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RNAN") {
            kind = "nanr";
            auto decoded = nitro::g2d::decode_nanr(normalized_bytes);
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
                            frame.cell, frame.duration, frame.element, frame.translate_x,
                            frame.translate_y, frame.scale_x, frame.scale_y, frame.rotation});
                    }
                    projected.animations.push_back(std::move(projected_animation));
                }
                nanr_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTX0") {
            kind = "nsbtx";
            auto decoded = nitro::g3d::decode_btx0(normalized_bytes);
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
                        texture.color0_transparent, texture.repeat_x, texture.repeat_y,
                        texture.flip_x, texture.flip_y, texture.coordinate_transform_mode,
                        texture.data_size});
                }
                for (const auto& palette : pack.palettes)
                    projected.palettes.push_back(
                        MemberDetailInspection::NsbtxPalette{palette.name});
                nsbtx_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BMD0") {
            kind = "nsbmd";
            auto projected = project_nsbmd(normalized_bytes);
            if (projected) {
                nsbmd_structure = std::move(projected).value().structure;
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = projected.error().context;
            }
        } else if (magic == "BCA0") {
            kind = "nsbca";
            auto decoded = nitro::g3d::decode_nsbca(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NitroAnimationStructure projected{"NSBCA", 0, {}};
                projected.animation_count = static_cast<std::uint32_t>(decoded.value().size());
                projected.animations.reserve(decoded.value().size());
                for (const auto& animation : decoded.value())
                    projected.animations.push_back(MemberDetailInspection::NitroAnimation{
                        animation.name, animation.frame_count,
                        static_cast<std::uint32_t>(animation.targets.size())});
                animation_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTA0") {
            kind = "nsbta";
            auto decoded = nitro::g3d::decode_nsbta(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NitroAnimationStructure projected{"NSBTA", 0, {}};
                projected.animation_count = static_cast<std::uint32_t>(decoded.value().size());
                projected.animations.reserve(decoded.value().size());
                for (const auto& animation : decoded.value())
                    projected.animations.push_back(MemberDetailInspection::NitroAnimation{
                        animation.name, animation.frame_count,
                        static_cast<std::uint32_t>(animation.targets.size())});
                animation_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTP0") {
            kind = "nsbtp";
            auto decoded = nitro::g3d::decode_nsbtp(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NitroAnimationStructure projected{"NSBTP", 0, {}};
                projected.animation_count = static_cast<std::uint32_t>(decoded.value().size());
                projected.animations.reserve(decoded.value().size());
                for (const auto& animation : decoded.value())
                    projected.animations.push_back(MemberDetailInspection::NitroAnimation{
                        animation.name, animation.frame_count,
                        static_cast<std::uint32_t>(animation.targets.size())});
                animation_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BMA0") {
            kind = "nsbma";
            auto decoded = nitro::g3d::decode_nsbma(normalized_bytes);
            if (decoded) {
                MemberDetailInspection::NitroAnimationStructure projected{"NSBMA", 0, {}};
                projected.animation_count = static_cast<std::uint32_t>(decoded.value().size());
                projected.animations.reserve(decoded.value().size());
                for (const auto& animation : decoded.value())
                    projected.animations.push_back(MemberDetailInspection::NitroAnimation{
                        animation.name, animation.frame_count,
                        static_cast<std::uint32_t>(animation.targets.size())});
                animation_structure = std::move(projected);
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        }
    }
    if (query.detail) {
        return Result<SourceInspectionResult>::success(SourceInspectionResult{
            MemberDetailInspection{query.file_id,
                                   *query.member_id,
                                   *named_path,
                                   std::move(kind),
                                   std::move(status),
                                   std::move(compression),
                                   std::move(compression_candidate),
                                   static_cast<std::uint32_t>(raw_bytes.size()),
                                   raw_sha1,
                                   decoded_size,
                                   decoded_sha1,
                                   decoded_size ? "lz10-decoded" : "raw",
                                   decoded_size ? normalized_owner : member.value(),
                                   decoded_size ? *decoded_sha1 : raw_sha1,
                                   structure,
                                   std::move(nclr_structure),
                                   std::move(nscr_structure),
                                   std::move(ncer_structure),
                                   std::move(nanr_structure),
                                   std::move(nsbtx_structure),
                                   std::move(nsbmd_structure),
                                   std::move(animation_structure)}});
    }
    std::optional<MemberInspection::NcgrSummary> summary;
    std::optional<MemberInspection::NclrSummary> nclr_summary;
    std::optional<MemberInspection::NscrSummary> nscr_summary;
    std::optional<MemberInspection::NcerSummary> ncer_summary;
    std::optional<MemberInspection::NanrSummary> nanr_summary;
    std::optional<MemberInspection::NsbtxSummary> nsbtx_summary;
    std::optional<MemberInspection::NsbmdSummary> nsbmd_summary;
    std::optional<MemberInspection::NitroAnimationSummary> animation_summary;
    // Summaries are projections of the detail structures decoded above.
    if (structure)
        summary = MemberInspection::NcgrSummary{structure->depth, structure->tile_count};
    if (nclr_structure)
        nclr_summary = MemberInspection::NclrSummary{nclr_structure->color_count};
    if (nscr_structure) {
        MemberInspection::NscrSummary projected_summary{
            nscr_structure->width,
            nscr_structure->height,
            static_cast<std::uint32_t>(nscr_structure->entries.size()),
            0U,
            0U,
            0U,
            0U};
        for (const auto& entry : nscr_structure->entries) {
            projected_summary.max_referenced_tile =
                std::max(projected_summary.max_referenced_tile, entry.tile);
            projected_summary.max_referenced_palette =
                std::max(projected_summary.max_referenced_palette, entry.palette);
            projected_summary.h_flip_count += entry.flip_h ? 1U : 0U;
            projected_summary.v_flip_count += entry.flip_v ? 1U : 0U;
        }
        nscr_summary = projected_summary;
    }
    if (ncer_structure) {
        std::uint32_t object_count = 0;
        for (const auto& cell : ncer_structure->cells)
            object_count += static_cast<std::uint32_t>(cell.objects.size());
        ncer_summary = MemberInspection::NcerSummary{
            static_cast<std::uint32_t>(ncer_structure->cells.size()), object_count};
    }
    if (nanr_structure) {
        std::uint64_t frame_count = 0;
        std::uint64_t total_duration = 0;
        for (const auto& animation : nanr_structure->animations) {
            frame_count += animation.frames.size();
            total_duration += animation.total_duration;
        }
        nanr_summary = MemberInspection::NanrSummary{nanr_structure->animation_count, frame_count,
                                                     total_duration};
    }
    if (nsbtx_structure)
        nsbtx_summary = MemberInspection::NsbtxSummary{nsbtx_structure->texture_count,
                                                       nsbtx_structure->palette_count};
    if (nsbmd_structure) {
        MemberInspection::NsbmdSummary projected_summary{
            static_cast<std::uint32_t>(nsbmd_structure->models.size()), 0U, 0U, 0U, 0U, 0U};
        for (const auto& model : nsbmd_structure->models) {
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
    if (animation_structure) {
        std::uint64_t frame_count = 0;
        std::uint64_t target_count = 0;
        for (const auto& animation : animation_structure->animations) {
            frame_count += animation.frame_count;
            target_count += animation.target_count;
        }
        animation_summary = MemberInspection::NitroAnimationSummary{
            animation_structure->format, animation_structure->animation_count, frame_count,
            target_count};
    }
    return Result<SourceInspectionResult>::success(SourceInspectionResult{MemberInspection{
        query.file_id,
        *query.member_id,
        static_cast<std::uint32_t>(raw_bytes.size()),
        raw_sha1,
        std::move(compression),
        std::move(compression_candidate),
        decoded_size,
        decoded_sha1,
        std::move(kind),
        std::move(status),
        summary,
        nclr_summary,
        nscr_summary,
        ncer_summary,
        nanr_summary,
        nsbtx_summary,
        nsbmd_summary,
        std::move(animation_summary),
        std::move(member_error),
    }});
}

} // namespace portemon::runtime::rom
