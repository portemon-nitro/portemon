#include "runtime/src/bridge/runtime_data.hpp"

#include "runtime/src/bridge/lua_call.hpp"

#include "common/runtime.h"
#include "modules/data/wrap_Data.h"

#include <cassert>
#include <cstddef>
#include <new>
#include <optional>
#include <string>
#include <utility>

namespace portemon::runtime::bridge {

namespace {

// Owns a fresh RuntimeData until LÖVE has retained it: if the push
// raises, release() disposes the clone instead of leaking it.
struct RuntimeDataHolder final {
    explicit RuntimeDataHolder(RuntimeData* value) noexcept : value(value) {}
    ~RuntimeDataHolder() {
        if (value != nullptr) {
            value->release();
        }
    }
    RuntimeDataHolder(const RuntimeDataHolder&) = delete;
    RuntimeDataHolder& operator=(const RuntimeDataHolder&) = delete;
    RuntimeDataHolder(RuntimeDataHolder&&) = delete;
    RuntimeDataHolder& operator=(RuntimeDataHolder&&) = delete;

    void push(lua_State* state) {
        love::luax_pushtype(state, value);
        value->release();
        value = nullptr;
    }

    RuntimeData* value;
};

int clone_runtime_data(lua_State* state) {
    RuntimeData* data = love::luax_checktype<RuntimeData>(state, 1);
    try {
        RuntimeDataHolder clone(data->clone());
        clone.push(state);
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    }
    return 1;
}

int materialize_runtime_data(lua_State* state) {
    RuntimeData* data = love::luax_checktype<RuntimeData>(state, 1);
    const auto& stored = data->stored_blob();
    if (!stored) {
        return luaL_error(state, "runtime data has no stored compression metadata");
    }
    const bool is_store = stored->method == 0;
    std::optional<storage::ImmutableBuffer> logical;
    std::string error_context;
    try {
        auto result = stored->materialize();
        if (result) {
            logical = std::move(result).value();
        } else {
            error_context = result.error().context;
        }
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    }
    if (!logical) {
        // Release the owning message before raising: luaL_error
        // unwinds this frame, and no owner may be alive across it.
        lua_pushlstring(state, error_context.data(), error_context.size());
        error_context.clear();
        error_context.shrink_to_fit();
        return lua_error(state);
    }
    if (is_store) {
        lua_pushvalue(state, 1);
        return 1;
    }
    try {
        RuntimeDataHolder created(
            new RuntimeData(*logical)); // NOLINT(cppcoreguidelines-owning-memory)
        created.push(state);
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    }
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
    {"materialize", materialize_runtime_data},
    {nullptr, nullptr},
};

} // namespace

// LÖVE's Data::type uses the same static parent registration contract.
// NOLINTNEXTLINE(cppcoreguidelines-interfaces-global-init)
love::Type RuntimeData::type("RuntimeData", &love::Data::type);

RuntimeData::RuntimeData(storage::ImmutableBuffer buffer) noexcept : buffer_(std::move(buffer)) {
    assert(buffer_ != nullptr);
}

RuntimeData::RuntimeData(storage::StoredBlob stored) noexcept
    : buffer_(stored.buffer), stored_(std::move(stored)) {
    assert(buffer_ != nullptr);
    assert(stored_.has_value() && stored_->buffer == buffer_);
}

RuntimeData* RuntimeData::clone() const {
    if (stored_) {
        return new RuntimeData(*stored_); // NOLINT(cppcoreguidelines-owning-memory)
    }
    return new RuntimeData(buffer_); // NOLINT(cppcoreguidelines-owning-memory) // LÖVE's
                                     // Data::clone transfers this raw owner to luax_pushtype.
}

void* RuntimeData::getData() const { return const_cast<std::byte*>(buffer_->bytes().data()); }

std::size_t RuntimeData::getSize() const { return buffer_->size(); }

const storage::ImmutableBuffer& RuntimeData::buffer() const noexcept { return buffer_; }

const std::optional<storage::StoredBlob>& RuntimeData::stored_blob() const noexcept {
    return stored_;
}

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
