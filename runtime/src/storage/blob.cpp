// Compact STORE/raw-DEFLATE bodies and validate materialized content.
#include "runtime/src/storage/blob.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"

#include <algorithm>
#include <span>
#include <utility>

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
    auto appended = builder.append(bytes);
    if (!appended)
        return Result<ImmutableBuffer>::failure(appended.error());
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
    if (compressed.value()) {
        auto body = compact(*compressed.value(), std::move(accounting), category);
        if (!body)
            return Result<StoredBlob>::failure(body.error());
        return Result<StoredBlob>::success(StoredBlob{std::move(body).value(),
                                                      static_cast<std::uint64_t>(bytes.size()), 8,
                                                      codec::crc32(bytes)});
    }
    return Result<StoredBlob>::success(StoredBlob{
        std::move(logical), static_cast<std::uint64_t>(bytes.size()), 0, codec::crc32(bytes)});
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
    auto bytes = codec::inflate_exact(buffer->bytes(), static_cast<std::size_t>(logical_size));
    if (!bytes)
        return Result<ImmutableBuffer>::failure(bytes.error());
    auto logical = compact(bytes.value());
    if (!logical)
        return Result<ImmutableBuffer>::failure(logical.error());
    if (codec::crc32(logical.value()->bytes()) != crc32) {
        return Result<ImmutableBuffer>::failure(codec_error("asset CRC does not match"));
    }
    return logical;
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
