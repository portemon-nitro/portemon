// Typed operation decoding, profile identity and emission behavior.
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::tests {
namespace {

using producer::InputKey;
using producer::InputValue;

InputValue table(std::vector<InputKey> keys, std::vector<InputValue> values) {
    auto result = InputValue::table(std::move(keys), std::move(values));
    PORTEMON_CHECK(result);
    return std::move(result).value();
}

InputValue field(std::string key, InputValue value) {
    std::vector<InputValue> values;
    values.push_back(std::move(value));
    return table({InputKey{std::move(key)}}, std::move(values));
}

storage::ImmutableBuffer bytes(std::string_view source) {
    auto created = storage::BufferBuilder::create(source.size());
    PORTEMON_CHECK(created);
    if (!created)
        return {};
    auto builder = std::move(created).value();
    const auto appended = builder.append(std::as_bytes(std::span(source)));
    PORTEMON_CHECK(appended);
    if (!appended)
        return {};
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : storage::ImmutableBuffer{};
}

producer::LiteralValue literal_table(std::vector<producer::LiteralEntry> entries) {
    auto owner = std::make_shared<producer::LiteralValue::Table>();
    owner->entries = std::move(entries);
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(owner))};
}

producer::Profile profile_with(producer::Operation operation) {
    producer::Profile profile;
    profile.version_id = "synthetic-version";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, literal_table({})};
    profile.families.push_back(
        producer::Family{"fixture", std::move(operation), producer::JobSize::normal});
    return profile;
}

producer::EmitBytes byte_operation(storage::ImmutableBuffer source,
                                   std::string path = "data/generated/fixture.bin") {
    return producer::EmitBytes{std::move(source), producer::FileOutput{std::move(path)}};
}

class TestHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<producer::IoToken> submit(producer::IoRequest) override {
        return Result<producer::IoToken>::failure(
            Error{ErrorCode::terminal, "unexpected operation-test host request"});
    }
    std::vector<producer::IoCompletion> drain(std::size_t) override { return {}; }
    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }
};

void profile_identity_tests() {
    auto original_bytes = bytes("payload");
    auto original = profile_with(byte_operation(original_bytes));
    auto first = producer::validate_profile(original);
    PORTEMON_CHECK(first);
    if (!first)
        return;

    auto relocated = profile_with(byte_operation(bytes("payload")));
    auto same = producer::validate_profile(relocated);
    PORTEMON_CHECK(same);
    if (same) {
        PORTEMON_CHECK(same.value().producer_id == first.value().producer_id);
        PORTEMON_CHECK(same.value().generation_id == first.value().generation_id);
    }

    auto changed_input = profile_with(byte_operation(bytes("payload!")));
    auto changed_input_identity = producer::validate_profile(changed_input);
    PORTEMON_CHECK(changed_input_identity);
    if (changed_input_identity) {
        PORTEMON_CHECK(changed_input_identity.value().producer_id != first.value().producer_id);
        PORTEMON_CHECK(changed_input_identity.value().generation_id != first.value().generation_id);
    }

    auto changed_destination =
        profile_with(byte_operation(bytes("payload"), "data/generated/relocated.bin"));
    auto changed_destination_identity = producer::validate_profile(changed_destination);
    PORTEMON_CHECK(changed_destination_identity);
    if (changed_destination_identity) {
        PORTEMON_CHECK(changed_destination_identity.value().producer_id !=
                       first.value().producer_id);
    }

    auto changed_definition = original;
    auto definitions = std::make_shared<producer::LiteralValue::Table>();
    definitions->entries.push_back(
        producer::LiteralEntry{producer::LiteralKey{std::string("schema")},
                               producer::LiteralValue{std::string("changed")}});
    changed_definition.asset_contract.definitions =
        producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(definitions))};
    auto changed_definition_identity = producer::validate_profile(changed_definition);
    PORTEMON_CHECK(changed_definition_identity);
    if (changed_definition_identity) {
        PORTEMON_CHECK(changed_definition_identity.value().producer_id !=
                       first.value().producer_id);
    }

    auto invalid_path = profile_with(byte_operation(bytes("payload"), "data/generated/../bad"));
    const auto invalid_path_result = producer::validate_profile(invalid_path);
    PORTEMON_CHECK(!invalid_path_result);
    if (!invalid_path_result) {
        PORTEMON_CHECK(invalid_path_result.error().code == ErrorCode::invalid_input);
    }

    auto invalid_identity = original;
    invalid_identity.rom_sha1[0] = 'A';
    PORTEMON_CHECK(!producer::validate_profile(invalid_identity));

    auto mismatched_contract = original;
    mismatched_contract.asset_contract.source_digest[0] =
        mismatched_contract.asset_contract.source_digest[0] == '0' ? '1' : '0';
    PORTEMON_CHECK(!producer::validate_profile(mismatched_contract));

    auto duplicate = original;
    duplicate.families.push_back(duplicate.families.front());
    PORTEMON_CHECK(!producer::validate_profile(duplicate));

    auto null_bytes = profile_with(byte_operation({}));
    PORTEMON_CHECK(!producer::validate_profile(null_bytes));

    producer::Producer producer(std::make_shared<TestHostIo>());
    auto active = producer.select(profile_with(byte_operation(bytes("active"))), std::nullopt,
                                  producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(active);
    if (active) {
        auto rejected = producer.select(invalid_path, std::nullopt, producer::Mode::interactive,
                                        producer::Restore{});
        PORTEMON_CHECK(!rejected);
        PORTEMON_CHECK(!active.value()->status().retired);
    }
    PORTEMON_CHECK(producer.shutdown());
}

void operation_decode_tests() {
    auto decoded_bytes = InputValue::bytes(bytes("decoded"));
    PORTEMON_CHECK(decoded_bytes);
    std::vector<InputValue> source_values;
    if (decoded_bytes)
        source_values.push_back(std::move(decoded_bytes).value());
    auto byte_source = table({std::string("bytes")}, std::move(source_values));
    std::vector<InputValue> file_values;
    file_values.push_back(InputValue::string("file"));
    file_values.push_back(InputValue::string("data/generated/decoded.bin"));
    auto file = table({std::string("kind"), std::string("path")}, std::move(file_values));
    std::vector<InputValue> output_values;
    output_values.push_back(std::move(file));
    auto output = table({std::string("file")}, std::move(output_values));
    auto parameters = table({}, {});
    auto decoded = producer::decode_operation("emit.bytes", byte_source, parameters, output);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(std::holds_alternative<producer::EmitBytes>(decoded.value()));
        if (const auto* emit = std::get_if<producer::EmitBytes>(&decoded.value())) {
            PORTEMON_CHECK(emit->bytes->bytes().size() == 7);
            PORTEMON_CHECK(emit->output.path == "data/generated/decoded.bin");
        }
    }

    auto invalid_name = producer::decode_operation("unknown", byte_source, parameters, output);
    PORTEMON_CHECK(!invalid_name);

    auto extra_bytes = InputValue::bytes(bytes("x"));
    PORTEMON_CHECK(extra_bytes);
    std::vector<InputValue> extra_values;
    if (extra_bytes)
        extra_values.push_back(std::move(extra_bytes).value());
    extra_values.push_back(InputValue::boolean(true));
    auto unknown_source_key =
        table({std::string("bytes"), std::string("extra")}, std::move(extra_values));
    auto extra = producer::decode_operation("emit.bytes", unknown_source_key, parameters, output);
    PORTEMON_CHECK(!extra);

    std::vector<InputValue> key_fields;
    key_fields.push_back(InputValue::string("string"));
    key_fields.push_back(InputValue::string("quote\"\n"));
    auto key_descriptor = table({std::string("kind"), std::string("value")}, std::move(key_fields));
    std::vector<InputValue> value_fields;
    value_fields.push_back(InputValue::string("string"));
    value_fields.push_back(InputValue::string(std::string("line\n\0\xff", 7)));
    auto value_descriptor =
        table({std::string("kind"), std::string("value")}, std::move(value_fields));
    std::vector<InputValue> entry_fields;
    entry_fields.push_back(std::move(key_descriptor));
    entry_fields.push_back(std::move(value_descriptor));
    auto literal_entry = table({std::string("key"), std::string("value")}, std::move(entry_fields));
    std::vector<InputValue> entry_values;
    entry_values.push_back(std::move(literal_entry));
    auto entries = table({std::int64_t{1}}, std::move(entry_values));
    std::vector<InputValue> literal_fields;
    literal_fields.push_back(InputValue::string("table"));
    literal_fields.push_back(std::move(entries));
    auto literal = table({std::string("kind"), std::string("entries")}, std::move(literal_fields));
    auto lua_parameters = field("value", std::move(literal));
    std::vector<InputValue> lua_output_fields;
    lua_output_fields.push_back(InputValue::string("file"));
    lua_output_fields.push_back(InputValue::string("data/generated/decoded.lua"));
    auto lua_file = table({std::string("kind"), std::string("path")}, std::move(lua_output_fields));
    std::vector<InputValue> lua_outputs_fields;
    lua_outputs_fields.push_back(std::move(lua_file));
    auto lua_outputs = table({std::string("file")}, std::move(lua_outputs_fields));
    auto lua_sources = table({}, {});
    auto decoded_lua =
        producer::decode_operation("emit.lua_data", lua_sources, lua_parameters, lua_outputs);
    PORTEMON_CHECK(decoded_lua);
    if (decoded_lua) {
        const auto* emit = std::get_if<producer::EmitLuaData>(&decoded_lua.value());
        PORTEMON_CHECK(emit != nullptr);
        if (emit != nullptr) {
            PORTEMON_CHECK(emit->output.path == "data/generated/decoded.lua");
            const auto* owner = std::get_if<producer::LiteralValue::TableOwner>(&emit->value.value);
            PORTEMON_CHECK(owner != nullptr && *owner != nullptr);
            if (owner != nullptr && *owner != nullptr) {
                PORTEMON_CHECK((*owner)->entries.size() == 1);
                if ((*owner)->entries.size() == 1) {
                    PORTEMON_CHECK(std::get<std::string>((*owner)->entries[0].key.value) ==
                                   "quote\"\n");
                    PORTEMON_CHECK(std::get<std::string>((*owner)->entries[0].value.value) ==
                                   std::string("line\n\0\xff", 7));
                }
            }
        }
    }
}

void operation_behavior_tests() {
    const auto input = bytes("native bytes");
    producer::Operation bytes_op = byte_operation(input);
    auto selected = producer::validate_selector(bytes_op, table({}, {}));
    PORTEMON_CHECK(selected);
    std::vector<InputValue> unexpected_values;
    unexpected_values.push_back(InputValue::boolean(true));
    auto selected_with_key = producer::validate_selector(
        bytes_op, table({std::string("unexpected")}, std::move(unexpected_values)));
    PORTEMON_CHECK(!selected_with_key);

    auto accepted_result =
        producer::validate_operation_result(bytes_op, producer::OperationResult{std::monostate{}});
    PORTEMON_CHECK(accepted_result);

    auto bytes_artifact = producer::execute_operation(bytes_op, producer::JobRef{"fixture", ""},
                                                      {producer::JobRef{"dependency", "key"}});
    PORTEMON_CHECK(bytes_artifact);
    if (bytes_artifact) {
        const auto& artifact = bytes_artifact.value();
        const producer::JobRef expected_job{"fixture", ""};
        const std::vector<producer::JobRef> expected_dependencies{
            producer::JobRef{"dependency", "key"}};
        PORTEMON_CHECK(artifact.job == expected_job);
        PORTEMON_CHECK(artifact.depends == expected_dependencies);
        PORTEMON_CHECK(artifact.outputs.size() == 1);
        if (artifact.outputs.size() == 1) {
            PORTEMON_CHECK(artifact.outputs[0].path == "data/generated/fixture.bin");
            PORTEMON_CHECK(artifact.outputs[0].blob.logical_size == input->size());
            auto materialized = artifact.outputs[0].blob.materialize();
            PORTEMON_CHECK(materialized);
            if (materialized) {
                PORTEMON_CHECK(materialized.value()->bytes().size() == input->bytes().size());
                PORTEMON_CHECK(std::equal(materialized.value()->bytes().begin(),
                                          materialized.value()->bytes().end(),
                                          input->bytes().begin()));
                PORTEMON_CHECK(materialized.value() == input);
            }
        }
        PORTEMON_CHECK(std::holds_alternative<std::monostate>(artifact.result));
    }

    auto lua_value = literal_table({
        producer::LiteralEntry{producer::LiteralKey{std::string("a\"\\\n\0", 5)},
                               producer::LiteralValue{std::string("line\n\0\xff", 7)}},
        producer::LiteralEntry{producer::LiteralKey{std::int64_t{2}}, producer::LiteralValue{true}},
        producer::LiteralEntry{
            producer::LiteralKey{std::string("nested")},
            literal_table({producer::LiteralEntry{producer::LiteralKey{std::int64_t{1}},
                                                  producer::LiteralValue{3.5}}})},
    });
    producer::Operation lua_op =
        producer::EmitLuaData{lua_value, producer::FileOutput{"data/generated/fixture.lua"}};
    auto lua_artifact =
        producer::execute_operation(lua_op, producer::JobRef{"fixture.lua", ""}, {});
    PORTEMON_CHECK(lua_artifact);
    if (lua_artifact) {
        PORTEMON_CHECK(lua_artifact.value().outputs.size() == 1);
        if (lua_artifact.value().outputs.size() == 1) {
            PORTEMON_CHECK(lua_artifact.value().outputs[0].path == "data/generated/fixture.lua");
            auto source = lua_artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(source);
            if (source) {
                const auto emitted = source.value()->bytes();
                PORTEMON_CHECK(!emitted.empty());
                PORTEMON_CHECK(emitted.back() == std::byte{static_cast<unsigned char>('\n')});
            }
        }
    }
}

} // namespace

void producer_operation_tests() {
    profile_identity_tests();
    operation_decode_tests();
    operation_behavior_tests();
}

} // namespace portemon::runtime::tests
