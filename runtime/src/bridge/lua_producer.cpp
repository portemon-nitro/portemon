// LÖVE userdata ownership for native producer invocations.
#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/lua_producer_detail.hpp"
#include "runtime/src/bridge/runtime_data.hpp"

#include "runtime/src/bridge/host_io.hpp"
#include "runtime/src/bridge/lua_call.hpp"
#include "runtime/src/bridge/lua_value.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/leaf_resolve.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/request_decode.hpp"
#include "runtime/src/producer/result_projection.hpp"

#include "common/Module.h"
#include "common/runtime.h"
#include "modules/filesystem/Filesystem.h"
#include "modules/filesystem/wrap_File.h"
#include "modules/image/Image.h"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <memory>
#include <new>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

namespace portemon::runtime::bridge {
using namespace lua_producer_detail;

namespace lua_producer_detail {
int lua_array_length(std::size_t size) {
    assert(size <= static_cast<std::size_t>(std::numeric_limits<int>::max()));
    return static_cast<int>(size);
}

int lua_array_index(std::size_t zero_based_index) {
    assert(zero_based_index < static_cast<std::size_t>(std::numeric_limits<int>::max()));
    return static_cast<int>(zero_based_index + 1);
}

} // namespace lua_producer_detail

Result<double> checked_lua_counter(std::uint64_t value) {
    constexpr auto exact_limit = (std::uint64_t{1} << std::numeric_limits<double>::digits) - 1;
    if (value > exact_limit)
        return Result<double>::failure(
            Error{ErrorCode::overflow, "Lua number cannot exactly represent this counter"});
    return Result<double>::success(static_cast<double>(value));
}

namespace {

struct SourceArgument final {
    producer::InputValue value;
    love::filesystem::File* dropped_file;
};

int absolute_lua_index(lua_State* state, int index) {
    return index > 0 || index <= LUA_REGISTRYINDEX ? index : lua_gettop(state) + index + 1;
}

void raw_get_field(lua_State* state, int index, const char* name) {
    lua_pushstring(state, name);
    lua_rawget(state, index);
}

void push_locator_without_file(lua_State* state, int index) {
    const int locator = absolute_lua_index(state, index);
    lua_newtable(state);
    const int copy = lua_gettop(state);
    lua_pushnil(state);
    while (lua_next(state, locator) != 0) {
        const bool file_key = lua_type(state, -2) == LUA_TSTRING &&
                              std::string_view(lua_tostring(state, -2)) == "file";
        lua_pushvalue(state, -2);
        if (file_key)
            lua_pushliteral(state, "<checked dropped File>");
        else
            lua_pushvalue(state, -2);
        lua_rawset(state, copy);
        lua_pop(state, 1);
    }
}

Result<SourceArgument> read_source_argument(lua_State* state, int index) {
    const int source = absolute_lua_index(state, index);
    if (!lua_istable(state, source)) {
        auto value = LuaReader::read(state, index);
        if (!value)
            return Result<SourceArgument>::failure(value.error());
        return Result<SourceArgument>::success(SourceArgument{std::move(value).value(), nullptr});
    }

    raw_get_field(state, source, "kind");
    const bool located = lua_type(state, -1) == LUA_TSTRING &&
                         std::string_view(lua_tostring(state, -1)) == "located";
    lua_pop(state, 1);
    if (!located) {
        auto value = LuaReader::read(state, index);
        if (!value)
            return Result<SourceArgument>::failure(value.error());
        return Result<SourceArgument>::success(SourceArgument{std::move(value).value(), nullptr});
    }
    raw_get_field(state, source, "locator");
    if (!lua_istable(state, -1)) {
        lua_pop(state, 1);
        auto value = LuaReader::read(state, index);
        if (!value)
            return Result<SourceArgument>::failure(value.error());
        return Result<SourceArgument>::success(SourceArgument{std::move(value).value(), nullptr});
    }
    const int locator = lua_gettop(state);
    raw_get_field(state, locator, "kind");
    const bool dropped = lua_type(state, -1) == LUA_TSTRING &&
                         std::string_view(lua_tostring(state, -1)) == "dropped_file";
    lua_pop(state, 1);
    if (!dropped) {
        lua_pop(state, 1);
        auto value = LuaReader::read(state, index);
        if (!value)
            return Result<SourceArgument>::failure(value.error());
        return Result<SourceArgument>::success(SourceArgument{std::move(value).value(), nullptr});
    }
    if (lua_getmetatable(state, source) != 0) {
        lua_pop(state, 2);
        return Result<SourceArgument>::failure(
            Error{ErrorCode::invalid_input, "source input table metatables are unsupported"});
    }
    if (lua_getmetatable(state, locator) != 0) {
        lua_pop(state, 2);
        return Result<SourceArgument>::failure(
            Error{ErrorCode::invalid_input, "source locator metatables are unsupported"});
    }
    raw_get_field(state, locator, "file");
    if (!is_love_object(state, -1)) {
        lua_pop(state, 2);
        return Result<SourceArgument>::failure(
            Error{ErrorCode::invalid_input, "source file is not a LÖVE File object"});
    }
    auto* file = love::filesystem::luax_checkfile(state, -1);
    lua_pop(state, 2);

    lua_newtable(state);
    const int copy = lua_gettop(state);
    lua_pushnil(state);
    while (lua_next(state, source) != 0) {
        const bool locator_key = lua_type(state, -2) == LUA_TSTRING &&
                                 std::string_view(lua_tostring(state, -2)) == "locator";
        lua_pushvalue(state, -2);
        if (locator_key)
            push_locator_without_file(state, -2);
        else
            lua_pushvalue(state, -2);
        lua_rawset(state, copy);
        lua_pop(state, 1);
    }
    auto value = LuaReader::read(state, copy);
    lua_pop(state, 1);
    if (!value)
        return Result<SourceArgument>::failure(value.error());
    return Result<SourceArgument>::success(SourceArgument{std::move(value).value(), file});
}

constexpr const char* producer_metatable = "portemon.runtime.Producer";
constexpr const char* session_metatable = "portemon.runtime.Session";
constexpr const char* ticket_metatable = "portemon.runtime.Ticket";
constexpr const char* barrier_metatable = "portemon.runtime.Barrier";
constexpr const char* source_metatable = "portemon.runtime.VerifiedSource";
constexpr const char* source_ticket_metatable = "portemon.runtime.SourceTicket";
constexpr const char* inspection_ticket_metatable = "portemon.runtime.InspectionTicket";
constexpr const char* import_permit_metatable = "portemon.runtime.ImportPermit";
constexpr const char* store_metatable = "portemon.runtime.Store";

struct ProducerUserdata final {
    std::shared_ptr<producer::Producer> value;
};

struct SessionUserdata final {
    std::shared_ptr<producer::Session> value;
};

struct TicketUserdata final {
    producer::Ticket value;
};

struct BarrierUserdata final {
    producer::Barrier value;
};

struct ImportPermitUserdata final {
    std::optional<producer::ImportPermit> value;
};

struct SourceUserdata final {
    rom::SourceOwner value;
};

struct SourceTicketUserdata final {
    producer::SourceTicket value;
};

struct InspectionTicketUserdata final {
    producer::InspectionTicket value;
};

struct StoreUserdata final {
    std::shared_ptr<storage::StoreHandle> value;
};

const producer::InputValue* field(const producer::InputValue& value, std::string_view name) {
    return value.is_table() ? producer::operation_detail::field(value.as_table(), name) : nullptr;
}

Result<std::string> string_field(const producer::InputValue& value, std::string_view name) {
    const auto* item =
        value.is_table() ? producer::operation_detail::field(value.as_table(), name) : nullptr;
    if (item == nullptr || !item->is_string())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "profile string field is missing or invalid"});
    return Result<std::string>::success(item->as_string());
}

Result<std::uint64_t> integer_field(const producer::InputValue& value, std::string_view name) {
    const auto* item =
        value.is_table() ? producer::operation_detail::field(value.as_table(), name) : nullptr;
    if (item == nullptr || !item->is_number() || item->as_number() < 1.0 ||
        std::trunc(item->as_number()) != item->as_number() ||
        item->as_number() >= 18446744073709551616.0) {
        return Result<std::uint64_t>::failure(
            Error{ErrorCode::invalid_input, "profile integer field is missing or invalid"});
    }
    return Result<std::uint64_t>::success(static_cast<std::uint64_t>(item->as_number()));
}

int raise_error(lua_State* state, Error error);

ProducerUserdata* check_producer(lua_State* state, int index) {
    auto* userdata =
        static_cast<ProducerUserdata*>(luaL_checkudata(state, index, producer_metatable));
    if (!userdata->value) {
        raise_error(state, Error{ErrorCode::closed, "producer is closed"});
        return nullptr; // unreachable: raise_error unwinds through Lua
    }
    return userdata;
}

SessionUserdata* check_session(lua_State* state, int index) {
    auto* userdata =
        static_cast<SessionUserdata*>(luaL_checkudata(state, index, session_metatable));
    if (!userdata->value) {
        raise_error(state, Error{ErrorCode::closed, "session is closed"});
        return nullptr; // unreachable: raise_error unwinds through Lua
    }
    return userdata;
}

TicketUserdata* check_ticket(lua_State* state, int index) {
    return static_cast<TicketUserdata*>(luaL_checkudata(state, index, ticket_metatable));
}

BarrierUserdata* check_barrier(lua_State* state, int index) {
    return static_cast<BarrierUserdata*>(luaL_checkudata(state, index, barrier_metatable));
}

SourceUserdata* check_source(lua_State* state, int index) {
    return static_cast<SourceUserdata*>(luaL_checkudata(state, index, source_metatable));
}

SourceTicketUserdata* check_source_ticket(lua_State* state, int index) {
    return static_cast<SourceTicketUserdata*>(
        luaL_checkudata(state, index, source_ticket_metatable));
}

ImportPermitUserdata* check_import_permit(lua_State* state, int index) {
    return static_cast<ImportPermitUserdata*>(
        luaL_checkudata(state, index, import_permit_metatable));
}

InspectionTicketUserdata* check_inspection_ticket(lua_State* state, int index) {
    return static_cast<InspectionTicketUserdata*>(
        luaL_checkudata(state, index, inspection_ticket_metatable));
}

StoreUserdata* check_store(lua_State* state, int index) {
    auto* userdata = static_cast<StoreUserdata*>(luaL_checkudata(state, index, store_metatable));
    if (!userdata->value) {
        raise_error(state, Error{ErrorCode::closed, "store is closed"});
        return nullptr; // unreachable: raise_error unwinds through Lua
    }
    return userdata;
}

const char* error_code_name(ErrorCode code) noexcept {
    switch (code) {
    case ErrorCode::invalid_input:
        return "INVALID_INPUT";
    case ErrorCode::out_of_range:
        return "OUT_OF_RANGE";
    case ErrorCode::overflow:
        return "OVERFLOW";
    case ErrorCode::allocation_failed:
        return "ALLOCATION_FAILED";
    case ErrorCode::closed:
        return "CLOSED";
    case ErrorCode::io:
        return "IO";
    case ErrorCode::codec:
        return "CODEC";
    case ErrorCode::conflict:
        return "CONFLICT";
    case ErrorCode::cancelled:
        return "CANCELLED";
    case ErrorCode::session_not_ready:
        return "SESSION_NOT_READY";
    case ErrorCode::persistence:
        return "PERSISTENCE";
    case ErrorCode::terminal:
        return "TERMINAL";
    case ErrorCode::source_required:
        return "SOURCE_REQUIRED";
    case ErrorCode::source_mismatch:
        return "SOURCE_MISMATCH";
    case ErrorCode::source_busy:
        return "SOURCE_BUSY";
    case ErrorCode::source_state:
        return "SOURCE_STATE";
    case ErrorCode::source_consumed:
        return "SOURCE_CONSUMED";
    case ErrorCode::stale_permit:
        return "STALE_PERMIT";
    case ErrorCode::not_found:
        return "NOT_FOUND";
    }
    return "TERMINAL";
}

int error_table_tostring(lua_State* state) {
    lua_getfield(state, 1, "code");
    lua_getfield(state, 1, "message");
    const char* code = lua_tostring(state, -2);
    const char* message = lua_tostring(state, -1);
    lua_pushfstring(state, "%s: %s", code != nullptr ? code : "ERROR",
                    message != nullptr ? message : "");
    return 1;
}

// One registry metatable for every native {code, message} table so
// tostring(cause) prints the cause instead of a table address.
void set_error_metatable(lua_State* state, int index) {
    const int absolute = absolute_lua_index(state, index);
    luaL_getmetatable(state, "portemon.native_error");
    if (lua_isnil(state, -1)) {
        lua_pop(state, 1);
        luaL_newmetatable(state, "portemon.native_error");
        lua_pushcfunction(state, error_table_tostring);
        lua_setfield(state, -2, "__tostring");
        lua_pop(state, 1);
        luaL_getmetatable(state, "portemon.native_error");
    }
    lua_setmetatable(state, absolute);
}

void push_error_field(lua_State* state, int table, const char* name,
                      const std::optional<Error>& error) {
    table = absolute_lua_index(state, table);
    if (error) {
        lua_createtable(state, 0, 2);
        set_error_metatable(state, -1);
        lua_pushstring(state, error_code_name(error->code));
        lua_setfield(state, -2, "code");
        lua_pushlstring(state, error->context.data(), error->context.size());
        lua_setfield(state, -2, "message");
        lua_setfield(state, table, name);
    } else {
        lua_pushnil(state);
        lua_setfield(state, table, name);
    }
}

// Raise a Lua error from a non-owning frame as the same
// {code, message} table status objects carry. The message is copied
// into a scratch buffer and the owning string released before
// lua_error unwinds, so no owning object is alive in this frame
// when Lua abandons it (structurally destructor-safe on every
// platform, including no-unwind targets). Callers must likewise
// destroy their holders before calling.
int raise_error_table(lua_State* state, const char* code_name, std::string message) {
    auto scratch = std::make_unique<char[]>(message.size() + 1);
    std::memcpy(scratch.get(), message.data(), message.size());
    scratch[message.size()] = '\0';
    const std::size_t size = message.size();
    message.clear();
    message.shrink_to_fit();
    lua_createtable(state, 0, 2);
    lua_pushstring(state, code_name);
    lua_setfield(state, -2, "code");
    lua_pushlstring(state, scratch.get(), size);
    lua_setfield(state, -2, "message");
    set_error_metatable(state, -1);
    scratch.reset();
    return lua_error(state);
}

int raise_error(lua_State* state, Error error) {
    std::string code_name = error_code_name(error.code);
    return raise_error_table(state, code_name.c_str(), std::move(error.context));
}

int raise_message(lua_State* state, std::string message) {
    return raise_error_table(state, "INVALID_INPUT", std::move(message));
}

// Protected Lua emission: serialization runs under lua_pcall so an
// allocation failure is recovered inside Lua, never across the
// owning C++ holder in the caller frame. The caller destroys its
// holder before raising any failure.
struct EmitContext final {
    int (*emit)(lua_State*, void*) = nullptr;
    void* data = nullptr;
    std::string failure;
    bool failed = false;
};

int emit_adapter(lua_State* state) {
    auto* context = static_cast<EmitContext*>(lua_touserdata(state, 1));
    try {
        return context->emit(state, context->data);
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception& error) {
        context->failure = error.what();
    } catch (...) {
        // Lua-originated errors (lua_error and friends) unwind with
        // LuaJIT's own exception class, which no C++ catch type
        // matches: rethrow untouched so lua_pcall recovers the
        // error object verbatim instead of flattening it here.
        throw;
    }
    context->failed = true;
    return 0;
}

// Stage the emit callable BEFORE the caller creates its owning
// holder: the pushes themselves can raise a Lua allocation error,
// and at staging time no C++ owner exists for the unwind to cross.
// The caller then creates the holder, points context.data at it,
// and runs the staged call.
void stage_protected_emit(lua_State* state, EmitContext& context) {
    lua_pushcfunction(state, emit_adapter);
    lua_pushlightuserdata(state, &context);
}

bool run_protected_emit(lua_State* state, EmitContext& context, int result_count = 1) {
    const int status = lua_pcall(state, 1, result_count, 0);
    if (status == 0 && !context.failed)
        return true;
    if (status != 0) {
        const char* message = lua_tostring(state, -1);
        context.failure = message != nullptr ? message : "producer bridge emission failed";
        context.failed = true;
        lua_pop(state, 1);
    }
    return false;
}

template <typename T, int Results = 1>
int emit_holder_result(lua_State* state, EmitContext& context, std::unique_ptr<T>& holder) {
    context.data = holder.get();
    if (run_protected_emit(state, context, Results))
        return Results;
    holder.reset();
    return -1;
}

void push_identity(lua_State* state, const producer::GenerationIdentity& identity_value) {
    lua_createtable(state, 0, 7);
    const int identity = lua_gettop(state);
    lua_pushnumber(state, static_cast<double>(identity_value.schema));
    lua_setfield(state, identity, "schema");
    push_string_field(state, identity, "versionId", identity_value.version_id);
    push_string_field(state, identity, "romSha1", identity_value.rom_sha1);
    push_string_field(state, identity, "assetRevision", identity_value.asset_revision);
    push_string_field(state, identity, "scriptApi", identity_value.script_api);
    push_string_field(state, identity, "producerId", identity_value.producer_id);
    push_string_field(state, identity, "generationId", identity_value.generation_id);
}

int status_emit(lua_State* state, void* data) {
    const auto& current = *static_cast<const producer::SessionStatus*>(data);
    lua_createtable(state, 0, 6);
    const int result = lua_gettop(state);
    push_string_field(state, result, "state", current.state);
    lua_pushboolean(state, current.failed);
    lua_setfield(state, result, "failed");
    push_identity(state, current.identity);
    lua_setfield(state, result, "identity");
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", current.source.state);
    push_error_field(state, -1, "error", current.source.error);
    lua_setfield(state, result, "source");
    lua_createtable(state, 0, 3);
    lua_pushboolean(state, current.scopes.sealed);
    lua_setfield(state, -2, "sealed");
    lua_createtable(state, static_cast<int>(current.scopes.milestones.size()), 0);
    for (std::size_t index = 0; index < current.scopes.milestones.size(); ++index) {
        const auto& milestone = current.scopes.milestones[index];
        lua_createtable(state, 0, 3);
        push_string_field(state, -1, "name", milestone.name);
        push_string_field(state, -1, "state", milestone.state);
        push_error_field(state, -1, "error", milestone.error);
        lua_rawseti(state, -2, static_cast<int>(index + 1));
    }
    lua_setfield(state, -2, "milestones");
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", current.scopes.complete);
    lua_pushnil(state);
    lua_setfield(state, -2, "error");
    lua_setfield(state, -2, "complete");
    lua_setfield(state, result, "scopes");
    push_error_field(state, result, "error", current.error);
    if (current.first_play_recorded.has_value())
        push_string_field(state, result, "firstPlayRecorded", *current.first_play_recorded);
    else {
        lua_pushnil(state);
        lua_setfield(state, result, "firstPlayRecorded");
    }
    return 1;
}

int session_status(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    EmitContext context{&status_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::SessionStatus>(session->value->status());
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

// Generic selector-record emission for committed lookup facts: the
// exact native dependency reference, never a family-only placeholder.
void push_input_value(lua_State* state, const producer::InputValue& value) {
    if (value.is_boolean()) {
        lua_pushboolean(state, value.as_boolean());
        return;
    }
    if (value.is_number()) {
        lua_pushnumber(state, value.as_number());
        return;
    }
    if (value.is_string()) {
        const std::string& text = value.as_string();
        lua_pushlstring(state, text.data(), text.size());
        return;
    }
    if (!value.is_table()) {
        lua_pushnil(state);
        return;
    }
    const auto& table = value.as_table();
    lua_createtable(state, static_cast<int>(table.keys.size()), 0);
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        if (const auto* key = std::get_if<std::string>(&table.keys[index]))
            lua_pushlstring(state, key->data(), key->size());
        else
            lua_pushinteger(state,
                            static_cast<lua_Integer>(std::get<std::int64_t>(table.keys[index])));
        push_input_value(state, table.values[index]);
        lua_settable(state, -3);
    }
}

// Raises (before any owning temporaries exist) unless the argument names an
// urgency.
producer::Urgency check_urgency(lua_State* state, int index) {
    const std::string_view text = luaL_checkstring(state, index);
    if (text == "required")
        return producer::Urgency::required;
    if (text == "near")
        return producer::Urgency::near;
    if (text == "sweep")
        return producer::Urgency::sweep;
    luaL_error(state, "request urgency is invalid");
    return producer::Urgency::required;
}

int session_request(lua_State* state) {
    SessionUserdata* userdata = check_session(state, 1);
    // Validate urgency before any owning temporaries exist.
    const producer::Urgency urgency = check_urgency(state, 3);
    // Stage the ticket userdata before admission: an allocation
    // failure here refuses the request instead of losing an already
    // admitted ticket the caller could never observe or release.
    auto* memory = lua_newuserdata(state, sizeof(TicketUserdata));
    new (memory) TicketUserdata{};
    luaL_getmetatable(state, ticket_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    {
        auto value = LuaReader::read_request(state, 2, userdata->value->handle_owner().get());
        if (!value) {
            failure = value.error();
        } else {
            auto plan = producer::decode_request_plan(value.value());
            if (!plan) {
                failure = plan.error();
            } else {
                auto ticket = userdata->value->request(std::move(plan).value(), urgency);
                if (!ticket)
                    failure = ticket.error();
                else
                    static_cast<TicketUserdata*>(memory)->value = std::move(ticket).value();
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 1;
}

int observe_emit(lua_State* state, void* data) {
    const auto& observation = *static_cast<const producer::Observation*>(data);
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", observation.state);
    push_error_field(state, -1, "error", observation.error);
    return 1;
}

int session_observe(lua_State* state) {
    EmitContext context{&observe_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::Observation>(
        check_session(state, 1)->value->observe(check_ticket(state, 2)->value));
    context.data = holder.get();
    if (!run_protected_emit(state, context)) {
        holder.reset();
        return raise_message(state, std::move(context.failure));
    }
    return 1;
}

// Pushes one literal tree as plain Lua values. Fails without raising when the
// tree holds an unresolved leaf reference or the Lua stack cannot take one
// more nesting level.
bool push_literal_value(lua_State* state, const producer::LiteralValue& value) {
    if (std::holds_alternative<std::monostate>(value.value)) {
        lua_pushnil(state);
        return true;
    }
    if (const auto* boolean = std::get_if<bool>(&value.value)) {
        lua_pushboolean(state, *boolean ? 1 : 0);
        return true;
    }
    if (const auto* number = std::get_if<double>(&value.value)) {
        lua_pushnumber(state, *number);
        return true;
    }
    if (const auto* text = std::get_if<std::string>(&value.value)) {
        lua_pushlstring(state, text->data(), text->size());
        return true;
    }
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || lua_checkstack(state, 4) == 0)
        return false;
    int array_size = 0;
    int hash_size = 0;
    if (*table) {
        for (const producer::LiteralEntry& entry : (*table)->entries) {
            if (std::holds_alternative<std::string>(entry.key.value))
                ++hash_size;
            else
                ++array_size;
        }
    }
    lua_createtable(state, array_size, hash_size);
    if (!*table)
        return true;
    for (const producer::LiteralEntry& entry : (*table)->entries) {
        if (const auto* key_text = std::get_if<std::string>(&entry.key.value))
            lua_pushlstring(state, key_text->data(), key_text->size());
        else
            lua_pushinteger(state,
                            static_cast<lua_Integer>(std::get<std::int64_t>(entry.key.value)));
        if (!push_literal_value(state, entry.value))
            return false;
        lua_rawset(state, -3);
    }
    return true;
}

// Pushes {family, selector} for one job reference; fails (setting the context
// failure) when the selector cannot be decoded.
bool push_job_ref(lua_State* state, const producer::JobRef& ref, EmitContext& context) {
    auto selector = producer::selector_input_value(ref);
    if (!selector) {
        context.failure = selector.error().context;
        context.failed = true;
        return false;
    }
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "family", ref.family);
    push_input_value(state, selector.value());
    lua_setfield(state, -2, "selector");
    return true;
}

struct LookupEmitData final {
    const producer::LookupResult* result = nullptr;
    const producer::LiteralValue* metadata = nullptr;
    EmitContext* context = nullptr;
};

int lookup_emit(lua_State* state, void* data) {
    auto* emit = static_cast<LookupEmitData*>(data);
    const producer::LookupResult& current = *emit->result;
    lua_createtable(state, 0, 3);
    push_string_field(state, -1, "state", current.state);
    if (current.fact) {
        lua_createtable(state, 0, 2);
        lua_createtable(state, static_cast<int>(current.fact->depends.size()), 0);
        for (std::size_t index = 0; index < current.fact->depends.size(); ++index) {
            if (!push_job_ref(state, current.fact->depends[index], *emit->context))
                return 0;
            lua_rawseti(state, -2, static_cast<int>(index + 1));
        }
        lua_setfield(state, -2, "depends");
        lua_createtable(state, static_cast<int>(current.fact->paths.size()), 0);
        for (std::size_t index = 0; index < current.fact->paths.size(); ++index) {
            const auto& path = current.fact->paths[index];
            lua_pushlstring(state, path.data(), path.size());
            lua_rawseti(state, -2, static_cast<int>(index + 1));
        }
        lua_setfield(state, -2, "paths");
        lua_setfield(state, -2, "fact");
    } else {
        lua_pushnil(state);
        lua_setfield(state, -2, "fact");
    }
    if (emit->metadata == nullptr || !push_literal_value(state, *emit->metadata)) {
        if (emit->metadata != nullptr) {
            emit->context->failure = "lookup result is too deeply nested for the Lua stack";
            emit->context->failed = true;
            return 0;
        }
        lua_pushnil(state);
    }
    lua_setfield(state, -2, "metadata");
    return 1;
}

int session_committed(lua_State* state) {
    // Checked before any decode allocates (see session_lookup).
    SessionUserdata* session = check_session(state, 1);
    auto ref_value = LuaReader::read(state, 2);
    if (!ref_value)
        return raise_error(state, ref_value.error());
    auto ref = producer::decode_job_ref(ref_value.value());
    if (!ref)
        return raise_error(state, ref.error());
    lua_pushboolean(state, session->value->committed(ref.value()));
    return 1;
}

int session_lookup(lua_State* state) {
    // Checked before any decode allocates: a wrong self raises here,
    // while no owning object exists for the unwind to cross.
    SessionUserdata* session = check_session(state, 1);
    std::optional<Error> failure;
    std::unique_ptr<producer::LookupResult> holder;
    std::unique_ptr<producer::LiteralValue> projected;
    LookupEmitData emit_data{nullptr, nullptr, nullptr};
    EmitContext context{&lookup_emit, &emit_data, {}, false};
    emit_data.context = &context;
    stage_protected_emit(state, context);
    {
        auto ref_value = LuaReader::read(state, 2);
        if (!ref_value) {
            failure = ref_value.error();
        } else {
            auto ref = producer::decode_job_ref(ref_value.value());
            if (!ref) {
                failure = ref.error();
            } else {
                auto result = session->value->lookup(ref.value());
                if (!result) {
                    failure = result.error();
                } else if (result.value().metadata != nullptr) {
                    auto value = producer::project_result(*result.value().metadata);
                    if (!value)
                        failure = value.error();
                    else
                        projected =
                            std::make_unique<producer::LiteralValue>(std::move(value).value());
                }
                if (!failure)
                    holder = std::make_unique<producer::LookupResult>(std::move(result).value());
            }
        }
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    emit_data.result = holder.get();
    emit_data.metadata = projected.get();
    if (!run_protected_emit(state, context)) {
        projected.reset();
        holder.reset();
        return raise_message(state, std::move(context.failure));
    }
    return 1;
}

int session_statistics(lua_State* state) {
    std::optional<Error> failure;
    std::array<double, 11> numbers{};
    {
        const auto statistics = check_session(state, 1)->value->statistics();
        const std::array<std::uint64_t, 11> counters{
            statistics.source_bytes,          statistics.index_bytes,
            statistics.resident_packed_bytes, statistics.prepared_bytes,
            statistics.active_logical_bytes,  statistics.snapshot_extra_bytes,
            statistics.queued_jobs,           statistics.running_jobs,
            statistics.prepared_jobs,         statistics.committed_jobs,
            statistics.worker_count};
        for (std::size_t index = 0; index < counters.size(); ++index) {
            auto converted = checked_lua_counter(counters[index]);
            if (!converted) {
                failure = converted.error();
                break;
            }
            numbers[index] = converted.value();
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    lua_createtable(state, 0, 11);
    lua_pushnumber(state, numbers[0]);
    lua_setfield(state, -2, "sourceBytes");
    lua_pushnumber(state, numbers[1]);
    lua_setfield(state, -2, "indexBytes");
    lua_pushnumber(state, numbers[2]);
    lua_setfield(state, -2, "residentPackedBytes");
    lua_pushnumber(state, numbers[3]);
    lua_setfield(state, -2, "preparedBytes");
    lua_pushnumber(state, numbers[4]);
    lua_setfield(state, -2, "activeLogicalBytes");
    lua_pushnumber(state, numbers[5]);
    lua_setfield(state, -2, "snapshotExtraBytes");
    lua_pushnumber(state, numbers[6]);
    lua_setfield(state, -2, "queuedJobs");
    lua_pushnumber(state, numbers[7]);
    lua_setfield(state, -2, "runningJobs");
    lua_pushnumber(state, numbers[8]);
    lua_setfield(state, -2, "preparedJobs");
    lua_pushnumber(state, numbers[9]);
    lua_setfield(state, -2, "committedJobs");
    lua_pushnumber(state, numbers[10]);
    lua_setfield(state, -2, "workerCount");
    return 1;
}

int session_seal_scopes(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    std::optional<Error> failure;
    {
        auto value = LuaReader::read(state, 2);
        if (!value) {
            failure = value.error();
        } else {
            auto scopes = producer::decode_scope_plan(value.value());
            if (!scopes) {
                failure = scopes.error();
            } else {
                auto sealed = session->value->seal_scopes(std::move(scopes).value());
                if (!sealed)
                    failure = sealed.error();
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

// The revision counters of a snapshot status as exact Lua numbers.
Result<std::array<double, 3>> snapshot_numbers(const producer::SnapshotStatus& status) {
    auto revision = checked_lua_counter(status.revision);
    auto durable_revision = status.durable_revision ? checked_lua_counter(*status.durable_revision)
                                                    : Result<double>::success(0.0);
    auto writing_revision = status.writing_revision ? checked_lua_counter(*status.writing_revision)
                                                    : Result<double>::success(0.0);
    if (!revision || !durable_revision || !writing_revision)
        return Result<std::array<double, 3>>::failure(
            Error{ErrorCode::invalid_input, "Lua number cannot exactly represent this counter"});
    return Result<std::array<double, 3>>::success(std::array<double, 3>{
        revision.value(), durable_revision.value(), writing_revision.value()});
}

void push_snapshot(lua_State* state, const producer::SnapshotStatus& status,
                   const std::array<double, 3>& numbers) {
    constexpr const char* state_names[] = {"clean", "dirty", "writing", "failed", "closed"};
    lua_createtable(state, 0, 5);
    push_string_field(state, -1, "state", state_names[static_cast<unsigned>(status.state)]);
    lua_pushnumber(state, numbers[0]);
    lua_setfield(state, -2, "revision");
    if (status.durable_revision) {
        lua_pushnumber(state, numbers[1]);
        lua_setfield(state, -2, "durableRevision");
    }
    if (status.writing_revision) {
        lua_pushnumber(state, numbers[2]);
        lua_setfield(state, -2, "writingRevision");
    }
    push_error_field(state, -1, "error", status.error);
}

// Raises the failure (with no owning object alive) or returns nothing.
int finish_verb(lua_State* state, std::optional<Error>& failure) {
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

int session_declare(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    std::optional<Error> failure;
    {
        auto value = LuaReader::read(state, 2);
        auto jobs = value ? producer::decode_declared_jobs(value.value())
                          : Result<std::vector<producer::DeclaredJob>>::failure(value.error());
        if (!jobs) {
            failure = jobs.error();
        } else {
            auto declared = session->value->declare(std::move(jobs).value());
            if (!declared)
                failure = declared.error();
        }
    }
    return finish_verb(state, failure);
}

int session_demand(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const producer::Urgency urgency = check_urgency(state, 3);
    std::optional<Error> failure;
    {
        auto value = LuaReader::read(state, 2);
        auto roots = value ? producer::decode_job_refs(value.value())
                           : Result<std::vector<producer::JobRef>>::failure(value.error());
        if (!roots) {
            failure = roots.error();
        } else {
            auto demanded = session->value->demand(roots.value(), urgency);
            if (!demanded)
                failure = demanded.error();
        }
    }
    return finish_verb(state, failure);
}

int session_set_sweep(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const std::string_view text = luaL_checkstring(state, 2);
    producer::SweepMode mode = producer::SweepMode::off;
    if (text == "on")
        mode = producer::SweepMode::on;
    else if (text == "paused")
        mode = producer::SweepMode::paused;
    else if (text != "off")
        return luaL_error(state, "sweep state is invalid");
    std::optional<Error> failure;
    {
        auto set = session->value->set_sweep(mode);
        if (!set)
            failure = set.error();
    }
    return finish_verb(state, failure);
}

struct PollEmitData final {
    const producer::PollResult* poll = nullptr;
    std::array<double, 3> snapshot{};
    EmitContext* context = nullptr;
};

int poll_emit(lua_State* state, void* data) {
    auto* emit = static_cast<PollEmitData*>(data);
    const producer::PollResult& poll = *emit->poll;
    lua_createtable(state, 0, 11);
    const int result = lua_gettop(state);
    push_string_field(state, result, "state", poll.state);
    push_error_field(state, result, "error", poll.error);
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", poll.source.state);
    push_error_field(state, -1, "error", poll.source.error);
    lua_setfield(state, result, "source");
    if (poll.identity) {
        push_identity(state, *poll.identity);
        lua_setfield(state, result, "identity");
    }
    lua_pushboolean(state, poll.graph);
    lua_setfield(state, result, "graph");
    lua_pushboolean(state, poll.sealed);
    lua_setfield(state, result, "sealed");
    push_string_field(state, result, "complete", poll.complete);
    lua_createtable(state, 0, 2);
    lua_pushboolean(state, poll.sweep_settled);
    lua_setfield(state, -2, "settled");
    push_error_field(state, -1, "failure", poll.sweep_failure);
    lua_setfield(state, result, "sweep");
    push_snapshot(state, poll.snapshot, emit->snapshot);
    lua_setfield(state, result, "snapshot");
    if (!poll.settled.empty()) {
        lua_createtable(state, static_cast<int>(poll.settled.size()), 0);
        for (std::size_t index = 0; index < poll.settled.size(); ++index) {
            const producer::SettledRoot& root = poll.settled[index];
            if (!push_job_ref(state, root.ref, *emit->context))
                return 0;
            push_string_field(state, -1, "state", root.ready ? "ready" : "failed");
            push_error_field(state, -1, "error", root.error);
            lua_rawseti(state, -2, static_cast<int>(index + 1));
        }
        lua_setfield(state, result, "settled");
    }
    if (!poll.builds.empty()) {
        lua_createtable(state, static_cast<int>(poll.builds.size()), 0);
        for (std::size_t index = 0; index < poll.builds.size(); ++index) {
            if (!push_job_ref(state, poll.builds[index], *emit->context))
                return 0;
            lua_rawseti(state, -2, static_cast<int>(index + 1));
        }
        lua_setfield(state, result, "builds");
    }
    return 1;
}

int session_poll(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const lua_Integer max_builds = luaL_optinteger(state, 2, 0);
    if (max_builds < 0)
        return luaL_error(state, "poll build limit must not be negative");
    EmitContext context{&poll_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::PollResult>(
        session->value->poll(static_cast<std::size_t>(max_builds)));
    PollEmitData parts{holder.get(), {}, &context};
    context.data = &parts;
    {
        auto numbers = snapshot_numbers(holder->snapshot);
        if (!numbers) {
            lua_pop(state, 2);
            holder.reset();
            return raise_message(state, "Lua number cannot exactly represent this counter");
        }
        parts.snapshot = numbers.value();
    }
    if (!run_protected_emit(state, context)) {
        holder.reset();
        return raise_message(state, std::move(context.failure));
    }
    return 1;
}

int session_finalize(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    std::optional<Error> failure;
    {
        auto ref_value = LuaReader::read(state, 2);
        auto ref = ref_value ? producer::decode_job_ref(ref_value.value())
                             : Result<producer::JobRef>::failure(ref_value.error());
        if (!ref) {
            failure = ref.error();
        } else {
            auto payload_value = LuaReader::read_request(
                state, 3, session->value->handle_owner().get(), RequestShape::payload);
            auto payload = payload_value
                               ? producer::decode_finalize(payload_value.value())
                               : Result<producer::BundleFinalize>::failure(payload_value.error());
            if (!payload) {
                failure = payload.error();
            } else {
                auto finalized = session->value->finalize(ref.value(), std::move(payload).value());
                if (!finalized)
                    failure = finalized.error();
            }
        }
    }
    return finish_verb(state, failure);
}

int session_fail_build(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const char* message = luaL_checkstring(state, 3);
    std::optional<Error> failure;
    {
        auto ref_value = LuaReader::read(state, 2);
        auto ref = ref_value ? producer::decode_job_ref(ref_value.value())
                             : Result<producer::JobRef>::failure(ref_value.error());
        if (!ref) {
            failure = ref.error();
        } else {
            auto failed = session->value->fail_build(ref.value(), message);
            if (!failed)
                failure = failed.error();
        }
    }
    return finish_verb(state, failure);
}

struct FailuresEmitData final {
    const std::vector<producer::JobFailure>* failures = nullptr;
    EmitContext* context = nullptr;
};

int failures_emit(lua_State* state, void* data) {
    auto* emit = static_cast<FailuresEmitData*>(data);
    const auto& failures = *emit->failures;
    lua_createtable(state, static_cast<int>(failures.size()), 0);
    for (std::size_t index = 0; index < failures.size(); ++index) {
        const producer::JobFailure& failure = failures[index];
        if (!push_job_ref(state, failure.ref, *emit->context))
            return 0;
        push_error_field(state, -1, "error", failure.error);
        if (failure.cause) {
            if (!push_job_ref(state, *failure.cause, *emit->context))
                return 0;
            lua_setfield(state, -2, "cause");
        }
        lua_rawseti(state, -2, static_cast<int>(index + 1));
    }
    return 1;
}

int session_failures(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    EmitContext context{&failures_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    std::optional<Error> failure;
    std::unique_ptr<std::vector<producer::JobFailure>> holder;
    {
        auto failures = session->value->failures();
        if (!failures)
            failure = failures.error();
        else
            holder =
                std::make_unique<std::vector<producer::JobFailure>>(std::move(failures).value());
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    FailuresEmitData parts{holder.get(), &context};
    context.data = &parts;
    if (!run_protected_emit(state, context)) {
        holder.reset();
        return raise_message(state, std::move(context.failure));
    }
    return 1;
}

int session_record_first_play(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const char* scope_name = luaL_checkstring(state, 2);
    std::optional<Error> failure;
    {
        auto recorded = session->value->record_first_play(scope_name);
        if (!recorded)
            failure = recorded.error();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

struct StateErrorData final {
    const std::string* state = nullptr;
    const std::optional<Error>* error = nullptr;
};

int state_error_emit(lua_State* state, void* data) {
    const auto& parts = *static_cast<const StateErrorData*>(data);
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", *parts.state);
    push_error_field(state, -1, "error", *parts.error);
    return 1;
}

template <typename T>
int emit_state_error(lua_State* state, EmitContext& context, std::unique_ptr<T>& holder,
                     const std::optional<Error> T::* error_field) {
    auto parts =
        std::make_unique<StateErrorData>(StateErrorData{&holder->state, &((*holder).*error_field)});
    context.data = parts.get();
    if (run_protected_emit(state, context))
        return 1;
    holder.reset();
    return raise_message(state, std::move(context.failure));
}

int session_offer_source(lua_State* state) {
    auto* offered = check_source(state, 2);
    EmitContext context{&state_error_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::SourceOfferResult>(
        check_session(state, 1)->value->offer_source(std::move(offered->value)));
    offered->value.reset();
    return emit_state_error(state, context, holder, &producer::SourceOfferResult::failure);
}

int session_check_boot_source(lua_State* state) {
    EmitContext context{&state_error_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::SourceStatus>(
        check_session(state, 1)->value->check_boot_source());
    return emit_state_error(state, context, holder, &producer::SourceStatus::error);
}

int session_set_loading(lua_State* state) {
    std::optional<Error> failure;
    {
        auto result = check_session(state, 1)->value->set_loading(lua_toboolean(state, 2) != 0);
        if (!result)
            failure = result.error();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

int session_flush(lua_State* state) {
    std::optional<Error> failure;
    std::optional<double> revision;
    {
        auto result = check_session(state, 1)->value->flush();
        if (!result) {
            failure = result.error();
        } else {
            auto converted = checked_lua_counter(result.value());
            if (!converted)
                failure = converted.error();
            else
                revision = converted.value();
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    lua_pushnumber(state, *revision);
    return 1;
}

struct SnapshotEmitData final {
    const producer::SnapshotStatus* status = nullptr;
    std::array<double, 3> numbers{};
};

int snapshot_emit(lua_State* state, void* data) {
    const auto& parts = *static_cast<const SnapshotEmitData*>(data);
    push_snapshot(state, *parts.status, parts.numbers);
    return 1;
}

int session_snapshot_status(lua_State* state) {
    EmitContext context{&snapshot_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::SnapshotStatus>(
        check_session(state, 1)->value->snapshot_status());
    SnapshotEmitData parts{holder.get(), {}};
    context.data = &parts;
    {
        auto numbers = snapshot_numbers(*holder);
        if (!numbers) {
            lua_pop(state, 2);
            holder.reset();
            return raise_message(state, "Lua number cannot exactly represent this counter");
        }
        parts.numbers = numbers.value();
    }
    if (!run_protected_emit(state, context)) {
        holder.reset();
        return raise_message(state, std::move(context.failure));
    }
    return 1;
}

// Shared barrier-returning tail: the userdata stages before the
// (idempotent) native call so its allocation cannot lose the barrier.
int session_retire(lua_State* state) {
    auto* memory = lua_newuserdata(state, sizeof(BarrierUserdata));
    new (memory) BarrierUserdata{};
    luaL_getmetatable(state, barrier_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    {
        auto result = check_session(state, 1)->value->retire();
        if (!result)
            failure = result.error();
        else
            static_cast<BarrierUserdata*>(memory)->value = std::move(result).value();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 1;
}

int session_quiesce(lua_State* state) {
    auto* memory = lua_newuserdata(state, sizeof(BarrierUserdata));
    new (memory) BarrierUserdata{};
    luaL_getmetatable(state, barrier_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    {
        auto result = check_session(state, 1)->value->quiesce();
        if (!result)
            failure = result.error();
        else
            static_cast<BarrierUserdata*>(memory)->value = std::move(result).value();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 1;
}

int session_barrier_status(lua_State* state) {
    EmitContext context{&state_error_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::BarrierStatus>(
        check_session(state, 1)->value->barrier_status(check_barrier(state, 2)->value));
    return emit_state_error(state, context, holder, &producer::BarrierStatus::error);
}

// Exchange-based finalization: a second __gc call (deliberate Lua
// misuse) exchanges an already-empty value instead of destroying
// the userdata contents twice.
template <typename T> int finalize_userdata(lua_State* state, const char* metatable_name) {
    auto* userdata = static_cast<T*>(luaL_checkudata(state, 1, metatable_name));
    std::exchange(userdata->value, {});
    return 0;
}

int ticket_gc(lua_State* state) {
    return finalize_userdata<TicketUserdata>(state, ticket_metatable);
}

int source_ticket_gc(lua_State* state) {
    return finalize_userdata<SourceTicketUserdata>(state, source_ticket_metatable);
}

int import_permit_gc(lua_State* state) {
    return finalize_userdata<ImportPermitUserdata>(state, import_permit_metatable);
}

// Allocates an empty literal handle userdata on the Lua stack before any
// owning object exists, so a later raise never crosses a live C++ object.
LiteralHandle* stage_literal_handle(lua_State* state) {
    void* memory = lua_newuserdata(state, sizeof(LiteralHandle));
    new (memory) LiteralHandle{};
    luaL_getmetatable(state, literal_handle_metatable);
    lua_setmetatable(state, -2);
    return static_cast<LiteralHandle*>(memory);
}

int session_leaf(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    LiteralHandle* handle = stage_literal_handle(state);
    std::optional<Error> failure;
    {
        auto ref = LuaReader::read(state, 2);
        auto path = LuaReader::read(state, 3);
        if (!ref) {
            failure = ref.error();
        } else if (!path) {
            failure = path.error();
        } else {
            auto leaf = producer::decode_leaf_ref(ref.value(), path.value());
            if (!leaf) {
                failure = leaf.error();
            } else {
                handle->owner = session->value->handle_owner();
                handle->value = producer::LiteralValue{producer::LiteralValue::LeafOwner(
                    std::make_shared<const producer::LeafRef>(std::move(leaf).value()))};
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 1;
}

ResultHandle* check_result(lua_State* state, int index) {
    return static_cast<ResultHandle*>(luaL_checkudata(state, index, result_handle_metatable));
}

int session_result(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    // Staged before any owning temporary exists, like the other handles.
    void* memory = lua_newuserdata(state, sizeof(ResultHandle));
    new (memory) ResultHandle{};
    auto* handle = static_cast<ResultHandle*>(memory);
    luaL_getmetatable(state, result_handle_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    bool committed = false;
    {
        auto ref_value = LuaReader::read(state, 2);
        auto ref = ref_value ? producer::decode_job_ref(ref_value.value())
                             : Result<producer::JobRef>::failure(ref_value.error());
        if (!ref) {
            failure = ref.error();
        } else {
            auto looked_up = session->value->lookup(ref.value());
            if (!looked_up) {
                failure = looked_up.error();
            } else if (looked_up.value().state == "ready") {
                committed = true;
                handle->owner = session->value->handle_owner();
                handle->ref = std::move(ref).value();
                handle->result = std::move(looked_up).value().metadata;
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    if (!committed) {
        lua_pop(state, 1);
        lua_pushnil(state);
    }
    return 1;
}

std::optional<Error> ensure_projected(ResultHandle& handle) {
    if (handle.projected != nullptr)
        return std::nullopt;
    if (handle.result == nullptr) {
        handle.projected = std::make_unique<producer::LiteralValue>();
        handle.ordered = true;
        return std::nullopt;
    }
    auto value = producer::project_result(*handle.result);
    if (!value)
        return value.error();
    handle.projected = std::make_unique<producer::LiteralValue>(std::move(value).value());
    handle.ordered = producer::projection_is_ordered(*handle.projected);
    handle.result.reset();
    return std::nullopt;
}

// The value at the path table at `index` (nil or absent: the whole result);
// null when the path is absent. Keys are read straight from the Lua table.
// Raises nothing: a malformed path is reported through `failure`.
const producer::LiteralValue* walk_result_path(lua_State* state, int index,
                                               const ResultHandle& handle,
                                               std::optional<Error>& failure) {
    const producer::LiteralValue* current = handle.projected.get();
    if (lua_isnoneornil(state, index))
        return current;
    if (!lua_istable(state, index)) {
        failure = Error{ErrorCode::invalid_input, "result path must be a sequence of keys"};
        return nullptr;
    }
    const int length = static_cast<int>(lua_objlen(state, index));
    for (int position = 1; position <= length; ++position) {
        lua_rawgeti(state, index, position);
        const int type = lua_type(state, -1);
        std::optional<producer::LiteralKey> key;
        if (type == LUA_TSTRING) {
            std::size_t size = 0;
            const char* text = lua_tolstring(state, -1, &size);
            key = producer::LiteralKey{std::string(text, size)};
        } else if (type == LUA_TNUMBER) {
            const double number = lua_tonumber(state, -1);
            if (std::trunc(number) == number && std::fabs(number) < 9007199254740992.0)
                key = producer::LiteralKey{static_cast<std::int64_t>(number)};
        }
        lua_pop(state, 1);
        if (!key) {
            failure = Error{ErrorCode::invalid_input, "leaf path keys must be strings or integers"};
            return nullptr;
        }
        if (current == nullptr)
            continue;
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&current->value);
        current = table == nullptr || *table == nullptr
                      ? nullptr
                      : producer::find_projection_entry(**table, *key, handle.ordered);
    }
    return current;
}

int result_get(lua_State* state) {
    ResultHandle* handle = check_result(state, 1);
    std::optional<Error> failure = ensure_projected(*handle);
    const producer::LiteralValue* found = nullptr;
    if (!failure)
        found = walk_result_path(state, 2, *handle, failure);
    if (failure)
        return raise_error(state, std::move(*failure));
    if (found == nullptr) {
        lua_pushnil(state);
        return 1;
    }
    if (!push_literal_value(state, *found))
        return raise_message(state, "result is too deeply nested for the Lua stack");
    return 1;
}

int result_count(lua_State* state) {
    ResultHandle* handle = check_result(state, 1);
    std::optional<Error> failure = ensure_projected(*handle);
    const producer::LiteralValue* found = nullptr;
    if (!failure)
        found = walk_result_path(state, 2, *handle, failure);
    if (failure)
        return raise_error(state, std::move(*failure));
    lua_Integer count = 0;
    const auto* table =
        found == nullptr ? nullptr : std::get_if<producer::LiteralValue::TableOwner>(&found->value);
    if (table != nullptr && *table != nullptr) {
        while (producer::find_projection_entry(
                   **table, producer::LiteralKey{static_cast<std::int64_t>(count + 1)},
                   handle->ordered) != nullptr)
            ++count;
    }
    lua_pushinteger(state, count);
    return 1;
}

int result_leaf(lua_State* state) {
    ResultHandle* result = check_result(state, 1);
    // Decided before the handle is staged above the arguments.
    const bool has_path = !lua_isnoneornil(state, 2);
    LiteralHandle* handle = stage_literal_handle(state);
    std::optional<Error> failure;
    {
        std::vector<producer::LiteralKey> path;
        if (has_path) {
            auto path_value = LuaReader::read(state, 2);
            auto keys =
                path_value ? producer::decode_leaf_path(path_value.value())
                           : Result<std::vector<producer::LiteralKey>>::failure(path_value.error());
            if (keys)
                path = std::move(keys).value();
            else
                failure = keys.error();
        }
        if (!failure) {
            handle->owner = result->owner;
            handle->value = producer::LiteralValue{
                producer::LiteralValue::LeafOwner(std::make_shared<const producer::LeafRef>(
                    producer::LeafRef{result->ref.family, result->ref.selector, std::move(path)}))};
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 1;
}

int result_gc(lua_State* state) {
    // The exchanged-out value is destroyed here (assignment could keep a
    // string's buffer); a second call finds an empty handle.
    std::exchange(*check_result(state, 1), ResultHandle{});
    return 0;
}

int session_literal(lua_State* state) {
    SessionUserdata* session = check_session(state, 1);
    const lua_Integer max_nodes = luaL_checkinteger(state, 3);
    if (max_nodes < 0)
        return luaL_error(state, "literal node limit must not be negative");
    LiteralHandle* handle = stage_literal_handle(state);
    std::optional<Error> failure;
    bool exceeded = false;
    {
        auto read = LuaReader::read_literal(state, 2, session->value->handle_owner().get(),
                                            static_cast<std::size_t>(max_nodes));
        if (!read) {
            failure = read.error();
        } else {
            auto literal = std::move(read).value();
            if (!literal) {
                exceeded = true;
            } else {
                handle->owner = session->value->handle_owner();
                handle->value = std::move(*literal);
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    if (exceeded) {
        lua_pop(state, 1);
        lua_pushnil(state);
    }
    return 1;
}

// Resetting both members makes a second __gc call (deliberate Lua misuse)
// a no-op.
int literal_gc(lua_State* state) {
    auto* handle = static_cast<LiteralHandle*>(luaL_checkudata(state, 1, literal_handle_metatable));
    handle->owner.reset();
    handle->value = producer::LiteralValue{};
    return 0;
}

int source_ticket_status_emit(lua_State* state, void* data) {
    const auto& current = *static_cast<const producer::SourceTicketStatus*>(data);
    lua_createtable(state, 0, 10);
    push_string_field(state, -1, "state", current.state);
    push_string_field(state, -1, "stage", current.stage);
    push_string_field(state, -1, "sourceName", current.source_name);
    lua_pushnumber(state, current.progress);
    lua_setfield(state, -2, "progress");
    lua_pushboolean(state, current.can_cancel);
    lua_setfield(state, -2, "canCancel");
    lua_pushboolean(state, current.icon_available);
    lua_setfield(state, -2, "iconAvailable");
    push_error_field(state, -1, "error", current.error);
    push_error_field(state, -1, "diagnostic", current.diagnostic);
    if (current.version_id)
        push_string_field(state, -1, "versionId", *current.version_id);
    else {
        lua_pushnil(state);
        lua_setfield(state, -2, "versionId");
    }
    if (current.descriptor) {
        const auto& descriptor = *current.descriptor;
        lua_createtable(state, 0, 7);
        const int output = lua_gettop(state);
        push_string_field(state, output, "versionId", descriptor.version_id);
        push_string_field(state, output, "romSha1", descriptor.rom_sha1);
        push_string_field(state, output, "kind", descriptor.kind);
        if (descriptor.path)
            push_string_field(state, output, "path", *descriptor.path);
        else {
            lua_pushboolean(state, 0);
            lua_setfield(state, output, "path");
        }
        push_string_field(state, output, "displayName", descriptor.display_name);
        if (descriptor.zip_entry)
            push_string_field(state, output, "zipEntry", *descriptor.zip_entry);
        else {
            lua_pushboolean(state, 0);
            lua_setfield(state, output, "zipEntry");
        }
        lua_pushnumber(state, static_cast<lua_Number>(descriptor.size));
        lua_setfield(state, output, "size");
        lua_setfield(state, -2, "descriptor");
    } else {
        lua_pushnil(state);
        lua_setfield(state, -2, "descriptor");
    }
    return 1;
}

int source_ticket_status(lua_State* state) {
    EmitContext context{&source_ticket_status_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::SourceTicketStatus>(
        check_source_ticket(state, 1)->value.status());
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int source_ticket_stage_managed(lua_State* state) {
    SourceTicketUserdata* ticket = check_source_ticket(state, 1);
    std::optional<Error> failure;
    {
        auto paths = LuaReader::read(state, 2);
        if (!paths || !producer::operation_detail::exact_fields(
                          paths.value(), {"canonical", "stage", "backup", "member", "icon",
                                          "iconStage", "iconBackup"})) {
            failure = Error{ErrorCode::invalid_input, "managed stage paths are malformed"};
        } else {
            auto canonical = string_field(paths.value(), "canonical");
            auto stage = string_field(paths.value(), "stage");
            auto backup = string_field(paths.value(), "backup");
            auto member = string_field(paths.value(), "member");
            const auto optional_path = [&paths](const char* name,
                                                std::optional<std::string>& output) {
                const auto* value = field(paths.value(), name);
                if (value == nullptr)
                    return false;
                if (value->is_boolean() && !value->as_boolean())
                    return true;
                if (!value->is_string() || value->as_string().empty())
                    return false;
                output = value->as_string();
                return true;
            };
            producer::ManagedStagePaths request;
            if (!canonical || !stage || !backup || !member ||
                !optional_path("icon", request.icon) ||
                !optional_path("iconStage", request.icon_stage) ||
                !optional_path("iconBackup", request.icon_backup)) {
                failure =
                    Error{ErrorCode::invalid_input, "managed stage paths have invalid values"};
            } else {
                request.canonical = canonical.value();
                request.stage = stage.value();
                request.backup = backup.value();
                request.member = member.value();
                auto staged = ticket->value.stage_managed(std::move(request));
                if (!staged)
                    failure = staged.error();
            }
        }
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    lua_pushboolean(state, 1);
    return 1;
}

int source_ticket_cancel(lua_State* state) {
    std::optional<Error> failure;
    {
        auto cancelled = check_source_ticket(state, 1)->value.cancel();
        if (!cancelled)
            failure = cancelled.error();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

int source_ticket_commit(lua_State* state) {
    auto* permit = check_import_permit(state, 2);
    std::optional<Error> failure;
    if (!permit->value) {
        failure = Error{ErrorCode::invalid_input, "import permit was already consumed"};
    } else {
        auto committed = check_source_ticket(state, 1)->value.commit(std::move(*permit->value));
        permit->value.reset();
        if (!committed)
            failure = committed.error();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    lua_pushboolean(state, 1);
    return 1;
}

int producer_source_permit(lua_State* state) {
    auto* userdata = check_producer(state, 1);
    SourceTicketUserdata* ticket = check_source_ticket(state, 2);
    const producer::Barrier* barrier = nullptr;
    if (lua_type(state, 3) != LUA_TNONE && lua_type(state, 3) != LUA_TNIL)
        barrier = &check_barrier(state, 3)->value;
    // Stage the permit userdata before the native call: a Lua
    // allocation failure after a permit was minted would lose it.
    auto* memory = lua_newuserdata(state, sizeof(ImportPermitUserdata));
    new (memory) ImportPermitUserdata{};
    luaL_getmetatable(state, import_permit_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    {
        auto result = userdata->value->source_permit(ticket->value, barrier);
        if (!result)
            failure = result.error();
        else
            static_cast<ImportPermitUserdata*>(memory)->value = std::move(result).value();
    }
    if (failure) {
        lua_pop(state, 1);
        return raise_error(state, std::move(*failure));
    }
    return 1;
}

int take_source_emit(lua_State* state, void* data) {
    auto& taken = *static_cast<rom::VerifiedCartridge*>(data);
    lua_createtable(state, 0, 2);
    push_verified_source(state, std::move(taken.source));
    lua_setfield(state, -2, "source");
    const auto& descriptor = taken.descriptor;
    lua_createtable(state, 0, 7);
    const int output = lua_gettop(state);
    push_string_field(state, output, "versionId", descriptor.version_id);
    push_string_field(state, output, "romSha1", descriptor.rom_sha1);
    push_string_field(state, output, "kind", descriptor.kind);
    if (descriptor.path)
        push_string_field(state, output, "path", *descriptor.path);
    else {
        lua_pushboolean(state, 0);
        lua_setfield(state, output, "path");
    }
    push_string_field(state, output, "displayName", descriptor.display_name);
    if (descriptor.zip_entry)
        push_string_field(state, output, "zipEntry", *descriptor.zip_entry);
    else {
        lua_pushboolean(state, 0);
        lua_setfield(state, output, "zipEntry");
    }
    lua_pushnumber(state, static_cast<lua_Number>(descriptor.size));
    lua_setfield(state, output, "size");
    lua_setfield(state, -2, "descriptor");
    return 1;
}

int source_ticket_take_source(lua_State* state) {
    EmitContext context{&take_source_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    std::optional<Error> failure;
    std::unique_ptr<rom::VerifiedCartridge> holder;
    {
        auto taken = check_source_ticket(state, 1)->value.take_source();
        if (!taken)
            failure = taken.error();
        else
            holder = std::make_unique<rom::VerifiedCartridge>(std::move(taken).value());
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

// Pushes a fresh RuntimeData, disposing it if the push raises so
// the raw allocation cannot leak across a Lua unwind.
void push_runtime_data(lua_State* state, storage::ImmutableBuffer buffer) {
    struct Holder final {
        explicit Holder(RuntimeData* holder_value) : value(holder_value) {}
        RuntimeData* value;
        ~Holder() {
            if (value != nullptr) {
                value->release();
            }
        }
        Holder(const Holder&) = delete;
        Holder& operator=(const Holder&) = delete;
        Holder(Holder&&) = delete;
        Holder& operator=(Holder&&) = delete;
    };
    Holder holder{new RuntimeData(std::move(buffer))};
    love::luax_pushtype(state, holder.value);
    holder.value->release();
    holder.value = nullptr;
}

void push_runtime_data(lua_State* state, storage::StoredBlob stored) {
    struct Holder final {
        explicit Holder(RuntimeData* holder_value) : value(holder_value) {}
        RuntimeData* value;
        ~Holder() {
            if (value != nullptr) {
                value->release();
            }
        }
        Holder(const Holder&) = delete;
        Holder& operator=(const Holder&) = delete;
        Holder(Holder&&) = delete;
        Holder& operator=(Holder&&) = delete;
    };
    Holder holder{new RuntimeData(std::move(stored))};
    love::luax_pushtype(state, holder.value);
    holder.value->release();
    holder.value = nullptr;
}

int take_icon_emit(lua_State* state, void* data) {
    const auto& taken = *static_cast<const producer::SourceIcon*>(data);
    if (taken.png) {
        push_runtime_data(state, *taken.png);
    } else {
        lua_pushnil(state);
    }
    if (taken.diagnostic) {
        lua_createtable(state, 0, 2);
        lua_pushstring(state, error_code_name(taken.diagnostic->code));
        lua_setfield(state, -2, "code");
        lua_pushlstring(state, taken.diagnostic->context.data(), taken.diagnostic->context.size());
        lua_setfield(state, -2, "message");
    } else {
        lua_pushnil(state);
    }
    return 2;
}

int source_ticket_take_icon(lua_State* state) {
    EmitContext context{&take_icon_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    std::optional<Error> failure;
    std::unique_ptr<producer::SourceIcon> holder;
    {
        auto taken = check_source_ticket(state, 1)->value.take_icon();
        if (!taken)
            failure = taken.error();
        else
            holder = std::make_unique<producer::SourceIcon>(std::move(taken).value());
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    const int results = emit_holder_result<producer::SourceIcon, 2>(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int inspection_ticket_gc(lua_State* state) {
    return finalize_userdata<InspectionTicketUserdata>(state, inspection_ticket_metatable);
}

int inspection_ticket_status(lua_State* state) {
    EmitContext context{&state_error_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<producer::InspectionTicketStatus>(
        check_inspection_ticket(state, 1)->value.status());
    return emit_state_error(state, context, holder, &producer::InspectionTicketStatus::error);
}

int inspection_ticket_cancel(lua_State* state) {
    lua_pushboolean(state, check_inspection_ticket(state, 1)->value.cancel());
    return 1;
}

int inspection_ticket_take(lua_State* state) {
    EmitContext context{&inspection_take_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    std::optional<Error> failure;
    std::unique_ptr<rom::SourceInspectionResult> holder;
    {
        auto taken = check_inspection_ticket(state, 1)->value.take();
        if (!taken)
            failure = taken.error();
        else
            holder = std::make_unique<rom::SourceInspectionResult>(std::move(taken).value());
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int barrier_gc(lua_State* state) {
    return finalize_userdata<BarrierUserdata>(state, barrier_metatable);
}

int source_gc(lua_State* state) {
    return finalize_userdata<SourceUserdata>(state, source_metatable);
}

int store_gc(lua_State* state) { return finalize_userdata<StoreUserdata>(state, store_metatable); }

int session_store(lua_State* state) {
    // Stage the userdata before the native store call: a Lua
    // allocation failure here refuses the call instead of losing
    // an already-created store handle across the unwind.
    auto* memory = lua_newuserdata(state, sizeof(StoreUserdata));
    new (memory) StoreUserdata{};
    luaL_getmetatable(state, store_metatable);
    lua_setmetatable(state, -2);
    bool absent = false;
    {
        auto session = check_session(state, 1)->value;
        auto store = session->store();
        if (store == nullptr)
            absent = true;
        else
            static_cast<StoreUserdata*>(memory)->value = std::move(store);
    }
    if (absent) {
        lua_pop(state, 1);
        lua_pushnil(state);
    }
    return 1;
}

int string_emit(lua_State* state, void* data) {
    const auto& value = *static_cast<const std::string*>(data);
    lua_pushlstring(state, value.data(), value.size());
    return 1;
}

int store_version_id(lua_State* state) {
    EmitContext context{&string_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<std::string>(check_store(state, 1)->value->version_id());
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int store_source_id(lua_State* state) {
    EmitContext context{&string_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<std::string>(check_store(state, 1)->value->source_id());
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int resolve_asset_emit(lua_State* state, void* data) {
    const auto& reference = *static_cast<const std::optional<storage::StoreReference>*>(data);
    if (!reference) {
        lua_pushnil(state);
        return 1;
    }
    lua_createtable(state, 0, 8);
    const int result = lua_gettop(state);
    push_string_field(state, result, "sourceId", reference->source_id);
    push_string_field(state, result, "contentId", reference->content_id);
    push_string_field(state, result, "path", reference->path);
    lua_pushnumber(state, static_cast<lua_Number>(reference->size));
    lua_setfield(state, result, "size");
    lua_pushinteger(state, static_cast<lua_Integer>(reference->method));
    lua_setfield(state, result, "method");
    lua_pushnumber(state, static_cast<lua_Number>(reference->unsigned_crc32));
    lua_setfield(state, result, "unsignedCrc32");
    push_runtime_data(state, reference->body);
    lua_setfield(state, result, "body");
    return 1;
}

int store_resolve_asset(lua_State* state) {
    StoreUserdata* store = check_store(state, 1);
    const char* path = luaL_checkstring(state, 2);
    EmitContext context{&resolve_asset_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder =
        std::make_unique<std::optional<storage::StoreReference>>(store->value->resolve_asset(path));
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int string_list_emit(lua_State* state, void* data) {
    const auto& paths = *static_cast<const std::vector<std::string>*>(data);
    lua_createtable(state, static_cast<int>(paths.size()), 0);
    for (std::size_t index = 0; index < paths.size(); ++index) {
        lua_pushlstring(state, paths[index].data(), paths[index].size());
        lua_rawseti(state, -2, static_cast<int>(index + 1));
    }
    return 1;
}

int store_paths(lua_State* state) {
    StoreUserdata* store = check_store(state, 1);
    const char* path = luaL_checkstring(state, 2);
    EmitContext context{&string_list_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<std::vector<std::string>>(store->value->paths(path));
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int store_directory_items(lua_State* state) {
    StoreUserdata* store = check_store(state, 1);
    const char* path = luaL_checkstring(state, 2);
    EmitContext context{&string_list_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder =
        std::make_unique<std::vector<std::string>>(store->value->get_directory_items(path));
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int store_exists(lua_State* state) {
    StoreUserdata* store = check_store(state, 1);
    const char* first = luaL_checkstring(state, 2);
    const char* second = luaL_checkstring(state, 3);
    lua_pushboolean(state, store->value->exists(first, second));
    return 1;
}

int store_info_emit(lua_State* state, void* data) {
    const auto& info = *static_cast<const std::optional<storage::StoreInfo>*>(data);
    if (!info) {
        lua_pushnil(state);
        return 1;
    }
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "type", info->type);
    lua_pushnumber(state, static_cast<lua_Number>(info->size));
    lua_setfield(state, -2, "size");
    return 1;
}

int store_get_info(lua_State* state) {
    StoreUserdata* store = check_store(state, 1);
    const char* path = luaL_checkstring(state, 2);
    EmitContext context{&store_info_emit, nullptr, {}, false};
    stage_protected_emit(state, context);
    auto holder = std::make_unique<std::optional<storage::StoreInfo>>(store->value->get_info(path));
    const int results = emit_holder_result(state, context, holder);
    if (results < 0)
        return raise_message(state, std::move(context.failure));
    return results;
}

int store_close(lua_State* state) {
    check_store(state, 1)->value->close();
    return 0;
}

// Runs one staged-userdata producer call: the userdata is staged before
// the body decodes or admits anything, the body returns a Result from
// its own frame (so its owners are destroyed before any raise), and
// this wrapper publishes the value or raises the failure.
template <typename StagedUserdata, typename MakeValue>
int staged_producer_call(lua_State* state, const char* metatable_name, MakeValue&& make_value) {
    void* memory = lua_newuserdata(state, sizeof(StagedUserdata));
    new (memory) StagedUserdata{};
    luaL_getmetatable(state, metatable_name);
    lua_setmetatable(state, -2);
    auto result = make_value();
    if (!result) {
        auto failure = result.error();
        lua_pop(state, 1);
        return raise_error(state, std::move(failure));
    }
    static_cast<StagedUserdata*>(memory)->value = std::move(result).value();
    return 1;
}

bool valid_source_admission_shape(const producer::InputValue& input_value, bool located,
                                  bool has_zip_entry) {
    if (located) {
        return has_zip_entry
                   ? producer::operation_detail::exact_fields(
                         input_value, {"kind", "locator", "displayName", "format", "zipEntry"})
                   : producer::operation_detail::exact_fields(
                         input_value, {"kind", "locator", "displayName", "format"});
    }
    return has_zip_entry ? producer::operation_detail::exact_fields(
                               input_value, {"kind", "data", "displayName", "format", "zipEntry"})
                         : producer::operation_detail::exact_fields(
                               input_value, {"kind", "data", "displayName", "format"});
}

bool valid_source_admission_fields(const producer::InputValue* kind,
                                   const producer::InputValue* data,
                                   const producer::InputValue* display_name,
                                   const producer::InputValue* format,
                                   const producer::InputValue* zip_entry_value, bool located,
                                   bool has_zip_entry) {
    return !(kind == nullptr || !kind->is_string() ||
             kind->as_string() != (located ? "located" : "bytes") || data == nullptr ||
             (!located && !data->is_string() && !data->is_bytes()) ||
             (located && !data->is_table()) || display_name == nullptr ||
             !display_name->is_string() || display_name->as_string().empty() || format == nullptr ||
             !format->is_string() ||
             (format->as_string() != "nds" && format->as_string() != "zip") ||
             (has_zip_entry && (zip_entry_value == nullptr || !zip_entry_value->is_string())) ||
             (format->as_string() == "nds" && has_zip_entry));
}

Result<std::optional<producer::SourceInput>> parse_source_locator(const producer::InputValue& data,
                                                                  bool has_dropped_file) {
    using ResultT = Result<std::optional<producer::SourceInput>>;
    auto locator_kind = string_field(data, "kind");
    if (!locator_kind) {
        return ResultT::failure(Error{ErrorCode::invalid_input, "source locator kind is invalid"});
    }
    if (locator_kind.value() == "external_path" &&
        producer::operation_detail::exact_fields(data, {"kind", "path"})) {
        auto path = string_field(data, "path");
        if (!path || path.value().empty()) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "external source path is invalid"});
        }
        return ResultT::success(producer::ExternalPath{path.value()});
    }
    if (locator_kind.value() == "owned_temporary" &&
        producer::operation_detail::exact_fields(data, {"kind", "relativePath"})) {
        auto path = string_field(data, "relativePath");
        if (!path || path.value().empty()) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "owned temporary source path is invalid"});
        }
        return ResultT::success(producer::OwnedTemporary{path.value()});
    }
    if (locator_kind.value() == "managed_archive" &&
        producer::operation_detail::exact_fields(data, {"kind", "relativePath"})) {
        auto path = string_field(data, "relativePath");
        if (!path || path.value().empty()) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "managed archive source path is invalid"});
        }
        return ResultT::success(producer::ManagedArchive{path.value()});
    }
    if (locator_kind.value() == "dropped_file" &&
        producer::operation_detail::exact_fields(data, {"kind", "file"}) && has_dropped_file) {
        return ResultT::success(producer::DroppedFile{});
    }
    return ResultT::failure(
        Error{ErrorCode::invalid_input, "source locator kind or fields are unsupported"});
}

Result<storage::ImmutableBuffer> read_source_bytes(ProducerUserdata* userdata,
                                                   const producer::InputValue& data) {
    using ResultT = Result<storage::ImmutableBuffer>;
    if (data.is_bytes()) {
        const auto& bytes = data.as_bytes();
        if (!bytes->ensure_charge(userdata->value->accounting(), storage::ByteCategory::source)) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "input byte accounting overflow"});
        }
        return ResultT::success(bytes);
    }
    const std::string& text = data.as_string();
    auto builder = storage::BufferBuilder::create(text.size(), userdata->value->accounting(),
                                                  storage::ByteCategory::source);
    if (!builder) {
        return ResultT::failure(builder.error());
    }
    auto appended = builder.value().append(std::as_bytes(std::span(text)));
    if (!appended) {
        return ResultT::failure(appended.error());
    }
    auto sealed = std::move(builder).value().seal();
    if (!sealed) {
        return ResultT::failure(sealed.error());
    }
    return ResultT::success(std::move(sealed).value());
}

Result<std::vector<rom::CartridgeVersion>>
parse_source_catalog(const producer::InputValue& catalog_value) {
    using ResultT = Result<std::vector<rom::CartridgeVersion>>;
    const auto& catalog_table = catalog_value.as_table();
    std::vector<std::pair<std::int64_t, const producer::InputValue*>> ordered;
    ordered.reserve(catalog_table.keys.size());
    for (std::size_t index = 0; index < catalog_table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&catalog_table.keys[index]);
        if (position == nullptr || *position <= 0) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "source catalog must be a dense sequence"});
        }
        ordered.emplace_back(*position, &catalog_table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<rom::CartridgeVersion> catalog;
    catalog.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1) ||
            !producer::operation_detail::exact_fields(
                *ordered[index].second,
                {"id", "label", "displayName", "sha1", "gameCode", "expectedSize"})) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "source catalog record is invalid"});
        }
        const auto& record = *ordered[index].second;
        auto id = string_field(record, "id");
        auto sha1 = string_field(record, "sha1");
        auto game_code = string_field(record, "gameCode");
        auto expected_size = integer_field(record, "expectedSize");
        const auto* label = field(record, "label");
        const auto* edition_name = field(record, "displayName");
        if (!id || !sha1 || !game_code || !expected_size || label == nullptr ||
            !label->is_string() || edition_name == nullptr || !edition_name->is_string()) {
            return ResultT::failure(
                Error{ErrorCode::invalid_input, "source catalog record is incomplete"});
        }
        catalog.push_back(rom::CartridgeVersion{id.value(), sha1.value(), game_code.value(),
                                                expected_size.value(), label->as_string(),
                                                edition_name->as_string()});
    }
    return ResultT::success(std::move(catalog));
}

Result<producer::SourceTicket> producer_begin_source_value(ProducerUserdata* userdata,
                                                           lua_State* state,
                                                           const char* expected_version_text) {
    const auto return_failure = [](Error error) {
        return Result<producer::SourceTicket>::failure(std::move(error));
    };
    auto input = read_source_argument(state, 2);
    auto catalog_value = LuaReader::read(state, 3);
    if (!input || !catalog_value) {
        return return_failure(!input ? input.error() : catalog_value.error());
    }
    SourceArgument source_argument = std::move(input).value();
    const auto& input_value = source_argument.value;
    const bool has_zip_entry = field(input_value, "zipEntry") != nullptr;
    const auto* input_kind = field(input_value, "kind");
    const bool located =
        input_kind != nullptr && input_kind->is_string() && input_kind->as_string() == "located";
    const bool valid_shape = valid_source_admission_shape(input_value, located, has_zip_entry);
    if (!valid_shape || !catalog_value.value().is_table()) {
        return return_failure(
            Error{ErrorCode::invalid_input, "source admission input or catalog is malformed"});
    }
    const auto* kind = field(input_value, "kind");
    const auto* data = field(input_value, located ? "locator" : "data");
    const auto* display_name = field(input_value, "displayName");
    const auto* format = field(input_value, "format");
    const auto* zip_entry_value = field(input_value, "zipEntry");
    if (!valid_source_admission_fields(kind, data, display_name, format, zip_entry_value, located,
                                       has_zip_entry)) {
        return return_failure(Error{ErrorCode::invalid_input, "source admission input is invalid"});
    }
    storage::ImmutableBuffer source_bytes;
    std::optional<producer::SourceInput> source_input;
    if (located) {
        auto parsed_locator = parse_source_locator(*data, source_argument.dropped_file != nullptr);
        if (!parsed_locator) {
            return return_failure(parsed_locator.error());
        }
        source_input = std::move(parsed_locator).value();
    } else {
        auto parsed_bytes = read_source_bytes(userdata, *data);
        if (!parsed_bytes) {
            return return_failure(parsed_bytes.error());
        }
        source_bytes = std::move(parsed_bytes).value();
    }
    auto parsed_catalog = parse_source_catalog(catalog_value.value());
    if (!parsed_catalog) {
        return return_failure(parsed_catalog.error());
    }
    std::vector<rom::CartridgeVersion> catalog = std::move(parsed_catalog).value();
    std::optional<std::string> expected_version_id;
    if (expected_version_text != nullptr && expected_version_text[0] != '\0')
        expected_version_id = expected_version_text;
    if (source_argument.dropped_file != nullptr) {
        source_input = producer::DroppedFile{retain_dropped_file(source_argument.dropped_file)};
    }
    auto ticket = [&]() -> Result<producer::SourceTicket> {
        std::optional<std::string> zip_entry =
            zip_entry_value == nullptr ? std::nullopt
                                       : std::optional<std::string>(zip_entry_value->as_string());
        if (!located) {
            return userdata->value->begin_source(
                std::move(source_bytes), std::move(catalog), std::move(expected_version_id),
                display_name->as_string(), format->as_string(), std::move(zip_entry));
        }
        if (!source_input) {
            return Result<producer::SourceTicket>::failure(
                Error{ErrorCode::invalid_input, "source locator is missing"});
        }
        return userdata->value->begin_source(
            std::move(source_input).value(), std::move(catalog), std::move(expected_version_id),
            display_name->as_string(), format->as_string(), std::move(zip_entry));
    }();
    if (!ticket)
        return return_failure(ticket.error());
    return Result<producer::SourceTicket>::success(std::move(ticket).value());
}

int producer_begin_source(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    const char* expected_version_text = nullptr;
    if (lua_type(state, 4) != LUA_TNONE && lua_type(state, 4) != LUA_TNIL)
        expected_version_text = luaL_checkstring(state, 4);
    // Stage the ticket userdata before any owning decode or the
    // irreversible native admission: a Lua allocation failure
    // refuses the call instead of losing an admitted ticket.
    return staged_producer_call<SourceTicketUserdata>(state, source_ticket_metatable, [&] {
        return producer_begin_source_value(userdata, state, expected_version_text);
    });
}

Result<producer::InspectionTicket>
producer_inspect_source_value(ProducerUserdata* userdata, lua_State* state,
                              const rom::SourceOwner& source_owner) {
    const auto return_failure = [](Error error) {
        return Result<producer::InspectionTicket>::failure(std::move(error));
    };
    auto request = LuaReader::read(state, 3);
    if (!request || !request.value().is_table()) {
        return return_failure(
            Error{ErrorCode::invalid_input, "source inspection request is malformed"});
    }
    auto kind = string_field(request.value(), "kind");
    const auto checked_id = [](const producer::InputValue* value) -> std::optional<std::uint32_t> {
        if (value == nullptr || !value->is_number() || value->as_number() < 0 ||
            std::trunc(value->as_number()) != value->as_number() ||
            value->as_number() > std::numeric_limits<std::uint32_t>::max())
            return std::nullopt;
        return static_cast<std::uint32_t>(value->as_number());
    };
    if (!kind) {
        return return_failure(
            Error{ErrorCode::invalid_input, "source inspection query kind is malformed"});
    }
    rom::SourceInspectionQuery query{};
    if (kind.value() == "file" || kind.value() == "narc") {
        if (!producer::operation_detail::exact_fields(request.value(), {"kind", "fileId"})) {
            return return_failure(
                Error{ErrorCode::invalid_input, "source inspection request is malformed"});
        }
        const auto file_id = checked_id(field(request.value(), "fileId"));
        if (!file_id) {
            return return_failure(Error{ErrorCode::invalid_input,
                                        "source inspection requires a zero-based FAT file id"});
        }
        query.file_id = *file_id;
        query.kind = kind.value() == "file" ? rom::SourceInspectionQuery::Kind::file
                                            : rom::SourceInspectionQuery::Kind::narc;
    } else if (kind.value() == "member") {
        if (!producer::operation_detail::exact_fields(request.value(),
                                                      {"kind", "fileId", "memberId", "detail"})) {
            return return_failure(
                Error{ErrorCode::invalid_input, "source inspection request is malformed"});
        }
        const auto* member_id = field(request.value(), "memberId");
        const auto* detail = field(request.value(), "detail");
        const auto file_id = checked_id(field(request.value(), "fileId"));
        const auto checked_member = checked_id(member_id);
        if (!file_id || !checked_member || detail == nullptr || !detail->is_boolean()) {
            return return_failure(Error{ErrorCode::invalid_input,
                                        "member inspection requires a member ID and detail flag"});
        }
        query.file_id = *file_id;
        query.kind = rom::SourceInspectionQuery::Kind::member;
        query.member_id = *checked_member;
        query.detail = detail->as_boolean();
    } else if (kind.value() == "arm9") {
        if (!producer::operation_detail::exact_fields(request.value(), {"kind"})) {
            return return_failure(
                Error{ErrorCode::invalid_input, "ARM9 inspection request is malformed"});
        }
        query.kind = rom::SourceInspectionQuery::Kind::arm9;
    } else if (kind.value() == "overlay") {
        if (!producer::operation_detail::exact_fields(request.value(),
                                                      {"kind", "cpu", "overlayId"})) {
            return return_failure(
                Error{ErrorCode::invalid_input, "overlay inspection request is malformed"});
        }
        auto cpu = string_field(request.value(), "cpu");
        const auto overlay_id = checked_id(field(request.value(), "overlayId"));
        if (!cpu || !overlay_id) {
            return return_failure(
                Error{ErrorCode::invalid_input,
                      "overlay inspection requires a CPU and zero-based overlay ID"});
        }
        query.kind = rom::SourceInspectionQuery::Kind::overlay;
        query.cpu = std::move(cpu).value();
        query.overlay_id = *overlay_id;
    } else if (kind.value() == "cartridge") {
        if (!producer::operation_detail::exact_fields(request.value(), {"kind"})) {
            return return_failure(
                Error{ErrorCode::invalid_input, "cartridge inspection request is malformed"});
        }
        query.kind = rom::SourceInspectionQuery::Kind::cartridge;
    } else {
        {
            return return_failure(
                Error{ErrorCode::invalid_input, "source inspection query kind is unsupported"});
        }
    }
    auto ticket = userdata->value->inspect_source(source_owner, query);
    if (!ticket) {
        return return_failure(ticket.error());
    }
    return Result<producer::InspectionTicket>::success(std::move(ticket).value());
}

int producer_inspect_source(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    auto* source = check_source(state, 2);
    // Stage the inspection-ticket userdata before decoding or the
    // native call, so a Lua allocation failure cannot lose a
    // started inspection.
    return staged_producer_call<InspectionTicketUserdata>(state, inspection_ticket_metatable, [&] {
        return producer_inspect_source_value(userdata, state, source->value);
    });
}

int session_gc(lua_State* state) {
    return finalize_userdata<SessionUserdata>(state, session_metatable);
}

Result<std::shared_ptr<producer::Session>>
producer_select_value(ProducerUserdata* userdata, lua_State* state, const char* mode_text,
                      bool has_binding, bool has_restore) {
    const auto return_failure = [](Error error) {
        return Result<std::shared_ptr<producer::Session>>::failure(std::move(error));
    };
    auto accounting = std::make_shared<storage::ByteAccounting>();
    auto value = LuaReader::read(state, 2);
    if (!value) {
        return return_failure(value.error());
    }
    auto profile = producer::decode_profile(value.value(), accounting);
    if (!profile) {
        return return_failure(profile.error());
    }
    std::optional<producer::SourceBinding> binding;
    if (has_binding) {
        auto binding_value = LuaReader::read(state, 3);
        if (!binding_value || !binding_value.value().is_table()) {
            return return_failure(
                Error{ErrorCode::invalid_input, "source binding must be a table or nil"});
        }
        if (binding_value.value().as_table().keys.empty()) {
            // Empty table means no binding.
        } else {
            auto kind = string_field(binding_value.value(), "kind");
            if (!kind) {
                return return_failure(kind.error());
            }
            if (kind.value() == "managed_archive") {
                if (!producer::operation_detail::exact_fields(
                        binding_value.value(), {"kind", "relativePath", "romSha1", "zipEntry"})) {
                    return return_failure(
                        Error{ErrorCode::invalid_input,
                              "managed archive binding has unknown or missing fields"});
                }
                auto path = string_field(binding_value.value(), "relativePath");
                auto sha1 = string_field(binding_value.value(), "romSha1");
                auto entry = string_field(binding_value.value(), "zipEntry");
                if (!path || !sha1 || !entry) {
                    return return_failure(
                        Error{ErrorCode::invalid_input, "managed archive binding is invalid"});
                }
                binding =
                    producer::ManagedArchiveBinding{path.value(), sha1.value(), entry.value()};
            } else if (kind.value() == "external_path") {
                if (!producer::operation_detail::exact_fields(binding_value.value(),
                                                              {"kind", "path", "zipEntry"})) {
                    return return_failure(
                        Error{ErrorCode::invalid_input,
                              "external path binding has unknown or missing fields"});
                }
                auto path = string_field(binding_value.value(), "path");
                const auto* entry = field(binding_value.value(), "zipEntry");
                if (!path || entry == nullptr || (!entry->is_string() && !entry->is_boolean())) {
                    return return_failure(
                        Error{ErrorCode::invalid_input, "external path binding is invalid"});
                }
                binding = producer::ExternalPathBinding{
                    path.value(), entry->is_string()
                                      ? std::variant<bool, std::string>(entry->as_string())
                                      : std::variant<bool, std::string>(entry->as_boolean())};
            } else {
                {
                    return return_failure(
                        Error{ErrorCode::invalid_input, "source binding kind is invalid"});
                }
            }
        }
    }
    const producer::Mode mode = std::string_view(mode_text) == "interactive"
                                    ? producer::Mode::interactive
                                    : producer::Mode::batch;
    if (std::string_view(mode_text) != "interactive" && std::string_view(mode_text) != "batch") {
        return return_failure(Error{ErrorCode::invalid_input, "producer mode is invalid"});
    }
    producer::Restore restore;
    if (has_restore) {
        auto restore_value = LuaReader::read(state, 5);
        if (!restore_value) {
            return return_failure(restore_value.error());
        }
        auto decoded = producer::decode_restore(restore_value.value());
        if (!decoded) {
            return return_failure(decoded.error());
        }
        restore = std::move(decoded).value();
    }
    auto selected = userdata->value->select(std::move(profile).value(), std::move(binding), mode,
                                            std::move(restore), accounting);
    if (!selected) {
        return return_failure(selected.error());
    }
    return Result<std::shared_ptr<producer::Session>>::success(std::move(selected).value());
}

int producer_select(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    const char* mode_text = "batch";
    if (lua_type(state, 4) != LUA_TNONE && lua_type(state, 4) != LUA_TNIL)
        mode_text = luaL_checkstring(state, 4);
    // Capture optional-argument presence before staging: the staged
    // userdata occupies the next stack slot, so a trailing index
    // checked afterwards would read it instead of LUA_TNONE.
    const bool has_binding = lua_type(state, 3) != LUA_TNONE && lua_type(state, 3) != LUA_TNIL;
    const bool has_restore = lua_type(state, 5) != LUA_TNONE && lua_type(state, 5) != LUA_TNIL;
    // Stage the session userdata before decode and the irreversible
    // native selection: a Lua allocation failure after selection
    // must never lose the committed session handle.
    return staged_producer_call<SessionUserdata>(state, session_metatable, [&] {
        return producer_select_value(userdata, state, mode_text, has_binding, has_restore);
    });
}

int producer_shutdown(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    if (!userdata->value)
        return 0;
    std::optional<Error> failure;
    {
        auto result = userdata->value->shutdown();
        if (!result)
            failure = result.error();
    }
    if (failure)
        return raise_error(state, std::move(*failure));
    return 0;
}

int producer_gc(lua_State* state) {
    // Bypass check_producer: finalization must stay idempotent on an
    // already-empty userdata instead of raising CLOSED.
    ProducerUserdata* userdata =
        static_cast<ProducerUserdata*>(luaL_checkudata(state, 1, producer_metatable));
    if (userdata->value)
        static_cast<void>(userdata->value->shutdown());
    std::exchange(userdata->value, {});
    return 0;
}

int new_producer(lua_State* state) {
    auto* memory = lua_newuserdata(state, sizeof(ProducerUserdata));
    auto* userdata = std::construct_at(static_cast<ProducerUserdata*>(memory));
    luaL_getmetatable(state, producer_metatable);
    lua_setmetatable(state, -2);

    char failure[512]{};
    try {
        auto* filesystem =
            love::Module::getInstance<love::filesystem::Filesystem>(love::Module::M_FILESYSTEM);
        auto* image = love::Module::getInstance<love::image::Image>(love::Module::M_IMAGE);
        auto host = create_host_io(filesystem, image);
        if (!host) {
            std::snprintf(failure, sizeof(failure), "%s", host.error().context.c_str());
        } else {
            userdata->value = std::make_shared<producer::Producer>(std::move(host).value());
        }
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception& error) {
        std::snprintf(failure, sizeof(failure), "%s", error.what());
    } catch (...) {
        std::snprintf(failure, sizeof(failure), "%s", "native producer creation failed");
    }
    if (failure[0] != '\0')
        return luaL_error(state, "%s", failure);
    return 1;
}

const luaL_Reg producer_methods[] = {
    {"select", producer_select},
    {"beginSource", producer_begin_source},
    {"sourcePermit", producer_source_permit},
    {"inspectSource", producer_inspect_source},
    {"shutdown", producer_shutdown},
    {nullptr, nullptr},
};

const luaL_Reg inspection_ticket_methods[] = {
    {"status", inspection_ticket_status},
    {"cancel", inspection_ticket_cancel},
    {"take", inspection_ticket_take},
    {nullptr, nullptr},
};

const luaL_Reg source_ticket_methods[] = {
    {"status", source_ticket_status},
    {"cancel", source_ticket_cancel},
    {"stageManaged", source_ticket_stage_managed},
    {"commit", source_ticket_commit},
    {"takeSource", source_ticket_take_source},
    {"takeIcon", source_ticket_take_icon},
    {nullptr, nullptr},
};

const luaL_Reg session_methods[] = {
    {"status", session_status},
    {"request", session_request},
    {"observe", session_observe},
    {"committed", session_committed},
    {"lookup", session_lookup},
    {"leaf", session_leaf},
    {"result", session_result},
    {"literal", session_literal},
    {"store", session_store},
    {"statistics", session_statistics},
    {"declare", session_declare},
    {"demand", session_demand},
    {"setSweep", session_set_sweep},
    {"poll", session_poll},
    {"finalize", session_finalize},
    {"failBuild", session_fail_build},
    {"failures", session_failures},
    {"sealScopes", session_seal_scopes},
    {"recordFirstPlay", session_record_first_play},
    {"offerSource", session_offer_source},
    {"checkBootSource", session_check_boot_source},
    {"setLoading", session_set_loading},
    {"flush", session_flush},
    {"snapshotStatus", session_snapshot_status},
    {"retire", session_retire},
    {"quiesce", session_quiesce},
    {"barrierStatus", session_barrier_status},
    {nullptr, nullptr},
};

const luaL_Reg store_methods[] = {
    {"versionId", store_version_id},
    {"sourceId", store_source_id},
    {"resolveAsset", store_resolve_asset},
    {"paths", store_paths},
    {"getDirectoryItems", store_directory_items},
    {"exists", store_exists},
    {"getInfo", store_get_info},
    {"close", store_close},
    {nullptr, nullptr},
};

} // namespace

namespace {

struct DispatchContext final {
    int (*method)(lua_State*) = nullptr;
    std::array<char, 1024> failure{};
    bool failed = false;
};

// Runs the method under lua_call's one protected trampoline: the
// context arrives as a light-userdata argument (no per-call closure
// allocation), is removed so method indices are unchanged, and
// std::exceptions are copied into the fixed buffer because LuaJIT
// would flatten them crossing lua_pcall. Lua-originated errors
// rethrow untouched for lua_pcall to recover verbatim. Allocation
// failure takes the one fatal path and never unwinds through Lua.
int dispatch_entry(lua_State* state, void* opaque) {
    auto* context = static_cast<DispatchContext*>(opaque);
    lua_remove(state, 1);
    try {
        return context->method(state);
    } catch (const std::bad_alloc&) {
        fatal_allocation_failure();
    } catch (const std::exception& error) {
        std::snprintf(context->failure.data(), context->failure.size(), "%s", error.what());
        context->failed = true;
        return 0;
    } catch (...) {
        throw;
    }
}

} // namespace

// Central guarded dispatch: every registered producer/session/store
// method runs under lua_pcall through the shared protected
// trampoline, so a Lua-originated error reaches the caller verbatim
// (recovered by lua_pcall, then re-raised from this non-owning frame
// with the error object still on the stack top) while a C++
// exception escaping a method body is contained in the fixed buffer
// and converted to a Lua error after the method frame has unwound,
// never crossing the Lua boundary live. Owners inside the method
// are destroyed before any raise here because raise happens after
// dispatch_entry's frame (and the method's) has exited.
static int guarded_dispatch(lua_State* state) {
    using MethodFunction = int (*)(lua_State*);
    // Method function pointers round-trip through Lua light userdata as upvalues.
    // NOLINTNEXTLINE(cppcoreguidelines-pro-type-reinterpret-cast)
    auto* function = reinterpret_cast<MethodFunction>(lua_touserdata(state, lua_upvalueindex(1)));
    DispatchContext context{function, {}, false};
    ProtectedCall call{&dispatch_entry, &context, {}};
    const int argument_count = lua_gettop(state);
    push_protected_trampoline(state);
    lua_insert(state, 1);
    lua_pushlightuserdata(state, &call);
    lua_insert(state, 2);
    const int status = lua_pcall(state, argument_count + 1, LUA_MULTRET, 0);
    if (context.failed) {
        lua_settop(state, 0);
        lua_pushstring(state, context.failure.data());
        return lua_error(state);
    }
    if (status != 0)
        return lua_error(state);
    return lua_gettop(state);
}

static void register_guarded_methods(lua_State* state, const luaL_Reg* methods) {
    for (const luaL_Reg* method = methods; method->name != nullptr; ++method) {
        // Method function pointers round-trip through Lua light userdata as upvalues.
        // NOLINTNEXTLINE(cppcoreguidelines-pro-type-reinterpret-cast)
        lua_pushlightuserdata(state, reinterpret_cast<void*>(method->func));
        lua_pushcclosure(state, guarded_dispatch, 1);
        lua_setfield(state, -2, method->name);
    }
}

void register_producer_binding(lua_State* state, int runtime_table_index) {
    luaL_checktype(state, runtime_table_index, LUA_TTABLE);
    const int absolute_runtime_table_index =
        runtime_table_index > 0 ? runtime_table_index : lua_gettop(state) + runtime_table_index + 1;
    luaL_newmetatable(state, session_metatable);
    lua_pushcfunction(state, session_gc);
    lua_setfield(state, -2, "__gc");
    register_guarded_methods(state, session_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, ticket_metatable);
    lua_pushcfunction(state, ticket_gc);
    lua_setfield(state, -2, "__gc");
    lua_pop(state, 1);

    luaL_newmetatable(state, barrier_metatable);
    lua_pushcfunction(state, barrier_gc);
    lua_setfield(state, -2, "__gc");
    lua_pop(state, 1);

    luaL_newmetatable(state, source_metatable);
    lua_pushcfunction(state, source_gc);
    lua_setfield(state, -2, "__gc");
    lua_pop(state, 1);

    luaL_newmetatable(state, source_ticket_metatable);
    lua_pushcfunction(state, source_ticket_gc);
    lua_setfield(state, -2, "__gc");
    register_guarded_methods(state, source_ticket_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, literal_handle_metatable);
    lua_pushcfunction(state, literal_gc);
    lua_setfield(state, -2, "__gc");
    lua_pop(state, 1);

    luaL_newmetatable(state, result_handle_metatable);
    lua_pushcfunction(state, result_gc);
    lua_setfield(state, -2, "__gc");
    // Plain (unguarded) methods: `get` runs thousands of times per finalizer,
    // and none of them holds an owning object across a raise.
    lua_createtable(state, 0, 3);
    lua_pushcfunction(state, result_get);
    lua_setfield(state, -2, "get");
    lua_pushcfunction(state, result_count);
    lua_setfield(state, -2, "count");
    lua_pushcfunction(state, result_leaf);
    lua_setfield(state, -2, "leaf");
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, import_permit_metatable);
    lua_pushcfunction(state, import_permit_gc);
    lua_setfield(state, -2, "__gc");
    lua_pop(state, 1);

    luaL_newmetatable(state, inspection_ticket_metatable);
    lua_pushcfunction(state, inspection_ticket_gc);
    lua_setfield(state, -2, "__gc");
    register_guarded_methods(state, inspection_ticket_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, store_metatable);
    lua_pushcfunction(state, store_gc);
    lua_setfield(state, -2, "__gc");
    register_guarded_methods(state, store_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, producer_metatable);
    lua_pushcfunction(state, producer_gc);
    lua_setfield(state, -2, "__gc");
    register_guarded_methods(state, producer_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    // Method function pointers round-trip through Lua light userdata as upvalues.
    // NOLINTNEXTLINE(cppcoreguidelines-pro-type-reinterpret-cast)
    lua_pushlightuserdata(state, reinterpret_cast<void*>(new_producer));
    lua_pushcclosure(state, guarded_dispatch, 1);
    lua_setfield(state, absolute_runtime_table_index, "newProducer");
}

namespace lua_producer_detail {
void push_string_field(lua_State* state, int table, const char* name, const std::string& value) {
    table = absolute_lua_index(state, table);
    lua_pushlstring(state, value.data(), value.size());
    lua_setfield(state, table, name);
}

} // namespace lua_producer_detail

void push_verified_source(lua_State* state, rom::SourceOwner source) {
    auto* memory = lua_newuserdata(state, sizeof(SourceUserdata));
    new (memory) SourceUserdata{std::move(source)};
    luaL_getmetatable(state, source_metatable);
    lua_setmetatable(state, -2);
}

} // namespace portemon::runtime::bridge
