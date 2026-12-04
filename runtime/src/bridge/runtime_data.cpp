#include "runtime/src/bridge/runtime_data.hpp"

#include "common/runtime.h"
#include "modules/data/wrap_Data.h"

#include <cassert>
#include <cstddef>
#include <utility>

namespace portemon::runtime::bridge {

namespace {

int clone_runtime_data(lua_State* state) {
    RuntimeData* data = love::luax_checktype<RuntimeData>(state, 1);
    RuntimeData* clone = data->clone();
    love::luax_pushtype(state, clone);
    clone->release();
    return 1;
}

int equal_runtime_data(lua_State* state) {
    RuntimeData* first = love::luax_checktype<RuntimeData>(state, 1);
    RuntimeData* second = love::luax_checktype<RuntimeData>(state, 2);
    lua_pushboolean(state, first->buffer() == second->buffer());
    return 1;
}

const luaL_Reg runtime_data_functions[] = {
    {"clone", clone_runtime_data},
    {nullptr, nullptr},
};

} // namespace

// LÖVE's Data::type uses the same static parent registration contract.
// NOLINTNEXTLINE(cppcoreguidelines-interfaces-global-init)
love::Type RuntimeData::type("RuntimeData", &love::Data::type);

RuntimeData::RuntimeData(storage::ImmutableBuffer buffer) noexcept : buffer_(std::move(buffer)) {
    assert(buffer_ != nullptr);
}

RuntimeData* RuntimeData::clone() const {
    return new RuntimeData(buffer_); // NOLINT(cppcoreguidelines-owning-memory) // LÖVE's
                                     // Data::clone transfers this raw owner to luax_pushtype.
}

void* RuntimeData::getData() const { return const_cast<std::byte*>(buffer_->bytes().data()); }

std::size_t RuntimeData::getSize() const { return buffer_->size(); }

const storage::ImmutableBuffer& RuntimeData::buffer() const noexcept { return buffer_; }

void register_runtime_data(lua_State* state) {
    love::luax_register_type(state, &RuntimeData::type, love::data::w_Data_functions,
                             runtime_data_functions, nullptr);
    love::luax_gettypemetatable(state, RuntimeData::type);
    lua_pushcfunction(state, equal_runtime_data);
    lua_setfield(state, -2, "__eq");
    lua_pop(state, 1);
    love::data::luax_rundatawrapper(state, RuntimeData::type);
}

} // namespace portemon::runtime::bridge
