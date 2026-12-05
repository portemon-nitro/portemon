// Incremental digest and bounded CRC adapters over immutable byte views.
#pragma once

#include <mbedtls/sha256.h>

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>

namespace portemon::runtime::codec {
class Sha256 final {
  public:
    explicit Sha256(std::string_view domain);
    Sha256(const Sha256&) = delete;
    Sha256& operator=(const Sha256&) = delete;
    Sha256(Sha256&&) = delete;
    Sha256& operator=(Sha256&&) = delete;
    ~Sha256();

    void update_u64(std::uint64_t value);
    void update_string(std::string_view value);
    void update_bytes(std::span<const std::byte> value);
    [[nodiscard]] std::string finish_hex();

  private:
    mbedtls_sha256_context context_{};
    bool finished_ = false;
};

[[nodiscard]] std::uint32_t crc32(std::span<const std::byte> bytes) noexcept;
[[nodiscard]] std::string sha1_hex(std::span<const std::byte> bytes);
[[nodiscard]] std::string sha256_hex(std::span<const std::byte> bytes);
} // namespace portemon::runtime::codec
