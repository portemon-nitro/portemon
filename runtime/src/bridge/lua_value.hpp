// Protected conversion of Lua arguments into an owned admission tree.
#pragma once

#include "runtime/src/producer/input_value.hpp"

struct lua_State;

namespace portemon::runtime::bridge {

class LuaReader final {
  public:
    [[nodiscard]] static Result<producer::InputValue> read(lua_State* state, int index);
};

} // namespace portemon::runtime::bridge
