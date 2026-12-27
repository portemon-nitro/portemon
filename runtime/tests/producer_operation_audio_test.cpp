// Audio operation decoding.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/battle/effect_detail.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <numbers>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {

namespace {

void audio_catalog_requires_one_source_plan_result() {
    auto sound = record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                        InputValue::string("data/sound/gs_sound_data.sdat"));
    auto sources = record({std::string("sound")}, std::move(sound));
    auto parameters = table({}, {});
    auto outputs =
        record({std::string("file")},
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/audio/index.lua")));
    auto operation = producer::decode_operation("hgss.audio_catalog", sources, parameters, outputs);
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::AudioCatalogOperation>(operation.value()));
    PORTEMON_CHECK(producer::validate_selector(operation.value(), table({}, {})));
    auto extra_value = InputValue::number(1);
    PORTEMON_CHECK(extra_value);
    if (!extra_value)
        return;
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.audio_catalog", sources,
        record({std::string("extra")}, std::move(extra_value).value()), outputs));

    const producer::JobRef source_plan{"source-plan", ""};
    const producer::JobRef catalog{"audio-catalog", ""};
    auto missing = producer::execute_operation(operation.value(), catalog, {}, {}, {}, {});
    PORTEMON_CHECK(!missing);
    if (!missing)
        PORTEMON_CHECK(missing.error().context.find("exactly one source-plan") !=
                       std::string::npos);

    std::vector<producer::DependencyArtifact> wrong_result{
        {source_plan, std::make_shared<const producer::OperationResult>(std::monostate{}), {}}};
    auto wrong = producer::execute_operation(operation.value(), catalog, {source_plan}, {},
                                             wrong_result, {});
    PORTEMON_CHECK(!wrong);
    if (!wrong)
        PORTEMON_CHECK(wrong.error().context.find("source-plan result is invalid") !=
                       std::string::npos);

    producer::SourceInventory inventory{};
    std::vector<producer::DependencyArtifact> valid_result{
        {source_plan, std::make_shared<const producer::OperationResult>(inventory), {}}};
    auto no_source = producer::execute_operation(operation.value(), catalog, {source_plan}, {},
                                                 valid_result, {});
    PORTEMON_CHECK(!no_source);
    if (!no_source)
        PORTEMON_CHECK(no_source.error().context.find("verified ROM") != std::string::npos);
}

void audio_summary_requires_catalog_and_complete_bank_closures() {
    auto operation = producer::decode_operation("hgss.audio_summary", table({}, {}), table({}, {}),
                                                table({}, {}));
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::AudioSummaryOperation>(operation.value()));
    PORTEMON_CHECK(producer::validate_selector(operation.value(), table({}, {})));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.audio_summary", table({}, {}),
        record({std::string("unexpected")}, InputValue::string("value")), table({}, {})));

    const producer::JobRef source_plan{"source-plan", ""};
    const producer::JobRef catalog_job{"audio-catalog", ""};
    const producer::JobRef bank_job{"audio-bank", "audio-bank:17"};
    const producer::JobRef summary_job{"audio-summary", ""};
    const std::vector<producer::JobRef> dependencies{source_plan, catalog_job, bank_job};
    auto missing = producer::execute_operation(operation.value(), summary_job, {}, {}, {}, {});
    PORTEMON_CHECK(!missing);
    if (!missing)
        PORTEMON_CHECK(missing.error().context.find("SourcePlan and catalog") != std::string::npos);

    producer::SourceInventory inventory{};
    inventory.audio_bank_ids = {17};
    inventory.audio_sequences = {{4, std::string("SEQ_FIXTURE"), 17}};
    std::vector<producer::DependencyArtifact> artifacts;
    artifacts.push_back(
        {source_plan, std::make_shared<const producer::OperationResult>(inventory), {}});
    auto catalog_body = storage::StoredBlob::pack(bytes("catalog-index"));
    auto bank_body = storage::StoredBlob::pack(bytes("bank"));
    auto sequence_body = storage::StoredBlob::pack(bytes("sequence"));
    PORTEMON_CHECK(catalog_body && bank_body && sequence_body);
    if (!catalog_body || !bank_body || !sequence_body)
        return;
    artifacts.push_back({catalog_job,
                         std::make_shared<const producer::OperationResult>(
                             producer::AudioCatalogResult{"g4-audio-cache-v1:rom:catalog"}),
                         {{"data/generated/audio/index.lua", std::move(catalog_body).value()}}});
    artifacts.push_back(
        {bank_job,
         std::make_shared<const producer::OperationResult>(std::monostate{}),
         {{"data/generated/audio/banks/0017.lua", std::move(bank_body).value()},
          {"data/generated/audio/sequences/0004.lua", std::move(sequence_body).value()}}});

    auto missing_sequence_artifacts = artifacts;
    missing_sequence_artifacts.back().outputs.pop_back();
    auto missing_sequence = producer::execute_operation(
        operation.value(), summary_job, dependencies, {}, missing_sequence_artifacts, {});
    PORTEMON_CHECK(!missing_sequence);
    if (!missing_sequence)
        PORTEMON_CHECK(missing_sequence.error().context.find("sequence asset is missing") !=
                       std::string::npos);

    auto duplicate_dependencies = dependencies;
    duplicate_dependencies.push_back(bank_job);
    auto duplicate = producer::execute_operation(operation.value(), summary_job,
                                                 duplicate_dependencies, {}, artifacts, {});
    PORTEMON_CHECK(!duplicate);

    auto duplicate_artifacts = artifacts;
    duplicate_artifacts.push_back(artifacts.back());
    auto repeated_bank = producer::execute_operation(operation.value(), summary_job, dependencies,
                                                     {}, duplicate_artifacts, {});
    PORTEMON_CHECK(!repeated_bank);

    auto noncanonical_artifacts = artifacts;
    noncanonical_artifacts.back().job.selector = "17";
    auto noncanonical_bank = producer::execute_operation(
        operation.value(), summary_job, dependencies, {}, noncanonical_artifacts, {});
    PORTEMON_CHECK(!noncanonical_bank);

    auto corrupted_artifacts = artifacts;
    corrupted_artifacts.back().outputs.back().blob = storage::StoredBlob{};
    auto corrupted = producer::execute_operation(operation.value(), summary_job, dependencies, {},
                                                 corrupted_artifacts, {});
    PORTEMON_CHECK(!corrupted);
    if (!corrupted)
        PORTEMON_CHECK(corrupted.error().context.find("bank output is corrupt") !=
                       std::string::npos);

    auto compiled = producer::execute_operation(operation.value(), summary_job, dependencies, {},
                                                artifacts, {});
    PORTEMON_CHECK(compiled);
    if (!compiled)
        return;
    PORTEMON_CHECK(compiled.value().outputs.empty());
    const auto* summary = std::get_if<producer::AudioSummaryResult>(&compiled.value().result);
    PORTEMON_CHECK(summary != nullptr);
    if (summary == nullptr)
        return;
    PORTEMON_CHECK(summary->covered_bank_ids == std::vector<std::uint32_t>{17});
    auto expected_payload =
        literal_table({{producer::LiteralKey{std::string("cacheFormat")},
                        producer::LiteralValue{std::string("g4-audio-cache-v1")}},
                       {producer::LiteralKey{std::string("coveredBankIds")},
                        literal_array({producer::LiteralValue{17.0}})},
                       {producer::LiteralKey{std::string("catalogMarker")},
                        producer::LiteralValue{std::string("g4-audio-cache-v1:rom:catalog")}}});
    auto expected_bytes = codec::encode_lua_data(expected_payload);
    PORTEMON_CHECK(expected_bytes);
    if (expected_bytes)
        PORTEMON_CHECK(summary->marker ==
                       codec::sha1_hex(std::as_bytes(std::span(expected_bytes.value().data(),
                                                               expected_bytes.value().size()))));

    std::vector<producer::DependencyArtifact> empty_artifacts{
        {source_plan,
         std::make_shared<const producer::OperationResult>(producer::SourceInventory{}),
         {}},
        {catalog_job,
         std::make_shared<const producer::OperationResult>(
             producer::AudioCatalogResult{"g4-audio-cache-v1:rom:catalog"}),
         {{"data/generated/audio/index.lua",
           storage::StoredBlob::pack(bytes("catalog-index")).value()}}},
    };
    const std::vector<producer::JobRef> empty_dependencies{source_plan, catalog_job};
    auto empty = producer::execute_operation(operation.value(), summary_job, empty_dependencies, {},
                                             empty_artifacts, {});
    PORTEMON_CHECK(empty);
    if (empty) {
        const auto* empty_summary =
            std::get_if<producer::AudioSummaryResult>(&empty.value().result);
        PORTEMON_CHECK(empty_summary != nullptr);
        PORTEMON_CHECK(empty_summary != nullptr && empty_summary->covered_bank_ids.empty());
    }
}

void swar_sample_decode_tests() {
    std::vector<std::byte> swar(0x54U);

    put_magic(swar, 0U, "SWAR");
    put_u16(swar, 4U, 0xfeffU);
    put_u16(swar, 6U, 0x0100U);
    put_u32(swar, 8U, static_cast<std::uint32_t>(swar.size()));
    put_u16(swar, 12U, 0x10U);
    put_u16(swar, 14U, 1U);
    put_magic(swar, 16U, "DATA");
    put_u32(swar, 20U, 0x44U);
    put_u32(swar, 0x38U, 1U);
    put_u32(swar, 0x3cU, 0x40U);
    put_u8(swar, 0x40U, 1U);
    put_u8(swar, 0x41U, 1U);
    put_u16(swar, 0x42U, 22050U);
    put_u16(swar, 0x44U, 0x1234U);
    put_u16(swar, 0x46U, 1U);
    put_u32(swar, 0x48U, 1U);
    put_u16(swar, 0x4cU, 0x1234U);
    put_u16(swar, 0x4eU, 0xfffeU);
    put_u16(swar, 0x50U, 0x0555U);
    put_u16(swar, 0x52U, 0xfaabU);

    const auto decoded = producer::audio::decode_swar_sample(swar, 0U);
    PORTEMON_CHECK(decoded);
    PORTEMON_CHECK(decoded.value().base_timer == 0x1234U);
    PORTEMON_CHECK(decoded.value().frames == 4U);
    PORTEMON_CHECK(decoded.value().loop_enabled);
    PORTEMON_CHECK(decoded.value().loop_start_frame == 2U);
    PORTEMON_CHECK(decoded.value().loop_end_frame == 4U);
    const std::array<std::byte, 8> expected_pcm{
        std::byte{0x34}, std::byte{0x12}, std::byte{0xfe}, std::byte{0xff},
        std::byte{0x55}, std::byte{0x05}, std::byte{0xab}, std::byte{0xfa},
    };
    PORTEMON_CHECK(std::equal(decoded.value().pcm16le.begin(), decoded.value().pcm16le.end(),
                              expected_pcm.begin(), expected_pcm.end()));

    auto malformed = swar;
    malformed[0x3cU] = std::byte{0x50};
    const auto rejected = producer::audio::decode_swar_sample(malformed, 0U);
    PORTEMON_CHECK(!rejected);
}

} // namespace

void producer_operation_audio_tests() {
    swar_sample_decode_tests();
    audio_catalog_requires_one_source_plan_result();
    audio_summary_requires_catalog_and_complete_bank_closures();
}

} // namespace portemon::runtime::tests
