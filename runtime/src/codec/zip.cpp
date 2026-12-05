// ZIP32 record primitives following libs/codec/src/Zip32.lua framing.
#include "runtime/src/codec/zip.hpp"

#include <cassert>
#include <limits>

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
    assert(offset <= bytes.size() && bytes.size() - offset >= 2);
    return static_cast<std::uint16_t>(std::to_integer<unsigned int>(bytes[offset]) |
                                      (std::to_integer<unsigned int>(bytes[offset + 1]) << 8U));
}

std::uint32_t read_zip_u32(std::span<const std::byte> bytes, std::size_t offset) noexcept {
    return static_cast<std::uint32_t>(read_zip_u16(bytes, offset)) |
           (static_cast<std::uint32_t>(read_zip_u16(bytes, offset + 2)) << 16U);
}
} // namespace portemon::runtime::codec
