// Bounded-state little-endian loads and confined relative-path checks
// shared by the codec, ROM, and storage owners. Load callers bound
// `offset` before calling; the loads assert that precondition.
#pragma once

#include <cassert>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string_view>

namespace portemon::runtime::codec {

[[nodiscard]] inline std::uint16_t load_le_u16(std::span<const std::byte> bytes,
                                               std::size_t offset) noexcept {
    assert(offset <= bytes.size() && bytes.size() - offset >= 2);
    return static_cast<std::uint16_t>(std::to_integer<unsigned>(bytes[offset]) |
                                      (std::to_integer<unsigned>(bytes[offset + 1]) << 8U));
}

[[nodiscard]] inline std::uint32_t load_le_u32(std::span<const std::byte> bytes,
                                               std::size_t offset) noexcept {
    assert(offset <= bytes.size() && bytes.size() - offset >= 4);
    return static_cast<std::uint32_t>(load_le_u16(bytes, offset)) |
           (static_cast<std::uint32_t>(load_le_u16(bytes, offset + 2)) << 16U);
}

// A confined relative path: non-empty, no leading '/', no backslash or
// NUL, and no empty, '.' or '..' component (including a trailing '/').
[[nodiscard]] inline bool is_confined_relative_path(std::string_view path) noexcept {
    if (path.empty() || path.front() == '/' || path.find('\\') != std::string_view::npos ||
        path.find('\0') != std::string_view::npos) {
        return false;
    }
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view part(path.data() + start,
                                    (end == std::string_view::npos ? path.size() : end) - start);
        if (part.empty() || part == "." || part == "..") {
            return false;
        }
        if (end == std::string_view::npos) {
            break;
        }
        start = end + 1;
    }
    return true;
}

} // namespace portemon::runtime::codec
