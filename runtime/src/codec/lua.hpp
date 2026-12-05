// Deterministic Lua source generation from typed literal values.
#pragma once

#include "runtime/src/codec/value.hpp"

#include <string>

namespace portemon::runtime::codec {
[[nodiscard]] Result<std::string> encode_lua_data(const producer::LiteralValue& value);
} // namespace portemon::runtime::codec
