// Typed literal values admitted for generated Lua data and identity framing.
#pragma once

#include "runtime/src/error.hpp"

#include <cstdint>
#include <memory>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {
class InputValue;

struct LiteralKey final {
    std::variant<std::string, std::int64_t> value;
};

struct LiteralValue final {
    struct Table;
    using TableOwner = std::shared_ptr<const Table>;
    using Value = std::variant<std::monostate, bool, double, std::string, TableOwner>;
    Value value;
};

struct LiteralEntry final {
    LiteralKey key;
    LiteralValue value;
};

struct LiteralValue::Table final {
    std::vector<LiteralEntry> entries;
};

[[nodiscard]] Result<LiteralValue> decode_literal(const InputValue& value);
[[nodiscard]] Result<LiteralValue> decode_plain_literal(const InputValue& value);
} // namespace portemon::runtime::producer
