#include "runtime/src/bridge/lua_module.hpp"

#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/runtime_data.hpp"

#include "common/runtime.h"

#include <mutex>
#include <thread>

#if !defined(PORTEMON_RUNTIME_INPUT_DIGEST) || !defined(PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST) ||  \
    !defined(PORTEMON_RUNTIME_TARGET)
#error "runtime identity definitions are required"
#endif

namespace {

std::mutex invocation_mutex;
std::thread::id invocation_thread;
bool invocation_thread_captured = false;

int runtime_info(lua_State* state) {
    lua_createtable(state, 0, 5);
    lua_pushinteger(state, 1);
    lua_setfield(state, -2, "protocol");
    lua_pushstring(state, PORTEMON_RUNTIME_INPUT_DIGEST);
    lua_setfield(state, -2, "inputDigest");
    lua_pushstring(state, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST);
    lua_setfield(state, -2, "assetContractSourceDigest");
    lua_pushliteral(state, "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a");
    lua_setfield(state, -2, "loveCommit");
    lua_pushstring(state, PORTEMON_RUNTIME_TARGET);
    lua_setfield(state, -2, "target");
    return 1;
}

const luaL_Reg runtime_functions[] = {
    {"info", runtime_info},
    {nullptr, nullptr},
};

} // namespace

extern "C" void portemon_capture_invocation_thread() {
    try {
        const std::lock_guard<std::mutex> guard(invocation_mutex);
        if (!invocation_thread_captured) {
            invocation_thread = std::this_thread::get_id();
            invocation_thread_captured = true;
        }
    } catch (...) {
        // A failed capture leaves the host unavailable; no C++ exception crosses LÖVE's C API.
    }
}

extern "C" int portemon_is_invocation_thread() {
    try {
        const std::lock_guard<std::mutex> guard(invocation_mutex);
        return invocation_thread_captured && invocation_thread == std::this_thread::get_id();
    } catch (...) {
        return 0;
    }
}

extern "C" int luaopen_portemon_runtime(lua_State* state) {
    portemon::runtime::bridge::register_runtime_data(state);
    lua_newtable(state);
    luaL_register(state, nullptr, runtime_functions);
    portemon::runtime::bridge::register_producer_binding(state, -1);
    return 1;
}
