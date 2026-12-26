// Shared HGSS building-model mechanics: map resolution plus one build
// model's descriptor, banks and source hashes. Callers own descriptor
// key policy and any record assembly around the returned projection.
#pragma once

#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/rom/source.hpp"

#include <map>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::producer::model {

struct BuildingArchives final {
    std::string map_matrices;
    std::string area_data;
    std::string land_data;
    std::string area_build_config;
    std::string building_textures;
    std::string interior_models;
    std::string interior_anim_list;
    std::string exterior_models;
    std::string exterior_anim_list;
    std::string build_anim;
    // Explicit-archive mode (no map context): the model and anim-list
    // archives are named directly instead of chosen by area type, and
    // textures come from the model's embedded pack unless an explicit
    // texture-pack archive member is supplied.
    std::optional<std::string> explicit_model;
    std::optional<std::string> explicit_anim_list;
    std::optional<std::string> explicit_texture_pack;
    std::optional<std::uint32_t> explicit_texture_pack_member_id;
    bool preview_static_policy = false;
};

// Recipe-declared rebinding of one build model's animation records onto
// another's descriptor (the Cianwood water/winch records): copy the
// source member's clips onto the target with prefixed ids, or rename
// the target's first clip. Scoped to the interior archive when set.
struct BuildingExtraClipBinding final {
    std::uint32_t target_member_id = 0;
    std::uint32_t source_member_id = 0;
    std::string id_prefix;
    bool per_record_index = false;
    bool first_clip_only = false;
    bool interior_only = false;
};

struct BuildingMapContext final {
    map::AreaData area;
    map::LandData land;
    std::string area_type;
};

struct BuildingClipFrameCount final {
    std::string name;
    std::uint32_t frame_count = 0;
    friend bool operator==(const BuildingClipFrameCount&, const BuildingClipFrameCount&) = default;
};

// MapResolver mechanics: matrix center cell selects the land member;
// the area record supplies the texture pack and building archives.
[[nodiscard]] Result<BuildingMapContext>
resolve_building_map(const rom::SourceOwner& source, const BuildingArchives& archives,
                     const SourceMapRecord& map_record,
                     const std::shared_ptr<storage::ByteAccounting>& accounting);

struct BuiltBuildingModelCore final {
    LiteralValue descriptor;
    std::string identity_key;
    std::map<std::string, std::vector<std::byte>> geometry_banks;
    std::map<std::string, std::string> texture_banks;
    // Ordered [model, anim list, build_anim clips..., texture pack].
    std::vector<field_effects::SourceMemberHash> source_hashes;
    std::vector<BuildingClipFrameCount> clip_frame_counts;
    std::string model_sha1;
    std::string anim_list_sha1;
    std::optional<StaticModelProjection> static_projection;
    std::vector<std::int64_t> placement_indices;
};

// Semantic runtime role for a building clip by source name suffix
// (door open/close, escalator), or nothing for unroled clips.
[[nodiscard]] std::optional<std::string_view> building_clip_role(std::string_view clip_name);

// Area texture pack decoded once per area and shared by every
// building compile in that area. The buffer owns the bytes the
// pack's spans borrow from.
struct BuildingTexturePack final {
    storage::ImmutableBuffer buffer;
    nitro::g3d::TexturePack pack;
    std::string sha1;
};

// Compiles one build model (static when its anim list carries no
// resources, dynamic otherwise). descriptor_key when set is stamped as
// the descriptor key; otherwise the identity key is stamped. Land data
// only contributes placement indices for the member.
[[nodiscard]] Result<BuiltBuildingModelCore>
compile_building_model(const rom::SourceOwner& source, const BuildingArchives& archives,
                       const map::AreaData& area, const map::LandData* land,
                       std::uint32_t model_member_id,
                       const std::optional<std::string>& descriptor_key, bool require_loaded,
                       std::string_view geometry_directory, std::string_view geometry_suffix,
                       std::string_view texture_directory, std::string_view texture_suffix,
                       const std::shared_ptr<storage::ByteAccounting>& accounting,
                       std::span<const BuildingExtraClipBinding> extra_bindings = {},
                       const BuildingTexturePack* area_texture_pack = nullptr);

} // namespace portemon::runtime::producer::model
