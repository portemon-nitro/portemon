// Protected Lua entry with exception translation outside VM unwinding.
#include "runtime/src/bridge/lua_call.hpp"

extern "C" {
#include "lua.h"
}

#include <cstdio>
#include <cstdlib>
#include <exception>
#include <string>
#include <utility>

namespace portemon::runtime::bridge {
namespace {

int trampoline(lua_State* state) {
    auto* call = static_cast<ProtectedCall*>(lua_touserdata(state, 1));
    try {
        return call->entry(state, call->context);
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception&) {
        // Record only: pushing a Lua string here would allocate
        // (and could raise) while the exception is still live.
        // invoke_protected translates the stored exception after
        // lua_pcall has returned, outside any handler scope.
        call->exception = std::current_exception();
        return 0;
    } catch (...) {
        // Lua-originated errors unwind with LuaJIT's own exception
        // class, which no C++ catch type matches: rethrow untouched
        // so lua_pcall recovers the error object verbatim for
        // invoke_protected to report.
        throw;
    }
}

} // namespace

[[noreturn]] void fatal_allocation_failure() {
    // Fixed buffer only: formatting or allocating here could fail again.
    static constexpr char message[] = "portemon runtime: allocation failed\n";
    std::fwrite(message, 1, sizeof(message) - 1, stderr);
    std::fflush(stderr);
    std::abort();
}

void push_protected_trampoline(lua_State* state) { lua_pushcfunction(state, trampoline); }

Result<std::monostate> invoke_protected(lua_State* state, int original_top, int argument_count,
                                        ProtectedCall& call) {
    const int status = lua_pcall(state, argument_count, 0, 0);
    if (status == 0 && !call.exception) {
        lua_settop(state, original_top);
        return Result<std::monostate>::success();
    }
    Error failure{ErrorCode::invalid_input, "protected Lua call failed"};
    if (call.exception) {
        try {
            std::rethrow_exception(call.exception);
        } catch (const std::exception& error) {
            failure = Error{ErrorCode::invalid_input, error.what()};
        } catch (...) {
            failure = Error{ErrorCode::invalid_input, "native runtime call failed"};
        }
    } else if (lua_type(state, -1) == LUA_TSTRING) {
        std::size_t length = 0;
        const char* message = lua_tolstring(state, -1, &length);
        failure.context.assign(message, length);
    }
    lua_settop(state, original_top);
    return Result<std::monostate>::failure(std::move(failure));
}

} // namespace portemon::runtime::bridge
