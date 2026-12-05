// LÖVE userdata ownership for native producer invocations.
#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/runtime_data.hpp"

#include "runtime/src/bridge/host_io.hpp"
#include "runtime/src/bridge/lua_value.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/producer.hpp"

#include "common/Module.h"
#include "common/runtime.h"
#include "modules/filesystem/Filesystem.h"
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
#include <initializer_list>
#include <limits>
#include <memory>
#include <new>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::bridge {

Result<double> checked_lua_counter(std::uint64_t value) {
    constexpr auto exact_limit = (std::uint64_t{1} << std::numeric_limits<double>::digits) - 1;
    if (value > exact_limit)
        return Result<double>::failure(
            Error{ErrorCode::overflow, "Lua number cannot exactly represent this counter"});
    return Result<double>::success(static_cast<double>(value));
}

namespace {

constexpr const char* producer_metatable = "portemon.runtime.Producer";
constexpr const char* session_metatable = "portemon.runtime.Session";
constexpr const char* ticket_metatable = "portemon.runtime.Ticket";
constexpr const char* barrier_metatable = "portemon.runtime.Barrier";
constexpr const char* source_metatable = "portemon.runtime.VerifiedSource";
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

struct SourceUserdata final {
    rom::SourceOwner value;
};

struct StoreUserdata final {
    std::shared_ptr<storage::StoreHandle> value;
};

const producer::InputValue* field(const producer::InputValue& value, std::string_view name) {
    if (!value.is_table())
        return nullptr;
    const auto& table = value.as_table();
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

int absolute_stack_index(lua_State* state, int index) {
    return index > 0 || index <= LUA_REGISTRYINDEX ? index : lua_gettop(state) + index + 1;
}

bool exact_fields(const producer::InputValue& value,
                  std::initializer_list<std::string_view> expected) {
    if (!value.is_table() || value.as_table().keys.size() != expected.size())
        return false;
    std::vector<std::string_view> seen;
    seen.reserve(expected.size());
    for (const auto& key_value : value.as_table().keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || std::find(expected.begin(), expected.end(), *key) == expected.end() ||
            std::find(seen.begin(), seen.end(), *key) != seen.end())
            return false;
        seen.push_back(*key);
    }
    return true;
}

Result<std::string> string_field(const producer::InputValue& value, std::string_view name) {
    const auto* item = field(value, name);
    if (item == nullptr || !item->is_string())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "profile string field is missing or invalid"});
    return Result<std::string>::success(item->as_string());
}

Result<std::uint64_t> integer_field(const producer::InputValue& value, std::string_view name) {
    const auto* item = field(value, name);
    if (item == nullptr || !item->is_number() || item->as_number() < 1.0 ||
        std::trunc(item->as_number()) != item->as_number() ||
        item->as_number() >= 18446744073709551616.0) {
        return Result<std::uint64_t>::failure(
            Error{ErrorCode::invalid_input, "profile integer field is missing or invalid"});
    }
    return Result<std::uint64_t>::success(static_cast<std::uint64_t>(item->as_number()));
}

bool plain_data_shape(const producer::InputValue& value) {
    if (!value.is_table())
        return !value.is_bytes();
    const auto& table = value.as_table();
    const bool numeric =
        !table.keys.empty() && std::holds_alternative<std::int64_t>(table.keys.front());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        if (std::holds_alternative<std::int64_t>(table.keys[index]) != numeric)
            return false;
        if (numeric && (std::get<std::int64_t>(table.keys[index]) <= 0 ||
                        static_cast<std::uint64_t>(std::get<std::int64_t>(table.keys[index])) >
                            table.keys.size()))
            return false;
        if (!plain_data_shape(table.values[index]))
            return false;
    }
    return true;
}

Result<producer::Profile>
decode_profile(const producer::InputValue& value,
               const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!exact_fields(value, {"versionId", "romSha1", "luaDigest", "assetContract", "families"}))
        return Result<producer::Profile>::failure(
            Error{ErrorCode::invalid_input, "profile has unknown or missing fields"});
    auto version = string_field(value, "versionId");
    auto rom_sha1 = string_field(value, "romSha1");
    auto lua_digest = string_field(value, "luaDigest");
    const auto* contract = field(value, "assetContract");
    const auto* families = field(value, "families");
    if (!version || !rom_sha1 || !lua_digest || contract == nullptr ||
        !exact_fields(*contract, {"revision", "scriptApi", "sourceDigest", "definitions"}) ||
        families == nullptr || !families->is_table()) {
        return Result<producer::Profile>::failure(
            Error{ErrorCode::invalid_input, "profile fields are incomplete"});
    }
    auto revision = integer_field(*contract, "revision");
    auto script_api = integer_field(*contract, "scriptApi");
    auto source_digest = string_field(*contract, "sourceDigest");
    const auto* definitions = field(*contract, "definitions");
    if (!revision || !script_api || !source_digest || definitions == nullptr ||
        !plain_data_shape(*definitions)) {
        return Result<producer::Profile>::failure(
            Error{ErrorCode::invalid_input, "asset contract fields are incomplete"});
    }
    auto literal = producer::decode_plain_literal(*definitions);
    if (!literal)
        return Result<producer::Profile>::failure(literal.error());

    std::vector<std::pair<std::int64_t, const producer::InputValue*>> family_values;
    const auto& family_table = families->as_table();
    family_values.reserve(family_table.keys.size());
    for (std::size_t index = 0; index < family_table.keys.size(); ++index) {
        const auto* array_index = std::get_if<std::int64_t>(&family_table.keys[index]);
        if (array_index == nullptr || *array_index <= 0)
            return Result<producer::Profile>::failure(
                Error{ErrorCode::invalid_input, "profile families must be a sequence"});
        family_values.emplace_back(*array_index, &family_table.values[index]);
    }
    std::sort(family_values.begin(), family_values.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<producer::Family> decoded_families;
    decoded_families.reserve(family_values.size());
    for (std::size_t index = 0; index < family_values.size(); ++index) {
        const auto& [array_index, family] = family_values[index];
        if (array_index != static_cast<std::int64_t>(index + 1))
            return Result<producer::Profile>::failure(
                Error{ErrorCode::invalid_input, "profile families contain a sequence gap"});
        if (!exact_fields(*family,
                          {"name", "operation", "sources", "parameters", "outputs", "size"}))
            return Result<producer::Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family has unknown or missing fields"});
        auto name = string_field(*family, "name");
        auto operation_name = string_field(*family, "operation");
        auto size_name = string_field(*family, "size");
        const auto* sources = field(*family, "sources");
        const auto* parameters = field(*family, "parameters");
        const auto* outputs = field(*family, "outputs");
        if (!name || !operation_name || !size_name || sources == nullptr || parameters == nullptr ||
            outputs == nullptr) {
            return Result<producer::Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family fields are incomplete"});
        }
        Result<producer::Operation> operation = Result<producer::Operation>::failure(
            Error{ErrorCode::invalid_input, "profile operation input is invalid"});
        if (operation_name.value() == "emit.bytes" && sources->is_table()) {
            const auto* source_bytes = field(*sources, "bytes");
            if (source_bytes != nullptr && source_bytes->is_string()) {
                if (!exact_fields(*sources, {"bytes"}))
                    return Result<producer::Profile>::failure(
                        Error{ErrorCode::invalid_input, "emit.bytes sources have extra fields"});
                const std::string& text = source_bytes->as_string();
                auto builder = storage::BufferBuilder::create(text.size(), accounting,
                                                              storage::ByteCategory::prepared);
                if (!builder)
                    return Result<producer::Profile>::failure(builder.error());
                auto appended = builder.value().append(std::as_bytes(std::span(text)));
                if (!appended)
                    return Result<producer::Profile>::failure(appended.error());
                auto sealed = std::move(builder).value().seal();
                if (!sealed)
                    return Result<producer::Profile>::failure(sealed.error());
                auto bytes = producer::InputValue::bytes(std::move(sealed).value());
                if (!bytes)
                    return Result<producer::Profile>::failure(bytes.error());
                std::vector<producer::InputKey> keys;
                keys.emplace_back(std::string("bytes"));
                std::vector<producer::InputValue> values;
                values.push_back(std::move(bytes).value());
                auto rebuilt = producer::InputValue::table(std::move(keys), std::move(values));
                if (!rebuilt)
                    return Result<producer::Profile>::failure(rebuilt.error());
                operation = producer::decode_operation(operation_name.value(), rebuilt.value(),
                                                       *parameters, *outputs);
            } else if (source_bytes != nullptr && source_bytes->is_bytes()) {
                if (!source_bytes->as_bytes()->ensure_charge(accounting,
                                                             storage::ByteCategory::prepared)) {
                    return Result<producer::Profile>::failure(
                        Error{ErrorCode::overflow, "input byte accounting overflow"});
                }
                operation = producer::decode_operation(operation_name.value(), *sources,
                                                       *parameters, *outputs);
            } else {
                operation = producer::decode_operation(operation_name.value(), *sources,
                                                       *parameters, *outputs);
            }
        } else {
            operation =
                producer::decode_operation(operation_name.value(), *sources, *parameters, *outputs);
        }
        if (!operation)
            return Result<producer::Profile>::failure(operation.error());
        producer::JobSize size = producer::JobSize::normal;
        if (size_name.value() == "heavy")
            size = producer::JobSize::heavy;
        else if (size_name.value() == "jumbo")
            size = producer::JobSize::jumbo;
        else if (size_name.value() != "normal")
            return Result<producer::Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family size is invalid"});
        decoded_families.push_back(
            producer::Family{name.value(), std::move(operation).value(), size});
    }
    return Result<producer::Profile>::success(producer::Profile{
        std::move(version).value(), std::move(rom_sha1).value(), std::move(lua_digest).value(),
        producer::AssetContract{revision.value(), script_api.value(),
                                std::move(source_digest).value(), std::move(literal).value()},
        std::move(decoded_families)});
}

Result<producer::JobRef> decode_job_ref_fields(const producer::InputValue& value) {
    auto family = string_field(value, "family");
    const auto* selector = field(value, "selector");
    if (!family || selector == nullptr || !selector->is_table() ||
        !selector->as_table().keys.empty()) {
        return Result<producer::JobRef>::failure(
            Error{ErrorCode::invalid_input, "emission job reference is invalid"});
    }
    return Result<producer::JobRef>::success(producer::JobRef{family.value(), ""});
}

Result<producer::JobRef> decode_job_ref(const producer::InputValue& value) {
    if (!exact_fields(value, {"family", "selector"}))
        return Result<producer::JobRef>::failure(Error{
            ErrorCode::invalid_input, "emission job reference has unknown or missing fields"});
    return decode_job_ref_fields(value);
}

Result<std::vector<producer::JobRef>> decode_job_refs(const producer::InputValue& value) {
    if (!value.is_table())
        return Result<std::vector<producer::JobRef>>::failure(
            Error{ErrorCode::invalid_input, "job reference list must be a sequence"});
    const auto& table = value.as_table();
    std::vector<std::pair<std::int64_t, const producer::InputValue*>> ordered;
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<std::vector<producer::JobRef>>::failure(
                Error{ErrorCode::invalid_input, "job reference list must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<producer::JobRef> result;
    result.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<std::vector<producer::JobRef>>::failure(
                Error{ErrorCode::invalid_input, "job reference list contains a sequence gap"});
        auto ref = decode_job_ref(*ordered[index].second);
        if (!ref)
            return Result<std::vector<producer::JobRef>>::failure(ref.error());
        result.push_back(std::move(ref).value());
    }
    return Result<std::vector<producer::JobRef>>::success(std::move(result));
}

Result<producer::Restore> decode_restore(const producer::InputValue& value) {
    if (!exact_fields(value, {"omit"}))
        return Result<producer::Restore>::failure(
            Error{ErrorCode::invalid_input, "restore has unknown or missing fields"});
    const auto* omit = field(value, "omit");
    if (omit == nullptr)
        return Result<producer::Restore>::failure(
            Error{ErrorCode::invalid_input, "restore omission list is missing"});
    auto decoded = decode_job_refs(*omit);
    if (!decoded)
        return Result<producer::Restore>::failure(decoded.error());
    return Result<producer::Restore>::success(producer::Restore{std::move(decoded).value()});
}

Result<producer::RequestPlan> decode_request_plan(const producer::InputValue& value) {
    if (!exact_fields(value, {"roots", "jobs"}))
        return Result<producer::RequestPlan>::failure(
            Error{ErrorCode::invalid_input, "request plan has unknown or missing fields"});
    const auto* roots = field(value, "roots");
    const auto* jobs = field(value, "jobs");
    if (roots == nullptr || jobs == nullptr || !jobs->is_table())
        return Result<producer::RequestPlan>::failure(
            Error{ErrorCode::invalid_input, "request plan is incomplete"});
    auto decoded_roots = decode_job_refs(*roots);
    if (!decoded_roots)
        return Result<producer::RequestPlan>::failure(decoded_roots.error());
    producer::RequestPlan plan;
    plan.roots = std::move(decoded_roots).value();
    const auto& table = jobs->as_table();
    std::vector<std::pair<std::int64_t, const producer::InputValue*>> ordered;
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<producer::RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request jobs must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    plan.jobs.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<producer::RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request jobs contain a sequence gap"});
        const auto& definition = *ordered[index].second;
        if (!exact_fields(definition, {"family", "selector", "depends"}))
            return Result<producer::RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request job has unknown or missing fields"});
        auto ref = decode_job_ref_fields(definition);
        const auto* depends = field(definition, "depends");
        if (!ref || depends == nullptr)
            return Result<producer::RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request job definition is invalid"});
        auto decoded_depends = decode_job_refs(*depends);
        if (!decoded_depends)
            return Result<producer::RequestPlan>::failure(decoded_depends.error());
        plan.jobs.push_back(
            producer::JobDefinition{std::move(ref).value(), std::move(decoded_depends).value()});
    }
    return Result<producer::RequestPlan>::success(std::move(plan));
}

Result<producer::ScopePlan> decode_scope_plan(const producer::InputValue& value) {
    if (!exact_fields(value, {"milestones", "complete"}))
        return Result<producer::ScopePlan>::failure(
            Error{ErrorCode::invalid_input, "scope plan has unknown or missing fields"});
    const auto* milestones = field(value, "milestones");
    const auto* complete = field(value, "complete");
    if (milestones == nullptr || !milestones->is_table() || complete == nullptr)
        return Result<producer::ScopePlan>::failure(
            Error{ErrorCode::invalid_input, "scope plan is incomplete"});
    auto complete_roots = decode_job_refs(*complete);
    if (!complete_roots)
        return Result<producer::ScopePlan>::failure(complete_roots.error());
    std::vector<std::pair<std::int64_t, const producer::InputValue*>> ordered;
    const auto& table = milestones->as_table();
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<producer::ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "milestones must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    producer::ScopePlan result;
    result.complete = std::move(complete_roots).value();
    result.milestones.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<producer::ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "milestones contain a sequence gap"});
        if (!exact_fields(*ordered[index].second, {"name", "roots"}))
            return Result<producer::ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "scope milestone has unknown or missing fields"});
        auto name = string_field(*ordered[index].second, "name");
        const auto* roots = field(*ordered[index].second, "roots");
        if (!name || roots == nullptr)
            return Result<producer::ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "scope milestone is incomplete"});
        auto decoded_roots = decode_job_refs(*roots);
        if (!decoded_roots)
            return Result<producer::ScopePlan>::failure(decoded_roots.error());
        result.milestones.push_back(
            producer::ScopeRoots{std::move(name).value(), std::move(decoded_roots).value()});
    }
    return Result<producer::ScopePlan>::success(std::move(result));
}

ProducerUserdata* check_producer(lua_State* state, int index) {
    return static_cast<ProducerUserdata*>(luaL_checkudata(state, index, producer_metatable));
}

SessionUserdata* check_session(lua_State* state, int index) {
    return static_cast<SessionUserdata*>(luaL_checkudata(state, index, session_metatable));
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

StoreUserdata* check_store(lua_State* state, int index) {
    return static_cast<StoreUserdata*>(luaL_checkudata(state, index, store_metatable));
}

void push_string_field(lua_State* state, int table, const char* name, const std::string& value) {
    table = absolute_stack_index(state, table);
    lua_pushlstring(state, value.data(), value.size());
    lua_setfield(state, table, name);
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
    }
    return "TERMINAL";
}

void push_error_field(lua_State* state, int table, const char* name,
                      const std::optional<Error>& error) {
    table = absolute_stack_index(state, table);
    if (error) {
        lua_createtable(state, 0, 3);
        lua_pushstring(state, error_code_name(error->code));
        lua_setfield(state, -2, "code");
        lua_pushlstring(state, error->context.data(), error->context.size());
        lua_setfield(state, -2, "message");
        lua_pushnil(state);
        lua_setfield(state, -2, "context");
        lua_setfield(state, table, name);
    } else {
        lua_pushnil(state);
        lua_setfield(state, table, name);
    }
}

void push_operation_metadata(lua_State* state,
                             const std::shared_ptr<const producer::OperationResult>& metadata) {
    if (metadata != nullptr)
        assert(std::holds_alternative<std::monostate>(*metadata));
    lua_pushnil(state);
}

int session_status(lua_State* state) {
    const auto current = check_session(state, 1)->value->status();
    lua_createtable(state, 0, 6);
    const int result = lua_gettop(state);
    push_string_field(state, result, "state", current.state);
    lua_pushboolean(state, current.failed);
    lua_setfield(state, result, "failed");
    lua_createtable(state, 0, 7);
    const int identity = lua_gettop(state);
    lua_pushinteger(state, current.identity.schema);
    lua_setfield(state, identity, "schema");
    push_string_field(state, identity, "versionId", current.identity.version_id);
    push_string_field(state, identity, "romSha1", current.identity.rom_sha1);
    push_string_field(state, identity, "assetRevision", current.identity.asset_revision);
    push_string_field(state, identity, "scriptApi", current.identity.script_api);
    push_string_field(state, identity, "producerId", current.identity.producer_id);
    push_string_field(state, identity, "generationId", current.identity.generation_id);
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

int session_request(lua_State* state) {
    SessionUserdata* userdata = check_session(state, 1);
    auto value = LuaReader::read(state, 2);
    if (!value)
        return luaL_error(state, "%s", value.error().context.c_str());
    auto plan = decode_request_plan(value.value());
    if (!plan)
        return luaL_error(state, "%s", plan.error().context.c_str());
    const char* urgency_text = luaL_checkstring(state, 3);
    producer::Urgency urgency = producer::Urgency::required;
    if (std::string_view(urgency_text) == "required")
        urgency = producer::Urgency::required;
    else if (std::string_view(urgency_text) == "near")
        urgency = producer::Urgency::near;
    else if (std::string_view(urgency_text) == "sweep")
        urgency = producer::Urgency::sweep;
    else
        return luaL_error(state, "request urgency is invalid");
    auto ticket = userdata->value->request(std::move(plan).value(), urgency);
    if (!ticket)
        return luaL_error(state, "%s", ticket.error().context.c_str());
    auto* memory = lua_newuserdata(state, sizeof(TicketUserdata));
    new (memory) TicketUserdata{std::move(ticket).value()};
    luaL_getmetatable(state, ticket_metatable);
    lua_setmetatable(state, -2);
    return 1;
}

int session_observe(lua_State* state) {
    const auto observation = check_session(state, 1)->value->observe(check_ticket(state, 2)->value);
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", observation.state);
    push_error_field(state, -1, "error", observation.error);
    push_operation_metadata(state, observation.metadata);
    lua_setfield(state, -2, "metadata");
    return 1;
}

int session_lookup(lua_State* state) {
    auto ref_value = LuaReader::read(state, 2);
    if (!ref_value)
        return luaL_error(state, "%s", ref_value.error().context.c_str());
    auto ref = decode_job_ref(ref_value.value());
    if (!ref)
        return luaL_error(state, "%s", ref.error().context.c_str());
    auto result = check_session(state, 1)->value->lookup(ref.value());
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    const auto& current = result.value();
    lua_createtable(state, 0, 3);
    push_string_field(state, -1, "state", current.state);
    if (current.fact) {
        lua_createtable(state, 0, 2);
        lua_createtable(state, static_cast<int>(current.fact->depends.size()), 0);
        for (std::size_t index = 0; index < current.fact->depends.size(); ++index) {
            const auto& dependency = current.fact->depends[index];
            lua_createtable(state, 0, 2);
            push_string_field(state, -1, "family", dependency.family);
            lua_createtable(state, 0, 0);
            lua_setfield(state, -2, "selector");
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
    push_operation_metadata(state, current.metadata);
    lua_setfield(state, -2, "metadata");
    return 1;
}

int session_statistics(lua_State* state) {
    const auto statistics = check_session(state, 1)->value->statistics();
    const std::array<std::uint64_t, 11> counters{
        statistics.source_bytes,          statistics.index_bytes,
        statistics.resident_packed_bytes, statistics.prepared_bytes,
        statistics.active_logical_bytes,  statistics.snapshot_extra_bytes,
        statistics.queued_jobs,           statistics.running_jobs,
        statistics.prepared_jobs,         statistics.committed_jobs,
        statistics.worker_count};
    std::array<double, counters.size()> numbers{};
    for (std::size_t index = 0; index < counters.size(); ++index) {
        auto converted = checked_lua_counter(counters[index]);
        if (!converted)
            return luaL_error(state, "%s", converted.error().context.c_str());
        numbers[index] = converted.value();
    }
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
    auto value = LuaReader::read(state, 2);
    if (!value)
        return luaL_error(state, "%s", value.error().context.c_str());
    auto scopes = decode_scope_plan(value.value());
    if (!scopes)
        return luaL_error(state, "%s", scopes.error().context.c_str());
    auto sealed = check_session(state, 1)->value->seal_scopes(std::move(scopes).value());
    if (!sealed)
        return luaL_error(state, "%s", sealed.error().context.c_str());
    return 0;
}

int session_record_first_play(lua_State* state) {
    auto recorded = check_session(state, 1)->value->record_first_play(luaL_checkstring(state, 2));
    if (!recorded)
        return luaL_error(state, "%s", recorded.error().context.c_str());
    return 0;
}

int session_offer_source(lua_State* state) {
    auto* offered = check_source(state, 2);
    auto result = check_session(state, 1)->value->offer_source(std::move(offered->value));
    offered->value.reset();
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", result.state);
    push_error_field(state, -1, "error", result.failure);
    return 1;
}

int session_check_boot_source(lua_State* state) {
    const auto source = check_session(state, 1)->value->check_boot_source();
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", source.state);
    push_error_field(state, -1, "error", source.error);
    return 1;
}

int session_set_loading(lua_State* state) {
    auto result = check_session(state, 1)->value->set_loading(lua_toboolean(state, 2) != 0);
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    return 0;
}

int session_flush(lua_State* state) {
    auto result = check_session(state, 1)->value->flush();
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    auto converted = checked_lua_counter(result.value());
    if (!converted)
        return luaL_error(state, "%s", converted.error().context.c_str());
    lua_pushnumber(state, converted.value());
    return 1;
}

int session_snapshot_status(lua_State* state) {
    const auto status = check_session(state, 1)->value->snapshot_status();
    auto revision = checked_lua_counter(status.revision);
    auto durable_revision = status.durable_revision ? checked_lua_counter(*status.durable_revision)
                                                    : Result<double>::success(0.0);
    auto writing_revision = status.writing_revision ? checked_lua_counter(*status.writing_revision)
                                                    : Result<double>::success(0.0);
    if (!revision || !durable_revision || !writing_revision)
        return luaL_error(state, "Lua number cannot exactly represent this counter");
    constexpr const char* state_names[] = {"clean", "dirty", "writing", "failed", "closed"};
    lua_createtable(state, 0, 5);
    push_string_field(state, -1, "state", state_names[static_cast<unsigned>(status.state)]);
    lua_pushnumber(state, revision.value());
    lua_setfield(state, -2, "revision");
    if (status.durable_revision) {
        lua_pushnumber(state, durable_revision.value());
        lua_setfield(state, -2, "durableRevision");
    }
    if (status.writing_revision) {
        lua_pushnumber(state, writing_revision.value());
        lua_setfield(state, -2, "writingRevision");
    }
    push_error_field(state, -1, "error", status.error);
    return 1;
}

int session_retire(lua_State* state) {
    auto result = check_session(state, 1)->value->retire();
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    auto* memory = lua_newuserdata(state, sizeof(BarrierUserdata));
    new (memory) BarrierUserdata{std::move(result).value()};
    luaL_getmetatable(state, barrier_metatable);
    lua_setmetatable(state, -2);
    return 1;
}

int session_quiesce(lua_State* state) {
    auto result = check_session(state, 1)->value->quiesce();
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    auto* memory = lua_newuserdata(state, sizeof(BarrierUserdata));
    new (memory) BarrierUserdata{std::move(result).value()};
    luaL_getmetatable(state, barrier_metatable);
    lua_setmetatable(state, -2);
    return 1;
}

int session_barrier_status(lua_State* state) {
    const auto status =
        check_session(state, 1)->value->barrier_status(check_barrier(state, 2)->value);
    lua_createtable(state, 0, 2);
    push_string_field(state, -1, "state", status.state);
    push_error_field(state, -1, "error", status.error);
    return 1;
}

int ticket_gc(lua_State* state) {
    check_ticket(state, 1)->~TicketUserdata();
    return 0;
}

int barrier_gc(lua_State* state) {
    check_barrier(state, 1)->~BarrierUserdata();
    return 0;
}

int source_gc(lua_State* state) {
    check_source(state, 1)->~SourceUserdata();
    return 0;
}

int store_gc(lua_State* state) {
    check_store(state, 1)->~StoreUserdata();
    return 0;
}

int session_store(lua_State* state) {
    try {
        auto session = check_session(state, 1)->value;
        auto store = session->store();
        if (store == nullptr) {
            lua_pushnil(state);
            return 1;
        }
        auto* memory = lua_newuserdata(state, sizeof(StoreUserdata));
        new (memory) StoreUserdata{std::move(store)};
        luaL_getmetatable(state, store_metatable);
        lua_setmetatable(state, -2);
        return 1;
    } catch (const std::bad_alloc&) {
        return luaL_error(state, "native store allocation failed");
    }
}

int store_version_id(lua_State* state) {
    const std::string value = check_store(state, 1)->value->version_id();
    lua_pushlstring(state, value.data(), value.size());
    return 1;
}

int store_source_id(lua_State* state) {
    const std::string value = check_store(state, 1)->value->source_id();
    lua_pushlstring(state, value.data(), value.size());
    return 1;
}

int store_resolve_asset(lua_State* state) {
    auto reference = check_store(state, 1)->value->resolve_asset(luaL_checkstring(state, 2));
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
    push_string_field(state, result, "compressedSha256", reference->compressed_sha256);
    auto* body = new RuntimeData(reference->body);
    love::luax_pushtype(state, body);
    body->release();
    lua_setfield(state, result, "body");
    return 1;
}

int store_paths(lua_State* state) {
    const auto paths = check_store(state, 1)->value->paths(luaL_checkstring(state, 2));
    lua_createtable(state, static_cast<int>(paths.size()), 0);
    for (std::size_t index = 0; index < paths.size(); ++index) {
        lua_pushlstring(state, paths[index].data(), paths[index].size());
        lua_rawseti(state, -2, static_cast<int>(index + 1));
    }
    return 1;
}

int store_directory_items(lua_State* state) {
    const auto items =
        check_store(state, 1)->value->get_directory_items(luaL_checkstring(state, 2));
    lua_createtable(state, static_cast<int>(items.size()), 0);
    for (std::size_t index = 0; index < items.size(); ++index) {
        lua_pushlstring(state, items[index].data(), items[index].size());
        lua_rawseti(state, -2, static_cast<int>(index + 1));
    }
    return 1;
}

int store_exists(lua_State* state) {
    lua_pushboolean(state, check_store(state, 1)->value->exists(luaL_checkstring(state, 2),
                                                                luaL_checkstring(state, 3)));
    return 1;
}

int store_get_info(lua_State* state) {
    auto info = check_store(state, 1)->value->get_info(luaL_checkstring(state, 2));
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

int store_close(lua_State* state) {
    check_store(state, 1)->value->close();
    return 0;
}

int session_gc(lua_State* state) {
    check_session(state, 1)->~SessionUserdata();
    return 0;
}

int producer_select(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    auto accounting = std::make_shared<storage::ByteAccounting>();
    auto value = LuaReader::read(state, 2);
    if (!value)
        return luaL_error(state, "%s", value.error().context.c_str());
    auto profile = decode_profile(value.value(), accounting);
    if (!profile)
        return luaL_error(state, "%s", profile.error().context.c_str());
    std::optional<producer::SourceBinding> binding;
    if (lua_type(state, 3) != LUA_TNONE && lua_type(state, 3) != LUA_TNIL) {
        auto binding_value = LuaReader::read(state, 3);
        if (!binding_value || !binding_value.value().is_table())
            return luaL_error(state, "source binding must be a table or nil");
        auto kind = string_field(binding_value.value(), "kind");
        if (!kind)
            return luaL_error(state, "%s", kind.error().context.c_str());
        if (kind.value() == "managed_archive") {
            if (!exact_fields(binding_value.value(),
                              {"kind", "relativePath", "romSha1", "zipEntry"}))
                return luaL_error(state, "managed archive binding has unknown or missing fields");
            auto path = string_field(binding_value.value(), "relativePath");
            auto sha1 = string_field(binding_value.value(), "romSha1");
            auto entry = string_field(binding_value.value(), "zipEntry");
            if (!path || !sha1 || !entry)
                return luaL_error(state, "managed archive binding is invalid");
            binding = producer::ManagedArchiveBinding{path.value(), sha1.value(), entry.value()};
        } else if (kind.value() == "external_path") {
            if (!exact_fields(binding_value.value(), {"kind", "path", "zipEntry"}))
                return luaL_error(state, "external path binding has unknown or missing fields");
            auto path = string_field(binding_value.value(), "path");
            const auto* entry = field(binding_value.value(), "zipEntry");
            if (!path || entry == nullptr || (!entry->is_string() && !entry->is_boolean()))
                return luaL_error(state, "external path binding is invalid");
            binding = producer::ExternalPathBinding{
                path.value(), entry->is_string()
                                  ? std::variant<bool, std::string>(entry->as_string())
                                  : std::variant<bool, std::string>(entry->as_boolean())};
        } else {
            return luaL_error(state, "source binding kind is invalid");
        }
    }
    const char* mode_text = luaL_checkstring(state, 4);
    const producer::Mode mode = std::string_view(mode_text) == "interactive"
                                    ? producer::Mode::interactive
                                    : producer::Mode::batch;
    if (std::string_view(mode_text) != "interactive" && std::string_view(mode_text) != "batch")
        return luaL_error(state, "producer mode is invalid");
    producer::Restore restore;
    if (lua_type(state, 5) != LUA_TNONE && lua_type(state, 5) != LUA_TNIL) {
        auto restore_value = LuaReader::read(state, 5);
        if (!restore_value)
            return luaL_error(state, "%s", restore_value.error().context.c_str());
        auto decoded = decode_restore(restore_value.value());
        if (!decoded)
            return luaL_error(state, "%s", decoded.error().context.c_str());
        restore = std::move(decoded).value();
    }
    auto selected = userdata->value->select(std::move(profile).value(), std::move(binding), mode,
                                            std::move(restore), accounting);
    if (!selected)
        return luaL_error(state, "%s", selected.error().context.c_str());
    auto* memory = lua_newuserdata(state, sizeof(SessionUserdata));
    new (memory) SessionUserdata{std::move(selected).value()};
    luaL_getmetatable(state, session_metatable);
    lua_setmetatable(state, -2);
    return 1;
}

int producer_shutdown(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    if (!userdata->value)
        return 0;
    auto result = userdata->value->shutdown();
    if (!result)
        return luaL_error(state, "%s", result.error().context.c_str());
    return 0;
}

int producer_gc(lua_State* state) {
    ProducerUserdata* userdata = check_producer(state, 1);
    if (userdata->value)
        static_cast<void>(userdata->value->shutdown());
    userdata->~ProducerUserdata();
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
        std::snprintf(failure, sizeof(failure), "%s", "native producer allocation failed");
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
    {"shutdown", producer_shutdown},
    {nullptr, nullptr},
};

const luaL_Reg session_methods[] = {
    {"status", session_status},
    {"request", session_request},
    {"observe", session_observe},
    {"lookup", session_lookup},
    {"store", session_store},
    {"statistics", session_statistics},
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

void register_producer_binding(lua_State* state, int runtime_table_index) {
    luaL_checktype(state, runtime_table_index, LUA_TTABLE);
    const int absolute_runtime_table_index =
        runtime_table_index > 0 ? runtime_table_index : lua_gettop(state) + runtime_table_index + 1;
    luaL_newmetatable(state, session_metatable);
    lua_pushcfunction(state, session_gc);
    lua_setfield(state, -2, "__gc");
    luaL_register(state, nullptr, session_methods);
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

    luaL_newmetatable(state, store_metatable);
    lua_pushcfunction(state, store_gc);
    lua_setfield(state, -2, "__gc");
    luaL_register(state, nullptr, store_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    luaL_newmetatable(state, producer_metatable);
    lua_pushcfunction(state, producer_gc);
    lua_setfield(state, -2, "__gc");
    luaL_register(state, nullptr, producer_methods);
    lua_pushvalue(state, -1);
    lua_setfield(state, -2, "__index");
    lua_pop(state, 1);

    lua_pushcfunction(state, new_producer);
    lua_setfield(state, absolute_runtime_table_index, "newProducer");
}

void push_verified_source(lua_State* state, rom::SourceOwner source) {
    auto* memory = lua_newuserdata(state, sizeof(SourceUserdata));
    new (memory) SourceUserdata{std::move(source)};
    luaL_getmetatable(state, source_metatable);
    lua_setmetatable(state, -2);
}

} // namespace portemon::runtime::bridge
