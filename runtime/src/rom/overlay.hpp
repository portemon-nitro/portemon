// Checked Nintendo DS overlay normalization.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::rom {

[[nodiscard]] Result<std::vector<std::byte>>
decode_backwards_overlay(std::span<const std::byte> packed, std::size_t expected_size);

struct OverlayTableEntry final {
    std::uint32_t overlay_id;
    std::uint32_t ram_address;
    std::uint32_t ram_size;
    std::uint32_t bss_size;
    std::uint32_t static_init_start;
    std::uint32_t static_init_end;
    std::uint32_t file_id;
    std::uint32_t flags;
    std::uint32_t compressed_size;
    bool compressed;
};

[[nodiscard]] Result<std::vector<OverlayTableEntry>>
parse_overlay_table(std::span<const std::byte> bytes, std::size_t fat_count);

} // namespace portemon::runtime::rom
