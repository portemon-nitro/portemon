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
    friend bool operator==(const LiteralKey&, const LiteralKey&) = default;
};

// Names one value inside the projected result of a dependency job. It exists
// only inside finalize records, where the bundle job substitutes the value
// before encoding; the empty path names the whole result.
struct LeafRef final {
    std::string family;
    std::string selector;
    std::vector<LiteralKey> path;
};

struct LiteralValue final {
    struct Table;
    using TableOwner = std::shared_ptr<const Table>;
    using LeafOwner = std::shared_ptr<const LeafRef>;
    using Value = std::variant<std::monostate, bool, double, std::string, TableOwner, LeafOwner>;
    Value value;
};

struct LiteralEntry final {
    LiteralKey key;
    LiteralValue value;
};

// Deep value equality for literal trees (variant equality over
// OperationResult requires every alternative to be comparable).
[[nodiscard]] bool operator==(const LiteralValue& left, const LiteralValue& right);
[[nodiscard]] bool operator==(const LiteralEntry& left, const LiteralEntry& right);

struct LiteralValue::Table final {
    std::vector<LiteralEntry> entries;
    // True when a leaf reference occurs anywhere below this table.
    bool has_leaves = false;
};

[[nodiscard]] Result<LiteralValue> decode_plain_literal(const InputValue& value);
} // namespace portemon::runtime::producer
