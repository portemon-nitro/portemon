// Checked-width ZIP32 record encoding and little-endian field reads.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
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
struct ZipDirectoryEntry final {
    std::string name;
    std::uint16_t flags = 0;
    std::uint16_t method = 0;
    std::uint32_t crc32 = 0;
    std::uint32_t packed_size = 0;
    std::uint32_t logical_size = 0;
    std::uint32_t local_offset = 0;
    std::uint16_t internal_attributes = 0;
};

struct ZipDirectory final {
    std::vector<ZipDirectoryEntry> entries;
    std::size_t directory_offset = 0;
    std::size_t end_offset = 0;
};

// The one ZIP central-directory reader: validates the end record and
// every central header it walks. `label` prefixes failure contexts
// (for example "source" or "snapshot"). Local-header agreement stays
// with each caller, which knows its own bounds policy.
[[nodiscard]] Result<ZipDirectory> read_zip_directory(std::span<const std::byte> bytes,
                                                      std::string_view label);
[[nodiscard]] std::uint16_t read_zip_u16(std::span<const std::byte> bytes,
                                         std::size_t offset) noexcept;
[[nodiscard]] std::uint32_t read_zip_u32(std::span<const std::byte> bytes,
                                         std::size_t offset) noexcept;
} // namespace portemon::runtime::codec
