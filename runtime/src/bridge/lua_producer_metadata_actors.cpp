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
    set_field(state, table, "symbol", fact.symbol);
    set_field(state, table, "alias", fact.alias);
    set_field(state, table, "narcId", static_cast<std::int64_t>(fact.narc_id));
    set_field(state, table, "fileId", static_cast<std::int64_t>(fact.file_id));
    set_field(state, table, "path", fact.path);
    set_field(state, table, "sha1", fact.sha1);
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
    set_field(state, table, "overlayCpu", result.overlay_cpu);
    set_field(state, table, "overlayId", static_cast<std::int64_t>(result.overlay_id));
    set_field(state, table, "ramAddress", static_cast<std::int64_t>(result.ram_address));
    set_field(state, table, "tableOffset", static_cast<std::int64_t>(result.table_offset));
    set_field(state, table, "spanBytes", static_cast<std::int64_t>(result.span_bytes));
    set_field(state, table, "overlaySpanSha1", result.overlay_span_sha1);
    set_field(state, table, "effectFlagsSha1", result.effect_flags_sha1);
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
        set_field(state, entry, "visualId", static_cast<std::int64_t>(fact.visual_id));
        set_field(state, entry, "spriteId", static_cast<std::int64_t>(fact.sprite_id));
        set_field(state, entry, "kind", fact.kind);
        set_field(state, entry, "allDirectionsIdleWalk",
                  static_cast<bool>(fact.all_directions_idle_walk ? 1 : 0));
        set_field(state, entry, "allDirectionsShinyIdle",
                  static_cast<bool>(fact.all_directions_shiny_idle ? 1 : 0));
        set_field(state, entry, "distinctIdleWalkFrames",
                  static_cast<std::int64_t>(fact.distinct_idle_walk_frames));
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
        set_field(state, entry, "key", fact.key);
        set_field(state, entry, "atlasPath", fact.path);
        set_field(state, entry, "spriteId", static_cast<std::int64_t>(fact.sprite_id));
        set_field(state, entry, "kind", fact.kind);
        set_field(state, entry, "frameWidth", static_cast<std::int64_t>(fact.frame_width));
        set_field(state, entry, "frameHeight", static_cast<std::int64_t>(fact.frame_height));
        set_field(state, entry, "frameCount", static_cast<std::int64_t>(fact.frame_count));
        if (fact.east_walk) {
            push_literal_value(state, *fact.east_walk);
            lua_setfield(state, entry, "eastWalk");
        }
        set_field(state, entry, "atlasSha1", fact.atlas_sha1);
        lua_rawseti(state, subjects, static_cast<int>(index + 1U));
    }
    lua_setfield(state, table, "subjects");
    push_string_array(state, result.atlas_paths);
    lua_setfield(state, table, "atlasPaths");
    set_field(state, table, "overlaySpanSha1", result.overlay_span_sha1);
    set_field(state, table, "effectFlagsSha1", result.effect_flags_sha1);
    push_archive_fact(state, result.archive);
    lua_setfield(state, table, "archive");
    push_archive_fact(state, result.static_archive);
    lua_setfield(state, table, "staticArchive");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
