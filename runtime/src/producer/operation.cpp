// Closed operation decoding, validation and generic emission.
#include "runtime/src/producer/job.hpp"

#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/input_value.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

const InputValue* field(const InputValue::Table& table, std::string_view name) {
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

bool exact_fields(const InputValue& value, std::initializer_list<std::string_view> names) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    if (table.keys.size() != names.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(names.begin(), names.end(), *key) == names.end()) {
            return false;
        }
    }
    return true;
}

bool empty_record(const InputValue& value) {
    return value.is_table() && value.as_table().keys.empty();
}

Result<FileOutput> decode_output(const InputValue& outputs) {
    if (!exact_fields(outputs, {"file"})) {
        return Result<FileOutput>::failure(invalid("output must define exactly one file"));
    }
    const InputValue* file_value = field(outputs.as_table(), "file");
    if (file_value == nullptr || !exact_fields(*file_value, {"kind", "path"})) {
        return Result<FileOutput>::failure(invalid("file output must have kind and path"));
    }
    const auto& file_table = file_value->as_table();
    const InputValue* kind = field(file_table, "kind");
    const InputValue* path = field(file_table, "path");
    if (kind == nullptr || path == nullptr || !kind->is_string() || !path->is_string() ||
        kind->as_string() != "file") {
        return Result<FileOutput>::failure(invalid("file output binding is invalid"));
    }
    const std::string& logical_path = path->as_string();
    const bool root = logical_path.starts_with("data/generated/") ||
                      logical_path.starts_with("assets/generated/");
    if (!root || logical_path.back() == '/' || logical_path.find('\\') != std::string::npos) {
        return Result<FileOutput>::failure(invalid("file output path is not confined"));
    }
    std::size_t start = 0;
    while (start < logical_path.size()) {
        const std::size_t end = logical_path.find('/', start);
        const std::string_view part(logical_path.data() + start,
                                    (end == std::string::npos ? logical_path.size() : end) - start);
        if (part.empty() || part == "." || part == "..") {
            return Result<FileOutput>::failure(invalid("file output path is not confined"));
        }
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    return Result<FileOutput>::success(FileOutput{logical_path});
}

Result<storage::ImmutableBuffer> make_buffer(std::string_view text,
                                             std::shared_ptr<storage::ByteAccounting> accounting) {
    auto created = storage::BufferBuilder::create(text.size(), std::move(accounting),
                                                  storage::ByteCategory::active_logical);
    if (!created)
        return Result<storage::ImmutableBuffer>::failure(created.error());
    auto builder = std::move(created).value();
    auto appended = builder.append(std::as_bytes(std::span(text)));
    if (!appended)
        return Result<storage::ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

} // namespace

Result<Operation> decode_operation(const std::string& name, const InputValue& sources,
                                   const InputValue& parameters, const InputValue& outputs) {
    auto output = decode_output(outputs);
    if (!output)
        return Result<Operation>::failure(output.error());
    if (name == "emit.bytes") {
        if (!exact_fields(sources, {"bytes"}) || !empty_record(parameters)) {
            return Result<Operation>::failure(
                invalid("emit.bytes sources or parameters are invalid"));
        }
        const InputValue* bytes = field(sources.as_table(), "bytes");
        if (bytes == nullptr || !bytes->is_bytes() || !bytes->as_bytes()) {
            return Result<Operation>::failure(
                invalid("emit.bytes requires an immutable byte owner"));
        }
        return Result<Operation>::success(
            Operation{EmitBytes{bytes->as_bytes(), std::move(output).value()}});
    }
    if (name == "emit.lua_data") {
        if (!empty_record(sources) || !exact_fields(parameters, {"value"})) {
            return Result<Operation>::failure(
                invalid("emit.lua_data sources or parameters are invalid"));
        }
        const InputValue* value = field(parameters.as_table(), "value");
        if (value == nullptr)
            return Result<Operation>::failure(invalid("emit.lua_data value is missing"));
        auto literal = decode_literal(*value);
        if (!literal)
            return Result<Operation>::failure(literal.error());
        return Result<Operation>::success(
            Operation{EmitLuaData{std::move(literal).value(), std::move(output).value()}});
    }
    return Result<Operation>::failure(invalid("operation name is unknown"));
}

Result<OperationSelector> validate_selector(const Operation&, const InputValue& selector) {
    if (!empty_record(selector)) {
        return Result<OperationSelector>::failure(invalid("emission selector must be empty"));
    }
    return Result<OperationSelector>::success();
}

Result<std::monostate> validate_operation_result(const Operation&, const OperationResult& result) {
    if (!std::holds_alternative<std::monostate>(result)) {
        return Result<std::monostate>::failure(invalid("emission result must be null"));
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_operation(const Operation& operation, const JobRef& job,
                                           std::vector<JobRef> depends,
                                           std::shared_ptr<storage::ByteAccounting> accounting) {
    storage::ImmutableBuffer logical;
    std::string path;
    if (const auto* emit = std::get_if<EmitBytes>(&operation)) {
        if (!emit->bytes)
            return Result<PreparedArtifact>::failure(invalid("emit.bytes owner is empty"));
        logical = emit->bytes;
        path = emit->output.path;
    } else {
        const auto& lua_data = std::get<EmitLuaData>(operation);
        auto source = codec::encode_lua_data(lua_data.value);
        if (!source)
            return Result<PreparedArtifact>::failure(source.error());
        auto generated = make_buffer(source.value(), accounting);
        if (!generated)
            return Result<PreparedArtifact>::failure(generated.error());
        logical = std::move(generated).value();
        path = lua_data.output.path;
    }
    auto packed = storage::StoredBlob::pack(std::move(logical), std::move(accounting));
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back(PreparedOutput{std::move(path), std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        job, std::move(depends), std::move(outputs), OperationResult{std::monostate{}}});
}

} // namespace portemon::runtime::producer
