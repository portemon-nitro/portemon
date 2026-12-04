// One protected Lua entry point for native contexts.
#pragma once

#include "runtime/src/error.hpp"

#include <exception>

struct lua_State;

namespace portemon::runtime::bridge {

using ProtectedLuaEntry = int (*)(lua_State*, void*);

struct ProtectedCall final {
    ProtectedLuaEntry entry;
    void* context;
    std::exception_ptr exception;
};

void push_protected_trampoline(lua_State* state);
[[nodiscard]] Result<std::monostate> invoke_protected(lua_State* state, int original_top,
                                                      int argument_count, ProtectedCall& call);

} // namespace portemon::runtime::bridge
