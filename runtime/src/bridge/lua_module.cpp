#include "runtime/src/bridge/lua_module.hpp"

#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/runtime_data.hpp"
#include "runtime/src/runtime_identity.hpp"

#include "common/runtime.h"

#include <mutex>
#include <thread>

namespace {

std::mutex invocation_mutex;
std::thread::id invocation_thread;
bool invocation_thread_captured = false;

int runtime_info(lua_State* state) {
    lua_createtable(state, 0, 5);
    lua_pushinteger(state, 1);
    lua_setfield(state, -2, "protocol");
    lua_pushstring(state, portemon::runtime::input_digest());
    lua_setfield(state, -2, "inputDigest");
    lua_pushstring(state, portemon::runtime::asset_contract_source_digest());
    lua_setfield(state, -2, "assetContractSourceDigest");
    lua_pushstring(state, portemon::runtime::love_commit());
    lua_setfield(state, -2, "loveCommit");
    lua_pushstring(state, portemon::runtime::runtime_target());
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
        invocation_thread_captured = false;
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
