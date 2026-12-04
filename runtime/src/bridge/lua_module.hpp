#pragma once

struct lua_State;

extern "C" int luaopen_portemon_runtime(lua_State* state);
extern "C" void portemon_capture_invocation_thread();
extern "C" int portemon_is_invocation_thread();
