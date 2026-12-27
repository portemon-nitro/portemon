// ZIP32 record primitives (local, central, and end records).
#include "runtime/src/codec/zip.hpp"

#include "runtime/src/codec/endian.hpp"

#include <algorithm>
#include <cassert>
#include <cstring>
#include <limits>
#include <optional>
#include <utility>

namespace portemon::runtime::codec {
namespace {
void put16(std::vector<std::byte>& bytes, std::uint16_t value) {
    bytes.push_back(static_cast<std::byte>(value & 0xffU));
    bytes.push_back(static_cast<std::byte>((value >> 8U) & 0xffU));
}

void put32(std::vector<std::byte>& bytes, std::uint32_t value) {
    put16(bytes, static_cast<std::uint16_t>(value & 0xffffU));
    put16(bytes, static_cast<std::uint16_t>(value >> 16U));
}

std::string read_name(std::span<const std::byte> bytes, std::size_t offset, std::size_t length) {
    std::string name(length, '\0');
    std::memcpy(name.data(), bytes.data() + offset, length);
    return name;
}

void append_name(std::vector<std::byte>& bytes, const std::string& value) {
    for (const char character : value) {
        bytes.push_back(static_cast<std::byte>(static_cast<unsigned char>(character)));
    }
}
} // namespace

void append_zip_local_header(std::vector<std::byte>& bytes, const ZipMember& member) {
    assert(member.name.size() <= std::numeric_limits<std::uint16_t>::max());
    put32(bytes, 0x04034b50U);
    put16(bytes, 20);
    put16(bytes, 0);
    put16(bytes, member.method);
    put16(bytes, 0);
    put16(bytes, 0);
    put32(bytes, member.crc32);
    put32(bytes, member.packed_size);
    put32(bytes, member.logical_size);
    put16(bytes, static_cast<std::uint16_t>(member.name.size()));
    put16(bytes, 0);
    append_name(bytes, member.name);
}

void append_zip_central_header(std::vector<std::byte>& bytes, const ZipMember& member,
                               std::uint32_t local_offset) {
    assert(member.name.size() <= std::numeric_limits<std::uint16_t>::max());
    put32(bytes, 0x02014b50U);
    put16(bytes, 20);
    put16(bytes, 20);
    put16(bytes, 0);
    put16(bytes, member.method);
    put16(bytes, 0);
    put16(bytes, 0);
    put32(bytes, member.crc32);
    put32(bytes, member.packed_size);
    put32(bytes, member.logical_size);
    put16(bytes, static_cast<std::uint16_t>(member.name.size()));
    put16(bytes, 0);
    put16(bytes, 0);
    put16(bytes, 0);
    put16(bytes, 0);
    put32(bytes, 0);
    put32(bytes, local_offset);
    append_name(bytes, member.name);
}

void append_zip_end_record(std::vector<std::byte>& bytes, std::uint16_t member_count,
                           std::uint32_t central_size, std::uint32_t central_offset) {
    put32(bytes, 0x06054b50U);
    put16(bytes, 0);
    put16(bytes, 0);
    put16(bytes, member_count);
    put16(bytes, member_count);
    put32(bytes, central_size);
    put32(bytes, central_offset);
    put16(bytes, 0);
}

std::uint16_t read_zip_u16(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return load_le_u16(bytes, offset);
}

std::uint32_t read_zip_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return load_le_u32(bytes, offset);
}

Result<ZipDirectory> read_zip_directory(std::span<const std::byte> bytes, std::string_view label) {
    using ResultType = Result<ZipDirectory>;
    const auto invalid = [&label](const char* what) {
        return ResultType::failure(Error{ErrorCode::codec, std::string(label) + " ZIP " + what});
    };
    constexpr std::size_t end_size = 22;
    constexpr std::size_t maximum_comment = 65'535;
    if (bytes.size() < end_size)
        return invalid("end record is missing");
    const std::size_t search_start =
        bytes.size() > end_size + maximum_comment ? bytes.size() - end_size - maximum_comment : 0;
    std::optional<std::size_t> end_found;
    for (std::size_t offset = bytes.size() - end_size;; --offset) {
        if (read_zip_u32(bytes, offset) == 0x06054b50U &&
            offset + end_size + read_zip_u16(bytes, offset + 20) == bytes.size()) {
            end_found = offset;
            break;
        }
        if (offset == search_start)
            break;
    }
    if (!end_found)
        return invalid("end record is malformed");
    const std::size_t end = *end_found;
    const std::uint16_t disk = read_zip_u16(bytes, end + 4);
    const std::uint16_t central_disk = read_zip_u16(bytes, end + 6);
    const std::uint16_t disk_count = read_zip_u16(bytes, end + 8);
    const std::uint16_t member_count = read_zip_u16(bytes, end + 10);
    const std::uint32_t central_size = read_zip_u32(bytes, end + 12);
    const std::uint32_t central_offset = read_zip_u32(bytes, end + 16);
    if (disk != 0 || central_disk != 0 || disk_count != member_count || member_count == 0xffffU ||
        central_size == 0xffffffffU || central_offset == 0xffffffffU ||
        static_cast<std::uint64_t>(central_offset) + central_size != end)
        return invalid("uses unsupported or malformed directory records");
    ZipDirectory directory;
    directory.directory_offset = central_offset;
    directory.end_offset = end;
    directory.entries.reserve(std::min<std::size_t>(member_count, 1024));
    std::size_t cursor = central_offset;
    for (std::uint16_t index = 0; index < member_count; ++index) {
        if (cursor > end || end - cursor < 46 || read_zip_u32(bytes, cursor) != 0x02014b50U)
            return invalid("central directory is truncated");
        const std::uint16_t flags = read_zip_u16(bytes, cursor + 8);
        const std::uint16_t method = read_zip_u16(bytes, cursor + 10);
        const std::uint32_t crc = read_zip_u32(bytes, cursor + 16);
        const std::uint32_t packed_size = read_zip_u32(bytes, cursor + 20);
        const std::uint32_t logical_size = read_zip_u32(bytes, cursor + 24);
        const std::uint16_t name_length = read_zip_u16(bytes, cursor + 28);
        const std::uint16_t extra_length = read_zip_u16(bytes, cursor + 30);
        const std::uint16_t comment_length = read_zip_u16(bytes, cursor + 32);
        const std::uint16_t internal_attributes = read_zip_u16(bytes, cursor + 34);
        const std::uint32_t local_offset = read_zip_u32(bytes, cursor + 42);
        const std::uint64_t record_size = 46ULL + name_length + extra_length + comment_length;
        if (record_size > end - cursor || (flags & 1U) != 0 || (method != 0 && method != 8) ||
            packed_size == 0xffffffffU || logical_size == 0xffffffffU ||
            local_offset == 0xffffffffU)
            return invalid("member metadata is unsupported or malformed");
        directory.entries.push_back(ZipDirectoryEntry{read_name(bytes, cursor + 46, name_length),
                                                      flags, method, crc, packed_size, logical_size,
                                                      local_offset, internal_attributes});
        cursor += static_cast<std::size_t>(record_size);
    }
    if (cursor != end)
        return invalid("central directory size is inconsistent");
    return ResultType::success(std::move(directory));
}
} // namespace portemon::runtime::codec
