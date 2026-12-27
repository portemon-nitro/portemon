// Compact STORE/raw-DEFLATE bodies and validate materialized content.
#include "runtime/src/storage/blob.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"

#include <algorithm>
#include <optional>
#include <span>
#include <utility>
#include <vector>

namespace portemon::runtime::storage {
namespace {
Error codec_error(const char* context) { return Error{ErrorCode::codec, context}; }

Result<ImmutableBuffer> compact(std::span<const std::byte> bytes,
                                std::shared_ptr<ByteAccounting> accounting = nullptr,
                                ByteCategory category = ByteCategory::active_logical) {
    auto created = BufferBuilder::create(bytes.size(), std::move(accounting), category);
    if (!created)
        return Result<ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    PORTEMON_RETURN_IF_ERROR(builder.append(bytes));
    return std::move(builder).seal();
}

} // namespace

Result<StoredBlob> StoredBlob::pack(ImmutableBuffer logical,
                                    std::shared_ptr<ByteAccounting> accounting,
                                    ByteCategory category) {
    if (logical == nullptr) {
        return Result<StoredBlob>::failure(Error{ErrorCode::invalid_input, "asset buffer is null"});
    }
    const auto bytes = logical->bytes();
    auto compressed = codec::try_deflate_smaller(bytes, bytes.size());
    if (!compressed)
        return Result<StoredBlob>::failure(compressed.error());
    const std::uint32_t logical_crc = codec::crc32(bytes);
    const std::optional<std::vector<std::byte>>& compressed_bytes = compressed.value();
    if (compressed_bytes) {
        auto body = compact(compressed_bytes.value(), std::move(accounting), category);
        if (!body)
            return Result<StoredBlob>::failure(body.error());
        StoredBlob blob;
        blob.buffer = std::move(body).value();
        blob.logical_size = static_cast<std::uint64_t>(bytes.size());
        blob.method = 8;
        blob.crc32 = logical_crc;
        blob.packed_crc32 = codec::crc32(blob.buffer->bytes());
        blob.packed_crc32_known = true;
        return Result<StoredBlob>::success(std::move(blob));
    }
    StoredBlob blob;
    blob.buffer = std::move(logical);
    blob.logical_size = static_cast<std::uint64_t>(bytes.size());
    blob.method = 0;
    blob.crc32 = logical_crc;
    blob.packed_crc32 = logical_crc;
    blob.packed_crc32_known = true;
    return Result<StoredBlob>::success(std::move(blob));
}

Result<ImmutableBuffer> StoredBlob::materialize() const {
    if (buffer == nullptr || logical_size > std::numeric_limits<std::size_t>::max()) {
        return Result<ImmutableBuffer>::failure(
            Error{ErrorCode::invalid_input, "invalid stored asset"});
    }
    if (method == 0) {
        if (buffer->size() != static_cast<std::size_t>(logical_size) ||
            codec::crc32(buffer->bytes()) != crc32) {
            return Result<ImmutableBuffer>::failure(codec_error("invalid STORE asset metadata"));
        }
        return Result<ImmutableBuffer>::success(buffer);
    }
    if (method != 8) {
        return Result<ImmutableBuffer>::failure(
            codec_error("unsupported asset compression method"));
    }
    const std::size_t size = static_cast<std::size_t>(logical_size);
    auto created = BufferBuilder::create(size);
    if (!created)
        return Result<ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    PORTEMON_RETURN_IF_ERROR(builder.resize(size));
    auto range = builder.writable_range(0, size);
    if (!range)
        return Result<ImmutableBuffer>::failure(range.error());
    PORTEMON_RETURN_IF_ERROR(codec::inflate_into(buffer->bytes(), range.value()));
    if (codec::crc32(range.value()) != crc32) {
        return Result<ImmutableBuffer>::failure(codec_error("asset CRC does not match"));
    }
    return std::move(builder).seal();
}

bool StoredBlob::logical_equivalent(const StoredBlob& other) const {
    if (logical_size != other.logical_size || crc32 != other.crc32 || buffer == nullptr ||
        other.buffer == nullptr) {
        return false;
    }
    if (buffer == other.buffer && method == other.method)
        return true;
    auto left = materialize();
    auto right = other.materialize();
    if (!left || !right)
        return false;
    const auto a = left.value()->bytes();
    const auto b = right.value()->bytes();
    return a.size() == b.size() && std::equal(a.begin(), a.end(), b.begin());
}
} // namespace portemon::runtime::storage
