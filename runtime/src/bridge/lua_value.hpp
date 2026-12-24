// Protected conversion of Lua arguments into an owned admission tree.
#pragma once

#include "runtime/src/producer/input_value.hpp"

struct lua_State;

namespace portemon::runtime::bridge {

// True only for userdata carrying a LÖVE type metatable. Foreign
// userdata (our own tickets, newproxy, io files) must never reach
// love::luax_istype, which would reinterpret its memory as a Proxy.
[[nodiscard]] bool is_love_object(lua_State* state, int index);

class LuaReader final {
  public:
    [[nodiscard]] static Result<producer::InputValue> read(lua_State* state, int index);
};

} // namespace portemon::runtime::bridge
