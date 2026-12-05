#include "runtime/src/rom/source.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <span>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::rom {
namespace {
const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}
} // namespace

VerifiedSource::VerifiedSource(storage::ImmutableBuffer bytes)
    : bytes_(std::move(bytes)),
      sha1_(codec::sha1_hex(bytes_ == nullptr ? std::span<const std::byte>{} : bytes_->bytes())) {
    assert(bytes_ != nullptr);
}

VerifiedSource::VerifiedSource(storage::ImmutableBuffer bytes, std::string sha1)
    : bytes_(std::move(bytes)), sha1_(std::move(sha1)) {
    assert(bytes_ != nullptr);
    assert(sha1_.size() == 40);
}

const storage::ImmutableBuffer& VerifiedSource::bytes() const noexcept { return bytes_; }

const std::string& VerifiedSource::sha1() const noexcept { return sha1_; }

Result<storage::ImmutableBuffer>
verify_source(storage::ImmutableBuffer archive, const std::string& expected_sha1,
              std::optional<std::string> zip_entry,
              std::shared_ptr<storage::ByteAccounting> accounting) {
    const auto invalid = [](const char* context) {
        return Result<storage::ImmutableBuffer>::failure(Error{ErrorCode::codec, context});
    };
    if (archive == nullptr || expected_sha1.size() != 40)
        return invalid("source archive or expected SHA-1 is invalid");
    if (!zip_entry) {
        if (codec::sha1_hex(archive->bytes()) != expected_sha1)
            return Result<storage::ImmutableBuffer>::failure(Error{
                ErrorCode::source_mismatch, "source SHA-1 does not match the selected profile"});
        return Result<storage::ImmutableBuffer>::success(std::move(archive));
    }

    const std::span<const std::byte> bytes = archive->bytes();
    constexpr std::uint32_t end_signature = 0x06054b50U;
    constexpr std::uint32_t central_signature = 0x02014b50U;
    constexpr std::uint32_t local_signature = 0x04034b50U;
    constexpr std::size_t end_size = 22;
    constexpr std::size_t maximum_comment = 65'535;
    if (bytes.size() < end_size)
        return invalid("source ZIP end record is missing");
    const std::size_t search_start =
        bytes.size() > end_size + maximum_comment ? bytes.size() - end_size - maximum_comment : 0;
    std::optional<std::size_t> end_offset;
    for (std::size_t offset = bytes.size() - end_size;; --offset) {
        if (codec::read_zip_u32(bytes, offset) == end_signature &&
            offset + end_size + codec::read_zip_u16(bytes, offset + 20) == bytes.size()) {
            end_offset = offset;
            break;
        }
        if (offset == search_start)
            break;
    }
    if (!end_offset)
        return invalid("source ZIP end record is malformed");
    const std::size_t end = *end_offset;
    const std::uint16_t disk = codec::read_zip_u16(bytes, end + 4);
    const std::uint16_t central_disk = codec::read_zip_u16(bytes, end + 6);
    const std::uint16_t disk_count = codec::read_zip_u16(bytes, end + 8);
    const std::uint16_t member_count = codec::read_zip_u16(bytes, end + 10);
    const std::uint32_t central_size = codec::read_zip_u32(bytes, end + 12);
    const std::uint32_t central_offset = codec::read_zip_u32(bytes, end + 16);
    if (disk != 0 || central_disk != 0 || disk_count != member_count || member_count == 0xffffU ||
        central_size == 0xffffffffU || central_offset == 0xffffffffU ||
        static_cast<std::uint64_t>(central_offset) + central_size != end)
        return invalid("source ZIP uses unsupported or malformed directory records");

    std::size_t cursor = central_offset;
    std::optional<codec::ZipMember> selected;
    std::uint32_t selected_local_offset = 0;
    std::uint16_t selected_flags = 0;
    for (std::uint16_t index = 0; index < member_count; ++index) {
        if (cursor > end || end - cursor < 46 ||
            codec::read_zip_u32(bytes, cursor) != central_signature)
            return invalid("source ZIP central directory is truncated");
        const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
        const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
        const std::uint32_t crc = codec::read_zip_u32(bytes, cursor + 16);
        const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
        const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
        const std::uint16_t name_length = codec::read_zip_u16(bytes, cursor + 28);
        const std::uint16_t extra_length = codec::read_zip_u16(bytes, cursor + 30);
        const std::uint16_t comment_length = codec::read_zip_u16(bytes, cursor + 32);
        const std::uint32_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
        const std::uint64_t record_size = 46ULL + name_length + extra_length + comment_length;
        if (record_size > end - cursor || (flags & 1U) != 0 || (method != 0 && method != 8) ||
            packed_size == 0xffffffffU || logical_size == 0xffffffffU ||
            local_offset == 0xffffffffU)
            return invalid("source ZIP member metadata is unsupported or malformed");
        const std::string name(as_chars(bytes.data() + cursor + 46), name_length);
        if (name == *zip_entry) {
            if (selected)
                return invalid("source ZIP contains duplicate selected member names");
            selected = codec::ZipMember{name, logical_size, packed_size, method, crc};
            selected_local_offset = local_offset;
            selected_flags = flags;
        }
        cursor += static_cast<std::size_t>(record_size);
    }
    if (cursor != end || !selected)
        return invalid("source ZIP member is missing or directory size is inconsistent");

    const std::size_t local = selected_local_offset;
    if (local > central_offset || central_offset - local < 30 ||
        codec::read_zip_u32(bytes, local) != local_signature)
        return invalid("source ZIP local member header is malformed");
    const std::uint16_t local_flags = codec::read_zip_u16(bytes, local + 6);
    const std::uint16_t local_method = codec::read_zip_u16(bytes, local + 8);
    const std::uint16_t local_name_length = codec::read_zip_u16(bytes, local + 26);
    const std::uint16_t local_extra_length = codec::read_zip_u16(bytes, local + 28);
    const std::uint64_t data_offset =
        static_cast<std::uint64_t>(local) + 30ULL + local_name_length + local_extra_length;
    if (local_flags != selected_flags || local_method != selected->method ||
        local_name_length != selected->name.size() || data_offset > central_offset ||
        selected->packed_size > central_offset - data_offset ||
        std::string_view(as_chars(bytes.data() + local + 30), local_name_length) != selected->name)
        return invalid("source ZIP local and central member records disagree");
    const auto packed = bytes.subspan(static_cast<std::size_t>(data_offset), selected->packed_size);
    Result<std::vector<std::byte>> logical =
        selected->method == 0 ? Result<std::vector<std::byte>>::success(
                                    std::vector<std::byte>(packed.begin(), packed.end()))
                              : codec::inflate_exact(packed, selected->logical_size);
    if (!logical || logical.value().size() != selected->logical_size ||
        codec::crc32(logical.value()) != selected->crc32)
        return invalid("source ZIP member checksum or SHA-1 verification failed");
    if (codec::sha1_hex(logical.value()) != expected_sha1)
        return Result<storage::ImmutableBuffer>::failure(
            Error{ErrorCode::source_mismatch,
                  "source ZIP member SHA-1 does not match the selected profile"});
    auto builder = storage::BufferBuilder::create(logical.value().size(), std::move(accounting),
                                                  storage::ByteCategory::source);
    if (!builder)
        return Result<storage::ImmutableBuffer>::failure(builder.error());
    auto appended = builder.value().append(logical.value());
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).value().seal();
}

} // namespace portemon::runtime::rom
