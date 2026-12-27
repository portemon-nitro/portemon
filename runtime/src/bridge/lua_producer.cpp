// LÖVE userdata ownership for native producer invocations.
#include "runtime/src/bridge/lua_producer.hpp"
#include "runtime/src/bridge/lua_producer_detail.hpp"
#include "runtime/src/bridge/runtime_data.hpp"

#include "runtime/src/bridge/host_io.hpp"
#include "runtime/src/bridge/lua_call.hpp"
#include "runtime/src/bridge/lua_value.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/request_decode.hpp"

#include "common/Module.h"
#include "common/runtime.h"
#include "modules/filesystem/Filesystem.h"
#include "modules/filesystem/wrap_File.h"
#include "modules/image/Image.h"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

#include "runtime/src/bridge/lua_result_push.hpp"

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

// Metadata projection is a std::visit over an overload set: adding a
// result type without a push overload fails to compile instead of
// silently projecting nil. BundleDefinitionResult, FieldCellResult
// and MonPortraitVisualResult intentionally project nil (Lua treats
// nil metadata as "committed, no projection"); the explicit
// overloads record that decision per type.
void push_result_metadata(lua_State* state, const producer::SourceInventory& result) {
    lua_producer_detail::push_source_inventory_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::FieldCellResult&) {
    lua_pushnil(state);
}
void push_result_metadata(lua_State* state, const producer::AudioCatalogResult& result) {
    lua_producer_detail::push_audio_catalog_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonCatalogResult& result) {
    lua_producer_detail::push_mon_catalog_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonLayoutResult& result) {
    lua_producer_detail::push_mon_layout_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonIconVisualResult& result) {
    lua_producer_detail::push_mon_icon_visual_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonPortraitVisualResult&) {
    lua_pushnil(state);
}
void push_result_metadata(lua_State* state, const producer::MonIndexedPortraitResult& result) {
    lua_producer_detail::push_mon_indexed_portrait_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonFootprintAtlasResult& result) {
    lua_producer_detail::push_mon_footprint_atlas_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MonPagePackResult& result) {
    lua_producer_detail::push_mon_page_pack_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::AudioSummaryResult& result) {
    lua_producer_detail::push_audio_summary_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::ScriptMemberResult& result) {
    lua_producer_detail::push_script_member_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::ScriptSummaryResult& result) {
    lua_producer_detail::push_script_summary_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::BundleDefinitionResult&) {
    lua_pushnil(state);
}
void push_result_metadata(lua_State* state, const producer::RasterComposeResult& result) {
    lua_producer_detail::push_raster_compose_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::RasterMetricsResult& result) {
    lua_producer_detail::push_raster_metrics_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dCellResult& result) {
    lua_producer_detail::push_g2d_cell_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dCellBankResult& result) {
    lua_producer_detail::push_g2d_cell_bank_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dArchiveScanResult& result) {
    lua_producer_detail::push_g2d_archive_scan_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dTilesResult& result) {
    lua_producer_detail::push_g2d_tiles_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dAnimationResult& result) {
    lua_producer_detail::push_g2d_animation_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dPaletteResult& result) {
    lua_producer_detail::push_g2d_palette_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::MessageEntriesResult& result) {
    lua_producer_detail::push_message_entries_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::SourceFactsResult& result) {
    lua_producer_detail::push_source_facts_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dAnimationMetadataResult& result) {
    lua_producer_detail::push_g2d_animation_metadata_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dAnimationBankResult& result) {
    lua_producer_detail::push_g2d_animation_bank_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::PhonebookResult& result) {
    lua_producer_detail::push_phonebook_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::ResdatValidateResult& result) {
    lua_producer_detail::push_resdat_validate_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::RasterPackResult& result) {
    lua_producer_detail::push_raster_pack_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::ResdatFramesResult& result) {
    lua_producer_detail::push_g2d_resdat_frames_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G3dModelResult& result) {
    lua_producer_detail::push_g3d_model_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::PatternModelResult& result) {
    lua_producer_detail::push_pattern_model_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::BuildingModelResult& result) {
    lua_producer_detail::push_building_model_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::RasterIndexedHighlightsResult& result) {
    lua_producer_detail::push_raster_indexed_highlights_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::SplParticlesResult& spl) {
    lua_producer_detail::push_fields_table(state, spl);
}
void push_result_metadata(lua_State* state, const producer::PokemonCareCatalogResult& result) {
    lua_producer_detail::push_pokemon_care_catalog_metadata(state, result);
}
void push_result_metadata(lua_State* state,
                          const producer::FollowerInteractionsCatalogResult& result) {
    lua_producer_detail::push_follower_interactions_catalog_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::FieldActorVisualsResult& result) {
    lua_producer_detail::push_field_actor_visuals_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::FieldActorLoaderVisualsResult& result) {
    lua_producer_detail::push_field_actor_loader_visuals_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dScreenResult& result) {
    lua_producer_detail::push_g2d_screen_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dScreenRendersResult& result) {
    lua_producer_detail::push_g2d_screen_renders_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::OverlayWordsResult& result) {
    lua_producer_detail::push_overlay_words_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::FieldFontResult& result) {
    lua_producer_detail::push_field_font_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::PictureTracksResult& result) {
    lua_producer_detail::push_picture_tracks_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::FollowerModelTexturesResult& result) {
    lua_producer_detail::push_follower_model_textures_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::PokedexResult& result) {
    lua_producer_detail::push_pokedex_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::G2dCatalogResourcesResult& result) {
    lua_producer_detail::push_g2d_catalog_resources_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::BattleSceneResult& result) {
    lua_producer_detail::push_battle_scene_metadata(state, result);
}
void push_result_metadata(lua_State* state, const producer::BattleEffectResult& result) {
    lua_producer_detail::push_battle_effect_metadata(state, result);
}

void push_result_metadata(lua_State* state, const std::monostate&) { lua_pushnil(state); }

void push_operation_metadata(lua_State* state,
                             const std::shared_ptr<const producer::OperationResult>& metadata) {
    if (metadata == nullptr) {
        lua_pushnil(state);
        return;
    }
    std::visit([state](const auto& result) { push_result_metadata(state, result); }, *metadata);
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

int status_emit(lua_State* state, void* data) {
    const auto& current = *static_cast<const producer::SessionStatus*>(data);
    lua_createtable(state, 0, 6);
    const int result = lua_gettop(state);
    push_string_field(state, result, "state", current.state);
    lua_pushboolean(state, current.failed);
    lua_setfield(state, result, "failed");
    lua_createtable(state, 0, 7);
    const int identity = lua_gettop(state);
    lua_pushnumber(state, static_cast<double>(current.identity.schema));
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

int session_request(lua_State* state) {
    SessionUserdata* userdata = check_session(state, 1);
    // Validate urgency before any owning temporaries exist.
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
    // Stage the ticket userdata before admission: an allocation
    // failure here refuses the request instead of losing an already
    // admitted ticket the caller could never observe or release.
    auto* memory = lua_newuserdata(state, sizeof(TicketUserdata));
    new (memory) TicketUserdata{};
    luaL_getmetatable(state, ticket_metatable);
    lua_setmetatable(state, -2);
    std::optional<Error> failure;
    {
        auto value = LuaReader::read(state, 2);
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
    push_operation_metadata(state, observation.metadata);
    lua_setfield(state, -2, "metadata");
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

struct LookupEmitData final {
    const producer::LookupResult* result = nullptr;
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
            const auto& dependency = current.fact->depends[index];
            lua_createtable(state, 0, 2);
            push_string_field(state, -1, "family", dependency.family);
            auto selector = producer::selector_input_value(dependency);
            if (!selector) {
                emit->context->failure = selector.error().context;
                emit->context->failed = true;
                return 0;
            }
            push_input_value(state, selector.value());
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
    LookupEmitData emit_data{nullptr, nullptr};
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
                if (!result)
                    failure = result.error();
                else
                    holder = std::make_unique<producer::LookupResult>(std::move(result).value());
            }
        }
    }
    if (failure) {
        lua_pop(state, 2);
        return raise_error(state, std::move(*failure));
    }
    emit_data.result = holder.get();
    if (!run_protected_emit(state, context)) {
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
    const auto& status = *parts.status;
    constexpr const char* state_names[] = {"clean", "dirty", "writing", "failed", "closed"};
    lua_createtable(state, 0, 5);
    push_string_field(state, -1, "state", state_names[static_cast<unsigned>(status.state)]);
    lua_pushnumber(state, parts.numbers[0]);
    lua_setfield(state, -2, "revision");
    if (status.durable_revision) {
        lua_pushnumber(state, parts.numbers[1]);
        lua_setfield(state, -2, "durableRevision");
    }
    if (status.writing_revision) {
        lua_pushnumber(state, parts.numbers[2]);
        lua_setfield(state, -2, "writingRevision");
    }
    push_error_field(state, -1, "error", status.error);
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
        auto revision = checked_lua_counter(holder->revision);
        auto durable_revision = holder->durable_revision
                                    ? checked_lua_counter(*holder->durable_revision)
                                    : Result<double>::success(0.0);
        auto writing_revision = holder->writing_revision
                                    ? checked_lua_counter(*holder->writing_revision)
                                    : Result<double>::success(0.0);
        if (!revision || !durable_revision || !writing_revision) {
            lua_pop(state, 2);
            holder.reset();
            return raise_message(state, "Lua number cannot exactly represent this counter");
        }
        parts.numbers = {revision.value(), durable_revision.value(), writing_revision.value()};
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
void push_id_sequence(lua_State* state, const std::vector<std::uint32_t>& ids) {
    lua_createtable(state, lua_array_length(ids.size()), 0);
    for (std::size_t index = 0; index < ids.size(); ++index) {
        // Through double: exact for every uint32 and safe where
        // lua_Integer is 32 bits.
        lua_pushnumber(state, static_cast<double>(ids[index]));
        lua_rawseti(state, -2, lua_array_index(index));
    }
}

void set_field(lua_State* state, int table, const char* name, const std::string& value) {
    push_string_field(state, table, name, value);
}

void set_field(lua_State* state, int table, const char* name, bool value) {
    table = absolute_lua_index(state, table);
    lua_pushboolean(state, value ? 1 : 0);
    lua_setfield(state, table, name);
}

void set_field(lua_State* state, int table, const char* name, double value) {
    table = absolute_lua_index(state, table);
    lua_pushnumber(state, value);
    lua_setfield(state, table, name);
}

void set_field(lua_State* state, int table, const char* name, std::int64_t value) {
    table = absolute_lua_index(state, table);
    // Through double: exact for the id/counter magnitudes projected
    // here and safe where lua_Integer is 32 bits (armeabi-v7a).
    lua_pushnumber(state, static_cast<double>(value));
    lua_setfield(state, table, name);
}

void set_field(lua_State* state, int table, const char* name, std::uint32_t value) {
    // Widened through double: exact for every uint32 and safe where
    // lua_Integer is 32 bits.
    set_field(state, table, name, static_cast<double>(value));
}

void set_field(lua_State* state, int table, const char* name,
               const std::optional<std::string>& value) {
    if (value) {
        push_string_field(state, table, name, *value);
        return;
    }
    table = absolute_lua_index(state, table);
    lua_pushnil(state);
    lua_setfield(state, table, name);
}

void set_field(lua_State* state, int table, const char* name, const producer::LiteralValue& value) {
    table = absolute_lua_index(state, table);
    push_literal_value(state, value);
    lua_setfield(state, table, name);
}

void set_field(lua_State* state, int table, const char* name,
               const std::vector<std::uint32_t>& value) {
    table = absolute_lua_index(state, table);
    push_id_sequence(state, value);
    lua_setfield(state, table, name);
}

void push_string_field(lua_State* state, int table, const char* name, const std::string& value) {
    table = absolute_lua_index(state, table);
    lua_pushlstring(state, value.data(), value.size());
    lua_setfield(state, table, name);
}

void push_literal_value(lua_State* state, const producer::LiteralValue& value) {
    if (std::holds_alternative<std::monostate>(value.value)) {
        lua_pushnil(state);
        return;
    }
    if (const auto* boolean = std::get_if<bool>(&value.value)) {
        lua_pushboolean(state, *boolean ? 1 : 0);
        return;
    }
    if (const auto* number = std::get_if<double>(&value.value)) {
        lua_pushnumber(state, *number);
        return;
    }
    if (const auto* text = std::get_if<std::string>(&value.value)) {
        lua_pushlstring(state, text->data(), text->size());
        return;
    }
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    lua_createtable(state, 0, 0);
    if (table == nullptr || !*table)
        return;
    for (const producer::LiteralEntry& entry : (*table)->entries) {
        if (const auto* key_text = std::get_if<std::string>(&entry.key.value))
            lua_pushlstring(state, key_text->data(), key_text->size());
        else
            lua_pushinteger(state,
                            static_cast<lua_Integer>(std::get<std::int64_t>(entry.key.value)));
        push_literal_value(state, entry.value);
        lua_rawset(state, -3);
    }
}

} // namespace lua_producer_detail

void push_verified_source(lua_State* state, rom::SourceOwner source) {
    auto* memory = lua_newuserdata(state, sizeof(SourceUserdata));
    new (memory) SourceUserdata{std::move(source)};
    luaL_getmetatable(state, source_metatable);
    lua_setmetatable(state, -2);
}

} // namespace portemon::runtime::bridge
