// G3D pattern and building model operation inputs.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct G3dModelClip final {
    std::string id;
    std::string semantic_name;
    RasterSourceInput source;
    std::uint32_t member_id = 0;
    // Optional descriptor clip name override; absent stamps the id.
    std::optional<std::string> name;
    // When true the compiled clip record omits its source field.
    bool strip_source = false;
    // When true a clip whose decoded targets are empty is skipped and
    // projected in the result dropped list instead of compiled.
    bool drop_empty = false;
    // When true the clip name stamps from the decoded animation name
    // instead of the recipe-supplied name/id.
    bool name_from_source = false;
    // When true the compiled clip source record is retained verbatim
    // (type/archive/memberId/sha1) instead of the trimmed form.
    bool full_source = false;
    // Clip source type override (default "nitro").
    std::optional<std::string> source_type;
    // When true the clip stamps an empty semanticNames array.
    bool no_semantic_names = false;
};

struct G3dModelDroppedClip final {
    std::string id;
    std::string name;
    std::uint32_t frame_count = 0;
    friend bool operator==(const G3dModelDroppedClip&, const G3dModelDroppedClip&) = default;
};

// Dynamic model projection (nitro.g3d.model): compiles one BMD0 model
// plus its selected clips into the current dynamic descriptor and the
// content-keyed geometry/texture bank files. The descriptor is the
// manifest-embedded value, carried as the typed result projection.
struct G3dModelOperation final {
    RasterSourceInput model;
    std::string key;
    std::string archive_alias;
    std::uint32_t member_id = 0;
    std::vector<G3dModelClip> clips;
    // Static form: compile the shared static projection instead of the
    // dynamic one (requires no clips).
    bool static_model = false;
    // Whole-member LZ11 form: model and clip members are decompressed
    // at execution (hashes stay over the raw member bytes).
    bool compressed = false;
    SelectorIdOutput geometry_banks;
    SelectorIdOutput texture_banks;
};

struct G3dModelClipHash final {
    std::uint32_t member_id = 0;
    std::string sha1;
    friend bool operator==(const G3dModelClipHash&, const G3dModelClipHash&) = default;
};

struct G3dModelResult final {
    LiteralValue descriptor;
    std::vector<std::string> geometry_paths;
    std::vector<std::string> texture_paths;
    // Clips skipped under drop_empty, in clip order (empty by default).
    std::vector<G3dModelDroppedClip> dropped_clips;
    // Raw source-member hashes (model plus included clips, in order).
    std::string model_sha1;
    std::string model_name;
    std::vector<G3dModelClipHash> clip_sha1s;
    friend bool operator==(const G3dModelResult&, const G3dModelResult&) = default;
};

// Dynamic model carrying one synthesized pattern clip: the recipe
// supplies the pattern-table member and lifecycle scalars (mode plus
// fixed frame count or hold frame); native decodes the compact pattern
// format and compiles the model. With base_pattern the reaction form
// applies (cumulative synthesis over that member).
struct PatternModelOperation final {
    RasterSourceInput model;
    RasterSourceInput pattern;
    std::optional<RasterSourceInput> base_pattern;
    std::optional<RasterSourceInput> texture_pack;
    std::optional<RasterSourceInput> selector_pack;
    std::string key;
    std::string archive_alias;
    std::uint32_t member_id = 0;
    // "fixed" (num_frame) or "hold" (hold_frame).
    std::string num_frame_mode = "fixed";
    std::uint32_t num_frame = 0;
    std::uint32_t hold_frame = 0;
    // Optional played-effect schedule: replay the pattern sequence once
    // per speed, expanding the keys over the whole lifecycle.
    std::vector<std::uint32_t> play_speeds;
    std::optional<std::uint32_t> sequence_end;
    std::uint32_t material_index = 0;
    std::string clip_id;
    std::string clip_name;
    std::string clip_source_type;
    std::string clip_source_format;
    std::string clip_source_archive;
    SelectorIdOutput geometry_banks;
    SelectorIdOutput texture_banks;
};

// One Lua-selected building model: member plus placement/key facts
// the finalize needs; requireLoaded mirrors the hgss.map gate.
struct BuildingModelSelection final {
    std::uint32_t model_member_id = 0;
    bool placed = false;
    std::optional<std::string> descriptor_key;
    bool require_loaded = false;
    friend bool operator==(const BuildingModelSelection&, const BuildingModelSelection&) = default;
};

struct BuildingModelOperation final {
    // mapMatrices, areaData, landData, areaBuildConfig, buildingTextures,
    // interiorBuildModels, interiorBuildAnimList, exteriorBuildModels,
    // exteriorBuildAnimList, buildAnim
    std::array<std::string, 10> source_paths;
    // Explicit-archive mode: when explicit_model is set the operation
    // borrows no map context -- model/anim-list archives are named
    // directly and textures bind from the embedded pack unless an
    // explicit texture pack member is supplied. map_record is then
    // unused and has_map_record stays false.
    std::optional<std::string> explicit_model;
    std::optional<std::string> explicit_anim_list;
    std::optional<std::string> explicit_texture_pack;
    std::optional<std::uint32_t> explicit_texture_pack_member_id;
    bool has_map_record = false;
    SourceMapRecord map_record;
    std::vector<BuildingModelSelection> selections;
    SelectorIdOutput geometry_banks;
    SelectorIdOutput texture_banks;
};

struct BuildingClipFrameCountResult final {
    std::string name;
    std::uint32_t frame_count = 0;
    friend bool operator==(const BuildingClipFrameCountResult&,
                           const BuildingClipFrameCountResult&) = default;
};

struct BuildingSourceHashResult final {
    std::uint32_t member_id = 0;
    std::string sha1;
    friend bool operator==(const BuildingSourceHashResult&,
                           const BuildingSourceHashResult&) = default;
};

struct BuildingSelectionResult final {
    std::uint32_t model_member_id = 0;
    std::string identity_key;
    LiteralValue descriptor;
    std::vector<BuildingClipFrameCountResult> clip_frame_counts;
    std::string model_sha1;
    std::string anim_list_sha1;
    std::vector<std::int64_t> placement_indices;
    // Ordered [model, anim list, build_anim clips..., texture pack].
    std::vector<BuildingSourceHashResult> source_hashes;
    friend bool operator==(const BuildingSelectionResult&,
                           const BuildingSelectionResult&) = default;
};

struct BuildingModelResult final {
    std::vector<BuildingSelectionResult> selections;
    std::uint32_t texture_pack_member_id = 0;
    std::string texture_pack_sha1;
    std::vector<std::string> geometry_paths;
    std::vector<std::string> texture_paths;
    friend bool operator==(const BuildingModelResult&, const BuildingModelResult&) = default;
};

struct PatternModelResult final {
    LiteralValue descriptor;
    std::vector<std::string> geometry_paths;
    std::vector<std::string> texture_paths;
    std::string model_sha1;
    // Empty when the embedded model pack supplied the textures.
    std::string texture_pack_sha1;
    // Empty when no selector pack was supplied.
    std::string selector_pack_sha1;
    std::uint32_t clip_frame_count = 0;
    friend bool operator==(const PatternModelResult&, const PatternModelResult&) = default;
};

} // namespace portemon::runtime::producer
