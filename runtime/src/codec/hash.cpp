// Mbed TLS SHA-256 and zlib CRC adapters for owned byte spans.
#include "runtime/src/codec/hash.hpp"

#include <mbedtls/sha1.h>
#include <zlib.h>

#include <algorithm>
#include <array>
#include <cstdlib>
#include <limits>

namespace portemon::runtime::codec {
namespace {
const unsigned char* byte_data(const void* data) noexcept {
    return static_cast<const unsigned char*>(data);
}

void require_hash_success(int result) {
    if (result != 0)
        std::abort();
}

template <std::size_t Size> std::string hex(const std::array<unsigned char, Size>& digest) {
    constexpr char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(Size * 2);
    for (const unsigned char byte : digest) {
        result.push_back(digits[byte >> 4U]);
        result.push_back(digits[byte & 0x0fU]);
    }
    return result;
}

template <typename Update> void update_span(std::span<const std::byte> bytes, Update update) {
    std::size_t offset = 0;
    while (offset < bytes.size()) {
        const std::size_t length =
            std::min(bytes.size() - offset,
                     static_cast<std::size_t>(std::numeric_limits<std::uint32_t>::max()));
        require_hash_success(update(byte_data(bytes.data() + offset), length));
        offset += length;
    }
}
} // namespace

Sha256::Sha256(std::string_view domain) {
    mbedtls_sha256_init(&context_);
    require_hash_success(mbedtls_sha256_starts(&context_, 0));
    update_string(domain);
}

Sha256::~Sha256() { mbedtls_sha256_free(&context_); }

void Sha256::update_u64(std::uint64_t value) {
    std::array<unsigned char, 8> bytes{};
    for (std::size_t index = 0; index < bytes.size(); ++index) {
        const unsigned int shift = static_cast<unsigned int>((bytes.size() - index - 1) * 8);
        bytes[index] = static_cast<unsigned char>((value >> shift) & 0xffU);
    }
    require_hash_success(mbedtls_sha256_update(&context_, bytes.data(), bytes.size()));
}

void Sha256::update_string(std::string_view value) {
    update_u64(static_cast<std::uint64_t>(value.size()));
    std::size_t offset = 0;
    while (offset < value.size()) {
        const std::size_t length =
            std::min(value.size() - offset,
                     static_cast<std::size_t>(std::numeric_limits<std::uint32_t>::max()));
        require_hash_success(
            mbedtls_sha256_update(&context_, byte_data(value.data() + offset), length));
        offset += length;
    }
}

void Sha256::update_bytes(std::span<const std::byte> value) {
    update_u64(static_cast<std::uint64_t>(value.size()));
    std::size_t offset = 0;
    while (offset < value.size()) {
        const std::size_t length =
            std::min(value.size() - offset,
                     static_cast<std::size_t>(std::numeric_limits<std::uint32_t>::max()));
        require_hash_success(
            mbedtls_sha256_update(&context_, byte_data(value.data() + offset), length));
        offset += length;
    }
}

std::string Sha256::finish_hex() {
    if (finished_)
        std::abort();
    std::array<unsigned char, 32> digest{};
    require_hash_success(mbedtls_sha256_finish(&context_, digest.data()));
    finished_ = true;
    constexpr char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(64);
    for (const unsigned char byte : digest) {
        result.push_back(digits[byte >> 4U]);
        result.push_back(digits[byte & 0x0fU]);
    }
    return result;
}

std::uint32_t crc32(std::span<const std::byte> bytes) noexcept {
    uLong value = ::crc32(0L, Z_NULL, 0);
    std::size_t offset = 0;
    while (offset < bytes.size()) {
        const std::size_t length = std::min(
            bytes.size() - offset, static_cast<std::size_t>(std::numeric_limits<uInt>::max()));
        value = ::crc32(value, const_cast<Bytef*>(byte_data(bytes.data() + offset)),
                        static_cast<uInt>(length));
        offset += length;
    }
    return static_cast<std::uint32_t>(value);
}

std::string sha1_hex(std::span<const std::byte> bytes) {
    mbedtls_sha1_context context;
    mbedtls_sha1_init(&context);
    require_hash_success(mbedtls_sha1_starts(&context));
    update_span(bytes, [&context](const unsigned char* data, std::size_t size) {
        return mbedtls_sha1_update(&context, data, size);
    });
    std::array<unsigned char, 20> digest{};
    require_hash_success(mbedtls_sha1_finish(&context, digest.data()));
    mbedtls_sha1_free(&context);
    return hex(digest);
}

std::string sha256_hex(std::span<const std::byte> bytes) {
    mbedtls_sha256_context context;
    mbedtls_sha256_init(&context);
    require_hash_success(mbedtls_sha256_starts(&context, 0));
    update_span(bytes, [&context](const unsigned char* data, std::size_t size) {
        return mbedtls_sha256_update(&context, data, size);
    });
    std::array<unsigned char, 32> digest{};
    require_hash_success(mbedtls_sha256_finish(&context, digest.data()));
    mbedtls_sha256_free(&context);
    return hex(digest);
}
} // namespace portemon::runtime::codec
