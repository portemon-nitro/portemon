// Deterministic value and Lua encoding relationships.
#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <span>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {
namespace {

producer::LiteralValue table(std::vector<producer::LiteralEntry> entries) {
    auto owner = std::make_shared<producer::LiteralValue::Table>();
    owner->entries = std::move(entries);
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(owner))};
}

void lua_order_and_escaping() {
    const auto value = table({
        {producer::LiteralKey{std::string("z")}, producer::LiteralValue{std::string("\0\xff", 2)}},
        {producer::LiteralKey{std::int64_t{2}}, producer::LiteralValue{true}},
        {producer::LiteralKey{std::string("end")}, producer::LiteralValue{std::string("line\n")}},
        {producer::LiteralKey{std::string("alpha")}, producer::LiteralValue{1.5}},
    });
    const auto encoded = codec::encode_lua_data(value);
    PORTEMON_CHECK(encoded);
    if (!encoded)
        return;
    const std::string& source = encoded.value();
    // Whole-string compare: canonical key order (numbers, then strings),
    // reserved words bracketed, control bytes octal-escaped, high bytes raw.
    const std::string expected = std::string("return {\n  [2] = true,\n  alpha = 1.5,\n"
                                             "  [\"end\"] = \"line\\n\",\n  z = \"\\000") +
                                 static_cast<char>(0xff) + "\",\n}\n";
    PORTEMON_CHECK(source == expected);
}

void lua_large_table_and_invalid_number() {
    std::vector<producer::LiteralEntry> entries;
    entries.reserve(129);
    for (std::int64_t index = 1; index <= 129; ++index) {
        entries.push_back({producer::LiteralKey{index},
                           producer::LiteralValue{static_cast<double>(index) * 2.0}});
    }
    const auto encoded = codec::encode_lua_data(table(std::move(entries)));
    PORTEMON_CHECK(encoded);
    if (encoded) {
        PORTEMON_CHECK(encoded.value().find("local chunk") != std::string::npos);
        PORTEMON_CHECK(encoded.value().find("result[129] = chunk[129]") != std::string::npos);
    }
    const auto invalid =
        codec::encode_lua_data(producer::LiteralValue{std::numeric_limits<double>::infinity()});
    PORTEMON_CHECK(!invalid);
    if (!invalid)
        PORTEMON_CHECK(invalid.error().code == ErrorCode::invalid_input);
}

void raw_deflate_bounds_and_roundtrip() {
    const std::string repeated(4096, 'a');
    const auto input = std::as_bytes(std::span(repeated.data(), repeated.size()));
    const auto compressed = codec::try_deflate_smaller(input, input.size());
    PORTEMON_CHECK(compressed && compressed.value().has_value());
    if (compressed && compressed.value()) {
        const auto inflated = codec::inflate_exact(*compressed.value(), input.size());
        PORTEMON_CHECK(inflated);
        if (inflated) {
            PORTEMON_CHECK(inflated.value().size() == input.size());
            PORTEMON_CHECK(
                std::equal(inflated.value().begin(), inflated.value().end(), input.begin()));
        }
        auto trailing = *compressed.value();
        trailing.push_back(std::byte{0});
        PORTEMON_CHECK(!codec::inflate_exact(trailing, input.size()));
        PORTEMON_CHECK(!codec::inflate_exact(*compressed.value(), input.size() - 1));
    }
    const std::string incompressible("xyz");
    const auto not_smaller = codec::try_deflate_smaller(
        std::as_bytes(std::span(incompressible.data(), incompressible.size())),
        incompressible.size());
    PORTEMON_CHECK(not_smaller && !not_smaller.value());
}

void known_hash_and_crc_vectors() {
    const std::string source("123456789");
    const auto bytes = std::as_bytes(std::span(source.data(), source.size()));
    PORTEMON_CHECK(codec::crc32(bytes) == 0xcbf43926U);
    PORTEMON_CHECK(codec::sha1_hex(bytes) == "f7c3bc1d808e04732adf679965ccc34ca7ae3441");
    PORTEMON_CHECK(codec::sha256_hex(bytes) ==
                   "15e2b0d3c33891ebb0f1ef609ec419420c20e320ce94c65fbc8c3312448eb225");
}

void zip32_records_use_little_endian_fields() {
    const codec::ZipMember member{"fixture.bin", 12, 8, 8, 0x12345678U};
    std::vector<std::byte> local;
    codec::append_zip_local_header(local, member);
    PORTEMON_CHECK(codec::read_zip_u32(local, 0) == 0x04034b50U);
    PORTEMON_CHECK(codec::read_zip_u32(local, 14) == member.crc32);
    PORTEMON_CHECK(codec::read_zip_u32(local, 18) == member.packed_size);
    PORTEMON_CHECK(codec::read_zip_u32(local, 22) == member.logical_size);

    std::vector<std::byte> central;
    codec::append_zip_central_header(central, member, 42);
    PORTEMON_CHECK(codec::read_zip_u32(central, 0) == 0x02014b50U);
    PORTEMON_CHECK(codec::read_zip_u32(central, 42) == 42);
    std::vector<std::byte> end;
    codec::append_zip_end_record(end, 2, 80, 24);
    PORTEMON_CHECK(codec::read_zip_u32(end, 0) == 0x06054b50U);
    PORTEMON_CHECK(codec::read_zip_u16(end, 8) == 2);
    PORTEMON_CHECK(codec::read_zip_u32(end, 12) == 80);
    PORTEMON_CHECK(codec::read_zip_u32(end, 16) == 24);
}

void checked_reader_uses_borrowed_little_endian_ranges() {
    const std::array<std::byte, 8> data{std::byte{'N'},  std::byte{'S'},  std::byte{0x34},
                                        std::byte{0x12}, std::byte{0x78}, std::byte{0x56},
                                        std::byte{0x34}, std::byte{0x12}};
    const codec::Reader reader(data);
    const auto magic = reader.ascii(0, 2);
    const auto word = reader.u16le(2);
    const auto dword = reader.u32le(4);
    PORTEMON_CHECK(magic && magic.value() == "NS");
    PORTEMON_CHECK(word && word.value() == 0x1234U);
    PORTEMON_CHECK(dword && dword.value() == 0x12345678U);
    const auto view = reader.bytes(2, 2);
    PORTEMON_CHECK(view && view.value().data() == data.data() + 2);
    PORTEMON_CHECK(!reader.u32le(5));
    PORTEMON_CHECK(!reader.bytes(std::numeric_limits<std::size_t>::max(), 1));
}

void lz10_decodes_literals_and_rejects_truncated_backreferences() {
    const std::array<std::byte, 8> literal_stream{std::byte{0x10}, std::byte{3},  std::byte{0},
                                                  std::byte{0},    std::byte{0},  std::byte{'A'},
                                                  std::byte{'B'},  std::byte{'C'}};
    const auto decoded = codec::decode_lz10(literal_stream);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().size() == 3U);
        PORTEMON_CHECK(decoded.value()[0] == std::byte{'A'});
        PORTEMON_CHECK(decoded.value()[1] == std::byte{'B'});
        PORTEMON_CHECK(decoded.value()[2] == std::byte{'C'});
    }
    const std::array<std::byte, 9> overlapping_backref{
        std::byte{0x10}, std::byte{8},   std::byte{0},    std::byte{0}, std::byte{0x20},
        std::byte{'A'},  std::byte{'B'}, std::byte{0x30}, std::byte{1}};
    const auto repeated = codec::decode_lz10(overlapping_backref);
    PORTEMON_CHECK(repeated);
    if (repeated) {
        PORTEMON_CHECK(repeated.value().size() == 8U);
        PORTEMON_CHECK(repeated.value()[0] == std::byte{'A'});
        PORTEMON_CHECK(repeated.value()[1] == std::byte{'B'});
        for (std::size_t index = 2; index < repeated.value().size(); ++index)
            PORTEMON_CHECK(repeated.value()[index] == repeated.value()[index - 2U]);
    }
    const std::array<std::byte, 6> truncated_backref{
        std::byte{0x10}, std::byte{3}, std::byte{0}, std::byte{0}, std::byte{0x80}, std::byte{0}};
    PORTEMON_CHECK(!codec::decode_lz10(truncated_backref));
}

void lz11_extended_match_expands_beyond_the_old_ratio_bound() {
    // One literal plus a maximum-shape extended match: 32 KiB of 'A' from a
    // 10-byte stream (about 3277:1, far past the retired 256:1 bound).
    const std::array<std::byte, 10> stream{
        std::byte{0x11}, std::byte{0x00}, std::byte{0x80}, std::byte{0x00}, std::byte{0x40},
        std::byte{'A'},  std::byte{0x17}, std::byte{0xee}, std::byte{0xe0}, std::byte{0x00}};
    const auto decoded = codec::decode_lz11(stream);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().size() == 32768U);
        PORTEMON_CHECK(std::all_of(decoded.value().begin(), decoded.value().end(),
                                   [](std::byte value) { return value == std::byte{'A'}; }));
    }
}

void lua_number_text_is_stable() {
    const auto text_of = [](double number) {
        return codec::encode_lua_data(producer::LiteralValue{number});
    };
    const auto plain = text_of(1.5);
    PORTEMON_CHECK(plain && plain.value() == "return 1.5\n");
    const auto precise = text_of(0.1);
    PORTEMON_CHECK(precise && precise.value() == "return 0.10000000000000001\n");
    const auto large = text_of(1e17);
    PORTEMON_CHECK(large && large.value() == "return 1e+17\n");
    const auto negative_zero = text_of(-0.0);
    PORTEMON_CHECK(negative_zero && negative_zero.value() == "return -0\n");
}

} // namespace

void codec_tests() {
    lua_order_and_escaping();
    lua_large_table_and_invalid_number();
    raw_deflate_bounds_and_roundtrip();
    known_hash_and_crc_vectors();
    zip32_records_use_little_endian_fields();
    checked_reader_uses_borrowed_little_endian_ranges();
    lz10_decodes_literals_and_rejects_truncated_backreferences();
    lz11_extended_match_expands_beyond_the_old_ratio_bound();
    lua_number_text_is_stable();
}
} // namespace portemon::runtime::tests
