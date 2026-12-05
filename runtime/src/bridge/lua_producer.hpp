#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/rom/source.hpp"

#include <cstdint>

struct lua_State;

namespace portemon::runtime::bridge {

void register_producer_binding(lua_State* state, int runtime_table_index);
void push_verified_source(lua_State* state, rom::SourceOwner source);
[[nodiscard]] Result<double> checked_lua_counter(std::uint64_t value);

} // namespace portemon::runtime::bridge
