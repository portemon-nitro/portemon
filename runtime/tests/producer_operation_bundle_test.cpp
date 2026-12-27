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
#include "runtime/src/producer/leaf_resolve.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/result_projection.hpp"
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
#include <iterator>
#include <limits>
#include <memory>
#include <new>
#include <numbers>
#include <optional>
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
                    bundle_operation, selected.value(), producer::OperationResult{}));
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
            literal_table({{producer::LiteralKey{std::string("schema")},
                            producer::LiteralValue{std::string("synthetic-opening-v1")}}})});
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

void bundle_profile_tests(const producer::Operation& bundle_operation) {
    PORTEMON_CHECK(
        producer::validate_operation_result(bundle_operation, producer::OperationResult{}));
    PORTEMON_CHECK(!producer::validate_operation_result(
        bundle_operation, producer::OperationResult{producer::MessageEntriesResult{}}));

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
    const producer::LiteralValue complete_literal{std::string("bundle-complete")};
    finalize.records.push_back(producer::BundleRecord{"manifest", manifest_literal});
    finalize.records.push_back(producer::BundleRecord{"complete", complete_literal});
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
            auto complete_body = artifact.value().outputs[1].blob.materialize();
            auto expected_complete = codec::encode_lua_data(complete_literal);
            PORTEMON_CHECK(complete_body && expected_complete);
            if (complete_body && expected_complete) {
                const auto body = complete_body.value()->bytes();
                const auto expected_bytes = std::as_bytes(std::span(expected_complete.value()));
                PORTEMON_CHECK(body.size() == expected_bytes.size() &&
                               std::equal(body.begin(), body.end(), expected_bytes.begin()));
            }
        }
        PORTEMON_CHECK(std::holds_alternative<std::monostate>(artifact.value().result));
    }
    PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                producer::JobRef{"fixture.bundle", ""}, {}, nullptr,
                                                {}, nullptr, {}, {}, ""));
    {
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

producer::LiteralValue leaf_literal(const producer::JobRef& job,
                                    std::vector<producer::LiteralKey> path) {
    return producer::LiteralValue{
        producer::LiteralValue::LeafOwner(std::make_shared<const producer::LeafRef>(
            producer::LeafRef{job.family, job.selector, std::move(path)}))};
}

// Table whose values may hold leaf references, flagged the way the
// request reader flags them.
producer::LiteralValue leafy_table(std::vector<producer::LiteralEntry> entries) {
    auto owner = std::make_shared<producer::LiteralValue::Table>();
    owner->entries = std::move(entries);
    std::sort(owner->entries.begin(), owner->entries.end(),
              [](const auto& left, const auto& right) { return left.key.value < right.key.value; });
    owner->has_leaves = true;
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(owner))};
}

std::vector<producer::JobRef>
dependency_jobs(const std::vector<producer::DependencyArtifact>& artifacts) {
    std::vector<producer::JobRef> jobs;
    jobs.reserve(artifacts.size());
    std::transform(artifacts.begin(), artifacts.end(), std::back_inserter(jobs),
                   [](const producer::DependencyArtifact& artifact) { return artifact.job; });
    return jobs;
}

std::string text_of(const storage::ImmutableBuffer& body) {
    const auto bytes_view = body->bytes();
    return std::string(static_cast<const char*>(static_cast<const void*>(bytes_view.data())),
                       bytes_view.size());
}

std::optional<std::string>
bundle_manifest_text(const producer::Operation& bundle_operation,
                     const producer::LiteralValue& manifest,
                     std::vector<producer::DependencyArtifact> artifacts) {
    producer::BundleFinalize finalize;
    finalize.records.push_back(producer::BundleRecord{"manifest", manifest});
    finalize.records.push_back(
        producer::BundleRecord{"complete", producer::LiteralValue{std::string("done")}});
    std::vector<producer::JobRef> depends = dependency_jobs(artifacts);
    auto artifact = producer::execute_operation(
        bundle_operation, producer::JobRef{"fixture.bundle", ""}, std::move(depends), nullptr,
        std::move(artifacts), nullptr, {}, {}, "", &finalize);
    if (!artifact || artifact.value().outputs.size() != 2)
        return std::nullopt;
    auto body = artifact.value().outputs[0].blob.materialize();
    if (!body)
        return std::nullopt;
    return text_of(body.value());
}

void bundle_leaf_tests(const producer::Operation& bundle_operation) {
    const producer::JobRef messages_job{"fixture.messages", "bank"};
    producer::MessageEntriesResult messages;
    messages.entries.push_back(producer::MessageEntryResult{7, "hello", {1, 2}, false, {}});
    messages.entries.push_back(producer::MessageEntryResult{8, "world", {}, false, {}});
    messages.bank_sha1 = "feedface";
    messages.bank_size = 12;
    messages.bank_entry_count = 2;
    const auto dependency = [&](const producer::JobRef& job) {
        return producer::DependencyArtifact{
            job, std::make_shared<const producer::OperationResult>(messages), {}};
    };
    const auto key = [](const char* text) { return producer::LiteralKey{std::string(text)}; };
    const auto index = [](std::int64_t value) { return producer::LiteralKey{value}; };
    const auto entry = [](const char* name, producer::LiteralValue value) {
        return producer::LiteralEntry{producer::LiteralKey{std::string(name)}, std::move(value)};
    };

    // Leaves at several depths encode exactly the bytes the inline values would.
    const auto inline_manifest = literal_table(
        {entry("bank", producer::LiteralValue{std::string("feedface")}),
         entry("first", producer::LiteralValue{7.0}),
         entry("nested",
               literal_table(
                   {entry("text", producer::LiteralValue{std::string("world")}),
                    entry("tokens", literal_table({{index(1), producer::LiteralValue{1.0}},
                                                   {index(2), producer::LiteralValue{2.0}}}))}))});
    const auto leaf_manifest = leafy_table(
        {entry("bank", leaf_literal(messages_job, {key("bankSha1")})),
         entry("first", leaf_literal(messages_job, {key("entries"), index(1), key("id")})),
         entry("nested",
               leafy_table({entry("text", leaf_literal(messages_job,
                                                       {key("entries"), index(2), key("text")})),
                            entry("tokens", leaf_literal(messages_job, {key("entries"), index(1),
                                                                        key("tokens")}))}))});
    const auto expected = bundle_manifest_text(bundle_operation, inline_manifest, {});
    const auto resolved =
        bundle_manifest_text(bundle_operation, leaf_manifest, {dependency(messages_job)});
    PORTEMON_CHECK(expected.has_value() && resolved.has_value());
    if (expected && resolved)
        PORTEMON_CHECK(*expected == *resolved);

    // An empty path names the whole projected result.
    const auto whole = bundle_manifest_text(
        bundle_operation, leafy_table({entry("all", leaf_literal(messages_job, {}))}),
        {dependency(messages_job)});
    PORTEMON_CHECK(whole.has_value());
    if (whole)
        PORTEMON_CHECK(whole->find("feedface") != std::string::npos &&
                       whole->find("hello") != std::string::npos);

    // A projection a worker prepared is read as is, without projecting the
    // result again (the prepared one differs, so the output shows which was used).
    {
        auto other = messages;
        other.bank_sha1 = "cafebabe";
        auto prepared = producer::make_projection(producer::OperationResult{other});
        PORTEMON_CHECK(prepared);
        if (prepared) {
            auto prepared_dependency = dependency(messages_job);
            prepared_dependency.projection = std::move(prepared).value();
            const auto from_prepared = bundle_manifest_text(bundle_operation, leaf_manifest,
                                                            {std::move(prepared_dependency)});
            PORTEMON_CHECK(from_prepared.has_value());
            if (from_prepared)
                PORTEMON_CHECK(from_prepared->find("cafebabe") != std::string::npos &&
                               from_prepared->find("feedface") == std::string::npos);
        }
    }

    // An undeclared dependency or an absent path fails the job naming both.
    const auto failure_text = [&](const producer::LiteralValue& manifest,
                                  std::vector<producer::DependencyArtifact> artifacts) {
        producer::BundleFinalize finalize;
        finalize.records.push_back(producer::BundleRecord{"manifest", manifest});
        finalize.records.push_back(
            producer::BundleRecord{"complete", producer::LiteralValue{std::string("done")}});
        std::vector<producer::JobRef> depends = dependency_jobs(artifacts);
        auto artifact = producer::execute_operation(
            bundle_operation, producer::JobRef{"fixture.bundle", ""}, std::move(depends), nullptr,
            std::move(artifacts), nullptr, {}, {}, "", &finalize);
        PORTEMON_CHECK(!artifact);
        return artifact ? std::string() : artifact.error().context;
    };
    const auto undeclared = failure_text(
        leafy_table({entry("x", leaf_literal(producer::JobRef{"fixture.other", "z"}, {}))}),
        {dependency(messages_job)});
    PORTEMON_CHECK(undeclared.find("fixture.other") != std::string::npos);
    const auto absent = failure_text(
        leafy_table(
            {entry("x", leaf_literal(messages_job, {key("entries"), index(1), key("nope")}))}),
        {dependency(messages_job)});
    PORTEMON_CHECK(absent.find("fixture.messages") != std::string::npos &&
                   absent.find("nope") != std::string::npos);
    const auto beyond = failure_text(
        leafy_table({entry("x", leaf_literal(messages_job, {key("bankSize"), key("deeper")}))}),
        {dependency(messages_job)});
    PORTEMON_CHECK(beyond.find("deeper") != std::string::npos);
}

// The Lua-visible result shape: camelCase keys, one-based sequences, absent
// optionals and bank-only fields omitted, nothing projected for results Lua
// never reads.
void result_projection_tests() {
    producer::MessageEntriesResult messages;
    messages.entries.push_back(producer::MessageEntryResult{7, "hello", {1, 2}, false, {}});
    messages.entries.push_back(
        producer::MessageEntryResult{8, "world", {}, true, producer::LiteralValue{true}});
    auto bankless = producer::project_result(producer::OperationResult{messages});
    PORTEMON_CHECK(bankless);
    if (bankless) {
        // A path names one value inside the projection; a miss says which way.
        const auto key = [](const char* text) { return producer::LiteralKey{std::string(text)}; };
        const auto first_id = producer::walk_projection_path(
            bankless.value(), {key("entries"), producer::LiteralKey{std::int64_t{1}}, key("id")});
        PORTEMON_CHECK(first_id && first_id.value()->value == producer::LiteralValue{7.0}.value);
        PORTEMON_CHECK(producer::projection_is_ordered(bankless.value()));
        // A descriptor embedded out of order is found by the scan fallback.
        producer::LiteralValue::Table unordered;
        unordered.entries.push_back({key("b"), producer::LiteralValue{2.0}});
        unordered.entries.push_back({key("a"), producer::LiteralValue{1.0}});
        PORTEMON_CHECK(producer::find_projection_entry(unordered, key("a"), false) != nullptr);
        PORTEMON_CHECK(!producer::projection_is_ordered(
            producer::LiteralValue{std::make_shared<producer::LiteralValue::Table>(unordered)}));
        PORTEMON_CHECK(producer::find_projection_entry(unordered, key("z"), false) == nullptr);
        const auto whole = producer::walk_projection_path(bankless.value(), {});
        PORTEMON_CHECK(whole && whole.value() == &bankless.value());
        const auto absent = producer::walk_projection_path(bankless.value(), {key("nope")});
        PORTEMON_CHECK(!absent && absent.error().context == "path is absent from the result");
        const auto leaves = producer::walk_projection_path(
            bankless.value(),
            {key("entries"), producer::LiteralKey{std::int64_t{1}}, key("id"), key("deeper")});
        PORTEMON_CHECK(!leaves && leaves.error().context == "path leaves the result");
        const auto* entries = literal_field(bankless.value(), "entries");
        PORTEMON_CHECK(entries != nullptr);
        PORTEMON_CHECK(literal_field(bankless.value(), "bankSha1") == nullptr);
        PORTEMON_CHECK(literal_field(bankless.value(), "bankSize") == nullptr);
        const auto* table = entries == nullptr
                                ? nullptr
                                : std::get_if<producer::LiteralValue::TableOwner>(&entries->value);
        PORTEMON_CHECK(table != nullptr && *table != nullptr && (*table)->entries.size() == 2);
        if (table != nullptr && *table != nullptr && (*table)->entries.size() == 2) {
            PORTEMON_CHECK((*table)->entries[0].key == producer::LiteralKey{std::int64_t{1}});
            PORTEMON_CHECK((*table)->entries[1].key == producer::LiteralKey{std::int64_t{2}});
            const auto& first = (*table)->entries[0].value;
            const auto& second = (*table)->entries[1].value;
            PORTEMON_CHECK(literal_field(first, "id") != nullptr &&
                           literal_field(first, "id")->value == producer::LiteralValue{7.0}.value);
            PORTEMON_CHECK(literal_field(first, "tokenRecords") == nullptr);
            PORTEMON_CHECK(literal_field(second, "tokenRecords") != nullptr);
            const auto* tokens = literal_field(first, "tokens");
            const auto* token_table =
                tokens == nullptr ? nullptr
                                  : std::get_if<producer::LiteralValue::TableOwner>(&tokens->value);
            PORTEMON_CHECK(token_table != nullptr && *token_table != nullptr &&
                           (*token_table)->entries.size() == 2 &&
                           (*token_table)->entries[0].key == producer::LiteralKey{std::int64_t{1}});
        }
    }
    messages.bank_sha1 = "feedface";
    messages.bank_size = 12;
    messages.bank_entry_count = 2;
    auto banked = producer::project_result(producer::OperationResult{messages});
    PORTEMON_CHECK(banked);
    if (banked) {
        const auto* sha1 = literal_field(banked.value(), "bankSha1");
        PORTEMON_CHECK(sha1 != nullptr && std::get_if<std::string>(&sha1->value) != nullptr &&
                       *std::get_if<std::string>(&sha1->value) == "feedface");
        PORTEMON_CHECK(literal_field(banked.value(), "bankEntryCount") != nullptr);
    }

    auto nothing = producer::project_result(producer::OperationResult{});
    PORTEMON_CHECK(nothing && std::holds_alternative<std::monostate>(nothing.value().value));

    // The script summary carries each member's audio closure under its decimal id,
    // and the icon fingerprint only the appearance hash it was asked for.
    producer::ScriptSummaryResult summary{
        "generation", "marker", {7U, 12U}, {{7U, {"SEQ_A", "SEQ_B"}}, {12U, {}}}};
    auto summary_projection = producer::project_result(producer::OperationResult{summary});
    PORTEMON_CHECK(summary_projection);
    if (summary_projection) {
        const auto key = [](const char* text) { return producer::LiteralKey{std::string(text)}; };
        const auto second = producer::walk_projection_path(
            summary_projection.value(),
            {key("memberAudioSequences"), key("7"), producer::LiteralKey{std::int64_t{2}}});
        PORTEMON_CHECK(second && std::get<std::string>(second.value()->value) == "SEQ_B");
        const auto empty = producer::walk_projection_path(summary_projection.value(),
                                                          {key("memberAudioSequences"), key("12")});
        PORTEMON_CHECK(empty && std::holds_alternative<producer::LiteralValue::TableOwner>(
                                    empty.value()->value));
        PORTEMON_CHECK(!producer::walk_projection_path(summary_projection.value(),
                                                       {key("memberAudioSequences"), key("8")}));
    }
    auto icon_projection = producer::project_result(
        producer::OperationResult{producer::MonIconVisualResult{4U, 1U, "64ce4a3e:21"}});
    PORTEMON_CHECK(icon_projection &&
                   literal_field(icon_projection.value(), "appearanceHash") != nullptr);
    auto plain_icon = producer::project_result(
        producer::OperationResult{producer::MonIconVisualResult{4U, 1U, ""}});
    PORTEMON_CHECK(plain_icon && literal_field(plain_icon.value(), "appearanceHash") == nullptr);

    // A non-finite number never reaches Lua or an encoded bundle.
    producer::MessageEntriesResult unencodable;
    unencodable.entries.push_back(producer::MessageEntryResult{
        1, "x", {}, true, producer::LiteralValue{std::numeric_limits<double>::quiet_NaN()}});
    PORTEMON_CHECK(!producer::project_result(producer::OperationResult{unencodable}));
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
    bundle_profile_tests(bundle_operation);
    bundle_finalize_tests(bundle_operation);
    bundle_leaf_tests(bundle_operation);
    result_projection_tests();
    bundle_asset_ref_tests();
}

} // namespace

void producer_operation_bundle_tests() { bundle_operation_tests(); }

} // namespace portemon::runtime::tests
