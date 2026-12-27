// Bundle operation emission.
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

producer::Operation bundle_decode_tests() {
    const auto file_binding = [](std::string path) {
        std::vector<InputValue> fields;
        fields.push_back(InputValue::string("file"));
        fields.push_back(InputValue::string(std::move(path)));
        return table({std::string("kind"), std::string("path")}, std::move(fields));
    };
    const auto bundle_outputs = [&file_binding](bool reversed) {
        std::vector<InputValue> values;
        if (reversed) {
            values.push_back(file_binding("data/generated/bundle/manifest.lua"));
            values.push_back(file_binding("data/generated/bundle/complete"));
            return table({std::string("manifest"), std::string("complete")}, std::move(values));
        }
        values.push_back(file_binding("data/generated/bundle/complete"));
        values.push_back(file_binding("data/generated/bundle/manifest.lua"));
        return table({std::string("complete"), std::string("manifest")}, std::move(values));
    };
    const auto empty = table({}, {});
    auto decoded = producer::decode_operation("emit.bundle", empty, empty, bundle_outputs(true));
    PORTEMON_CHECK(decoded);
    producer::EmitBundle bundle;
    if (decoded) {
        const auto* emit = std::get_if<producer::EmitBundle>(&decoded.value());
        PORTEMON_CHECK(emit != nullptr);
        if (emit != nullptr) {
            bundle = *emit;
            PORTEMON_CHECK(bundle.outputs.size() == 2);
            if (bundle.outputs.size() == 2) {
                PORTEMON_CHECK(bundle.outputs[0].role == "complete");
                PORTEMON_CHECK(bundle.outputs[0].path == "data/generated/bundle/complete");
                PORTEMON_CHECK(bundle.outputs[1].role == "manifest");
                PORTEMON_CHECK(bundle.outputs[1].path == "data/generated/bundle/manifest.lua");
            }
        }
    }
    const auto bundle_operation = producer::Operation{
        producer::EmitBundle{{{"complete", "data/generated/bundle/complete"},
                              {"manifest", "data/generated/bundle/manifest.lua"}}}};
    {
        std::vector<InputValue> values;
        values.push_back(InputValue::boolean(true));
        auto nonempty = table({std::string("extra")}, std::move(values));
        PORTEMON_CHECK(
            !producer::decode_operation("emit.bundle", nonempty, empty, bundle_outputs(false)));
        PORTEMON_CHECK(
            !producer::decode_operation("emit.bundle", empty, nonempty, bundle_outputs(false)));
    }
    PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, empty));
    {
        std::vector<InputValue> values;
        values.push_back(file_binding("data/generated/bundle/same.bin"));
        values.push_back(file_binding("data/generated/bundle/same.bin"));
        auto duplicate = table({std::string("one"), std::string("two")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, duplicate));
    }
    {
        std::vector<InputValue> values;
        values.push_back(file_binding("data/generated/bundle/../escape.lua"));
        auto escaped = table({std::string("manifest")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, escaped));
    }
    PORTEMON_CHECK(producer::validate_selector(bundle_operation, empty));
    {
        std::vector<InputValue> values;
        values.push_back(InputValue::boolean(true));
        auto nonempty = table({std::string("selector")}, std::move(values));
        PORTEMON_CHECK(!producer::validate_selector(bundle_operation, nonempty));
    }
    {
        const auto scene_selector = [](double value) {
            std::vector<InputValue> values;
            auto number_value = InputValue::number(value);
            PORTEMON_CHECK(number_value);
            values.push_back(std::move(number_value).value());
            return table({std::string("sceneNumber")}, std::move(values));
        };
        for (const double valid : {1.0, 3.0, 5.0}) {
            auto selected = producer::validate_selector(bundle_operation, scene_selector(valid));
            PORTEMON_CHECK(selected);
            if (selected) {
                const auto* scene = std::get_if<producer::OpeningSceneSelector>(&selected.value());
                PORTEMON_CHECK(scene != nullptr);
                if (scene != nullptr)
                    PORTEMON_CHECK(scene->scene_number == static_cast<std::uint32_t>(valid));
                PORTEMON_CHECK(producer::validate_operation_result(
                    bundle_operation, selected.value(),
                    producer::OperationResult{
                        producer::BundleDefinitionResult{std::string(64, 'a')}}));
            }
        }
        for (const double invalid_value : {0.0, 6.0, 2.5, -1.0}) {
            PORTEMON_CHECK(
                !producer::validate_selector(bundle_operation, scene_selector(invalid_value)));
        }
        std::vector<InputValue> string_values;
        string_values.push_back(InputValue::string("3"));
        PORTEMON_CHECK(!producer::validate_selector(
            bundle_operation, table({std::string("sceneNumber")}, std::move(string_values))));
        std::vector<InputValue> wrong_key_values;
        auto three = InputValue::number(3);
        PORTEMON_CHECK(three);
        wrong_key_values.push_back(std::move(three).value());
        PORTEMON_CHECK(!producer::validate_selector(
            bundle_operation, table({std::string("scene")}, std::move(wrong_key_values))));
    }
    {
        const producer::Operation scene_operation{producer::EmitBundle{
            {{"manifest", "",
              producer::SelectorIdOutput{"data/generated/startup/opening/", ".lua"}}}}};
        producer::BundleFinalize scene_finalize;
        scene_finalize.records.push_back(producer::BundleRecord{
            "manifest",
            false,
            literal_table({{producer::LiteralKey{std::string("schema")},
                            producer::LiteralValue{std::string("synthetic-opening-v1")}}}),
            {}});
        auto scene_artifact = producer::execute_operation(
            scene_operation, producer::JobRef{"opening-scene", "opening-scene:3"}, {}, nullptr, {},
            nullptr, producer::OpeningSceneSelector{3}, "", "", &scene_finalize);
        PORTEMON_CHECK(scene_artifact);
        if (scene_artifact && scene_artifact.value().outputs.size() == 1)
            PORTEMON_CHECK(scene_artifact.value().outputs[0].path ==
                           "data/generated/startup/opening/3.lua");
        else
            PORTEMON_CHECK(false);
    }
    return bundle_operation;
}

void bundle_digest_tests(const producer::Operation& bundle_operation) {
    const std::string digest(64, 'a');
    PORTEMON_CHECK(producer::validate_operation_result(
        bundle_operation, producer::OperationResult{producer::BundleDefinitionResult{digest}}));
    PORTEMON_CHECK(
        !producer::validate_operation_result(bundle_operation, producer::OperationResult{}));
    const std::array<std::string, 4> bad_digests{std::string(63, 'a'), std::string(64, 'A'),
                                                 std::string(64, 'g'), std::string(65, 'a')};
    for (const std::string& bad : bad_digests) {
        PORTEMON_CHECK(!producer::validate_operation_result(
            bundle_operation, producer::OperationResult{producer::BundleDefinitionResult{bad}}));
    }
    PORTEMON_CHECK(!producer::validate_operation_result(
        producer::Operation{byte_operation(bytes("x"))},
        producer::OperationResult{producer::BundleDefinitionResult{digest}}));
    PORTEMON_CHECK(producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}},
        {"data/generated/bundle/complete", "data/generated/bundle/manifest.lua"}));
    PORTEMON_CHECK(!producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}}, {}));
    PORTEMON_CHECK(!producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}},
        {"data/generated/bundle/complete", "data/generated/bundle/complete"}));

    PORTEMON_CHECK(producer::validate_profile(profile_with(bundle_operation)));
    PORTEMON_CHECK(!producer::validate_profile(profile_with(
        producer::Operation{producer::EmitBundle{{{"only", "data/generated/bundle/complete"},
                                                  {"copy", "data/generated/bundle/complete"}}}})));
    PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{
        producer::EmitBundle{{{"manifest", "data/generated/../escape.lua"}}}})));
    PORTEMON_CHECK(
        !producer::validate_profile(profile_with(producer::Operation{producer::EmitBundle{{}}})));
    {
        const auto forward = producer::validate_profile(profile_with(bundle_operation));
        const auto reversed = producer::validate_profile(profile_with(producer::Operation{
            producer::EmitBundle{{{"manifest", "data/generated/bundle/manifest.lua"},
                                  {"complete", "data/generated/bundle/complete"}}}}));
        PORTEMON_CHECK(forward && reversed);
        if (forward && reversed)
            PORTEMON_CHECK(forward.value().producer_id == reversed.value().producer_id);
    }
}

void bundle_finalize_tests(const producer::Operation& bundle_operation) {
    const producer::LiteralValue manifest_literal =
        literal_table({{producer::LiteralKey{std::string("schema")},
                        producer::LiteralValue{std::string("synthetic-bundle-v1")}}});
    producer::BundleFinalize finalize;
    finalize.records.push_back(producer::BundleRecord{"manifest", false, manifest_literal, {}});
    finalize.records.push_back(
        producer::BundleRecord{"complete", true, {}, bytes("bundle-complete")});
    finalize.references = {"data/generated/bundle/leaf.bin"};
    auto artifact =
        producer::execute_operation(bundle_operation, producer::JobRef{"fixture.bundle", ""}, {},
                                    nullptr, {}, nullptr, {}, {}, "", &finalize);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        PORTEMON_CHECK(artifact.value().outputs.size() == 2);
        if (artifact.value().outputs.size() == 2) {
            PORTEMON_CHECK(artifact.value().outputs[0].path ==
                           "data/generated/bundle/manifest.lua");
            PORTEMON_CHECK(artifact.value().outputs[1].path == "data/generated/bundle/complete");
            auto manifest_body = artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(manifest_body);
            auto expected = codec::encode_lua_data(manifest_literal);
            PORTEMON_CHECK(expected);
            if (manifest_body && expected) {
                const auto body = manifest_body.value()->bytes();
                const auto expected_bytes = std::as_bytes(std::span(expected.value()));
                PORTEMON_CHECK(body.size() == expected_bytes.size() &&
                               std::equal(body.begin(), body.end(), expected_bytes.begin()));
            }
            auto marker_body = artifact.value().outputs[1].blob.materialize();
            PORTEMON_CHECK(marker_body);
            if (marker_body) {
                const auto body = marker_body.value()->bytes();
                PORTEMON_CHECK(
                    body.size() == 15 &&
                    std::string(static_cast<const char*>(static_cast<const void*>(body.data())),
                                body.size()) == "bundle-complete");
            }
        }
        const auto* result =
            std::get_if<producer::BundleDefinitionResult>(&artifact.value().result);
        PORTEMON_CHECK(result != nullptr);
        if (result != nullptr)
            PORTEMON_CHECK(result->definition_digest ==
                           producer::bundle_definition_digest({}, finalize));
    }
    PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                producer::JobRef{"fixture.bundle", ""}, {}, nullptr,
                                                {}, nullptr, {}, {}, ""));
    {
        auto oversized = finalize;
        oversized.records[1].bytes = bytes(std::string(4097, 'a'));
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &oversized));
        auto non_ascii = finalize;
        non_ascii.records[1].bytes = bytes(std::string("mark\x80", 5));
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &non_ascii));
        auto unencodable = finalize;
        unencodable.records[0].literal =
            producer::LiteralValue{std::numeric_limits<double>::quiet_NaN()};
        PORTEMON_CHECK(
            !producer::execute_operation(bundle_operation, producer::JobRef{"fixture.bundle", ""},
                                         {}, nullptr, {}, nullptr, {}, {}, "", &unencodable));
        auto wrong_role = finalize;
        wrong_role.records[1].role = "unknown";
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &wrong_role));
    }
}

void bundle_asset_ref_tests() {
    const producer::JobRef leaf{"fixture.leaf", ""};
    std::vector<InputValue> job_fields;
    job_fields.push_back(InputValue::string("fixture.leaf"));
    job_fields.push_back(InputValue::string(""));
    auto job_value = table({std::string("family"), std::string("selector")}, std::move(job_fields));
    std::vector<InputValue> ref_fields;
    ref_fields.push_back(std::move(job_value));
    ref_fields.push_back(InputValue::string("data/generated/bundle/leaf.bin"));
    auto asset_ref_value = table({std::string("job"), std::string("path")}, std::move(ref_fields));
    auto decoded_ref = producer::decode_asset_ref(asset_ref_value);
    PORTEMON_CHECK(decoded_ref);
    if (decoded_ref) {
        PORTEMON_CHECK(decoded_ref.value().job == leaf);
        PORTEMON_CHECK(decoded_ref.value().path == "data/generated/bundle/leaf.bin");
        PORTEMON_CHECK(producer::validate_asset_refs({decoded_ref.value()}, {leaf}));
        PORTEMON_CHECK(!producer::validate_asset_refs({decoded_ref.value()}, {{"other", ""}}));
    }
    {
        std::vector<InputValue> fields;
        fields.push_back(InputValue::string("fixture.leaf"));
        auto partial_job = table({std::string("family")}, std::move(fields));
        std::vector<InputValue> values;
        values.push_back(std::move(partial_job));
        values.push_back(InputValue::string("data/generated/bundle/leaf.bin"));
        auto partial = table({std::string("job"), std::string("path")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_asset_ref(partial));
    }
    {
        std::vector<InputValue> job_fields2;
        job_fields2.push_back(InputValue::string("fixture.leaf"));
        job_fields2.push_back(InputValue::string(""));
        auto job2 = table({std::string("family"), std::string("selector")}, std::move(job_fields2));
        std::vector<InputValue> values;
        values.push_back(std::move(job2));
        values.push_back(InputValue::string("../escape.bin"));
        auto escaped = table({std::string("job"), std::string("path")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_asset_ref(escaped));
    }
    {
        auto packed_leaf = storage::StoredBlob::pack(bytes("leaf-body"));
        PORTEMON_CHECK(packed_leaf);
        if (packed_leaf) {
            const std::vector<producer::DependencyArtifact> dependencies{
                producer::DependencyArtifact{
                    leaf,
                    std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                    {{"data/generated/bundle/leaf.bin", std::move(packed_leaf).value()}}}};
            const producer::AssetRef ref{leaf, "data/generated/bundle/leaf.bin"};
            auto resolved = producer::resolve_asset_ref(dependencies, ref);
            PORTEMON_CHECK(resolved);
            if (resolved) {
                const auto body = resolved.value()->bytes();
                PORTEMON_CHECK(
                    body.size() == 9 &&
                    std::string(static_cast<const char*>(static_cast<const void*>(body.data())),
                                body.size()) == "leaf-body");
            }
            PORTEMON_CHECK(!producer::resolve_asset_ref(
                dependencies, {leaf, "data/generated/bundle/absent.bin"}));
            PORTEMON_CHECK(!producer::resolve_asset_ref(
                dependencies, {{"undeclared", ""}, "data/generated/bundle/leaf.bin"}));
        }
    }
}

void bundle_operation_tests() {
    const auto bundle_operation = bundle_decode_tests();
    bundle_digest_tests(bundle_operation);
    bundle_finalize_tests(bundle_operation);
    bundle_asset_ref_tests();
}

} // namespace

void producer_operation_bundle_tests() { bundle_operation_tests(); }

} // namespace portemon::runtime::tests
