// Checked-width ZIP32 record encoding and little-endian field reads.
#pragma once

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::codec {
struct ZipMember final {
    std::string name;
    std::uint32_t logical_size = 0;
    std::uint32_t packed_size = 0;
    std::uint16_t method = 0;
    std::uint32_t crc32 = 0;
};

void append_zip_local_header(std::vector<std::byte>& bytes, const ZipMember& member);
void append_zip_central_header(std::vector<std::byte>& bytes, const ZipMember& member,
                               std::uint32_t local_offset);
void append_zip_end_record(std::vector<std::byte>& bytes, std::uint16_t member_count,
                           std::uint32_t central_size, std::uint32_t central_offset);
[[nodiscard]] std::uint16_t read_zip_u16(std::span<const std::byte> bytes,
                                         std::size_t offset) noexcept;
[[nodiscard]] std::uint32_t read_zip_u32(std::span<const std::byte> bytes,
                                         std::size_t offset) noexcept;
} // namespace portemon::runtime::codec
