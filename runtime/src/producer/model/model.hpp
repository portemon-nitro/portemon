// Shared static model projection used by field and map producers.
#pragma once

#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/producer/operation.hpp"

#include <array>
#include <map>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::producer::model {

struct StaticModelProjection final {
    std::vector<FieldCellBatch> batches;
    std::vector<FieldCellMaterial> materials;
    // Source material colour registers (diffuse, ambient, specular, emission) as RGB555.
    std::vector<std::array<std::uint16_t, 4>> material_colors;
    std::map<std::string, std::vector<std::byte>> model_banks;
    std::map<std::string, std::string> texture_banks;
    double model_extent_tiles_x;
    double model_extent_tiles_z;
    double position_scale;
};

struct DynamicDrawBatch final {
    std::uint32_t draw_index;
    std::uint32_t segment_index;
    std::uint8_t shape_index;
    std::uint8_t node_index;
    std::uint8_t material_index;
    bool billboard;
    std::optional<std::array<double, 16>> base_transform;
    std::optional<std::uint8_t> restore_slot;
    std::vector<std::optional<std::uint8_t>> straddle_sources;
    nitro::gx::Geometry geometry;
};

struct DynamicMaterial final {
    std::uint32_t id;
    std::string name;
    std::array<std::uint8_t, 4> base_color;
    std::array<std::array<std::uint8_t, 3>, 4> colors;
    // Descriptor diffuse tint: the merged material-compiler default.
    std::array<std::uint8_t, 4> diffuse;
    std::string alpha_mode;
    std::string polygon_mode;
    bool double_sided;
    std::uint8_t polygon_alpha;
    std::uint8_t texture_matrix_mode;
    std::uint16_t texture_width;
    std::uint16_t texture_height;
    struct Srt final {
        double trans_s;
        double trans_t;
        double rotation_sin;
        double rotation_cos;
        double scale_s;
        double scale_t;
        bool has_rotation;
        bool trans_one;
        bool rot_one;
        bool scale_one;
    };
    std::optional<Srt> srt;
    std::optional<std::array<std::uint32_t, 16>> srt_matrix;
    std::array<std::string, 2> wrap;
    std::array<bool, 2> flip;
    std::optional<std::string> texture_name;
    std::optional<std::string> palette_name;
};

struct DynamicGeometryBank final {
    std::vector<std::byte> bytes;
    std::vector<std::optional<std::uint32_t>> draw_indices;
};

struct DynamicModelProjection final {
    LiteralValue descriptor;
    // Clips left out of the descriptor because they bind nothing in the model.
    std::vector<LiteralValue> unbound_clips;
    std::map<std::string, std::vector<std::byte>> geometry_banks;
    std::map<std::string, std::string> texture_banks;
};

struct AnimationClipSource final {
    std::string type;
    std::string format;
    std::string archive;
    std::uint32_t member_id;
    std::string sha1;
};

struct BuildModelAnimationList final {
    std::vector<std::uint32_t> resource_ids;
    std::uint8_t registration;
    std::uint8_t policy;
    std::uint8_t control;
    std::uint8_t area_gate;
    std::uint8_t door_sound_type;
    bool banded;
};

[[nodiscard]] Result<BuildModelAnimationList>
decode_build_model_animation_list(std::span<const std::byte> source);

// Project-owned bank encoders: the G4TX texture bank and the static
// model GX bank are portemon formats, so they live with the model
// producer rather than the Nitro format layer.
[[nodiscard]] Result<nitro::g3d::EncodedTextureBank>
encode_texture_bank(std::string_view texture_name, std::optional<std::string_view> palette_name,
                    const nitro::g3d::DecodedTexture& texture);

// The geometry-engine state an SBC draw's display list starts from: the
// field material's seed when the draw reapplied it (or nothing was carried
// yet), otherwise the state the previous draw's list left behind. A
// material that sets vertex colour seeds the diffuse colour as the field
// diffuse source; any other material seeds nothing, so its list must issue
// COLOR or NORMAL before its first vertex.
[[nodiscard]] nitro::gx::EngineState
draw_start_state(const nitro::g3d::MaterialRecord& material, bool material_reapplied,
                 const std::optional<nitro::gx::EngineState>& carried);

// One SBC draw's display list decoded in model space with the draw's SBC
// matrix baked in, under the state it inherits.
struct DecodedDraw final {
    nitro::gx::Geometry geometry;
    std::uint32_t material_index;
};

// Decodes every draw (in submission order, so each list inherits the
// previous list's final state) with its SBC matrix baked in.
[[nodiscard]] Result<std::vector<DecodedDraw>>
decode_static_draws(std::span<const nitro::g3d::ShapeSource> shapes,
                    std::span<const nitro::g3d::EvaluatedDraw> draws,
                    std::span<const nitro::g3d::MaterialRecord> materials);

[[nodiscard]] Result<std::vector<std::byte>>
compile_static_model_bank(std::span<const DecodedDraw> draws,
                          std::span<const nitro::g3d::MaterialRecord> materials,
                          std::span<const std::optional<nitro::g3d::DecodedTexture>> textures,
                          bool conform_terrain = false);

[[nodiscard]] Result<StaticModelProjection> compile_static_model_projection(
    std::span<const std::byte> model_bytes, const nitro::g3d::TexturePack& texture_pack,
    std::string_view model_bank_directory, std::string_view model_bank_suffix,
    std::string_view texture_bank_directory, std::string_view texture_bank_suffix,
    bool terrain_boundary_repair = false);
[[nodiscard]] Result<LiteralValue>
compile_transform_program(std::span<const std::byte> model_bytes);
[[nodiscard]] Result<std::vector<DynamicDrawBatch>>
compile_dynamic_draw_batches(std::span<const std::byte> model_bytes);
[[nodiscard]] Result<std::vector<DynamicMaterial>>
compile_dynamic_materials(std::span<const std::byte> model_bytes);
[[nodiscard]] Result<DynamicGeometryBank>
compile_dynamic_geometry_bank(std::span<const std::byte> model_bytes,
                              const nitro::g3d::TexturePack& texture_pack);
[[nodiscard]] Result<DynamicModelProjection> compile_dynamic_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, std::string_view geometry_directory,
    std::string_view texture_directory, std::string_view geometry_suffix,
    std::string_view texture_suffix, std::span<const LiteralValue> animations,
    const nitro::g3d::TexturePack* selector_pack);

[[nodiscard]] LiteralValue static_model_batch(const FieldCellBatch& batch);
[[nodiscard]] LiteralValue static_model_material(const FieldCellMaterial& material, bool terrain);
[[nodiscard]] LiteralValue static_model_descriptor(std::string_view key,
                                                   const StaticModelProjection& projection,
                                                   bool terrain);
[[nodiscard]] Result<std::string> building_model_key(std::string_view area_type,
                                                     std::uint32_t member_id,
                                                     const LiteralValue& descriptor);
[[nodiscard]] LiteralValue compile_pattern_clip(const nitro::g3d::PatternAnimation& animation,
                                                std::string_view id,
                                                const AnimationClipSource& source,
                                                std::span<const std::string> semantic_names = {});
// Shared pattern-model compile: pattern clip (no semantic names) plus the
// dynamic projection, exactly as the field-effect tall-grass and follower
// reaction consumers assemble it.
[[nodiscard]] Result<DynamicModelProjection> compile_pattern_model_projection(
    std::span<const std::byte> model_bytes, std::string_view key, std::uint32_t member_id,
    const nitro::g3d::TexturePack& texture_pack, const nitro::g3d::PatternAnimation& animation,
    std::string_view clip_id, const AnimationClipSource& clip_source,
    std::string_view geometry_directory, std::string_view texture_directory,
    std::string_view geometry_suffix, std::string_view texture_suffix,
    const nitro::g3d::TexturePack* selector_pack = nullptr);
[[nodiscard]] Result<LiteralValue>
compile_srt_clip(const nitro::g3d::SrtAnimation& animation, std::string_view id,
                 const AnimationClipSource& source,
                 std::span<const std::string> semantic_names = {});
[[nodiscard]] Result<LiteralValue>
compile_joint_clip(const nitro::g3d::JointAnimation& animation, std::string_view id,
                   const AnimationClipSource& source,
                   std::span<const std::string> semantic_names = {});
[[nodiscard]] Result<LiteralValue>
compile_material_clip(const nitro::g3d::MaterialAnimation& animation, std::string_view id,
                      const AnimationClipSource& source,
                      std::span<const std::string> semantic_names = {});

} // namespace portemon::runtime::producer::model
