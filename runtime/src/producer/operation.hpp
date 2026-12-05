// Closed immutable operation configurations and results.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <cstdint>
#include <string>
#include <variant>

namespace portemon::runtime::producer {

struct FileOutput final {
    std::string path;
};

struct EmitBytes final {
    storage::ImmutableBuffer bytes;
    FileOutput output;
};

struct EmitLuaData final {
    LiteralValue value;
    FileOutput output;
};

using Operation = std::variant<EmitBytes, EmitLuaData>;
using OperationSelector = std::monostate;
using OperationResult = std::variant<std::monostate>;

[[nodiscard]] Result<Operation> decode_operation(const std::string& name,
                                                 const class InputValue& sources,
                                                 const class InputValue& parameters,
                                                 const class InputValue& outputs);
[[nodiscard]] Result<OperationSelector> validate_selector(const Operation& operation,
                                                          const class InputValue& selector);
[[nodiscard]] Result<std::monostate> validate_operation_result(const Operation& operation,
                                                               const OperationResult& result);

} // namespace portemon::runtime::producer
