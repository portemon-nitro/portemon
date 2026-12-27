#include "runtime/src/rom/source.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/endian.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/zip.hpp"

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
    return codec::load_le_u16(bytes, offset);
}

std::uint32_t read_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return codec::load_le_u32(bytes, offset);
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
    // The banner must lie within the used cartridge size (header
    // 0x80), not merely within the padded file image: trailing
    // padding past the used size is not cartridge content, so a
    // banner truncated at the used-size boundary is out of range.
    const std::uint32_t used_size = source.size() >= 0x84 ? read_u32(source, 0x80) : 0;
    const std::size_t cartridge_size =
        used_size != 0 && used_size <= source.size() ? used_size : source.size();
    if (banner_offset > cartridge_size || banner_size > cartridge_size - banner_offset)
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

struct FntDirectory final {
    std::uint32_t offset;
    std::uint16_t first_file;
    std::uint16_t parent;
};

Result<std::vector<FntDirectory>> parse_fnt_directories(std::span<const std::byte> fnt,
                                                        std::size_t fat_count,
                                                        std::uint16_t directory_count) {
    const auto fail = [](const char* context) {
        return Result<std::vector<FntDirectory>>::failure(Error{ErrorCode::codec, context});
    };
    std::vector<FntDirectory> directories;
    directories.reserve(std::min<std::size_t>(directory_count, 1024));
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
            return fail("NDS FNT directory record is invalid");
        directories.push_back(FntDirectory{offset, first_file, parent});
    }
    return Result<std::vector<FntDirectory>>::success(std::move(directories));
}

struct FntWalker final {
    std::span<const std::byte> fnt;
    const std::vector<FntDirectory>& directories;
    std::size_t fat_count;
    std::map<std::string, std::uint32_t> files;
    std::vector<bool> visited;

    bool scan_directory(const FntDirectory& directory, const std::string& prefix,
                        std::vector<std::pair<std::size_t, std::string>>& children) {
        std::size_t cursor = directory.offset;
        std::uint64_t file_id = directory.first_file;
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
                if (child_id < 0xf000U || child_id >= 0xf000U + directories.size())
                    return false;
                children.emplace_back(child_id - 0xf000U, name);
            } else {
                if (file_id >= fat_count ||
                    !files.emplace(prefix + name, static_cast<std::uint32_t>(file_id)).second)
                    return false;
                ++file_id;
            }
        }
        return cursor <= fnt.size() && cursor != 0 &&
               std::to_integer<unsigned>(fnt[cursor - 1]) == 0;
    }

    bool visit(std::size_t index, const std::string& prefix, std::uint16_t parent_id) {
        if (index >= directories.size() || visited[index] ||
            (index != 0 && directories[index].parent != parent_id))
            return false;
        visited[index] = true;
        std::vector<std::pair<std::size_t, std::string>> children;
        if (!scan_directory(directories[index], prefix, children))
            return false;
        for (const auto& [child_index, name] : children) {
            const std::uint16_t current_id = static_cast<std::uint16_t>(0xf000U + index);
            if (!visit(child_index, prefix + name + "/", current_id))
                return false;
            if (directories[child_index].parent != 0xf000U + index)
                return false;
        }
        return true;
    }
};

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
    auto directories = parse_fnt_directories(fnt, fat_count, directory_count);
    if (!directories)
        return Result<std::map<std::string, std::uint32_t>>::failure(directories.error());
    FntWalker walker{
        fnt, directories.value(), fat_count, {}, std::vector<bool>(directory_count, false)};
    if (!walker.visit(0, "", 0xf000U) ||
        std::find(walker.visited.begin(), walker.visited.end(), false) != walker.visited.end())
        return Result<std::map<std::string, std::uint32_t>>::failure(
            Error{ErrorCode::codec, "NDS FNT hierarchy is malformed"});
    return Result<std::map<std::string, std::uint32_t>>::success(std::move(walker.files));
}

bool safe_zip_member(std::string_view name) { return codec::is_confined_relative_path(name); }

Result<std::span<const std::byte>> zip_member_body(std::span<const std::byte> bytes,
                                                   const codec::ZipDirectoryEntry& entry) {
    using ResultType = Result<std::span<const std::byte>>;
    const auto invalid = [](const char* context) {
        return ResultType::failure(Error{ErrorCode::codec, context});
    };
    const std::size_t local = entry.local_offset;
    if (local > bytes.size() || bytes.size() - local < 30 ||
        codec::read_zip_u32(bytes, local) != 0x04034b50U)
        return invalid("source ZIP local member header is malformed");
    const std::uint16_t local_flags = codec::read_zip_u16(bytes, local + 6);
    const std::uint16_t local_method = codec::read_zip_u16(bytes, local + 8);
    const std::uint16_t local_name_length = codec::read_zip_u16(bytes, local + 26);
    const std::uint16_t local_extra_length = codec::read_zip_u16(bytes, local + 28);
    const std::uint64_t data_offset =
        static_cast<std::uint64_t>(local) + 30ULL + local_name_length + local_extra_length;
    if (local_flags != entry.flags || local_method != entry.method ||
        local_name_length != entry.name.size() || data_offset > bytes.size() ||
        entry.packed_size > bytes.size() - data_offset ||
        std::string_view(as_chars(bytes.data() + local + 30), local_name_length) != entry.name)
        return invalid("source ZIP local and central member records disagree");
    return ResultType::success(
        bytes.subspan(static_cast<std::size_t>(data_offset), entry.packed_size));
}

// Inflates one ZIP member into its own buffer, checking its CRC-32.
// The caller checks the SHA-1 against the catalog once, so a
// selection never inflates the same member per edition.
Result<storage::ImmutableBuffer>
extract_zip_member(std::span<const std::byte> bytes, const codec::ZipDirectoryEntry& entry,
                   std::shared_ptr<storage::ByteAccounting> accounting) {
    using ResultType = Result<storage::ImmutableBuffer>;
    const auto invalid = [](const char* context) {
        return ResultType::failure(Error{ErrorCode::codec, context});
    };
    auto body = zip_member_body(bytes, entry);
    if (!body)
        return ResultType::failure(body.error());
    const auto packed = body.value();
    auto builder = storage::BufferBuilder::create(entry.logical_size, std::move(accounting),
                                                  storage::ByteCategory::source);
    if (!builder)
        return ResultType::failure(builder.error());
    if (entry.method == 0) {
        if (entry.packed_size != entry.logical_size || codec::crc32(packed) != entry.crc32)
            return invalid("source ZIP member CRC-32 checksum does not match");
        if (auto appended = builder.value().append(packed); !appended)
            return ResultType::failure(appended.error());
        return std::move(builder).value().seal();
    }
    // Inflate straight into the builder's storage: the member is
    // held once, not as a builder plus an intermediate vector.
    auto& builder_ref = builder.value();
    if (auto resized = builder_ref.resize(entry.logical_size); !resized)
        return ResultType::failure(resized.error());
    auto range = builder_ref.writable_range(0, entry.logical_size);
    if (!range)
        return ResultType::failure(range.error());
    if (auto inflated = codec::inflate_into(packed, range.value()); !inflated)
        return ResultType::failure(inflated.error());
    if (codec::crc32(range.value()) != entry.crc32)
        return invalid("source ZIP member CRC-32 checksum does not match");
    return std::move(builder_ref).seal();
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
    auto entries = codec::read_zip_directory(bytes, "source");
    if (!entries)
        return Result<storage::ImmutableBuffer>::failure(entries.error());
    const codec::ZipDirectoryEntry* selected = nullptr;
    for (const codec::ZipDirectoryEntry& entry : entries.value().entries) {
        if (entry.name != *zip_entry)
            continue;
        if (selected != nullptr)
            return invalid("source ZIP contains duplicate selected member names");
        selected = &entry;
    }
    if (selected == nullptr)
        return invalid("source ZIP member is missing");
    auto extracted = extract_zip_member(bytes, *selected, std::move(accounting));
    if (!extracted)
        return Result<storage::ImmutableBuffer>::failure(extracted.error());
    if (codec::sha1_hex(extracted.value()->bytes()) != expected_sha1)
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::source_mismatch,
                  "source ZIP member SHA-1 does not match the selected profile"});
    return extracted;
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
    fat.reserve(std::min(file_count, std::size_t{1024}));
    for (std::size_t file_id = 0; file_id < file_count; ++file_id) {
        const std::size_t record = static_cast<std::size_t>(fat_offset) + file_id * 8;
        const std::uint32_t start = read_u32(source, record);
        const std::uint32_t end = read_u32(source, record + 4);
        if (start > end || !fits(source, start, static_cast<std::uint64_t>(end) - start))
            return Result<std::monostate>::failure(
                Error{ErrorCode::codec, "NDS FAT record is out of bounds"});
        fat.emplace_back(start, end);
    }
    auto file_ids = parse_file_names(source.subspan(fnt_offset, fnt_size), file_count);
    if (!file_ids)
        return Result<std::monostate>::failure(file_ids.error());
    auto arm9_overlays =
        parse_overlay_table(source.subspan(arm9_overlay_offset, arm9_overlay_size), file_count);
    auto arm7_overlays =
        parse_overlay_table(source.subspan(arm7_overlay_offset, arm7_overlay_size), file_count);
    if (!arm9_overlays)
        return Result<std::monostate>::failure(arm9_overlays.error());
    if (!arm7_overlays)
        return Result<std::monostate>::failure(arm7_overlays.error());

    owner->fat_ = std::move(fat);
    owner->file_ids_ = std::move(file_ids).value();
    owner->arm9_overlays_ = std::move(arm9_overlays).value();
    owner->arm7_overlays_ = std::move(arm7_overlays).value();
    return Result<std::monostate>::success();
}

Result<std::shared_ptr<VerifiedSource>>
VerifiedSource::create_indexed(storage::ImmutableBuffer bytes, std::string sha1,
                               std::optional<CartridgeVersion> version) {
    auto owner = std::shared_ptr<VerifiedSource>(
        new VerifiedSource(std::move(bytes), std::move(sha1), std::move(version)));
    if (auto indexed = index_verified_source(owner); !indexed)
        return Result<std::shared_ptr<VerifiedSource>>::failure(indexed.error());
    return Result<std::shared_ptr<VerifiedSource>>::success(std::move(owner));
}

namespace {
// Selection already hashed these bytes to match the catalog entry;
// this skips the second SHA-1 pass verify_cartridge would repeat.
Result<VerifiedCartridge> verify_cartridge_with_digest(const storage::ImmutableBuffer& bytes,
                                                       const std::vector<CartridgeVersion>& catalog,
                                                       const std::string& expected_version_id,
                                                       std::string display_name,
                                                       const std::string& digest) {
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
    if (version->expected_size != source.size())
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS source size does not match its catalog entry"});
    if (std::string_view(as_chars(source.data() + 0x0c), 4) != version->game_code)
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS game code does not match its catalog entry"});
    if (digest != version->sha1)
        return Result<VerifiedCartridge>::failure(
            Error{ErrorCode::source_mismatch, "NDS SHA-1 does not match its catalog entry"});

    auto indexed = VerifiedSource::create_indexed(bytes, digest, *version);
    if (!indexed)
        return Result<VerifiedCartridge>::failure(indexed.error());
    SourceOwner owner = std::move(indexed).value();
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
} // namespace

Result<VerifiedCartridge> verify_cartridge(const storage::ImmutableBuffer& bytes,
                                           const std::vector<CartridgeVersion>& catalog,
                                           const std::string& expected_version_id,
                                           std::string display_name) {
    if (bytes == nullptr)
        return malformed_cartridge("source admission input is incomplete");
    return verify_cartridge_with_digest(bytes, catalog, expected_version_id,
                                        std::move(display_name), codec::sha1_hex(bytes->bytes()));
}

namespace {

Result<std::monostate>
validate_cartridge_catalog(const std::vector<CartridgeVersion>& catalog,
                           const std::optional<std::string>& expected_version_id) {
    const auto fail = [](const char* context) {
        return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, context});
    };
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
            return fail("source catalog contains invalid or duplicate records");
    }
    if (expected_version_id &&
        std::none_of(catalog.begin(), catalog.end(), [&](const CartridgeVersion& version) {
            return version.id == *expected_version_id;
        }))
        return fail("expected source edition is absent from the catalog");
    return Result<std::monostate>::success();
}

Result<std::vector<std::string>>
zip_nds_candidates(const std::vector<codec::ZipDirectoryEntry>& entries,
                   const std::optional<std::string>& zip_entry) {
    if (zip_entry)
        return Result<std::vector<std::string>>::success(std::vector<std::string>{*zip_entry});
    std::vector<std::string> candidates;
    for (const codec::ZipDirectoryEntry& entry : entries) {
        const std::string& name = entry.name;
        if (safe_zip_member(name) && name.size() >= 4) {
            const std::size_t suffix = name.size() - 4;
            if (std::tolower(static_cast<unsigned char>(name[suffix])) == '.' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 1])) == 'n' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 2])) == 'd' &&
                std::tolower(static_cast<unsigned char>(name[suffix + 3])) == 's')
                candidates.push_back(name);
        }
    }
    std::sort(candidates.begin(), candidates.end());
    if (candidates.empty())
        return Result<std::vector<std::string>>::failure(
            Error{ErrorCode::codec, "source ZIP contains no safe NDS member"});
    return Result<std::vector<std::string>>::success(std::move(candidates));
}

} // namespace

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
    if (auto validated = validate_cartridge_catalog(catalog, expected_version_id); !validated)
        return Result<VerifiedCartridge>::failure(validated.error());

    if (format == "nds") {
        const std::string digest = codec::sha1_hex(bytes->bytes());
        const auto matched = std::find_if(catalog.begin(), catalog.end(), [&](const auto& item) {
            return item.sha1 == digest && (!expected_version_id || item.id == *expected_version_id);
        });
        if (matched == catalog.end())
            return Result<VerifiedCartridge>::failure(
                Error{ErrorCode::source_mismatch, "NDS SHA-1 is not in the source catalog"});
        return verify_cartridge_with_digest(bytes, catalog, matched->id, std::move(display_name),
                                            digest);
    }

    // One directory parse serves both candidate listing and member
    // extraction; zip_nds_candidates parsed it a second time.
    auto entries = codec::read_zip_directory(bytes->bytes(), "source");
    if (!entries)
        return Result<VerifiedCartridge>::failure(entries.error());
    auto zip_candidates = zip_nds_candidates(entries.value().entries, zip_entry);
    if (!zip_candidates)
        return Result<VerifiedCartridge>::failure(zip_candidates.error());
    for (const std::string& candidate : zip_candidates.value()) {
        const codec::ZipDirectoryEntry* entry = nullptr;
        std::size_t selected_count = 0;
        for (const codec::ZipDirectoryEntry& listed_entry : entries.value().entries) {
            if (listed_entry.name == candidate) {
                if (entry == nullptr)
                    entry = &listed_entry;
                ++selected_count;
            }
        }
        if (selected_count > 1)
            return Result<VerifiedCartridge>::failure(
                Error{ErrorCode::codec, "source ZIP contains duplicate selected member names"});
        if (entry == nullptr) {
            if (zip_entry && candidate == *zip_entry)
                return Result<VerifiedCartridge>::failure(
                    Error{ErrorCode::codec, "source ZIP member is missing"});
            continue;
        }
        // Skip members whose declared size matches no catalog
        // edition before paying for one inflation.
        const bool size_matches =
            std::any_of(catalog.begin(), catalog.end(), [&](const CartridgeVersion& version) {
                return (!expected_version_id || version.id == *expected_version_id) &&
                       version.expected_size == entry->logical_size;
            });
        if (!size_matches)
            continue;
        auto member = extract_zip_member(bytes->bytes(), *entry, accounting);
        if (!member)
            return Result<VerifiedCartridge>::failure(member.error());
        const std::string digest = codec::sha1_hex(member.value()->bytes());
        const auto matched =
            std::find_if(catalog.begin(), catalog.end(), [&](const CartridgeVersion& version) {
                return version.sha1 == digest &&
                       (!expected_version_id || version.id == *expected_version_id);
            });
        if (matched == catalog.end())
            continue;
        auto verified = verify_cartridge_with_digest(std::move(member).value(), catalog,
                                                     matched->id, std::move(display_name), digest);
        if (!verified)
            return verified;
        verified.value().descriptor.kind = "zip";
        verified.value().descriptor.zip_entry = candidate;
        return verified;
    }
    return Result<VerifiedCartridge>::failure(
        Error{ErrorCode::source_mismatch, "no NDS member SHA-1 matches the source catalog"});
}

Result<FileInspection> inspect_file(const SourceOwner& source, std::uint32_t file_id,
                                    std::shared_ptr<storage::ByteAccounting> accounting,
                                    bool compute_digest) {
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
        file_id, std::move(copied).value(),
        compute_digest ? codec::sha1_hex(contents) : std::string{}, std::move(magic)});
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
    auto file = inspect_file(source, found->second, std::move(accounting), false);
    if (!file)
        return Result<storage::ImmutableBuffer>::failure(file.error());
    return Result<storage::ImmutableBuffer>::success(std::move(file).value().bytes);
}

Result<std::string> file_sha1(const SourceOwner& source, std::uint32_t file_id) {
    if (source == nullptr)
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "file digest requires a verified source"});
    if (file_id >= source->fat_.size())
        return Result<std::string>::failure(
            Error{ErrorCode::out_of_range, "NDS file id is outside the verified FAT"});
    {
        const std::lock_guard<std::mutex> lock(source->file_digest_mutex_);
        const auto cached = source->file_digests_.find(file_id);
        if (cached != source->file_digests_.end())
            return Result<std::string>::success(cached->second);
    }
    const auto [start, end] = source->fat_[file_id];
    const std::span<const std::byte> cartridge = source->bytes()->bytes();
    assert(start <= end && fits(cartridge, start, static_cast<std::uint64_t>(end) - start));
    const std::string digest = codec::sha1_hex(cartridge.subspan(start, end - start));
    const std::lock_guard<std::mutex> lock(source->file_digest_mutex_);
    source->file_digests_.emplace(file_id, digest);
    return Result<std::string>::success(digest);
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
    std::string path = std::string("system/") + (cpu == "arm9" ? "overlay9/" : "overlay7/") +
                       "overlay_" + std::to_string(overlay_id) + ".bin";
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
            parsed.reserve(std::min(count, std::size_t{1024}));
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

} // namespace portemon::runtime::rom
