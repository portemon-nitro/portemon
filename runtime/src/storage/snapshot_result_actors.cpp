// Field-actor visuals snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

namespace {

template <typename T> bool read_archive_fact(const Json& value, T& fact) {
    if (!exact_fields(value, {"symbol", "alias", "narcId", "fileId", "path", "sha1"}))
        return false;
    if (!value.at("symbol").is_string() || !value.at("alias").is_string() ||
        !value.at("path").is_string() || !value.at("sha1").is_string())
        return false;
    fact.symbol = value.at("symbol").get<std::string>();
    fact.alias = value.at("alias").get<std::string>();
    fact.path = value.at("path").get<std::string>();
    fact.sha1 = value.at("sha1").get<std::string>();
    return read_u32(value.at("narcId"), fact.narc_id) && read_u32(value.at("fileId"), fact.file_id);
}

Json json_archive_fact(const producer::FieldActorArchiveFact& fact) {
    return Json{{"symbol", fact.symbol},  {"alias", fact.alias}, {"narcId", fact.narc_id},
                {"fileId", fact.file_id}, {"path", fact.path},   {"sha1", fact.sha1}};
}

bool read_u32_array(const Json& value, std::vector<std::uint32_t>& output) {
    if (!value.is_array())
        return false;
    for (const Json& entry : value) {
        std::uint32_t entry_value = 0;
        if (!read_u32(entry, entry_value))
            return false;
        output.push_back(entry_value);
    }
    return true;
}

Json json_u32_array(const std::vector<std::uint32_t>& values) {
    Json array = Json::array();
    for (const std::uint32_t value : values)
        array.push_back(value);
    return array;
}

bool read_string_array(const Json& value, std::vector<std::string>& output) {
    if (!value.is_array())
        return false;
    for (const Json& entry : value) {
        if (!entry.is_string())
            return false;
        output.push_back(entry.get<std::string>());
    }
    return true;
}

Json json_string_array(const std::vector<std::string>& values) {
    Json array = Json::array();
    for (const std::string& value : values)
        array.push_back(value);
    return array;
}

} // namespace

Result<producer::FieldActorVisualsResult> decode_field_actor_visuals(const Json& value) {
    const auto fail = []() {
        return Result<producer::FieldActorVisualsResult>::failure(
            malformed("snapshot field-actor visuals result is invalid"));
    };
    if (!exact_fields(value,
                      {"type", "index", "provenance", "overlayCpu", "overlayId", "ramAddress",
                       "tableOffset", "spanBytes", "overlaySpanSha1", "effectFlagsSha1", "archive",
                       "staticArchive", "followerParams", "actorSpriteIds", "followerVisualIds",
                       "paramIndexes", "followerFacts", "visualPaths", "atlasPaths"}))
        return fail();
    producer::FieldActorVisualsResult result;
    std::size_t budget = 4194304U;
    if (!decode_literal_value(value.at("index"), result.index, 0U, budget) ||
        !decode_literal_value(value.at("provenance"), result.provenance, 0U, budget) ||
        !value.at("overlayCpu").is_string())
        return fail();
    result.overlay_cpu = value.at("overlayCpu").get<std::string>();
    if (!read_u32(value.at("overlayId"), result.overlay_id) ||
        !read_u32(value.at("ramAddress"), result.ram_address) ||
        !read_u32(value.at("tableOffset"), result.table_offset) ||
        !read_u32(value.at("spanBytes"), result.span_bytes) ||
        !value.at("overlaySpanSha1").is_string() || !value.at("effectFlagsSha1").is_string() ||
        !read_archive_fact(value.at("archive"), result.archive) ||
        !read_archive_fact(value.at("staticArchive"), result.static_archive) ||
        !read_archive_fact(value.at("followerParams"), result.follower_params) ||
        !read_u32_array(value.at("actorSpriteIds"), result.actor_sprite_ids) ||
        !read_u32_array(value.at("followerVisualIds"), result.follower_visual_ids) ||
        !read_u32_array(value.at("paramIndexes"), result.param_indexes) ||
        !read_string_array(value.at("visualPaths"), result.visual_paths) ||
        !read_string_array(value.at("atlasPaths"), result.atlas_paths))
        return fail();
    result.overlay_span_sha1 = value.at("overlaySpanSha1").get<std::string>();
    result.effect_flags_sha1 = value.at("effectFlagsSha1").get<std::string>();
    const Json& facts = value.at("followerFacts");
    if (!facts.is_array())
        return fail();
    for (const Json& entry : facts) {
        if (!exact_fields(entry, {"visualId", "spriteId", "kind", "allDirectionsIdleWalk",
                                  "distinctIdleWalkFrames"}))
            return fail();
        producer::FieldActorFollowerFact fact;
        if (!read_u32(entry.at("visualId"), fact.visual_id) ||
            !read_u32(entry.at("spriteId"), fact.sprite_id) || !entry.at("kind").is_string() ||
            !entry.at("allDirectionsIdleWalk").is_boolean() ||
            !read_u32(entry.at("distinctIdleWalkFrames"), fact.distinct_idle_walk_frames))
            return fail();
        fact.kind = entry.at("kind").get<std::string>();
        fact.all_directions_idle_walk = entry.at("allDirectionsIdleWalk").get<bool>();
        result.follower_facts.push_back(std::move(fact));
    }
    return Result<producer::FieldActorVisualsResult>::success(std::move(result));
}

Json json_field_actor_visuals(const producer::FieldActorVisualsResult& result) {
    Json facts = Json::array();
    for (const producer::FieldActorFollowerFact& fact : result.follower_facts) {
        facts.push_back(Json{{"visualId", fact.visual_id},
                             {"spriteId", fact.sprite_id},
                             {"kind", fact.kind},
                             {"allDirectionsIdleWalk", fact.all_directions_idle_walk},
                             {"distinctIdleWalkFrames", fact.distinct_idle_walk_frames}});
    }
    return Json{{"type", "field_actor_visuals"},
                {"index", json_literal_value(result.index, 0U)},
                {"provenance", json_literal_value(result.provenance, 0U)},
                {"overlayCpu", result.overlay_cpu},
                {"overlayId", result.overlay_id},
                {"ramAddress", result.ram_address},
                {"tableOffset", result.table_offset},
                {"spanBytes", result.span_bytes},
                {"overlaySpanSha1", result.overlay_span_sha1},
                {"effectFlagsSha1", result.effect_flags_sha1},
                {"archive", json_archive_fact(result.archive)},
                {"staticArchive", json_archive_fact(result.static_archive)},
                {"followerParams", json_archive_fact(result.follower_params)},
                {"actorSpriteIds", json_u32_array(result.actor_sprite_ids)},
                {"followerVisualIds", json_u32_array(result.follower_visual_ids)},
                {"paramIndexes", json_u32_array(result.param_indexes)},
                {"followerFacts", std::move(facts)},
                {"visualPaths", json_string_array(result.visual_paths)},
                {"atlasPaths", json_string_array(result.atlas_paths)}};
}

Result<producer::FieldActorLoaderVisualsResult>
decode_field_actor_loader_visuals(const Json& value) {
    const auto fail = []() {
        return Result<producer::FieldActorLoaderVisualsResult>::failure(
            malformed("snapshot field-actor loader visuals result is invalid"));
    };
    if (!exact_fields(value, {"type", "subjects", "atlasPaths", "overlaySpanSha1",
                              "effectFlagsSha1", "archive", "staticArchive"}))
        return fail();
    producer::FieldActorLoaderVisualsResult result;
    if (!value.at("overlaySpanSha1").is_string() || !value.at("effectFlagsSha1").is_string() ||
        !read_archive_fact(value.at("archive"), result.archive) ||
        !read_archive_fact(value.at("staticArchive"), result.static_archive) ||
        !read_string_array(value.at("atlasPaths"), result.atlas_paths))
        return fail();
    result.overlay_span_sha1 = value.at("overlaySpanSha1").get<std::string>();
    result.effect_flags_sha1 = value.at("effectFlagsSha1").get<std::string>();
    const Json& subjects = value.at("subjects");
    if (!subjects.is_array())
        return fail();
    std::size_t budget = 4194304U;
    for (const Json& entry : subjects) {
        if (!exact_fields(entry, {"key", "path", "spriteId", "kind", "frameWidth", "frameHeight",
                                  "frameCount", "eastWalk", "atlasSha1"}))
            return fail();
        producer::FieldActorLoaderSubjectFact fact;
        if (!entry.at("key").is_string() || !entry.at("path").is_string() ||
            !read_u32(entry.at("spriteId"), fact.sprite_id) || !entry.at("kind").is_string() ||
            !read_u32(entry.at("frameWidth"), fact.frame_width) ||
            !read_u32(entry.at("frameHeight"), fact.frame_height) ||
            !read_u32(entry.at("frameCount"), fact.frame_count) ||
            !entry.at("atlasSha1").is_string())
            return fail();
        fact.key = entry.at("key").get<std::string>();
        fact.path = entry.at("path").get<std::string>();
        fact.kind = entry.at("kind").get<std::string>();
        fact.atlas_sha1 = entry.at("atlasSha1").get<std::string>();
        if (!entry.at("eastWalk").is_null()) {
            producer::LiteralValue walk;
            if (!decode_literal_value(entry.at("eastWalk"), walk, 0U, budget))
                return fail();
            fact.east_walk = std::move(walk);
        }
        result.subjects.push_back(std::move(fact));
    }
    return Result<producer::FieldActorLoaderVisualsResult>::success(std::move(result));
}

Json json_field_actor_loader_visuals(const producer::FieldActorLoaderVisualsResult& result) {
    Json subjects = Json::array();
    for (const producer::FieldActorLoaderSubjectFact& fact : result.subjects) {
        Json entry{{"key", fact.key},
                   {"path", fact.path},
                   {"spriteId", fact.sprite_id},
                   {"kind", fact.kind},
                   {"frameWidth", fact.frame_width},
                   {"frameHeight", fact.frame_height},
                   {"frameCount", fact.frame_count},
                   {"atlasSha1", fact.atlas_sha1}};
        entry["eastWalk"] =
            fact.east_walk ? json_literal_value(*fact.east_walk, 0U) : Json(nullptr);
        subjects.push_back(std::move(entry));
    }
    return Json{{"type", "field_actor_loader_visuals"},
                {"subjects", std::move(subjects)},
                {"atlasPaths", json_string_array(result.atlas_paths)},
                {"overlaySpanSha1", result.overlay_span_sha1},
                {"effectFlagsSha1", result.effect_flags_sha1},
                {"archive", json_archive_fact(result.archive)},
                {"staticArchive", json_archive_fact(result.static_archive)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
