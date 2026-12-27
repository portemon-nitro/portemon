// Lua push helpers shared by the producer bridge translation units.
#pragma once

#include <cstddef>
#include <string>

struct lua_State;

namespace portemon::runtime::bridge::lua_producer_detail {

void push_string_field(lua_State* state, int table, const char* name, const std::string& value);
int lua_array_length(std::size_t size);
int lua_array_index(std::size_t zero_based_index);
// Emits one SourceInspectionResult (lua_inspection.cpp); signature
// matches the protected-emit function pointer used for tickets.
int inspection_take_emit(lua_State* state, void* data);

} // namespace portemon::runtime::bridge::lua_producer_detail
