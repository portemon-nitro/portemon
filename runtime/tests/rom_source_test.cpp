// Source archive member selection, decoding and identity verification.
#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/rom/overlay.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::tests {
namespace {

std::string sdat_plan_bytes();
rom::VerifiedCartridge verified_cartridge(std::vector<std::byte> narc,
                                          std::string_view named_contents = "path!");

std::vector<std::byte> archive_for(std::string_view payload, std::string_view name,
                                   std::uint16_t method) {
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    std::vector<std::byte> packed(logical.begin(), logical.end());
    if (method == 8) {
        auto compressed = codec::try_deflate_smaller(logical, logical.size());
        PORTEMON_CHECK(compressed && compressed.value().has_value());
        if (!compressed)
            return {};
        auto& compressed_value = compressed.value();
        if (!compressed_value)
            return {};
        packed = std::move(*compressed_value);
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

void write_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
}

void write_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

std::vector<std::byte> narc_bytes(std::uint16_t member_count = 2) {
    std::vector<std::byte> narc(60);
    const auto put_magic = [&narc](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            narc[offset + index] = static_cast<std::byte>(value[index]);
    };
    put_magic(0, "NARC");
    write_u16(narc, 4, 0xfffeU);
    write_u16(narc, 6, 0x0100U);
    write_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
    write_u16(narc, 12, 16);
    write_u16(narc, 14, 2);
    put_magic(16, "BTAF");
    write_u32(narc, 20, 28);
    write_u16(narc, 24, member_count);
    write_u16(narc, 26, 0);
    write_u32(narc, 28, 0);
    write_u32(narc, 32, 3);
    write_u32(narc, 36, 4);
    write_u32(narc, 40, 8);
    put_magic(44, "GMIF");
    write_u32(narc, 48, 16);
    for (std::size_t index = 0; index < 8; ++index)
        narc[52 + index] = static_cast<std::byte>("abcWXYZ!"[index]);
    return narc;
}

std::vector<std::byte> matrix_narc_bytes(const std::vector<std::uint16_t>& headers = {7},
                                         const std::vector<std::uint16_t>& models = {9}) {
    std::vector<std::byte> matrix{static_cast<std::byte>(headers.size()), std::byte{1},
                                  std::byte{1}, std::byte{0}, std::byte{0}};
    for (const auto header : headers) {
        matrix.push_back(static_cast<std::byte>(header & 0xffU));
        matrix.push_back(static_cast<std::byte>(header >> 8U));
    }
    for (const auto model : models) {
        matrix.push_back(static_cast<std::byte>(model & 0xffU));
        matrix.push_back(static_cast<std::byte>(model >> 8U));
    }
    std::vector<std::byte> narc(16 + 28 + 12 + matrix.size());
    const auto put_magic = [&narc](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            narc[offset + index] = static_cast<std::byte>(value[index]);
    };
    put_magic(0, "NARC");
    write_u16(narc, 4, 0xfffeU);
    write_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
    write_u16(narc, 12, 16);
    write_u16(narc, 14, 2);
    put_magic(16, "BTAF");
    write_u32(narc, 20, 28);
    write_u16(narc, 24, 2);
    write_u32(narc, 28, 0);
    write_u32(narc, 32, 4);
    write_u32(narc, 36, 4);
    write_u32(narc, 40, 4 + static_cast<std::uint32_t>(matrix.size()));
    put_magic(44, "GMIF");
    write_u32(narc, 48, static_cast<std::uint32_t>(12 + matrix.size()));
    narc[52] = std::byte{0};
    narc[53] = std::byte{0};
    narc[54] = std::byte{0};
    narc[55] = std::byte{0};
    std::copy(matrix.begin(), matrix.end(), narc.begin() + 56);
    return narc;
}

void source_plan_uses_centroid_representative_for_world_exclusions() {
    auto verified =
        verified_cartridge(matrix_narc_bytes({7, 7, 7}, {9, 0xffffU, 10}), sdat_plan_bytes());
    producer::SourcePlan plan;
    plan.map_matrices_path = "matrix.bin";
    plan.scripts_path = "matrix.bin";
    plan.sound_path = "file.bin";
    plan.script_config.cache_format = "script-cache-v8";
    plan.script_config.member_schema = "g4-script-member-v2";
    plan.map_catalog.push_back(
        producer::SourceMapRecord{7, "MAP_TEST", "test", 1, 0, "test", 1, "ALLOW"});
    auto artifact = producer::execute_operation(producer::Operation{plan}, {"source-plan", ""}, {},
                                                verified.source);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const auto* inventory = std::get_if<producer::SourceInventory>(&artifact.value().result);
        PORTEMON_CHECK(inventory != nullptr);
        if (inventory != nullptr) {
            // The header matches map 7 in three cells; two carry usable
            // land data, so the map is inventoried (exclusion is only
            // for the filler header and maps with no matching cell).
            PORTEMON_CHECK((inventory->map_ids == std::vector<std::uint32_t>{7}));
            PORTEMON_CHECK(inventory->excluded_maps.empty());
        }
    }
}

std::vector<std::byte> script_narc_bytes() {
    const std::array<std::byte, 9> script{std::byte{4}, std::byte{0},    std::byte{0},
                                          std::byte{0}, std::byte{0x13}, std::byte{0xfd},
                                          std::byte{0}, std::byte{0},    std::byte{0xaa}};
    std::vector<std::byte> narc(16 + 28 + 8 + script.size());
    const auto put_magic = [&narc](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            narc[offset + index] = static_cast<std::byte>(value[index]);
    };
    put_magic(0, "NARC");
    write_u16(narc, 4, 0xfffeU);
    write_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
    write_u16(narc, 12, 16);
    write_u16(narc, 14, 2);
    put_magic(16, "BTAF");
    write_u32(narc, 20, 28);
    write_u16(narc, 24, 2);
    write_u32(narc, 28, 0);
    write_u32(narc, 32, static_cast<std::uint32_t>(script.size()));
    write_u32(narc, 36, static_cast<std::uint32_t>(script.size()));
    write_u32(narc, 40, static_cast<std::uint32_t>(script.size()));
    put_magic(44, "GMIF");
    write_u32(narc, 48, static_cast<std::uint32_t>(8 + script.size()));
    std::copy(script.begin(), script.end(), narc.begin() + 52);
    return narc;
}

std::string sdat_plan_bytes() {
    std::vector<std::byte> sdat(0x104);
    const auto put_magic = [&sdat](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            sdat[offset + index] = static_cast<std::byte>(value[index]);
    };
    put_magic(0, "SDAT");
    write_u16(sdat, 4, 0xfeffU);
    write_u16(sdat, 6, 0x0100U);
    write_u32(sdat, 8, static_cast<std::uint32_t>(sdat.size()));
    write_u16(sdat, 12, 0x30);
    write_u16(sdat, 14, 3);
    write_u32(sdat, 0x18, 0x30);
    write_u32(sdat, 0x1c, 0x70);
    write_u32(sdat, 0x20, 0xa0);
    write_u32(sdat, 0x24, 0x2c);
    write_u32(sdat, 0x28, 0xcc);
    write_u32(sdat, 0x2c, 0x38);
    put_magic(0x30, "INFO");
    write_u32(sdat, 0x34, 0x70);
    constexpr std::array<std::uint32_t, 8> list_offsets{0x28, 0x30, 0x34, 0x40,
                                                        0x44, 0x50, 0x54, 0x4c};
    for (std::size_t list = 0; list < list_offsets.size(); ++list)
        write_u32(sdat, 0x38 + list * 4, list_offsets[list]);
    write_u32(sdat, 0x58, 1);
    write_u32(sdat, 0x5c, 0x58);
    write_u32(sdat, 0x64, 2);
    write_u32(sdat, 0x68, 0);
    write_u32(sdat, 0x6c, 0x64);
    write_u32(sdat, 0x74, 1);
    write_u32(sdat, 0x78, 0x68);
    write_u16(sdat, 0x88, 0);
    write_u16(sdat, 0x8c, 1);
    write_u16(sdat, 0x94, 1);
    write_u16(sdat, 0x98, 2);
    write_u16(sdat, 0x9a, 0xc000U);
    put_magic(0xa0, "FAT ");
    write_u32(sdat, 0xa4, 0x2c);
    write_u32(sdat, 0xa8, 2);
    write_u32(sdat, 0xac, 0xe4);
    write_u32(sdat, 0xb0, 0x10);
    write_u32(sdat, 0xbc, 0xf4);
    write_u32(sdat, 0xc0, 0x10);
    put_magic(0xcc, "FILE");
    write_u32(sdat, 0xd0, 0x38);
    put_magic(0xe4, "SSEQ");
    write_u32(sdat, 0xec, 0x10);
    put_magic(0xf4, "SBNK");
    write_u32(sdat, 0xfc, 0x10);
    return std::string(static_cast<const char*>(static_cast<const void*>(sdat.data())),
                       sdat.size());
}

rom::VerifiedCartridge verified_cartridge(std::vector<std::byte> narc,
                                          std::string_view named_contents) {
    constexpr std::size_t fnt_offset = 0x300;
    constexpr std::size_t fat_offset = 0x340;
    constexpr std::size_t narc_offset = 0x400;
    const std::size_t named_offset = narc_offset + narc.size();
    std::vector<std::byte> bytes(named_offset + named_contents.size());
    for (std::size_t index = 0; index < narc.size(); ++index)
        bytes[narc_offset + index] = narc[index];
    for (std::size_t index = 0; index < 4; ++index)
        bytes[0x0c + index] = static_cast<std::byte>("NARC"[index]);
    write_u32(bytes, 0x40, fnt_offset);
    write_u32(bytes, 0x44, 29);
    write_u32(bytes, 0x48, fat_offset);
    write_u32(bytes, 0x4c, 16);
    write_u32(bytes, 0x80, static_cast<std::uint32_t>(bytes.size()) - 16U);
    write_u32(bytes, fnt_offset, 8);
    write_u16(bytes, fnt_offset + 4, 0);
    write_u16(bytes, fnt_offset + 6, 1);
    bytes[fnt_offset + 8] = std::byte{10};
    for (std::size_t index = 0; index < std::string_view("matrix.bin").size(); ++index)
        bytes[fnt_offset + 9 + index] =
            static_cast<std::byte>(std::string_view("matrix.bin")[index]);
    bytes[fnt_offset + 19] = std::byte{8};
    for (std::size_t index = 0; index < std::string_view("file.bin").size(); ++index)
        bytes[fnt_offset + 20 + index] =
            static_cast<std::byte>(std::string_view("file.bin")[index]);
    bytes[fnt_offset + 28] = std::byte{0};
    write_u32(bytes, fat_offset, narc_offset);
    write_u32(bytes, fat_offset + 4, static_cast<std::uint32_t>(named_offset));
    write_u32(bytes, fat_offset + 8, static_cast<std::uint32_t>(named_offset));
    write_u32(bytes, fat_offset + 12, static_cast<std::uint32_t>(bytes.size()));
    for (std::size_t index = 0; index < named_contents.size(); ++index)
        bytes[named_offset + index] = static_cast<std::byte>(named_contents[index]);
    const std::string digest = codec::sha1_hex(bytes);
    auto verified =
        rom::verify_cartridge(buffer(bytes),
                              {rom::CartridgeVersion{"fixture", digest, "NARC", bytes.size(),
                                                     "Fixture", "Fixture cartridge"}},
                              "fixture", "fixture.nds");
    PORTEMON_CHECK(verified);
    if (verified) {
        const auto file_id = rom::file_id_for_path(verified.value().source, "file.bin");
        PORTEMON_CHECK(file_id && file_id.value() == 1U);
        auto path = rom::read_file(verified.value().source, "file.bin");
        PORTEMON_CHECK(path);
        if (path)
            PORTEMON_CHECK(std::equal(
                path.value()->bytes().begin(), path.value()->bytes().end(),
                std::as_bytes(std::span(named_contents.data(), named_contents.size())).begin()));
        PORTEMON_CHECK(!rom::read_file(verified.value().source, "missing.bin"));
        return std::move(verified).value();
    }
    return {};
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

void checked_narc_directory_is_shared_per_source() {
    auto verified = verified_cartridge(narc_bytes());
    auto first = rom::inspect_narc(verified.source, 0);
    auto second = rom::inspect_narc(verified.source, 0);
    auto member = rom::read_narc_member(verified.source, 0, 1);
    PORTEMON_CHECK(first && second);
    PORTEMON_CHECK(member);
    if (member) {
        const auto expected = std::as_bytes(std::span("XYZ!", std::size_t{4}));
        PORTEMON_CHECK(std::equal(member.value()->bytes().begin(), member.value()->bytes().end(),
                                  expected.begin()));
    }
    if (first && second) {
        PORTEMON_CHECK(first.value() == second.value());
        PORTEMON_CHECK(first.value()->members.size() == 2);
        PORTEMON_CHECK(first.value()->members[0].member_id == 0);
        PORTEMON_CHECK(first.value()->members[0].offset == 0);
        PORTEMON_CHECK(first.value()->members[0].size == 3);
        PORTEMON_CHECK(first.value()->members[1].member_id == 1);
        PORTEMON_CHECK(first.value()->members[1].offset == 4);
        PORTEMON_CHECK(first.value()->members[1].size == 4);
    }
    auto malformed = verified_cartridge(narc_bytes(4));
    PORTEMON_CHECK(!rom::inspect_narc(malformed.source, 0));
    PORTEMON_CHECK(!rom::read_narc_member(verified.source, 0, 2));
}

void source_plan_reads_map_cells_from_verified_narc() {
    auto verified = verified_cartridge(matrix_narc_bytes(), sdat_plan_bytes());
    producer::SourcePlan plan;
    plan.map_matrices_path = "matrix.bin";
    plan.scripts_path = "matrix.bin";
    plan.sound_path = "file.bin";
    plan.script_config.cache_format = "script-cache-v8";
    plan.script_config.member_schema = "g4-script-member-v2";
    plan.message_bank_ids = {5, 13};
    plan.map_data_ids = {2, 8};
    plan.map_catalog.push_back(
        producer::SourceMapRecord{7, "MAP_TEST", "test", 1, 0, "test", 1, "ALLOW"});
    producer::Operation operation{plan};
    auto artifact =
        producer::execute_operation(operation, {"source-plan", ""}, {}, verified.source);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        PORTEMON_CHECK(artifact.value().outputs.empty());
        const auto* inventory = std::get_if<producer::SourceInventory>(&artifact.value().result);
        PORTEMON_CHECK(inventory != nullptr);
        if (inventory != nullptr) {
            PORTEMON_CHECK(inventory->map_ids == std::vector<std::uint32_t>{7});
            PORTEMON_CHECK((inventory->message_bank_ids == std::vector<std::uint32_t>{5, 13}));
            PORTEMON_CHECK((inventory->map_data_ids == std::vector<std::uint32_t>{2, 8}));
            PORTEMON_CHECK((inventory->cells == std::vector<producer::SourceCellSelector>{{1, 0}}));
            PORTEMON_CHECK(
                (inventory->map_cells == std::vector<producer::SourceMapCells>{{7, {{1, 0}}}}));
            PORTEMON_CHECK((inventory->cell_index ==
                            std::vector<producer::SourceCellMatrix>{
                                {1, 1, 1, {{{1, 0}, 0, 0, 7, 0, 9, 0, false, std::nullopt}}, {}}}));
        }
    }
}

void source_plan_discovers_script_members_from_the_script_archive() {
    auto verified = verified_cartridge(script_narc_bytes(), sdat_plan_bytes());
    producer::SourcePlan plan;
    plan.map_matrices_path = "matrix.bin";
    plan.scripts_path = "matrix.bin";
    plan.sound_path = "file.bin";
    plan.script_config.cache_format = "script-cache-v8";
    plan.script_config.member_schema = "g4-script-member-v2";
    producer::Operation operation{plan};
    auto artifact =
        producer::execute_operation(operation, {"source-plan", ""}, {}, verified.source);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const auto* inventory = std::get_if<producer::SourceInventory>(&artifact.value().result);
        PORTEMON_CHECK(inventory != nullptr);
        if (inventory != nullptr) {
            PORTEMON_CHECK(inventory->script_member_ids == std::vector<std::uint32_t>{0});
            PORTEMON_CHECK((inventory->script_members ==
                            std::vector<producer::SourceScriptMember>{
                                {0, {{0, "vanilla.hgss.scr_seq.0000.script_000"}}}}));
            PORTEMON_CHECK(inventory->skipped_script_member_ids == std::vector<std::uint32_t>{1});
        }
    }
}

void source_plan_discovers_audio_sequence_bank_bindings_from_sdat() {
    auto verified = verified_cartridge(script_narc_bytes(), sdat_plan_bytes());
    producer::SourcePlan plan;
    plan.map_matrices_path = "matrix.bin";
    plan.scripts_path = "matrix.bin";
    plan.sound_path = "file.bin";
    plan.script_config.cache_format = "script-cache-v8";
    plan.script_config.member_schema = "g4-script-member-v2";
    plan.sequence_symbols.push_back({0, "SEQ_A"});
    plan.sequence_symbols.push_back({0, "SEQ_TEST"});
    producer::Operation operation{plan};
    auto artifact =
        producer::execute_operation(operation, {"source-plan", ""}, {}, verified.source);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const auto* inventory = std::get_if<producer::SourceInventory>(&artifact.value().result);
        PORTEMON_CHECK(inventory != nullptr);
        if (inventory != nullptr) {
            PORTEMON_CHECK(inventory->audio_bank_ids == std::vector<std::uint32_t>{1});
            PORTEMON_CHECK(
                (inventory->audio_sequences ==
                 std::vector<producer::SourceAudioSequence>{{0, "SEQ_A", 1}, {0, "SEQ_TEST", 1}}));
        }
    }
}

void source_plan_validates_sdat_file_and_resource_closure() {
    const auto rejected = [](const std::string& malformed_sdat) {
        auto verified = verified_cartridge(script_narc_bytes(), malformed_sdat);
        producer::SourcePlan plan;
        plan.map_matrices_path = "matrix.bin";
        plan.scripts_path = "matrix.bin";
        plan.sound_path = "file.bin";
        auto artifact = producer::execute_operation(producer::Operation{plan}, {"source-plan", ""},
                                                    {}, verified.source);
        PORTEMON_CHECK(!artifact);
    };
    std::string malformed = sdat_plan_bytes();
    malformed[0xac] = static_cast<char>(0xff);
    malformed[0xad] = static_cast<char>(0xff);
    malformed[0xae] = static_cast<char>(0xff);
    malformed[0xaf] = static_cast<char>(0x7f);
    rejected(malformed);

    malformed = sdat_plan_bytes();
    malformed[0x88] = static_cast<char>(2);
    rejected(malformed);

    malformed = sdat_plan_bytes();
    malformed[0xe4] = static_cast<char>('X');
    rejected(malformed);

    malformed = sdat_plan_bytes();
    malformed[0xec] = static_cast<char>(0x11);
    rejected(malformed);

    malformed = sdat_plan_bytes();
    malformed[0xa4] = static_cast<char>(0x2b);
    rejected(malformed);
}

void backwards_overlay_decoder_matches_checked_compression_contract() {
    const auto u8 = [](std::uint8_t value) { return static_cast<std::byte>(value); };
    const auto u32 = [&u8](std::uint32_t value, std::vector<std::byte>& bytes) {
        for (unsigned shift = 0; shift < 32; shift += 8)
            bytes.push_back(u8(static_cast<std::uint8_t>((value >> shift) & 0xffU)));
    };
    std::vector<std::byte> packed{u8(0), u8(0xa0), u8('A'), u8('A'), u8('A'), u8(0x10)};
    u32(0x0800000eU, packed);
    u32(2, packed);
    const auto decoded = rom::decode_backwards_overlay(packed, 16);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(std::all_of(decoded.value().begin(), decoded.value().end(),
                                   [](std::byte value) { return value == std::byte{65}; }));
    }

    const std::vector<std::byte> truncated{u8(0x00), u8(0), u8(0), u8(0), u8(0),
                                           u8(0x08), u8(0), u8(0), u8(0), u8(1)};
    const auto bad_stream = rom::decode_backwards_overlay(truncated, 10);
    PORTEMON_CHECK(!bad_stream);
    if (!bad_stream)
        PORTEMON_CHECK(bad_stream.error().code == ErrorCode::codec);

    // One-past regression: header_length == packed_length == packed.size()
    // must reject instead of wrapping the backwards source index.
    const std::vector<std::byte> one_past{u8(8), u8(0), u8(0), u8(8), u8(8), u8(0), u8(0), u8(0)};
    const auto wrapped = rom::decode_backwards_overlay(one_past, 16);
    PORTEMON_CHECK(!wrapped);
    if (!wrapped)
        PORTEMON_CHECK(wrapped.error().code == ErrorCode::codec);

    const std::vector<std::byte> unsupported{u8(1), u8(2), u8(3)};
    const auto bad_footer = rom::decode_backwards_overlay(unsupported, 3);
    PORTEMON_CHECK(!bad_footer);
    if (!bad_footer)
        PORTEMON_CHECK(bad_footer.error().code == ErrorCode::codec);
}

void overlay_table_parser_preserves_records_and_rejects_invalid_tables() {
    std::vector<std::byte> bytes(32);
    const auto write = [&bytes](std::size_t offset, std::uint32_t value) {
        for (unsigned shift = 0; shift < 32; shift += 8)
            bytes[offset + shift / 8] = static_cast<std::byte>((value >> shift) & 0xffU);
    };
    write(0, 1);
    write(4, 0x02200000);
    write(8, 0x200);
    write(12, 0x10);
    write(16, 0x02200100);
    write(20, 0x02200120);
    write(24, 3);
    write(28, 0x01000040);
    const auto parsed = rom::parse_overlay_table(bytes, 4);
    PORTEMON_CHECK(parsed);
    if (parsed) {
        PORTEMON_CHECK(parsed.value().size() == 1);
        PORTEMON_CHECK(parsed.value()[0].overlay_id == 1);
        PORTEMON_CHECK(parsed.value()[0].file_id == 3);
        PORTEMON_CHECK(parsed.value()[0].ram_address == 0x02200000);
        PORTEMON_CHECK(parsed.value()[0].ram_size == 0x200);
        PORTEMON_CHECK(parsed.value()[0].compressed);
        PORTEMON_CHECK(parsed.value()[0].compressed_size == 0x40);
    }
    bytes.pop_back();
    PORTEMON_CHECK(!rom::parse_overlay_table(bytes, 4));

    bytes.resize(64);
    std::copy(bytes.begin(), bytes.begin() + 32, bytes.begin() + 32);
    PORTEMON_CHECK(!rom::parse_overlay_table(bytes, 4));
}

void verified_source_resolves_and_normalizes_overlay_from_its_index() {
    std::vector<std::byte> bytes(0x440 + 14);
    const auto put_u32 = [&bytes](std::size_t offset, std::uint32_t value) {
        for (unsigned shift = 0; shift < 32; shift += 8)
            bytes[offset + shift / 8] = static_cast<std::byte>((value >> shift) & 0xffU);
    };
    const auto put_u16 = [&bytes](std::size_t offset, std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value & 0xffU);
        bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
    };
    for (std::size_t index = 0; index < 4; ++index)
        bytes[0x0c + index] = static_cast<std::byte>("TEST"[index]);
    put_u32(0x80, static_cast<std::uint32_t>(bytes.size()) - 16U);
    put_u32(0x40, 0x300);
    put_u32(0x44, 9);
    put_u32(0x48, 0x340);
    put_u32(0x4c, 24);
    put_u32(0x50, 0x280);
    put_u32(0x54, 32);
    put_u32(0x280, 1);
    put_u32(0x284, 0);
    put_u32(0x288, 16);
    put_u32(0x28c, 0);
    put_u32(0x290, 0);
    put_u32(0x294, 0);
    put_u32(0x298, 2);
    put_u32(0x29c, 0x0100000e);
    put_u32(0x300, 8);
    put_u16(0x306, 1);
    bytes[0x308] = std::byte{0};
    put_u32(0x340, 0x400);
    put_u32(0x344, 0x404);
    put_u32(0x348, 0x404);
    put_u32(0x34c, 0x404);
    put_u32(0x350, 0x440);
    put_u32(0x354, static_cast<std::uint32_t>(bytes.size()));
    bytes[0x400] = std::byte{'N'};
    bytes[0x401] = std::byte{'A'};
    bytes[0x402] = std::byte{'R'};
    bytes[0x403] = std::byte{'C'};
    const std::array packed{std::byte{0},  std::byte{0xa0}, std::byte{65},   std::byte{65},
                            std::byte{65}, std::byte{0x10}, std::byte{0x0e}, std::byte{0},
                            std::byte{0},  std::byte{0x08}, std::byte{2},    std::byte{0},
                            std::byte{0},  std::byte{0}};
    std::copy(packed.begin(), packed.end(), bytes.begin() + 0x440);
    const std::string digest = codec::sha1_hex(bytes);
    auto verified =
        rom::verify_cartridge(buffer(bytes),
                              {rom::CartridgeVersion{"fixture", digest, "TEST", bytes.size(),
                                                     "Fixture", "Fixture cartridge"}},
                              "fixture", "overlay.nds");
    PORTEMON_CHECK(verified);
    if (!verified)
        return;
    const auto info = rom::overlay_info(verified.value().source, "arm9", 1);
    PORTEMON_CHECK(info);
    if (info) {
        PORTEMON_CHECK(info.value().record.file_id == 2);
        PORTEMON_CHECK(info.value().record.ram_address == 0);
        PORTEMON_CHECK(info.value().path == "system/overlay9/overlay_1.bin");
    }
    const auto decoded = rom::read_overlay(verified.value().source, "arm9", 1);
    PORTEMON_CHECK(decoded);
    if (decoded)
        PORTEMON_CHECK(std::all_of(decoded.value()->bytes().begin(), decoded.value()->bytes().end(),
                                   [](std::byte byte) { return byte == std::byte{65}; }));
    PORTEMON_CHECK(!rom::overlay_info(verified.value().source, "arm9", 0));
    PORTEMON_CHECK(!rom::overlay_info(verified.value().source, "arm8", 0));
}

void binding_acquired_source_is_indexed_for_path_reads_and_source_plan() {
    auto fixture =
        verified_cartridge(matrix_narc_bytes({7, 7, 7}, {9, 0xffffU, 10}), sdat_plan_bytes());
    // Binding acquisition extracts the member bytes and verifies only the
    // SHA-1, then wraps them in a fresh owner. That owner carries no
    // indexes until index_verified_source builds them, exactly as the
    // session's boot-source completions now do before publishing it.
    auto owner =
        std::shared_ptr<rom::VerifiedSource>(new rom::VerifiedSource(fixture.source->bytes()));
    PORTEMON_CHECK(!rom::file_id_for_path(owner, "matrix.bin"));
    auto indexed = rom::index_verified_source(owner);
    PORTEMON_CHECK(indexed);
    if (!indexed)
        return;
    auto file_id = rom::file_id_for_path(owner, "matrix.bin");
    PORTEMON_CHECK(file_id && file_id.value() == 0U);
    auto member = rom::read_narc_member(owner, "matrix.bin", 0);
    PORTEMON_CHECK(member);
    producer::SourcePlan plan;
    plan.map_matrices_path = "matrix.bin";
    plan.scripts_path = "matrix.bin";
    plan.sound_path = "file.bin";
    plan.script_config.cache_format = "script-cache-v8";
    plan.script_config.member_schema = "g4-script-member-v2";
    plan.map_catalog.push_back(
        producer::SourceMapRecord{7, "MAP_TEST", "test", 1, 0, "test", 1, "ALLOW"});
    auto artifact =
        producer::execute_operation(producer::Operation{plan}, {"source-plan", ""}, {}, owner);
    PORTEMON_CHECK(artifact);
}

} // namespace

void rom_source_tests() {
    exact_member_and_hash();
    malformed_records_and_crc_are_rejected();
    raw_source_hash_is_checked();
    checked_narc_directory_is_shared_per_source();
    source_plan_reads_map_cells_from_verified_narc();
    source_plan_uses_centroid_representative_for_world_exclusions();
    source_plan_discovers_script_members_from_the_script_archive();
    source_plan_discovers_audio_sequence_bank_bindings_from_sdat();
    source_plan_validates_sdat_file_and_resource_closure();
    backwards_overlay_decoder_matches_checked_compression_contract();
    overlay_table_parser_preserves_records_and_rejects_invalid_tables();
    verified_source_resolves_and_normalizes_overlay_from_its_index();
    binding_acquired_source_is_indexed_for_path_reads_and_source_plan();
}

} // namespace portemon::runtime::tests
