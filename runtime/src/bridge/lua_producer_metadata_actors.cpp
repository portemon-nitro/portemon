// Field-actor visuals producer metadata Lua projection.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {
namespace {

void push_archive_fact(lua_State* state, const producer::FieldActorArchiveFact& fact) {
    lua_createtable(state, 0, 6);
    const int table = lua_gettop(state);
    lua_pushlstring(state, fact.symbol.data(), fact.symbol.size());
    lua_setfield(state, table, "symbol");
    lua_pushlstring(state, fact.alias.data(), fact.alias.size());
    lua_setfield(state, table, "alias");
    lua_pushinteger(state, static_cast<lua_Integer>(fact.narc_id));
    lua_setfield(state, table, "narcId");
    lua_pushinteger(state, static_cast<lua_Integer>(fact.file_id));
    lua_setfield(state, table, "fileId");
    lua_pushlstring(state, fact.path.data(), fact.path.size());
    lua_setfield(state, table, "path");
    lua_pushlstring(state, fact.sha1.data(), fact.sha1.size());
    lua_setfield(state, table, "sha1");
}

void push_u32_array(lua_State* state, const std::vector<std::uint32_t>& values) {
    lua_createtable(state, static_cast<int>(values.size()), 0);
    const int table = lua_gettop(state);
    for (std::size_t index = 0; index < values.size(); ++index) {
        lua_pushinteger(state, static_cast<lua_Integer>(values[index]));
        lua_rawseti(state, table, static_cast<int>(index + 1U));
    }
}

void push_string_array(lua_State* state, const std::vector<std::string>& values) {
    lua_createtable(state, static_cast<int>(values.size()), 0);
    const int table = lua_gettop(state);
    for (std::size_t index = 0; index < values.size(); ++index) {
        lua_pushlstring(state, values[index].data(), values[index].size());
        lua_rawseti(state, table, static_cast<int>(index + 1U));
    }
}

} // namespace

void push_field_actor_visuals_metadata(lua_State* state,
                                       const producer::FieldActorVisualsResult& result) {
    lua_createtable(state, 0, 14);
    const int table = lua_gettop(state);
    push_literal_value(state, result.index);
    lua_setfield(state, table, "index");
    push_literal_value(state, result.provenance);
    lua_setfield(state, table, "provenance");
    lua_pushlstring(state, result.overlay_cpu.data(), result.overlay_cpu.size());
    lua_setfield(state, table, "overlayCpu");
    lua_pushinteger(state, static_cast<lua_Integer>(result.overlay_id));
    lua_setfield(state, table, "overlayId");
    lua_pushinteger(state, static_cast<lua_Integer>(result.ram_address));
    lua_setfield(state, table, "ramAddress");
    lua_pushinteger(state, static_cast<lua_Integer>(result.table_offset));
    lua_setfield(state, table, "tableOffset");
    lua_pushinteger(state, static_cast<lua_Integer>(result.span_bytes));
    lua_setfield(state, table, "spanBytes");
    lua_pushlstring(state, result.overlay_span_sha1.data(), result.overlay_span_sha1.size());
    lua_setfield(state, table, "overlaySpanSha1");
    lua_pushlstring(state, result.effect_flags_sha1.data(), result.effect_flags_sha1.size());
    lua_setfield(state, table, "effectFlagsSha1");
    push_archive_fact(state, result.archive);
    lua_setfield(state, table, "archive");
    push_archive_fact(state, result.static_archive);
    lua_setfield(state, table, "staticArchive");
    push_archive_fact(state, result.follower_params);
    lua_setfield(state, table, "followerParams");
    push_u32_array(state, result.actor_sprite_ids);
    lua_setfield(state, table, "actorSpriteIds");
    push_u32_array(state, result.follower_visual_ids);
    lua_setfield(state, table, "followerVisualIds");
    push_u32_array(state, result.param_indexes);
    lua_setfield(state, table, "paramIndexes");
    lua_createtable(state, static_cast<int>(result.follower_facts.size()), 0);
    const int facts = lua_gettop(state);
    for (std::size_t index = 0; index < result.follower_facts.size(); ++index) {
        const producer::FieldActorFollowerFact& fact = result.follower_facts[index];
        lua_createtable(state, 0, 5);
        const int entry = lua_gettop(state);
        lua_pushinteger(state, static_cast<lua_Integer>(fact.visual_id));
        lua_setfield(state, entry, "visualId");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.sprite_id));
        lua_setfield(state, entry, "spriteId");
        lua_pushlstring(state, fact.kind.data(), fact.kind.size());
        lua_setfield(state, entry, "kind");
        lua_pushboolean(state, fact.all_directions_idle_walk ? 1 : 0);
        lua_setfield(state, entry, "allDirectionsIdleWalk");
        lua_pushboolean(state, fact.all_directions_shiny_idle ? 1 : 0);
        lua_setfield(state, entry, "allDirectionsShinyIdle");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.distinct_idle_walk_frames));
        lua_setfield(state, entry, "distinctIdleWalkFrames");
        lua_rawseti(state, facts, static_cast<int>(index + 1U));
    }
    lua_setfield(state, table, "followerFacts");
    push_string_array(state, result.visual_paths);
    lua_setfield(state, table, "visualPaths");
    push_string_array(state, result.atlas_paths);
    lua_setfield(state, table, "atlasPaths");
}

void push_field_actor_loader_visuals_metadata(
    lua_State* state, const producer::FieldActorLoaderVisualsResult& result) {
    lua_createtable(state, 0, 6);
    const int table = lua_gettop(state);
    lua_createtable(state, static_cast<int>(result.subjects.size()), 0);
    const int subjects = lua_gettop(state);
    for (std::size_t index = 0; index < result.subjects.size(); ++index) {
        const producer::FieldActorLoaderSubjectFact& fact = result.subjects[index];
        lua_createtable(state, 0, 9);
        const int entry = lua_gettop(state);
        lua_pushlstring(state, fact.key.data(), fact.key.size());
        lua_setfield(state, entry, "key");
        lua_pushlstring(state, fact.path.data(), fact.path.size());
        lua_setfield(state, entry, "atlasPath");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.sprite_id));
        lua_setfield(state, entry, "spriteId");
        lua_pushlstring(state, fact.kind.data(), fact.kind.size());
        lua_setfield(state, entry, "kind");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.frame_width));
        lua_setfield(state, entry, "frameWidth");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.frame_height));
        lua_setfield(state, entry, "frameHeight");
        lua_pushinteger(state, static_cast<lua_Integer>(fact.frame_count));
        lua_setfield(state, entry, "frameCount");
        if (fact.east_walk) {
            push_literal_value(state, *fact.east_walk);
            lua_setfield(state, entry, "eastWalk");
        }
        lua_pushlstring(state, fact.atlas_sha1.data(), fact.atlas_sha1.size());
        lua_setfield(state, entry, "atlasSha1");
        lua_rawseti(state, subjects, static_cast<int>(index + 1U));
    }
    lua_setfield(state, table, "subjects");
    push_string_array(state, result.atlas_paths);
    lua_setfield(state, table, "atlasPaths");
    lua_pushlstring(state, result.overlay_span_sha1.data(), result.overlay_span_sha1.size());
    lua_setfield(state, table, "overlaySpanSha1");
    lua_pushlstring(state, result.effect_flags_sha1.data(), result.effect_flags_sha1.size());
    lua_setfield(state, table, "effectFlagsSha1");
    push_archive_fact(state, result.archive);
    lua_setfield(state, table, "archive");
    push_archive_fact(state, result.static_archive);
    lua_setfield(state, table, "staticArchive");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
