// Source archive member selection, decoding and identity verification.
#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::tests {
namespace {

std::vector<std::byte> archive_for(std::string_view payload, std::string_view name,
                                   std::uint16_t method) {
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    std::vector<std::byte> packed(logical.begin(), logical.end());
    if (method == 8) {
        auto compressed = codec::try_deflate_smaller(logical, logical.size());
        PORTEMON_CHECK(compressed && compressed.value().has_value());
        if (!compressed || !compressed.value())
            return {};
        packed = std::move(*compressed.value());
    }
    const codec::ZipMember member{std::string(name), static_cast<std::uint32_t>(payload.size()),
                                  static_cast<std::uint32_t>(packed.size()), method,
                                  codec::crc32(logical)};
    std::vector<std::byte> archive;
    codec::append_zip_local_header(archive, member);
    archive.insert(archive.end(), packed.begin(), packed.end());
    const std::uint32_t central_offset = static_cast<std::uint32_t>(archive.size());
    std::vector<std::byte> central;
    codec::append_zip_central_header(central, member, 0);
    archive.insert(archive.end(), central.begin(), central.end());
    codec::append_zip_end_record(archive, 1, static_cast<std::uint32_t>(central.size()),
                                 central_offset);
    return archive;
}

storage::ImmutableBuffer buffer(std::span<const std::byte> bytes) {
    auto created = storage::BufferBuilder::create(bytes.size());
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    PORTEMON_CHECK(builder.append(bytes));
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

void exact_member_and_hash() {
    const std::string payload(1024, 'R');
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    auto archive = archive_for(payload, "nested/game.nds", 8);
    auto owner = buffer(archive);
    PORTEMON_CHECK(owner != nullptr);
    auto verified =
        rom::verify_source(owner, codec::sha1_hex(logical), std::string("nested/game.nds"));
    PORTEMON_CHECK(verified);
    if (verified)
        PORTEMON_CHECK(std::equal(verified.value()->bytes().begin(),
                                  verified.value()->bytes().end(), logical.begin()));
    PORTEMON_CHECK(
        !rom::verify_source(owner, std::string(40, '0'), std::string("nested/game.nds")));
    PORTEMON_CHECK(
        !rom::verify_source(owner, codec::sha1_hex(logical), std::string("nested/other.nds")));
}

void malformed_records_and_crc_are_rejected() {
    const std::string payload = "source bytes";
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    const std::string expected = codec::sha1_hex(logical);
    auto valid = archive_for(payload, "game.nds", 0);
    const std::size_t central_offset = valid.size() - 22 - 46 - std::string("game.nds").size();

    auto malformed_central = valid;
    malformed_central[valid.size() - 10] = std::byte{0xff};
    PORTEMON_CHECK(
        !rom::verify_source(buffer(malformed_central), expected, std::string("game.nds")));

    auto malformed_local = valid;
    malformed_local[central_offset + 42] = std::byte{0xff};
    PORTEMON_CHECK(!rom::verify_source(buffer(malformed_local), expected, std::string("game.nds")));

    auto bad_crc = valid;
    bad_crc[30 + std::string("game.nds").size()] ^= std::byte{1};
    PORTEMON_CHECK(!rom::verify_source(buffer(bad_crc), expected, std::string("game.nds")));
}

void raw_source_hash_is_checked() {
    const std::string payload("raw\0rom", 7);
    const auto bytes = std::as_bytes(std::span(payload.data(), payload.size()));
    auto owner = buffer(bytes);
    auto verified = rom::verify_source(owner, codec::sha1_hex(bytes), std::nullopt);
    PORTEMON_CHECK(verified && verified.value() == owner);
    PORTEMON_CHECK(!rom::verify_source(owner, std::string(40, '0'), std::nullopt));
}

} // namespace

void rom_source_tests() {
    exact_member_and_hash();
    malformed_records_and_crc_are_rejected();
    raw_source_hash_is_checked();
}

} // namespace portemon::runtime::tests
