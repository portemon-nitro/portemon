// Protected conversion of Lua arguments into an owned admission tree.
#pragma once

#include "runtime/src/producer/input_value.hpp"

#include <cstddef>
#include <memory>
#include <optional>

struct lua_State;

namespace portemon::runtime::bridge {

// True only for userdata carrying a LÖVE type metatable. Foreign
// userdata (our own tickets, newproxy, io files) must never reach
// love::luax_istype, which would reinterpret its memory as a Proxy.
[[nodiscard]] bool is_love_object(lua_State* state, int index);

// Userdata behind session leaf references and prebuilt literals: one
// literal tree plus the session handle that created it.
struct LiteralHandle final {
    std::shared_ptr<const void> owner;
    producer::LiteralValue value;
};
inline constexpr const char* literal_handle_metatable = "portemon.runtime.Literal";

class LuaReader final {
  public:
    [[nodiscard]] static Result<producer::InputValue> read(lua_State* state, int index);

    // Reads a request plan. The value of every finalize record
    // (jobs[*].finalize.records[*].value) is read straight into a literal
    // tree, where leaf references and prebuilt literals are accepted.
    // Handles created by another session than `owner` are rejected.
    [[nodiscard]] static Result<producer::InputValue> read_request(lua_State* state, int index,
                                                                   const void* owner);

    // Reads a literal tree; leaf references and prebuilt literals count as
    // one node each. Yields nullopt, not an error, once the tree exceeds
    // `max_nodes` nodes.
    [[nodiscard]] static Result<std::optional<producer::LiteralValue>>
    read_literal(lua_State* state, int index, const void* owner, std::size_t max_nodes);
};

} // namespace portemon::runtime::bridge
