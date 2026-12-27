// One HGSS build model: area/land resolution, build-config membership,
// animation-list clips and static/dynamic projection.
#include "runtime/src/producer/model/building.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/reader.hpp"

#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include <algorithm>
#include <cmath>
#include <utility>

namespace portemon::runtime::producer::model {
namespace {

// Shared literal helpers from operation_support.
const LiteralValue* literal_field(const LiteralValue& value, std::string_view name) {
    return operation_detail::literal_field_value(value, name);
}
LiteralValue literal_with_field(const LiteralValue& value, std::string name,
                                LiteralValue replacement) {
    return operation_detail::literal_replace_field(value, std::move(name), std::move(replacement));
}

// Identity is hashed over the descriptor in its map-bank path form: the
// oracle BuildingModelCompiler hashes before consumers retarget bank paths
// to their own family directories, so geometry/texture/variant references
// are repointed at the map prefixes (basename content key preserved).
LiteralValue identity_path_form(const LiteralValue& value, std::string_view role);

LiteralValue retarget_bank_path(const std::string& path, std::string_view prefix) {
    const std::size_t slash = path.rfind('/');
    return LiteralValue{std::string(prefix) +
                        (slash == std::string::npos ? path : path.substr(slash + 1U))};
}

LiteralValue identity_path_form(const LiteralValue& value, std::string_view role) {
    constexpr std::string_view geometry_prefix = "assets/generated/maps/models/";
    constexpr std::string_view texture_prefix = "assets/generated/maps/texture-banks/";
    if (!role.empty()) {
        const std::string_view prefix = role == "geometry" ? geometry_prefix : texture_prefix;
        if (const auto* text = std::get_if<std::string>(&value.value))
            return retarget_bank_path(*text, prefix);
        if (const auto* file = literal_field(value, "file")) {
            if (const auto* file_text = std::get_if<std::string>(&file->value))
                return literal_with_field(value, "file", retarget_bank_path(*file_text, prefix));
        }
        return value;
    }
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || !*table)
        return value;
    auto result = std::make_shared<LiteralValue::Table>();
    result->entries.reserve((*table)->entries.size());
    for (const LiteralEntry& entry : (*table)->entries) {
        const auto* key = std::get_if<std::string>(&entry.key.value);
        const std::string_view child_role = key == nullptr       ? ""
                                            : *key == "geometry" ? "geometry"
                                            : *key == "texture"  ? "texture"
                                                                 : "";
        result->entries.push_back({entry.key, identity_path_form(entry.value, child_role)});
    }
    return LiteralValue{LiteralValue::TableOwner(std::move(result))};
}

} // namespace

std::optional<std::string_view> building_clip_role(std::string_view clip_name) {
    struct RolePattern final {
        std::string_view pattern;
        std::string_view role;
    };
    constexpr std::array<RolePattern, 16> role_patterns{{
        {"door_mop", "door.open"},
        {"door_mcl", "door.close"},
        {"door_op", "door.open"},
        {"door_cl", "door.close"},
        {"ele_door1_op", "door.open"},
        {"ele_door1_cl", "door.close"},
        {"kn_door2_op", "door.open"},
        {"kn_door2_cl", "door.close"},
        {"poke_c_op", "door.open"},
        {"poke_c_cl", "door.close"},
        {"psentry_d_op", "door.open"},
        {"psentry_d_cl", "door.close"},
        {"pc04_op", "door.open"},
        {"pc04_cl", "door.close"},
        {"stair_pc_u01u", "escalator"},
        {"stair_pc_u01d", "escalator"},
    }};
    for (const RolePattern& pattern : role_patterns) {
        if (clip_name.size() >= pattern.pattern.size() && clip_name.ends_with(pattern.pattern))
            return pattern.role;
    }
    return std::nullopt;
}

Result<BuildingMapContext>
resolve_building_map(const rom::SourceOwner& source, const BuildingArchives& archives,
                     const SourceMapRecord& map_record,
                     const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto matrix_member = rom::read_narc_member(source, archives.map_matrices,
                                               map_record.matrix_member_id, accounting);
    if (!matrix_member)
        return Result<BuildingMapContext>::failure(matrix_member.error());
    auto matrix = map::decode_map_matrix(matrix_member.value()->bytes(), map_record.id);
    if (!matrix)
        return Result<BuildingMapContext>::failure(matrix.error());
    auto selected_cell = map::select_map_center_cell(matrix.value(), map_record.id);
    if (!selected_cell)
        return Result<BuildingMapContext>::failure(selected_cell.error());
    auto area_member = rom::read_narc_member(source, archives.area_data,
                                             map_record.area_data_member_id, accounting);
    if (!area_member)
        return Result<BuildingMapContext>::failure(area_member.error());
    auto area = map::decode_area_data(area_member.value()->bytes());
    if (!area)
        return Result<BuildingMapContext>::failure(area.error());
    auto land_member = rom::read_narc_member(source, archives.land_data,
                                             selected_cell.value().land_data_member_id, accounting);
    if (!land_member)
        return Result<BuildingMapContext>::failure(land_member.error());
    auto land = map::decode_land_data(land_member.value()->bytes());
    if (!land)
        return Result<BuildingMapContext>::failure(land.error());
    const std::string area_type = area.value().area_type_raw == 0U   ? "indoor"
                                  : area.value().area_type_raw == 1U ? "outdoor"
                                                                     : "";
    if (area_type.empty())
        return Result<BuildingMapContext>::failure(
            Error{ErrorCode::invalid_input, "building area type is unsupported"});
    return Result<BuildingMapContext>::success(
        BuildingMapContext{area.value(), std::move(land).value(), area_type});
}

Result<std::monostate> static check_building_model_loaded(
    const rom::SourceOwner& source, const BuildingArchives& archives, const map::AreaData& area,
    std::uint32_t model_member_id, const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto config_member = rom::read_narc_member(source, archives.area_build_config,
                                               area.building_texture_pack_id, accounting);
    if (!config_member)
        return Result<std::monostate>::failure(config_member.error());
    const auto config_bytes = config_member.value()->bytes();
    const codec::Reader config(config_bytes);
    const auto count = config.u16le(0);
    if (!count || count.value() > (config_bytes.size() - 2U) / 2U)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "area build config is malformed"});
    bool loaded = false;
    for (std::uint32_t index = 0; index < count.value(); ++index) {
        const auto configured = config.u16le(2U + index * 2U);
        if (!configured)
            return Result<std::monostate>::failure(configured.error());
        loaded |= configured.value() == model_member_id;
    }
    if (!loaded)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "building model is absent from area build config"});
    return Result<std::monostate>::success();
}

static Result<std::monostate>
apply_embedded_texture_pack_if_missing(std::span<const std::byte> model_bytes,
                                       Result<nitro::g3d::TexturePack>& textures) {
    auto embedded = nitro::g3d::decode_model_texture_pack(model_bytes);
    if (!embedded)
        return Result<std::monostate>::failure(embedded.error());
    auto& embedded_pack_opt = embedded.value();
    if (!embedded_pack_opt)
        return Result<std::monostate>::success();
    auto embedded_pack = std::move(embedded_pack_opt).value();
    auto file = nitro::g3d::decode_file(model_bytes, "BMD0");
    auto models = file ? nitro::g3d::decode_mdl0_models(file.value())
                       : Result<std::vector<nitro::g3d::ModelReference>>::failure(file.error());
    if (!models || models.value().empty())
        return Result<std::monostate>::success();
    auto header = nitro::g3d::decode_model_header_info(models.value().front());
    auto materials = header
                         ? nitro::g3d::decode_model_materials(models.value().front(),
                                                              header.value().material_offset)
                         : Result<std::vector<nitro::g3d::MaterialRecord>>::failure(header.error());
    if (!materials)
        return Result<std::monostate>::success();
    bool missing_from_area = false;
    for (const auto& material : materials.value()) {
        if (!material.texture_name)
            continue;
        const std::string& texture_name = material.texture_name.value();
        const bool in_area =
            std::any_of(textures.value().textures.begin(), textures.value().textures.end(),
                        [&texture_name](const nitro::g3d::TextureRecord& candidate) {
                            return candidate.name == texture_name;
                        });
        if (!in_area) {
            missing_from_area = true;
            break;
        }
    }
    if (missing_from_area)
        textures = Result<nitro::g3d::TexturePack>::success(std::move(embedded_pack));
    return Result<std::monostate>::success();
}

Result<std::monostate> static resolve_building_textures(
    const rom::SourceOwner& source, const BuildingArchives& archives, const map::AreaData& area,
    std::uint32_t model_member_id, bool embedded_only, std::span<const std::byte> model_bytes,
    const BuildingTexturePack* area_texture_pack,
    const std::shared_ptr<storage::ByteAccounting>& accounting, std::string& texture_pack_sha1,
    nitro::g3d::TexturePack& textures_out,
    std::optional<storage::ImmutableBuffer>& texture_member_out) {
    std::optional<storage::ImmutableBuffer> texture_member;
    if (!embedded_only && area_texture_pack != nullptr && model_member_id != 0U) {
        texture_pack_sha1 = area_texture_pack->sha1;
    } else if (!embedded_only) {
        const std::string& pack_path =
            archives.explicit_texture_pack.value_or(archives.building_textures);
        const std::uint32_t pack_member_id =
            archives.explicit_texture_pack_member_id.value_or(area.building_texture_pack_id);
        auto member = rom::read_narc_member(source, pack_path, pack_member_id, accounting);
        if (!member)
            return Result<std::monostate>::failure(member.error());
        texture_pack_sha1 = codec::sha1_hex(member.value()->bytes());
        texture_member = std::move(member).value();
    }
    // The dummy box (member 0) carries its own embedded TEX0 pack;
    // placed models resolve textures from the area texture pack.
    // Standalone preview models carry their embedded pack in the model
    // member instead: when a material texture is absent from the area
    // pack but present in the embedded pack, it is authoritative.
    Result<nitro::g3d::TexturePack> textures = [&]() -> Result<nitro::g3d::TexturePack> {
        if (embedded_only || model_member_id == 0U) {
            auto pack = nitro::g3d::decode_model_texture_pack(model_bytes);
            if (!pack)
                return Result<nitro::g3d::TexturePack>::failure(pack.error());
            if (!pack.value())
                return Result<nitro::g3d::TexturePack>::failure(
                    Error{ErrorCode::invalid_input, "NSBMD_TEX0_SECTION_MISSING"});
            return Result<nitro::g3d::TexturePack>::success(std::move(*pack.value()));
        }
        if (area_texture_pack != nullptr)
            return Result<nitro::g3d::TexturePack>::success(area_texture_pack->pack);
        return nitro::g3d::decode_btx0(texture_member.value()->bytes());
    }();
    if (!textures)
        return Result<std::monostate>::failure(textures.error());
    if (!embedded_only && model_member_id != 0U) {
        if (const auto applied = apply_embedded_texture_pack_if_missing(model_bytes, textures);
            !applied)
            return Result<std::monostate>::failure(applied.error());
    }
    textures_out = std::move(textures).value();
    // The resolved pack's source span may point into texture_member;
    // the caller keeps it alive until every projection is decoded.
    texture_member_out = std::move(texture_member);
    return Result<std::monostate>::success();
}

std::vector<const BuildingExtraClipBinding*> static applicable_building_bindings(
    std::span<const BuildingExtraClipBinding> extra_bindings, std::uint32_t model_member_id,
    bool interior) {
    std::vector<const BuildingExtraClipBinding*> applicable_bindings;
    for (const BuildingExtraClipBinding& binding : extra_bindings) {
        if (binding.target_member_id != model_member_id)
            continue;
        if (binding.interior_only && interior == false)
            continue;
        applicable_bindings.push_back(&binding);
    }
    return applicable_bindings;
}

static Result<LiteralValue> compile_building_clip(std::span<const std::byte> bytes,
                                                  std::uint32_t resource_id,
                                                  AnimationClipSource& clip_source) {
    auto file = nitro::g3d::decode_file(bytes);
    if (!file)
        return Result<LiteralValue>::failure(file.error());
    const std::string clip_id = "build_anim-" + std::to_string(resource_id);
    LiteralValue clip;
    if (file.value().magic == "BCA0") {
        auto decoded = nitro::g3d::decode_nsbca(bytes);
        if (!decoded || decoded.value().empty())
            return Result<LiteralValue>::failure(
                decoded ? Error{ErrorCode::invalid_input, "building joint animation has no clips"}
                        : decoded.error());
        clip_source.format = "NSBCA";
        auto compiled = compile_joint_clip(decoded.value().front(), clip_id, clip_source);
        if (!compiled)
            return Result<LiteralValue>::failure(compiled.error());
        clip = std::move(compiled).value();
    } else if (file.value().magic == "BTA0") {
        auto decoded = nitro::g3d::decode_nsbta(bytes);
        if (!decoded || decoded.value().empty())
            return Result<LiteralValue>::failure(
                decoded ? Error{ErrorCode::invalid_input, "building SRT animation has no clips"}
                        : decoded.error());
        clip_source.format = "NSBTA";
        auto compiled = compile_srt_clip(decoded.value().front(), clip_id, clip_source);
        if (!compiled)
            return Result<LiteralValue>::failure(compiled.error());
        clip = std::move(compiled).value();
    } else if (file.value().magic == "BTP0") {
        auto decoded = nitro::g3d::decode_nsbtp(bytes);
        if (!decoded || decoded.value().empty())
            return Result<LiteralValue>::failure(
                decoded ? Error{ErrorCode::invalid_input, "building pattern animation has no clips"}
                        : decoded.error());
        clip_source.format = "NSBTP";
        clip = compile_pattern_clip(decoded.value().front(), clip_id, clip_source);
    } else if (file.value().magic == "BMA0") {
        auto decoded = nitro::g3d::decode_nsbma(bytes);
        if (!decoded || decoded.value().empty())
            return Result<LiteralValue>::failure(
                decoded
                    ? Error{ErrorCode::invalid_input, "building material animation has no clips"}
                    : decoded.error());
        clip_source.format = "NSBMA";
        auto compiled = compile_material_clip(decoded.value().front(), clip_id, clip_source);
        if (!compiled)
            return Result<LiteralValue>::failure(compiled.error());
        clip = std::move(compiled).value();
    } else {
        return Result<LiteralValue>::failure(
            Error{ErrorCode::invalid_input, "building animation format is unsupported"});
    }
    return Result<LiteralValue>::success(std::move(clip));
}

static Result<std::monostate> compile_building_clips(
    const rom::SourceOwner& source, const BuildingArchives& archives,
    std::span<const std::uint32_t> anim_resource_ids, bool ordinary_policy, bool banded,
    const std::shared_ptr<storage::ByteAccounting>& accounting, std::vector<LiteralValue>& clips,
    std::vector<BuildingClipFrameCount>& clip_frame_counts,
    std::vector<field_effects::SourceMemberHash>& source_hashes, bool& has_door_clips) {
    clips.reserve(anim_resource_ids.size());
    for (const std::uint32_t resource_id : anim_resource_ids) {
        auto resource = rom::read_narc_member(source, archives.build_anim, resource_id, accounting);
        if (!resource)
            return Result<std::monostate>::failure(resource.error());
        const std::string sha1 = codec::sha1_hex(resource.value()->bytes());
        AnimationClipSource clip_source{"nitro", {}, "build_anim", resource_id, sha1};
        auto compiled_clip =
            compile_building_clip(resource.value()->bytes(), resource_id, clip_source);
        if (!compiled_clip)
            return Result<std::monostate>::failure(compiled_clip.error());
        LiteralValue clip = std::move(compiled_clip).value();
        const LiteralValue* clip_name = literal_field(clip, "name");
        const LiteralValue* clip_frames = literal_field(clip, "frameCount");
        const auto* name_text =
            clip_name == nullptr ? nullptr : std::get_if<std::string>(&clip_name->value);
        const auto* frames_number =
            clip_frames == nullptr ? nullptr : std::get_if<double>(&clip_frames->value);
        if (name_text == nullptr || frames_number == nullptr || *frames_number < 0.0 ||
            std::floor(*frames_number) != *frames_number)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "building model inputs are invalid"});
        clip_frame_counts.push_back(
            BuildingClipFrameCount{*name_text, static_cast<std::uint32_t>(*frames_number)});
        if (const auto role = building_clip_role(*name_text)) {
            if (*role == "door.open" || *role == "door.close")
                has_door_clips = true;
            auto names = std::make_shared<LiteralValue::Table>();
            names->entries.push_back({LiteralKey{1U}, LiteralValue{std::string(*role)}});
            clip = literal_with_field(clip, "semanticNames",
                                      LiteralValue{LiteralValue::TableOwner{names}});
        }
        if (ordinary_policy)
            clip = literal_with_field(clip, "ambientLoop", LiteralValue{true});
        if (banded) {
            // Band slots follow the source record order (morn, day,
            // eve, nite); slots past the fourth carry no band.
            constexpr std::array<std::string_view, 4> bands{"morn", "day", "eve", "nite"};
            if (clips.size() < bands.size())
                clip = literal_with_field(clip, "timeBand",
                                          LiteralValue{std::string(bands[clips.size()])});
        }
        clips.push_back(std::move(clip));
        source_hashes.push_back({resource_id, sha1});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> apply_building_extra_clips(
    const rom::SourceOwner& source, const BuildingArchives& archives, const map::AreaData& area,
    std::string_view geometry_directory, std::string_view geometry_suffix,
    std::string_view texture_directory, std::string_view texture_suffix,
    const std::shared_ptr<storage::ByteAccounting>& accounting,
    const BuildingTexturePack* area_texture_pack,
    std::span<const BuildingExtraClipBinding*> applicable_bindings,
    std::vector<LiteralValue>& clips, std::vector<BuildingClipFrameCount>& clip_frame_counts,
    std::vector<field_effects::SourceMemberHash>& source_hashes) {
    for (const BuildingExtraClipBinding* binding : applicable_bindings) {
        if (binding->first_clip_only) {
            if (clips.empty())
                return Result<std::monostate>::failure(Error{
                    ErrorCode::invalid_input, "extra clip binding target carries no first clip"});
            const LiteralValue* id_value = literal_field(clips.front(), "id");
            const auto* id_text =
                id_value == nullptr ? nullptr : std::get_if<std::string>(&id_value->value);
            if (id_text == nullptr)
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "extra clip binding clip has no id"});
            clips.front() = literal_with_field(clips.front(), "id",
                                               LiteralValue{binding->id_prefix + *id_text});
            continue;
        }
        auto source_compiled = compile_building_model(
            source, archives, area, nullptr, binding->source_member_id, std::nullopt, false,
            geometry_directory, geometry_suffix, texture_directory, texture_suffix, accounting, {},
            area_texture_pack);
        if (!source_compiled)
            return Result<std::monostate>::failure(source_compiled.error());
        const LiteralValue* animations =
            literal_field(source_compiled.value().descriptor, "animations");
        const auto* animations_table =
            animations == nullptr ? nullptr
                                  : std::get_if<LiteralValue::TableOwner>(&animations->value);
        if (animations_table == nullptr || !*animations_table)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "extra clip binding source has no clips"});
        std::size_t record_index = 0;
        for (const LiteralEntry& entry : (*animations_table)->entries) {
            ++record_index;
            const LiteralValue* id_value = literal_field(entry.value, "id");
            const auto* id_text =
                id_value == nullptr ? nullptr : std::get_if<std::string>(&id_value->value);
            if (id_text == nullptr)
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input, "extra clip binding clip has no id"});
            std::string new_id = binding->id_prefix;
            if (binding->per_record_index)
                new_id += std::to_string(record_index) + ".";
            new_id += *id_text;
            clips.push_back(literal_with_field(entry.value, "id", LiteralValue{new_id}));
        }
        for (const BuildingClipFrameCount& frame_count : source_compiled.value().clip_frame_counts)
            clip_frame_counts.push_back(frame_count);
        for (const field_effects::SourceMemberHash& hash : source_compiled.value().source_hashes)
            source_hashes.push_back(hash);
    }
    return Result<std::monostate>::success();
}

Result<BuiltBuildingModelCore>
compile_building_model(const rom::SourceOwner& source, const BuildingArchives& archives,
                       const map::AreaData& area, const map::LandData* land,
                       std::uint32_t model_member_id,
                       const std::optional<std::string>& descriptor_key, bool require_loaded,
                       std::string_view geometry_directory, std::string_view geometry_suffix,
                       std::string_view texture_directory, std::string_view texture_suffix,
                       const std::shared_ptr<storage::ByteAccounting>& accounting,
                       std::span<const BuildingExtraClipBinding> extra_bindings,
                       const BuildingTexturePack* area_texture_pack) {
    if (area.area_type_raw != 0U && area.area_type_raw != 1U)
        return Result<BuiltBuildingModelCore>::failure(
            Error{ErrorCode::invalid_input, "building area type is unsupported"});
    const bool interior = area.area_type_raw == 0U;
    const std::string area_type = interior ? "indoor" : "outdoor";
    if (require_loaded) {
        if (auto step =
                check_building_model_loaded(source, archives, area, model_member_id, accounting);
            !step)
            return Result<BuiltBuildingModelCore>::failure(step.error());
    }

    const std::string animation_path = archives.explicit_anim_list.value_or(
        interior ? archives.interior_anim_list : archives.exterior_anim_list);
    auto animation_member =
        rom::read_narc_member(source, animation_path, model_member_id, accounting);
    if (!animation_member)
        return Result<BuiltBuildingModelCore>::failure(animation_member.error());
    // Anim-list records are exactly 0x18 bytes; decode through the one
    // shared decoder so banded (policy 0x08) records keep their slots.
    auto anim_list = decode_build_model_animation_list(animation_member.value()->bytes());
    if (!anim_list)
        return Result<BuiltBuildingModelCore>::failure(anim_list.error());
    std::vector<std::uint32_t> anim_resource_ids = anim_list.value().resource_ids;
    std::uint32_t door_sound_type = anim_list.value().door_sound_type;
    bool has_door_clips = false;
    const bool ordinary_policy =
        anim_list.value().registration == 1U && anim_list.value().policy == 0U &&
        anim_list.value().control == 0U && anim_list.value().area_gate == 0U;
    const bool preview_static =
        archives.preview_static_policy &&
        (anim_list.value().policy == 8U || anim_list.value().registration == 0U);
    const std::string model_path = archives.explicit_model.value_or(
        interior ? archives.interior_models : archives.exterior_models);
    auto model_member = rom::read_narc_member(source, model_path, model_member_id, accounting);
    if (!model_member)
        return Result<BuiltBuildingModelCore>::failure(model_member.error());
    // Explicit-archive mode without a texture pack binds textures only
    // from the model's embedded pack (the Safari preview closure).
    const bool embedded_only = archives.explicit_model && !archives.explicit_texture_pack;
    std::string texture_pack_sha1;
    nitro::g3d::TexturePack textures;
    std::optional<storage::ImmutableBuffer> texture_member_owner;
    if (auto step = resolve_building_textures(
            source, archives, area, model_member_id, embedded_only, model_member.value()->bytes(),
            area_texture_pack, accounting, texture_pack_sha1, textures, texture_member_owner);
        !step)
        return Result<BuiltBuildingModelCore>::failure(step.error());

    BuiltBuildingModelCore result;
    result.model_sha1 = codec::sha1_hex(model_member.value()->bytes());
    result.anim_list_sha1 = codec::sha1_hex(animation_member.value()->bytes());
    result.source_hashes.push_back({model_member_id, result.model_sha1});
    result.source_hashes.push_back({model_member_id, result.anim_list_sha1});
    if (land != nullptr) {
        for (const map::BuildingPlacement& placement : land->buildings) {
            if (placement.model_member_id == model_member_id)
                result.placement_indices.push_back(static_cast<std::int64_t>(placement.index));
        }
    }
    // Placeholder key for projection identity checks; the identity key
    // replaces it below when no descriptor key was supplied (identity
    // hashing strips the key field either way).
    const std::string stamp_key = descriptor_key.value_or("building");
    // Recipe extra clip bindings applicable to this member (interior
    // scope only where declared): a foreign source member contributes
    // copied clips, so the descriptor is dynamic even when this
    // member's own record carries no resources.
    auto applicable_bindings =
        applicable_building_bindings(extra_bindings, model_member_id, interior);

    const bool has_foreign_clips = std::any_of(
        applicable_bindings.begin(), applicable_bindings.end(),
        [](const BuildingExtraClipBinding* binding) { return binding->first_clip_only == false; });
    LiteralValue descriptor;
    if (anim_resource_ids.empty() && !has_foreign_clips) {
        auto projection = compile_static_model_projection(model_member.value()->bytes(), textures,
                                                          geometry_directory, geometry_suffix,
                                                          texture_directory, texture_suffix);
        if (!projection)
            return Result<BuiltBuildingModelCore>::failure(projection.error());
        descriptor = static_model_descriptor(stamp_key, projection.value(), false);
        result.static_projection = projection.value();
        result.geometry_banks = std::move(projection.value().model_banks);
        result.texture_banks = std::move(projection.value().texture_banks);
    } else {
        std::vector<LiteralValue> clips;
        if (auto step = compile_building_clips(
                source, archives, anim_resource_ids, ordinary_policy, anim_list.value().banded,
                accounting, clips, result.clip_frame_counts, result.source_hashes, has_door_clips);
            !step)
            return Result<BuiltBuildingModelCore>::failure(step.error());

        if (auto step = apply_building_extra_clips(
                source, archives, area, geometry_directory, geometry_suffix, texture_directory,
                texture_suffix, accounting, area_texture_pack, applicable_bindings, clips,
                result.clip_frame_counts, result.source_hashes);
            !step)
            return Result<BuiltBuildingModelCore>::failure(step.error());

        auto projection = compile_dynamic_model_projection(
            model_member.value()->bytes(), stamp_key, model_member_id, textures, geometry_directory,
            texture_directory, geometry_suffix, texture_suffix, clips, true);
        if (!projection)
            return Result<BuiltBuildingModelCore>::failure(projection.error());
        descriptor = projection.value().descriptor;
        result.geometry_banks = std::move(projection.value().geometry_banks);
        result.texture_banks = std::move(projection.value().texture_banks);
    }
    result.source_hashes.push_back(
        {area.building_texture_pack_id, embedded_only ? result.model_sha1 : texture_pack_sha1});
    if (has_door_clips) {
        if (door_sound_type < 1U || door_sound_type > 4U)
            return Result<BuiltBuildingModelCore>::failure(Error{
                ErrorCode::invalid_input, "door animation record has unsupported sound type"});
        descriptor = literal_with_field(descriptor, "doorSoundType",
                                        LiteralValue{static_cast<double>(door_sound_type)});
    }
    if (preview_static)
        descriptor = literal_with_field(descriptor, "previewStatic", LiteralValue{true});
    // The oracle identity/returned descriptor always carries memberId
    // (dynamic projections already do; static records gain it here).
    descriptor = literal_with_field(descriptor, "memberId",
                                    LiteralValue{static_cast<double>(model_member_id)});
    auto identity_key =
        building_model_key(area_type, model_member_id, identity_path_form(descriptor, ""));
    if (!identity_key)
        return Result<BuiltBuildingModelCore>::failure(identity_key.error());
    result.identity_key = std::move(identity_key).value();
    result.descriptor =
        descriptor_key ? std::move(descriptor)
                       : literal_with_field(descriptor, "key", LiteralValue{result.identity_key});
    return Result<BuiltBuildingModelCore>::success(std::move(result));
}

} // namespace portemon::runtime::producer::model
