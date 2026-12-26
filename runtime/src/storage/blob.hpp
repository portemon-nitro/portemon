// Immutable packed asset bodies and their format metadata.
#pragma once

#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <memory>

namespace portemon::runtime::storage {

struct StoredBlob final {
    ImmutableBuffer buffer;
    std::uint64_t logical_size = 0;
    std::uint32_t method = 0;
    std::uint32_t crc32 = 0;
    // CRC of the packed body, recorded at pack time so snapshot
    // serialization never re-checksums every body on each flush.
    // Only meaningful when packed_crc32_known is set (blobs built by
    // hand may leave it unset; callers then compute it).
    std::uint32_t packed_crc32 = 0;
    bool packed_crc32_known = false;

    [[nodiscard]] static Result<StoredBlob>
    pack(ImmutableBuffer logical, std::shared_ptr<ByteAccounting> accounting = nullptr,
         ByteCategory category = ByteCategory::prepared);
    [[nodiscard]] Result<ImmutableBuffer> materialize() const;
    [[nodiscard]] bool logical_equivalent(const StoredBlob& other) const;
};

} // namespace portemon::runtime::storage
