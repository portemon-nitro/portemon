#include "runtime/src/rom/source.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/nitro/g3d.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <limits>
#include <set>
#include <span>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::rom {
namespace {
const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}

bool fits(std::span<const std::byte> bytes, std::uint64_t offset, std::uint64_t size) noexcept {
    return offset <= bytes.size() && size <= bytes.size() - static_cast<std::size_t>(offset);
}

std::uint16_t read_u16(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset])) |
           static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset + 1]) << 8U);
}

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 3])) << 24U);
}

std::uint32_t read_u24(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset])) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 1])) << 8U) |
           (static_cast<std::uint32_t>(std::to_integer<unsigned>(bytes[offset + 2])) << 16U);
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
    return bytes.size() >= 5U && read_u24(bytes, 1U) > 0U;
}

bool plausible_lz11(std::span<const std::byte> bytes) noexcept {
    if (bytes.size() < 4U)
        return false;
    const std::uint32_t short_size = read_u24(bytes, 1U);
    if (short_size > 0U)
        return bytes.size() >= 5U;
    return bytes.size() >= 9U && read_u32(bytes, 4U) > 0U;
}

Result<std::array<std::byte, 4096>> decode_static_banner(std::span<const std::byte> source) {
    constexpr std::size_t banner_size = 0x240;
    constexpr std::size_t bitmap_offset = 0x20;
    constexpr std::size_t palette_offset = 0x220;
    constexpr std::size_t banner_offset_field = 0x68;
    if (source.size() < 0x6c)
        return Result<std::array<std::byte, 4096>>::failure(
            Error{ErrorCode::codec, "NDS_BANNER_HEADER_TRUNCATED"});
    const std::uint32_t banner_offset = read_u32(source, banner_offset_field);
    if (banner_offset == 0)
        return Result<std::array<std::byte, 4096>>::failure(
            Error{ErrorCode::codec, "NDS_BANNER_MISSING"});
    if (!fits(source, banner_offset, banner_size))
        return Result<std::array<std::byte, 4096>>::failure(
            Error{ErrorCode::codec, "NDS_BANNER_OUT_OF_RANGE"});
    const std::span<const std::byte> banner = source.subspan(banner_offset, banner_size);
    std::array<std::array<std::byte, 4>, 16> palette{};
    for (std::size_t index = 0; index < palette.size(); ++index) {
        const std::size_t offset = palette_offset + index * 2;
        const std::uint16_t color =
            static_cast<std::uint16_t>(std::to_integer<unsigned>(banner[offset]) |
                                       (std::to_integer<unsigned>(banner[offset + 1]) << 8U));
        const auto expand = [](unsigned value) {
            return static_cast<std::byte>((value << 3U) | (value >> 2U));
        };
        palette[index] = {expand(color & 0x1fU), expand((color >> 5U) & 0x1fU),
                          expand((color >> 10U) & 0x1fU), std::byte{0xff}};
    }
    std::array<std::byte, 4096> rgba{};
    for (std::size_t y = 0; y < 32; ++y) {
        for (std::size_t x = 0; x < 32; ++x) {
            const std::size_t tile = (y / 8) * 4 + (x / 8);
            const std::size_t packed_offset = bitmap_offset + tile * 32 + (y % 8) * 4 + (x % 8) / 2;
            const unsigned packed = std::to_integer<unsigned>(banner[packed_offset]);
            const std::size_t palette_index = x % 2 == 0 ? packed & 0x0fU : packed >> 4U;
            const std::size_t pixel = (y * 32 + x) * 4;
            if (palette_index != 0) {
                std::copy(palette[palette_index].begin(), palette[palette_index].end(),
                          rgba.begin() + static_cast<std::ptrdiff_t>(pixel));
            }
        }
    }
    return Result<std::array<std::byte, 4096>>::success(rgba);
}

Result<VerifiedCartridge> malformed_cartridge(const char* context) {
    return Result<VerifiedCartridge>::failure(Error{ErrorCode::codec, context});
}

Result<std::map<std::string, std::uint32_t>> parse_file_names(std::span<const std::byte> fnt,
                                                              std::size_t fat_count) {
    if (fnt.size() < 8)
        return Result<std::map<std::string, std::uint32_t>>::failure(
            Error{ErrorCode::codec, "NDS FNT directory table is malformed"});
    const std::uint16_t directory_count = static_cast<std::uint16_t>(
        std::to_integer<unsigned>(fnt[6]) | (std::to_integer<unsigned>(fnt[7]) << 8U));
    if (directory_count == 0 || static_cast<std::size_t>(directory_count) * 8 > fnt.size())
        return Result<std::map<std::string, std::uint32_t>>::failure(
            Error{ErrorCode::codec, "NDS FNT directory count is out of bounds"});
    struct Directory final {
        std::uint32_t offset;
        std::uint16_t first_file;
        std::uint16_t parent;
    };
    std::vector<Directory> directories;
    directories.reserve(directory_count);
    const std::size_t table_size = static_cast<std::size_t>(directory_count) * 8;
    for (std::size_t index = 0; index < directory_count; ++index) {
        const std::size_t record = index * 8;
        const std::uint32_t offset = read_u32(fnt, record);
        const std::uint16_t first_file =
            static_cast<std::uint16_t>(std::to_integer<unsigned>(fnt[record + 4]) |
                                       (std::to_integer<unsigned>(fnt[record + 5]) << 8U));
        const std::uint16_t parent =
            static_cast<std::uint16_t>(std::to_integer<unsigned>(fnt[record + 6]) |
                                       (std::to_integer<unsigned>(fnt[record + 7]) << 8U));
        if (offset < table_size || offset >= fnt.size() || first_file > fat_count ||
            (index == 0 ? parent != directory_count
                        : parent < 0xf000U || parent >= 0xf000U + directory_count))
            return Result<std::map<std::string, std::uint32_t>>::failure(
                Error{ErrorCode::codec, "NDS FNT directory record is invalid"});
        directories.push_back(Directory{offset, first_file, parent});
    }

    std::map<std::string, std::uint32_t> files;
    std::vector<bool> visited(directory_count, false);
    std::function<bool(std::size_t, std::string, std::uint16_t)> visit;
    visit = [&](std::size_t index, const std::string& prefix, std::uint16_t parent_id) {
        if (index >= directories.size() || visited[index] ||
            (index != 0 && directories[index].parent != parent_id))
            return false;
        visited[index] = true;
        const Directory& directory = directories[index];
        std::size_t cursor = directory.offset;
        std::uint64_t file_id = directory.first_file;
        std::vector<std::pair<std::size_t, std::string>> children;
        while (cursor < fnt.size()) {
            const unsigned encoded_length = std::to_integer<unsigned>(fnt[cursor++]);
            if (encoded_length == 0)
                break;
            const bool child = (encoded_length & 0x80U) != 0;
            const std::size_t name_length = encoded_length & 0x7fU;
            if (name_length == 0 || name_length > fnt.size() - cursor)
                return false;
            const std::string name(as_chars(fnt.data() + cursor), name_length);
            if (name.find('/') != std::string::npos || name.find('\\') != std::string::npos ||
                name.find('\0') != std::string::npos || name == "." || name == "..")
                return false;
            cursor += name_length;
            if (child) {
                if (fnt.size() - cursor < 2)
                    return false;
                const std::uint16_t child_id =
                    static_cast<std::uint16_t>(std::to_integer<unsigned>(fnt[cursor]) |
                                               (std::to_integer<unsigned>(fnt[cursor + 1]) << 8U));
                cursor += 2;
                if (child_id < 0xf000U || child_id >= 0xf000U + directory_count)
                    return false;
                children.emplace_back(child_id - 0xf000U, name);
            } else {
                if (file_id >= fat_count ||
                    !files.emplace(prefix + name, static_cast<std::uint32_t>(file_id)).second)
                    return false;
                ++file_id;
            }
        }
        if (cursor > fnt.size() || cursor == 0 || std::to_integer<unsigned>(fnt[cursor - 1]) != 0)
            return false;
        for (const auto& [child_index, name] : children) {
            const std::uint16_t current_id = static_cast<std::uint16_t>(0xf000U + index);
            if (!visit(child_index, prefix + name + "/", current_id))
                return false;
            if (directories[child_index].parent != 0xf000U + index)
                return false;
        }
        return true;
    };
    if (!visit(0, "", 0xf000U) || std::find(visited.begin(), visited.end(), false) != visited.end())
        return Result<std::map<std::string, std::uint32_t>>::failure(
            Error{ErrorCode::codec, "NDS FNT hierarchy is malformed"});
    return Result<std::map<std::string, std::uint32_t>>::success(std::move(files));
}

bool safe_zip_member(std::string_view name) {
    if (name.empty() || name.front() == '/' || name.find('\\') != std::string_view::npos ||
        name.find('\0') != std::string_view::npos)
        return false;
    std::size_t start = 0;
    while (start < name.size()) {
        const std::size_t end = name.find('/', start);
        const std::string_view part(name.data() + start,
                                    (end == std::string_view::npos ? name.size() : end) - start);
        if (part.empty() || part == "." || part == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

Result<std::vector<std::string>> zip_nds_candidates(std::span<const std::byte> bytes) {
    constexpr std::uint32_t end_signature = 0x06054b50U;
    constexpr std::uint32_t central_signature = 0x02014b50U;
    constexpr std::size_t end_size = 22;
    constexpr std::size_t maximum_comment = 65'535;
    const auto invalid = [](const char* context) {
        return Result<std::vector<std::string>>::failure(Error{ErrorCode::codec, context});
    };
    if (bytes.size() < end_size)
        return invalid("source ZIP end record is missing");
    const std::size_t search_start =
        bytes.size() > end_size + maximum_comment ? bytes.size() - end_size - maximum_comment : 0;
    std::optional<std::size_t> end_offset;
    for (std::size_t offset = bytes.size() - end_size;; --offset) {
        if (codec::read_zip_u32(bytes, offset) == end_signature &&
            offset + end_size + codec::read_zip_u16(bytes, offset + 20) == bytes.size()) {
            end_offset = offset;
            break;
        }
        if (offset == search_start)
            break;
    }
    if (!end_offset)
        return invalid("source ZIP end record is malformed");
    const std::size_t end = *end_offset;
    const std::uint16_t disk = codec::read_zip_u16(bytes, end + 4);
    const std::uint16_t central_disk = codec::read_zip_u16(bytes, end + 6);
    const std::uint16_t disk_count = codec::read_zip_u16(bytes, end + 8);
    const std::uint16_t member_count = codec::read_zip_u16(bytes, end + 10);
    const std::uint32_t central_size = codec::read_zip_u32(bytes, end + 12);
    const std::uint32_t central_offset = codec::read_zip_u32(bytes, end + 16);
    if (disk != 0 || central_disk != 0 || disk_count != member_count || member_count == 0xffffU ||
        central_size == 0xffffffffU || central_offset == 0xffffffffU ||
        static_cast<std::uint64_t>(central_offset) + central_size != end)
        return invalid("source ZIP uses unsupported or malformed directory records");
    std::vector<std::string> candidates;
    std::size_t cursor = central_offset;
    for (std::uint16_t index = 0; index < member_count; ++index) {
        if (cursor > end || end - cursor < 46 ||
            codec::read_zip_u32(bytes, cursor) != central_signature)
            return invalid("source ZIP central directory is truncated");
        const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
        const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
        const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
        const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
        const std::uint16_t name_length = codec::read_zip_u16(bytes, cursor + 28);
        const std::uint16_t extra_length = codec::read_zip_u16(bytes, cursor + 30);
        const std::uint16_t comment_length = codec::read_zip_u16(bytes, cursor + 32);
        const std::uint32_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
        const std::uint64_t record_size = 46ULL + name_length + extra_length + comment_length;
        if (record_size > end - cursor || (flags & 1U) != 0 || (method != 0 && method != 8) ||
            packed_size == 0xffffffffU || logical_size == 0xffffffffU ||
            local_offset == 0xffffffffU)
            return invalid("source ZIP member metadata is unsupported or malformed");
        const std::string name(as_chars(bytes.data() + cursor + 46), name_length);
        if (safe_zip_member(name) && name.size() >= 4) {
            const std::size_t suffix = name.size() - 4;
            if (std::tolower(static_cast<unsigned char>(name[suffix])) == '.' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 1])) == 'n' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 2])) == 'd' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 3])) == 's')
                candidates.push_back(name);
        }
        cursor += static_cast<std::size_t>(record_size);
    }
    if (cursor != end)
        return invalid("source ZIP central directory size is inconsistent");
    std::sort(candidates.begin(), candidates.end());
    return Result<std::vector<std::string>>::success(std::move(candidates));
}
} // namespace

VerifiedSource::VerifiedSource(storage::ImmutableBuffer bytes)
    : bytes_(std::move(bytes)),
      sha1_(codec::sha1_hex(bytes_ == nullptr ? std::span<const std::byte>{} : bytes_->bytes())) {
    assert(bytes_ != nullptr);
}

VerifiedSource::VerifiedSource(storage::ImmutableBuffer bytes, std::string sha1,
                               std::optional<CartridgeVersion> version)
    : bytes_(std::move(bytes)), sha1_(std::move(sha1)), version_(std::move(version)) {
    assert(bytes_ != nullptr);
    assert(sha1_.size() == 40);
}

const storage::ImmutableBuffer& VerifiedSource::bytes() const noexcept { return bytes_; }

const std::string& VerifiedSource::sha1() const noexcept { return sha1_; }

Result<storage::ImmutableBuffer>
verify_source(storage::ImmutableBuffer archive, const std::string& expected_sha1,
              std::optional<std::string> zip_entry,
              std::shared_ptr<storage::ByteAccounting> accounting) {
    const auto invalid = [](const char* context) {
        return Result<storage::ImmutableBuffer>::failure(Error{ErrorCode::codec, context});
    };
    if (archive == nullptr || expected_sha1.size() != 40)
        return invalid("source archive or expected SHA-1 is invalid");
    if (!zip_entry) {
        if (codec::sha1_hex(archive->bytes()) != expected_sha1)
            return Result<storage::ImmutableBuffer>::failure(Error{
                ErrorCode::source_mismatch, "source SHA-1 does not match the selected profile"});
        return Result<storage::ImmutableBuffer>::success(std::move(archive));
    }

    const std::span<const std::byte> bytes = archive->bytes();
    constexpr std::uint32_t end_signature = 0x06054b50U;
    constexpr std::uint32_t central_signature = 0x02014b50U;
    constexpr std::uint32_t local_signature = 0x04034b50U;
    constexpr std::size_t end_size = 22;
    constexpr std::size_t maximum_comment = 65'535;
    if (bytes.size() < end_size)
        return invalid("source ZIP end record is missing");
    const std::size_t search_start =
        bytes.size() > end_size + maximum_comment ? bytes.size() - end_size - maximum_comment : 0;
    std::optional<std::size_t> end_offset;
    for (std::size_t offset = bytes.size() - end_size;; --offset) {
        if (codec::read_zip_u32(bytes, offset) == end_signature &&
            offset + end_size + codec::read_zip_u16(bytes, offset + 20) == bytes.size()) {
            end_offset = offset;
            break;
        }
        if (offset == search_start)
            break;
    }
    if (!end_offset)
        return invalid("source ZIP end record is malformed");
    const std::size_t end = *end_offset;
    const std::uint16_t disk = codec::read_zip_u16(bytes, end + 4);
    const std::uint16_t central_disk = codec::read_zip_u16(bytes, end + 6);
    const std::uint16_t disk_count = codec::read_zip_u16(bytes, end + 8);
    const std::uint16_t member_count = codec::read_zip_u16(bytes, end + 10);
    const std::uint32_t central_size = codec::read_zip_u32(bytes, end + 12);
    const std::uint32_t central_offset = codec::read_zip_u32(bytes, end + 16);
    if (disk != 0 || central_disk != 0 || disk_count != member_count || member_count == 0xffffU ||
        central_size == 0xffffffffU || central_offset == 0xffffffffU ||
        static_cast<std::uint64_t>(central_offset) + central_size != end)
        return invalid("source ZIP uses unsupported or malformed directory records");

    std::size_t cursor = central_offset;
    std::optional<codec::ZipMember> selected;
    std::uint32_t selected_local_offset = 0;
    std::uint16_t selected_flags = 0;
    for (std::uint16_t index = 0; index < member_count; ++index) {
        if (cursor > end || end - cursor < 46 ||
            codec::read_zip_u32(bytes, cursor) != central_signature)
            return invalid("source ZIP central directory is truncated");
        const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
        const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
        const std::uint32_t crc = codec::read_zip_u32(bytes, cursor + 16);
        const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
        const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
        const std::uint16_t name_length = codec::read_zip_u16(bytes, cursor + 28);
        const std::uint16_t extra_length = codec::read_zip_u16(bytes, cursor + 30);
        const std::uint16_t comment_length = codec::read_zip_u16(bytes, cursor + 32);
        const std::uint32_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
        const std::uint64_t record_size = 46ULL + name_length + extra_length + comment_length;
        if (record_size > end - cursor || (flags & 1U) != 0 || (method != 0 && method != 8) ||
            packed_size == 0xffffffffU || logical_size == 0xffffffffU ||
            local_offset == 0xffffffffU)
            return invalid("source ZIP member metadata is unsupported or malformed");
        const std::string name(as_chars(bytes.data() + cursor + 46), name_length);
        if (name == *zip_entry) {
            if (selected)
                return invalid("source ZIP contains duplicate selected member names");
            selected = codec::ZipMember{name, logical_size, packed_size, method, crc};
            selected_local_offset = local_offset;
            selected_flags = flags;
        }
        cursor += static_cast<std::size_t>(record_size);
    }
    if (cursor != end || !selected)
        return invalid("source ZIP member is missing or directory size is inconsistent");

    const std::size_t local = selected_local_offset;
    if (local > central_offset || central_offset - local < 30 ||
        codec::read_zip_u32(bytes, local) != local_signature)
        return invalid("source ZIP local member header is malformed");
    const std::uint16_t local_flags = codec::read_zip_u16(bytes, local + 6);
    const std::uint16_t local_method = codec::read_zip_u16(bytes, local + 8);
    const std::uint16_t local_name_length = codec::read_zip_u16(bytes, local + 26);
    const std::uint16_t local_extra_length = codec::read_zip_u16(bytes, local + 28);
    const std::uint64_t data_offset =
        static_cast<std::uint64_t>(local) + 30ULL + local_name_length + local_extra_length;
    if (local_flags != selected_flags || local_method != selected->method ||
        local_name_length != selected->name.size() || data_offset > central_offset ||
        selected->packed_size > central_offset - data_offset ||
        std::string_view(as_chars(bytes.data() + local + 30), local_name_length) != selected->name)
        return invalid("source ZIP local and central member records disagree");
    const auto packed = bytes.subspan(static_cast<std::size_t>(data_offset), selected->packed_size);
    Result<std::vector<std::byte>> logical =
        selected->method == 0 ? Result<std::vector<std::byte>>::success(
                                    std::vector<std::byte>(packed.begin(), packed.end()))
                              : codec::inflate_exact(packed, selected->logical_size);
    if (!logical || logical.value().size() != selected->logical_size ||
        codec::crc32(logical.value()) != selected->crc32)
        return invalid("source ZIP member checksum or SHA-1 verification failed");
    if (codec::sha1_hex(logical.value()) != expected_sha1)
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::source_mismatch,
                  "source ZIP member SHA-1 does not match the selected profile"});
    auto builder = storage::BufferBuilder::create(logical.value().size(), std::move(accounting),
                                                  storage::ByteCategory::source);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(logical.value());
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

Result<std::monostate> index_verified_source(const std::shared_ptr<VerifiedSource>& owner) {
    if (owner == nullptr || owner->bytes_ == nullptr)
        return Result<std::monostate>::failure(
            Error{ErrorCode::codec, "verified source is missing its cartridge bytes"});
    const std::span<const std::byte> source = owner->bytes_->bytes();
    if (source.size() < 0x200)
        return Result<std::monostate>::failure(
            Error{ErrorCode::codec, "NDS cartridge header is truncated"});
    const std::uint32_t arm9_offset = read_u32(source, 0x20);
    const std::uint32_t arm9_size = read_u32(source, 0x2c);
    const std::uint32_t arm7_offset = read_u32(source, 0x30);
    const std::uint32_t arm7_size = read_u32(source, 0x3c);
    const std::uint32_t fnt_offset = read_u32(source, 0x40);
    const std::uint32_t fnt_size = read_u32(source, 0x44);
    const std::uint32_t fat_offset = read_u32(source, 0x48);
    const std::uint32_t fat_size = read_u32(source, 0x4c);
    const std::uint32_t arm9_overlay_offset = read_u32(source, 0x50);
    const std::uint32_t arm9_overlay_size = read_u32(source, 0x54);
    const std::uint32_t arm7_overlay_offset = read_u32(source, 0x58);
    const std::uint32_t arm7_overlay_size = read_u32(source, 0x5c);
    if (!fits(source, arm9_offset, arm9_size) || !fits(source, arm7_offset, arm7_size) ||
        !fits(source, fnt_offset, fnt_size) || !fits(source, fat_offset, fat_size) ||
        !fits(source, arm9_overlay_offset, arm9_overlay_size) ||
        !fits(source, arm7_overlay_offset, arm7_overlay_size) || fat_size % 8 != 0 ||
        arm9_overlay_size % 32 != 0 || arm7_overlay_size % 32 != 0)
        return Result<std::monostate>::failure(
            Error{ErrorCode::codec, "NDS section table is malformed"});
    const std::size_t file_count = fat_size / 8;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> fat;
    fat.reserve(file_count);
    for (std::size_t file_id = 0; file_id < file_count; ++file_id) {
        const std::size_t record = static_cast<std::size_t>(fat_offset) + file_id * 8;
        const std::uint32_t start = read_u32(source, record);
        const std::uint32_t end = read_u32(source, record + 4);
        if (start > end || !fits(source, start, static_cast<std::uint64_t>(end) - start))
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "NDS FAT record is out of bounds"});
        fat.emplace_back(start, end);
    }
    const auto file_ids = parse_file_names(source.subspan(fnt_offset, fnt_size), file_count);
    if (!file_ids)
        return Result<std::monostate>::failure(Error{ErrorCode::codec, "NDS FNT is malformed"});
    const auto arm9_overlays =
        parse_overlay_table(source.subspan(arm9_overlay_offset, arm9_overlay_size), file_count);
    const auto arm7_overlays =
        parse_overlay_table(source.subspan(arm7_overlay_offset, arm7_overlay_size), file_count);
    if (!arm9_overlays || !arm7_overlays)
        return Result<std::monostate>::failure(
            Error{ErrorCode::codec, "NDS overlay table is malformed"});

    owner->fat_ = std::move(fat);
    owner->file_ids_ = std::move(file_ids).value();
    owner->arm9_overlays_ = std::move(arm9_overlays).value();
    owner->arm7_overlays_ = std::move(arm7_overlays).value();
    return Result<std::monostate>::success();
}

Result<VerifiedCartridge> verify_cartridge(const storage::ImmutableBuffer& bytes,
                                           const std::vector<CartridgeVersion>& catalog,
                                           const std::string& expected_version_id,
                                           std::string display_name) {
    if (bytes == nullptr || display_name.empty() || expected_version_id.empty())
        return malformed_cartridge("source admission input is incomplete");
    const auto version = std::find_if(catalog.begin(), catalog.end(), [&](const auto& item) {
        return item.id == expected_version_id;
    });
    if (version == catalog.end() || version->sha1.size() != 40 || version->game_code.size() != 4 ||
        version->expected_size == 0)
        return malformed_cartridge("source catalog does not define the requested edition");

    const std::span<const std::byte> source = bytes->bytes();
    constexpr std::size_t header_size = 0x200;
    if (source.size() < header_size)
        return malformed_cartridge("NDS cartridge header is truncated");
    if (version->expected_size != source.size() || read_u32(source, 0x80) != source.size())
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS source size does not match its catalog entry"});
    if (std::string_view(as_chars(source.data() + 0x0c), 4) != version->game_code)
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS game code does not match its catalog entry"});
    const std::string digest = codec::sha1_hex(source);
    if (digest != version->sha1)
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS SHA-1 does not match its catalog entry"});

    auto indexed_owner =
        std::shared_ptr<VerifiedSource>(new VerifiedSource(bytes, digest, *version));
    if (auto indexed = index_verified_source(indexed_owner); !indexed)
        return Result<VerifiedCartridge>::failure(indexed.error());
    SourceOwner owner = std::move(indexed_owner);
    SourceDescriptor descriptor{version->id,
                                digest,
                                "nds",
                                std::nullopt,
                                std::move(display_name),
                                std::nullopt,
                                static_cast<std::uint64_t>(source.size())};
    auto banner = decode_static_banner(source);
    std::optional<std::array<std::byte, 4096>> banner_bytes;
    std::optional<Error> banner_error;
    if (banner)
        banner_bytes = std::move(banner).value();
    else
        banner_error = std::move(banner).error();
    return Result<VerifiedCartridge>::success(VerifiedCartridge{
        std::move(owner), std::move(descriptor), banner_bytes, std::move(banner_error)});
}

Result<VerifiedCartridge>
verify_cartridge_selection(const storage::ImmutableBuffer& bytes,
                           const std::vector<CartridgeVersion>& catalog,
                           std::optional<std::string> expected_version_id, std::string display_name,
                           const std::string& format, std::optional<std::string> zip_entry,
                           const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (format != "nds" && format != "zip")
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::invalid_input, "source format must be NDS or ZIP"});
    if (format == "nds" && zip_entry)
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::invalid_input, "NDS source cannot select a ZIP member"});
    if (zip_entry && !safe_zip_member(*zip_entry))
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::invalid_input, "ZIP member path is not safe"});
    if (bytes == nullptr || catalog.empty())
        return malformed_cartridge("source selection is incomplete");
    std::set<std::string> seen_ids;
    std::set<std::string> seen_hashes;
    for (const CartridgeVersion& version : catalog) {
        if (version.id.empty() || version.sha1.size() != 40 || version.game_code.size() != 4 ||
            version.expected_size == 0 ||
            !std::all_of(version.sha1.begin(), version.sha1.end(),
                         [](unsigned char value) {
                             return (value >= '0' && value <= '9') ||
                                    (value >= 'a' && value <= 'f');
                         }) ||
            !seen_ids.insert(version.id).second || !seen_hashes.insert(version.sha1).second)
            return Result<VerifiedCartridge>::failure(Error{
                ErrorCode::invalid_input, "source catalog contains invalid or duplicate records"});
    }
    if (expected_version_id &&
        std::none_of(catalog.begin(), catalog.end(), [&](const CartridgeVersion& version) {
            return version.id == *expected_version_id;
        }))
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::invalid_input, "expected source edition is absent from the catalog"});

    if (format == "nds") {
        if (!expected_version_id) {
            const std::string digest = codec::sha1_hex(bytes->bytes());
            const auto matched =
                std::find_if(catalog.begin(), catalog.end(),
                             [&](const auto& item) { return item.sha1 == digest; });
            if (matched == catalog.end())
                return Result<VerifiedCartridge>::failure(
                    Error{ErrorCode::source_mismatch, "NDS SHA-1 is not in the source catalog"});
            expected_version_id = matched->id;
        }
        return verify_cartridge(bytes, catalog, *expected_version_id, std::move(display_name));
    }

    std::vector<std::string> candidates;
    if (zip_entry) {
        candidates.push_back(*zip_entry);
    } else {
        auto listed = zip_nds_candidates(bytes->bytes());
        if (!listed)
            return Result<VerifiedCartridge>::failure(listed.error());
        candidates = std::move(listed).value();
        if (candidates.empty())
            return Result<VerifiedCartridge>::failure(
                Error{ErrorCode::codec, "source ZIP contains no safe NDS member"});
    }
    for (const std::string& candidate : candidates) {
        for (const CartridgeVersion& version : catalog) {
            if (expected_version_id && version.id != *expected_version_id)
                continue;
            auto member = verify_source(bytes, version.sha1, candidate, accounting);
            if (!member) {
                if (member.error().code != ErrorCode::source_mismatch)
                    return Result<VerifiedCartridge>::failure(member.error());
                continue;
            }
            auto verified = verify_cartridge(std::move(member).value(), catalog, version.id,
                                             std::move(display_name));
            if (!verified)
                return verified;
            verified.value().descriptor.kind = "zip";
            verified.value().descriptor.zip_entry = candidate;
            return verified;
        }
    }
    return Result<VerifiedCartridge>::failure(
        Error{ErrorCode::source_mismatch, "no NDS member SHA-1 matches the source catalog"});
}

Result<FileInspection> inspect_file(const SourceOwner& source, std::uint32_t file_id,
                                    std::shared_ptr<storage::ByteAccounting> accounting) {
    if (source == nullptr)
        return Result<FileInspection>::failure(
            Error{ErrorCode::invalid_input, "file inspection requires a verified source"});
    if (file_id >= source->fat_.size())
        return Result<FileInspection>::failure(
            Error{ErrorCode::out_of_range, "NDS file id is outside the verified FAT"});
    const auto [start, end] = source->fat_[file_id];
    const std::span<const std::byte> cartridge = source->bytes()->bytes();
    assert(start <= end && fits(cartridge, start, static_cast<std::uint64_t>(end) - start));
    const auto contents = cartridge.subspan(start, end - start);
    auto builder = storage::BufferBuilder::create(contents.size(), std::move(accounting),
                                                  storage::ByteCategory::prepared);
    if (!builder)
        return Result<FileInspection>::failure(builder.error());
    auto appended = builder.value().append(contents);
    if (!appended)
        return Result<FileInspection>::failure(appended.error());
    auto copied = std::move(builder).value().seal();
    if (!copied)
        return Result<FileInspection>::failure(copied.error());
    const std::size_t magic_size = std::min<std::size_t>(contents.size(), 4);
    std::string magic =
        magic_size == 0 ? std::string{} : std::string(as_chars(contents.data()), magic_size);
    return Result<FileInspection>::success(FileInspection{
        file_id, std::move(copied).value(), codec::sha1_hex(contents), std::move(magic)});
}

Result<storage::ImmutableBuffer> read_file(const SourceOwner& source, const std::string& path,
                                           std::shared_ptr<storage::ByteAccounting> accounting) {
    if (source == nullptr || path.empty())
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::invalid_input, "ROM file reference is incomplete"});
    const auto found = source->file_ids_.find(path);
    if (found == source->file_ids_.end())
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::out_of_range, "ROM path is not present in the verified FNT"});
    auto file = inspect_file(source, found->second, std::move(accounting));
    if (!file)
        return Result<storage::ImmutableBuffer>::failure(file.error());
    return Result<storage::ImmutableBuffer>::success(std::move(file).value().bytes);
}

Result<std::uint32_t> file_id_for_path(const SourceOwner& source, std::string_view path) {
    if (source == nullptr || path.empty())
        return Result<std::uint32_t>::failure(
            Error{ErrorCode::invalid_input, "ROM file identity reference is incomplete"});
    const auto found = source->file_ids_.find(std::string(path));
    if (found == source->file_ids_.end())
        return Result<std::uint32_t>::failure(
            Error{ErrorCode::out_of_range, "ROM path is not present in the verified FNT"});
    return Result<std::uint32_t>::success(found->second);
}

Result<OverlayInfo> overlay_info(const SourceOwner& source, std::string_view cpu,
                                 std::uint32_t overlay_id) {
    if (source == nullptr)
        return Result<OverlayInfo>::failure(
            Error{ErrorCode::invalid_input, "overlay lookup requires a verified source"});
    const std::vector<OverlayTableEntry>* entries = nullptr;
    if (cpu == "arm9")
        entries = &source->arm9_overlays_;
    else if (cpu == "arm7")
        entries = &source->arm7_overlays_;
    else
        return Result<OverlayInfo>::failure(
            Error{ErrorCode::invalid_input, "unknown NDS overlay CPU"});
    const auto found = std::find_if(entries->begin(), entries->end(), [&](const auto& entry) {
        return entry.overlay_id == overlay_id;
    });
    if (found == entries->end())
        return Result<OverlayInfo>::failure(
            Error{ErrorCode::out_of_range, "NDS overlay ID is not present"});
    std::string path =
        "system/" + std::string(cpu) + "/overlay_" + std::to_string(overlay_id) + ".bin";
    for (const auto& [candidate, file_id] : source->file_ids_) {
        if (file_id == found->file_id) {
            path = candidate;
            break;
        }
    }
    return Result<OverlayInfo>::success(OverlayInfo{std::string(cpu), std::move(path), *found});
}

Result<storage::ImmutableBuffer> read_overlay(const SourceOwner& source, std::string_view cpu,
                                              std::uint32_t overlay_id,
                                              std::shared_ptr<storage::ByteAccounting> accounting) {
    auto info = overlay_info(source, cpu, overlay_id);
    if (!info)
        return Result<storage::ImmutableBuffer>::failure(info.error());
    if (info.value().record.file_id >= source->fat_.size())
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::codec, "NDS overlay file ID is outside the verified FAT"});
    const auto [start, end] = source->fat_[info.value().record.file_id];
    const auto cartridge = source->bytes()->bytes();
    const auto stored = cartridge.subspan(start, end - start);
    std::vector<std::byte> normalized;
    if (info.value().record.compressed) {
        auto decoded = decode_backwards_overlay(stored, info.value().record.ram_size);
        if (!decoded)
            return Result<storage::ImmutableBuffer>::failure(decoded.error());
        normalized = std::move(decoded).value();
    } else {
        normalized.assign(stored.begin(), stored.end());
    }
    auto builder = storage::BufferBuilder::create(normalized.size(), std::move(accounting),
                                                  storage::ByteCategory::prepared);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(normalized);
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

struct VerifiedSource::NarcEntry final {
    std::mutex mutex;
    bool loaded = false;
    std::shared_ptr<const NarcDirectory> directory;
    std::optional<Error> error;
};

Result<std::shared_ptr<const NarcDirectory>> inspect_narc(const SourceOwner& source,
                                                          std::uint32_t file_id) {
    if (source == nullptr)
        return Result<std::shared_ptr<const NarcDirectory>>::failure(
            Error{ErrorCode::invalid_input, "NARC inspection requires a verified source"});
    if (file_id >= source->fat_.size())
        return Result<std::shared_ptr<const NarcDirectory>>::failure(
            Error{ErrorCode::out_of_range, "NARC file id is outside the verified FAT"});
    std::shared_ptr<VerifiedSource::NarcEntry> entry;
    {
        std::lock_guard lock(source->narc_mutex_);
        auto& slot = source->narc_directories_[file_id];
        if (slot == nullptr)
            slot = std::make_shared<VerifiedSource::NarcEntry>();
        entry = slot;
    }
    std::lock_guard entry_lock(entry->mutex);
    if (entry->loaded) {
        if (entry->error)
            return Result<std::shared_ptr<const NarcDirectory>>::failure(*entry->error);
        return Result<std::shared_ptr<const NarcDirectory>>::success(entry->directory);
    }
    const auto [file_start, file_end] = source->fat_[file_id];
    const std::span<const std::byte> cartridge = source->bytes()->bytes();
    const auto narc = cartridge.subspan(file_start, file_end - file_start);
    const auto fail = [&entry](const char* message) {
        entry->error = Error{ErrorCode::codec, message};
        entry->loaded = true;
        return Result<std::shared_ptr<const NarcDirectory>>::failure(*entry->error);
    };
    const auto has_magic = [&narc](std::size_t offset, std::string_view magic) {
        return offset <= narc.size() && magic.size() <= narc.size() - offset &&
               std::equal(magic.begin(), magic.end(),
                          static_cast<const char*>(static_cast<const void*>(narc.data() + offset)));
    };
    if (narc.size() < 16 || !has_magic(0, "NARC") || read_u16(narc, 4) != 0xfffeU)
        return fail("NARC header is malformed");
    const std::size_t declared_size = read_u32(narc, 8);
    const std::size_t header_size = read_u16(narc, 12);
    const std::size_t block_count = read_u16(narc, 14);
    if (declared_size < 16 || declared_size > narc.size() || header_size < 16 ||
        header_size > declared_size)
        return fail("NARC length or header size is invalid");
    std::size_t offset = header_size;
    std::optional<std::vector<NarcMember>> members;
    std::optional<std::size_t> gmif_data;
    std::size_t gmif_size = 0;
    for (std::size_t block_index = 0; block_index < block_count; ++block_index) {
        if (offset > declared_size || declared_size - offset < 8)
            return fail("NARC block header is truncated");
        const std::size_t block_size = read_u32(narc, offset + 4);
        if (block_size < 8 || block_size > declared_size - offset)
            return fail("NARC block exceeds its archive");
        if (has_magic(offset, "BTAF")) {
            if (members || block_size < 12)
                return fail("NARC file allocation table is duplicated or truncated");
            const std::size_t count = read_u16(narc, offset + 8);
            if (count > (block_size - 12) / 8)
                return fail("NARC file allocation records exceed their block");
            std::vector<NarcMember> parsed;
            parsed.reserve(count);
            for (std::size_t member_id = 0; member_id < count; ++member_id) {
                const std::size_t record = offset + 12 + member_id * 8;
                const std::uint32_t start = read_u32(narc, record);
                const std::uint32_t end = read_u32(narc, record + 4);
                if (start > end)
                    return fail("NARC member range is reversed");
                parsed.push_back(NarcMember{static_cast<std::uint32_t>(member_id), start,
                                            static_cast<std::uint32_t>(end - start)});
            }
            members = std::move(parsed);
        } else if (has_magic(offset, "GMIF")) {
            if (gmif_data)
                return fail("NARC image data block is duplicated");
            gmif_data = offset + 8;
            gmif_size = block_size - 8;
        }
        offset += block_size;
    }
    if (!members || !gmif_data)
        return fail("NARC required block is missing");
    for (const NarcMember& member : *members) {
        if (member.offset > gmif_size || member.size > gmif_size - member.offset)
            return fail("NARC member exceeds its image data block");
    }
    if (*gmif_data > std::numeric_limits<std::uint32_t>::max() - file_start)
        return fail("NARC member data offset exceeds the supported source range");
    auto directory = std::make_shared<const NarcDirectory>(NarcDirectory{
        file_id, static_cast<std::uint32_t>(file_start + *gmif_data), std::move(*members)});
    entry->directory = directory;
    entry->loaded = true;
    return Result<std::shared_ptr<const NarcDirectory>>::success(std::move(directory));
}

Result<std::shared_ptr<const NarcDirectory>> inspect_narc(const SourceOwner& source,
                                                          const std::string& path) {
    if (source == nullptr)
        return Result<std::shared_ptr<const NarcDirectory>>::failure(
            Error{ErrorCode::invalid_input, "NARC inspection requires a verified source"});
    const auto found = source->file_ids_.find(path);
    if (found == source->file_ids_.end())
        return Result<std::shared_ptr<const NarcDirectory>>::failure(
            Error{ErrorCode::out_of_range, "NARC path is absent from the verified source"});
    return inspect_narc(source, found->second);
}

Result<storage::ImmutableBuffer>
read_narc_member(const SourceOwner& source, std::uint32_t file_id, std::uint32_t member_id,
                 std::shared_ptr<storage::ByteAccounting> accounting) {
    auto directory = inspect_narc(source, file_id);
    if (!directory)
        return Result<storage::ImmutableBuffer>::failure(directory.error());
    const auto& members = directory.value()->members;
    if (member_id >= members.size())
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::out_of_range, "NARC member id is outside its directory"});
    const NarcMember& member = members[member_id];
    const std::size_t offset = directory.value()->data_offset + member.offset;
    const auto source_bytes = source->bytes()->bytes();
    if (!fits(source_bytes, offset, member.size))
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::codec, "NARC member exceeds the verified source"});
    auto builder = storage::BufferBuilder::create(member.size, std::move(accounting));
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(source_bytes.subspan(offset, member.size));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

Result<storage::ImmutableBuffer>
read_narc_member(const SourceOwner& source, const std::string& path, std::uint32_t member_id,
                 std::shared_ptr<storage::ByteAccounting> accounting) {
    if (source == nullptr)
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::invalid_input, "NARC read requires a verified source"});
    const auto found = source->file_ids_.find(path);
    if (found == source->file_ids_.end())
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::out_of_range, "NARC path is absent from the verified source"});
    return read_narc_member(source, found->second, member_id, std::move(accounting));
}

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
            return CartridgeImage{read_u32(bytes, offset), read_u32(bytes, offset + 4),
                                  read_u32(bytes, offset + 8), read_u32(bytes, offset + 12)};
        };
        const auto region = [&](std::size_t offset) {
            return CartridgeRegion{read_u32(bytes, offset), read_u32(bytes, offset + 4)};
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
                                     read_u32(bytes, 0x68),
                                     read_u32(bytes, 0x80),
                                     read_u32(bytes, 0x84)};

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
        const std::uint32_t source_offset = read_u32(cartridge, 0x20);
        const std::uint32_t ram_address = read_u32(cartridge, 0x28);
        const std::uint32_t raw_size = read_u32(cartridge, 0x2c);
        const std::uint32_t entry_address = read_u32(cartridge, 0x24);
        const auto raw = cartridge.subspan(source_offset, raw_size);
        std::vector<std::byte> normalized(raw.begin(), raw.end());
        std::string normalization = "raw";
        if (raw.size() >= 8) {
            const std::uint32_t added_size = read_u32(raw, raw.size() - 4);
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
    if (query.detail) {
        const auto named_file =
            std::find_if(source->file_ids_.begin(), source->file_ids_.end(),
                         [&query](const auto& entry) { return entry.second == query.file_id; });
        if (named_file == source->file_ids_.end())
            return Result<SourceInspectionResult>::failure(
                Error{ErrorCode::out_of_range, "NARC file ID has no verified FNT path"});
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
                }
            } else if (magic == "BMD0") {
                kind = "nsbmd";
                auto projected = project_nsbmd(normalized_bytes);
                if (projected) {
                    nsbmd_structure = std::move(projected).value().structure;
                    status = "decoded";
                } else {
                    status = "decode-failed";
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
                }
            } else if (magic == "RECN" || magic == "RNAN" || magic == "BTX0") {
                return Result<SourceInspectionResult>::failure(
                    Error{ErrorCode::invalid_input,
                          "member detail projection is unavailable for this kind"});
            }
        }
        return Result<SourceInspectionResult>::success(SourceInspectionResult{
            MemberDetailInspection{query.file_id,
                                   *query.member_id,
                                   named_file->first,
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
    std::string kind = "unknown";
    std::optional<MemberInspection::NcgrSummary> summary;
    std::optional<MemberInspection::NclrSummary> nclr_summary;
    std::optional<MemberInspection::NscrSummary> nscr_summary;
    std::optional<MemberInspection::NcerSummary> ncer_summary;
    std::optional<MemberInspection::NanrSummary> nanr_summary;
    std::optional<MemberInspection::NsbtxSummary> nsbtx_summary;
    std::optional<MemberInspection::NsbmdSummary> nsbmd_summary;
    std::optional<MemberInspection::NitroAnimationSummary> animation_summary;
    std::optional<std::string> member_error = std::move(decode_error);
    if (compression != "lz11" && normalized_bytes.size() >= 4U) {
        const std::string_view magic(
            static_cast<const char*>(static_cast<const void*>(normalized_bytes.data())), 4U);
        if (magic == "RGCN") {
            kind = "ncgr";
            auto decoded = nitro::g2d::decode_ncgr(normalized_bytes);
            if (decoded) {
                const auto projected = nitro::g2d::project_ncgr(decoded.value());
                status = "decoded";
                summary = MemberInspection::NcgrSummary{projected.depth, projected.tile_count};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RLCN") {
            kind = "nclr";
            auto decoded = nitro::g2d::decode_nclr(normalized_bytes);
            if (decoded) {
                status = "decoded";
                nclr_summary = MemberInspection::NclrSummary{
                    static_cast<std::uint32_t>(decoded.value().colors.size())};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RCSN") {
            kind = "nscr";
            auto decoded = nitro::g2d::decode_nscr(normalized_bytes);
            if (decoded) {
                status = "decoded";
                const auto projected = nitro::g2d::summarize_nscr(decoded.value());
                nscr_summary = MemberInspection::NscrSummary{projected.width,
                                                             projected.height,
                                                             projected.entry_count,
                                                             projected.max_referenced_tile,
                                                             projected.max_referenced_palette,
                                                             projected.h_flip_count,
                                                             projected.v_flip_count};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RECN") {
            kind = "ncer";
            auto decoded = nitro::g2d::decode_ncer(normalized_bytes);
            if (decoded) {
                status = "decoded";
                const auto projected = nitro::g2d::summarize_ncer(decoded.value());
                ncer_summary =
                    MemberInspection::NcerSummary{projected.cell_count, projected.object_count};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RNAN") {
            kind = "nanr";
            auto decoded = nitro::g2d::decode_nanr(normalized_bytes);
            if (decoded) {
                status = "decoded";
                const auto projected = nitro::g2d::summarize_nanr(decoded.value());
                nanr_summary = MemberInspection::NanrSummary{
                    projected.animation_count, projected.frame_count, projected.total_duration};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTX0") {
            kind = "nsbtx";
            auto decoded = nitro::g3d::decode_btx0(normalized_bytes);
            if (decoded) {
                status = "decoded";
                nsbtx_summary = MemberInspection::NsbtxSummary{
                    static_cast<std::uint32_t>(decoded.value().textures.size()),
                    static_cast<std::uint32_t>(decoded.value().palettes.size())};
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BMD0") {
            kind = "nsbmd";
            auto projected = project_nsbmd(normalized_bytes);
            if (projected) {
                status = "decoded";
                nsbmd_summary = projected.value().summary;
            } else {
                status = "decode-failed";
                member_error = projected.error().context;
            }
        } else if (magic == "BCA0") {
            kind = "nsbca";
            auto decoded = nitro::g3d::decode_nsbca(normalized_bytes);
            if (decoded) {
                std::uint64_t frame_count = 0;
                std::uint64_t target_count = 0;
                for (const auto& animation : decoded.value()) {
                    frame_count += animation.frame_count;
                    target_count += animation.targets.size();
                }
                animation_summary = MemberInspection::NitroAnimationSummary{
                    "NSBCA", static_cast<std::uint32_t>(decoded.value().size()), frame_count,
                    target_count};
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTA0") {
            kind = "nsbta";
            auto decoded = nitro::g3d::decode_nsbta(normalized_bytes);
            if (decoded) {
                std::uint64_t frame_count = 0;
                std::uint64_t target_count = 0;
                for (const auto& animation : decoded.value()) {
                    frame_count += animation.frame_count;
                    target_count += animation.targets.size();
                }
                animation_summary = MemberInspection::NitroAnimationSummary{
                    "NSBTA", static_cast<std::uint32_t>(decoded.value().size()), frame_count,
                    target_count};
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BTP0") {
            kind = "nsbtp";
            auto decoded = nitro::g3d::decode_nsbtp(normalized_bytes);
            if (decoded) {
                std::uint64_t frame_count = 0;
                std::uint64_t target_count = 0;
                for (const auto& animation : decoded.value()) {
                    frame_count += animation.frame_count;
                    target_count += animation.targets.size();
                }
                animation_summary = MemberInspection::NitroAnimationSummary{
                    "NSBTP", static_cast<std::uint32_t>(decoded.value().size()), frame_count,
                    target_count};
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "BMA0") {
            kind = "nsbma";
            auto decoded = nitro::g3d::decode_nsbma(normalized_bytes);
            if (decoded) {
                std::uint64_t frame_count = 0;
                std::uint64_t target_count = 0;
                for (const auto& animation : decoded.value()) {
                    frame_count += animation.frame_count;
                    target_count += animation.targets.size();
                }
                animation_summary = MemberInspection::NitroAnimationSummary{
                    "NSBMA", static_cast<std::uint32_t>(decoded.value().size()), frame_count,
                    target_count};
                status = "decoded";
            } else {
                status = "decode-failed";
                member_error = decoded.error().context;
            }
        } else if (magic == "RECN" || magic == "RNAN" || magic == "BTX0") {
            return Result<SourceInspectionResult>::failure(Error{
                ErrorCode::invalid_input, "member classification is unavailable for this kind"});
        }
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
