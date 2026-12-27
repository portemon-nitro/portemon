// Engine-free projection of committed operation results into the literal
// tree that Lua lookups and finalize leaf references observe.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

namespace portemon::runtime::producer {

// Projects one result into its Lua-visible shape: record fields keyed by
// their Lua names, sequences numbered from one, absent optional values
// omitted. Alternatives that carry no projection yield nil. Fails when the
// projection would hold a non-finite number.
[[nodiscard]] Result<LiteralValue> project_result(const OperationResult& result);

} // namespace portemon::runtime::producer
