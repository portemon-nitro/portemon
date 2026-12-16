// Borrowed Nitro G3D container views used by native model and texture decoders.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/nitro/gx/gx.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <variant>
#include <vector>

namespace portemon::runtime::nitro::g3d {

struct Section final {
    std::uint32_t index;
    std::string magic;
    std::uint32_t offset;
    std::uint32_t size;
    std::span<const std::byte> bytes;
};

// Section payload spans borrow from source; its immutable owner must outlive this view.
struct File final {
    std::string magic;
    std::uint16_t version;
    std::uint32_t file_size;
    std::uint16_t header_size;
    std::span<const std::byte> source;
    std::vector<Section> sections;
};

struct DictionaryEntry final {
    std::uint32_t index;
    std::string name;
    std::size_t offset;
    std::span<const std::byte> bytes;
};

struct Dictionary final {
    std::uint8_t revision;
    std::uint8_t count;
    std::uint16_t size;
    std::uint16_t entry_offset;
    std::uint16_t unit_size;
    std::span<const std::byte> nodes;
    std::vector<DictionaryEntry> entries;
};

struct ModelReference final {
    std::uint32_t index;
    std::string name;
    std::size_t offset;
    std::span<const std::byte> bytes;
};

struct ModelInfo final {
    std::uint8_t sbc_type;
    std::uint8_t scaling_rule;
    std::uint8_t texture_matrix_mode;
    std::uint8_t node_count;
    std::uint8_t material_count;
    std::uint8_t shape_count;
    std::uint8_t first_unused_matrix_stack_id;
    float position_scale;
    float inverse_position_scale;
    std::uint16_t vertex_count;
    std::uint16_t polygon_count;
    std::uint16_t triangle_count;
    std::uint16_t quad_count;
    std::array<float, 6> box;
    float box_position_scale;
    float box_inverse_position_scale;
};

struct ModelHeaderInfo final {
    std::uint32_t size;
    std::uint32_t sbc_offset;
    std::uint32_t material_offset;
    std::uint32_t shape_offset;
    std::uint32_t envelope_matrix_offset;
    ModelInfo info;
};

struct Node final {
    std::uint32_t index;
    std::string name;
    std::uint16_t flags;
    std::uint8_t matrix_stack_index;
    std::array<float, 3> translation;
    std::array<float, 9> rotation;
    std::array<float, 3> scale;
    std::optional<std::array<float, 3>> inverse_scale;
};

struct InverseBindMatrix final {
    std::array<float, 16> inverse_position;
    std::array<float, 16> inverse_normal;
};

struct ShapeReference final {
    std::uint32_t index;
    std::string name;
    std::size_t display_list_offset;
    std::span<const std::byte> display_list;
    gx::Geometry geometry;
};

struct ShapeSource final {
    std::uint32_t index;
    std::string name;
    std::size_t display_list_offset;
    std::span<const std::byte> display_list;
};

struct MaterialRecord final {
    std::uint32_t index;
    std::string name;
    std::uint16_t item_tag;
    std::uint16_t size;
    std::uint32_t diffuse_ambient_raw;
    std::uint32_t specular_emission_raw;
    std::uint32_t polygon_attribute_raw;
    std::uint32_t polygon_attribute_mask;
    std::uint32_t texture_image_parameter_raw;
    std::uint32_t texture_image_parameter_mask;
    std::uint16_t texture_palette_base;
    std::uint16_t flags;
    std::uint16_t original_width;
    std::uint16_t original_height;
    float magnification_width;
    float magnification_height;
    std::optional<std::string> texture_name;
    std::optional<std::string> palette_name;
    std::span<const std::byte> extra;
};

struct MaterialAssociation final {
    std::string name;
    std::vector<std::uint32_t> materials;
};

struct TextureRecord final {
    std::uint32_t index;
    std::string name;
    std::uint8_t format;
    std::uint16_t width;
    std::uint16_t height;
    bool color0_transparent;
    bool repeat_x;
    bool repeat_y;
    bool flip_x;
    bool flip_y;
    std::uint8_t coordinate_transform_mode;
    std::size_t texel_offset;
    std::size_t data_size;
    std::uint32_t parameter;
    std::size_t data_absolute;
    std::optional<std::size_t> compressed_info_offset;
    std::span<const std::byte> extra;
};

struct PaletteRecord final {
    std::uint32_t index;
    std::string name;
    std::size_t data_offset;
    std::uint16_t flag;
    std::size_t data_absolute;
};

struct TexturePack final {
    std::vector<TextureRecord> textures;
    std::vector<PaletteRecord> palettes;
    std::size_t texture_data_offset;
    std::size_t compressed_texture_data_offset;
    std::size_t compressed_palette_index_offset;
    std::size_t palette_data_offset;
    std::size_t palette_data_end;
    std::span<const std::byte> source;
};

struct SrtCurve final {
    std::uint8_t rate;
    std::uint32_t limit;
    std::string storage;
    std::vector<std::int64_t> keys;
};

using SrtChannel = std::variant<std::uint32_t, SrtCurve>;

struct SrtTarget final {
    std::uint32_t index;
    std::string name;
    SrtChannel trans_s;
    SrtChannel trans_t;
    SrtChannel rot;
    SrtChannel scale_s;
    SrtChannel scale_t;
};

struct SrtAnimation final {
    std::string name;
    std::uint32_t frame_count;
    std::vector<SrtTarget> targets;
};

enum class JointChannelSource : std::uint8_t { model, identity, constant, curve };

struct JointCurve final {
    std::uint8_t rate;
    std::uint32_t limit;
    std::string storage;
    std::vector<std::vector<std::int64_t>> keys;
};

struct JointChannel final {
    JointChannelSource source;
    std::uint32_t value = 0;
    std::uint32_t inverse = 0;
    std::optional<JointCurve> curve;
};

struct JointTarget final {
    std::uint32_t index;
    std::uint8_t node_index;
    std::uint32_t flags;
    std::array<JointChannel, 3> trans;
    JointChannel rot;
    std::array<JointChannel, 3> scale;
};

struct JointRotationPivot final {
    std::uint16_t control;
    std::int16_t a;
    std::int16_t b;
};

struct JointAnimation final {
    std::string name;
    std::uint32_t frame_count;
    std::uint32_t animation_flags;
    std::vector<JointTarget> targets;
    std::vector<JointRotationPivot> rot_data;
    std::vector<std::array<std::uint16_t, 5>> pivot_data;
};

struct PatternKey final {
    std::uint16_t frame;
    std::uint8_t texture_index;
    std::uint8_t palette_index;
};

struct PatternTarget final {
    std::uint32_t index;
    std::string name;
    std::int16_t rate;
    std::vector<PatternKey> keys;
};

struct PatternAnimation final {
    std::string name;
    std::uint32_t frame_count;
    std::vector<std::string> texture_names;
    std::vector<std::string> palette_names;
    std::vector<PatternTarget> targets;
};

enum class MaterialChannelSource : std::uint8_t { constant, curve };

struct MaterialChannel final {
    MaterialChannelSource source;
    std::uint16_t value;
    std::uint16_t limit;
    std::uint8_t rate;
    bool alpha;
    std::vector<std::uint16_t> keys;
};

struct MaterialTarget final {
    std::uint32_t index;
    std::string name;
    std::array<MaterialChannel, 5> channels;
};

struct MaterialAnimation final {
    std::string name;
    std::uint32_t frame_count;
    std::vector<MaterialTarget> targets;
};

struct DecodedTexture final {
    std::uint16_t width;
    std::uint16_t height;
    std::vector<std::byte> rgba;
    bool has_zero_alpha;
    bool has_partial_alpha;
    bool has_opaque_alpha;
};

struct EncodedTextureBank final {
    std::string bytes;
    std::string key;
};

struct SbcDraw final {
    std::uint8_t node_index;
    std::uint8_t material_index;
    std::uint8_t shape_index;
    bool material_reapplied;
    bool inverse_position_scale;
};

struct SbcCommand final {
    std::uint8_t opcode;
    std::uint8_t option;
    std::size_t offset;
    std::vector<std::uint8_t> arguments;
};

struct Sbc final {
    std::vector<SbcDraw> draws;
    std::vector<SbcCommand> commands;
    std::array<std::uint32_t, 32> opcode_counts{};
};

struct EvaluatedDraw final {
    std::uint8_t node_index;
    std::uint8_t material_index;
    std::uint8_t shape_index;
    bool material_reapplied;
    std::array<float, 16> matrix;
    std::array<std::optional<std::array<float, 16>>, 32> restore_stack;
    bool billboard;
    std::optional<std::array<float, 16>> base_transform;
};

[[nodiscard]] Result<File>
decode_file(std::span<const std::byte> source,
            std::optional<std::string_view> expected_magic = std::nullopt);
[[nodiscard]] Result<std::vector<SrtAnimation>> decode_nsbta(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<JointAnimation>> decode_nsbca(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<PatternAnimation>> decode_nsbtp(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<MaterialAnimation>>
decode_nsbma(std::span<const std::byte> source);
[[nodiscard]] const Section* find_section(const File& file, std::string_view magic) noexcept;
[[nodiscard]] Result<Dictionary> decode_dictionary(std::span<const std::byte> source,
                                                   std::size_t base = 0);
[[nodiscard]] Result<std::vector<ModelReference>> decode_mdl0_models(const File& file);
[[nodiscard]] Result<ModelHeaderInfo> decode_model_header_info(const ModelReference& model);
[[nodiscard]] Result<std::vector<Node>> decode_model_nodes(const ModelReference& model,
                                                           std::uint8_t scaling_rule);
[[nodiscard]] Result<std::vector<InverseBindMatrix>>
decode_inverse_bind_matrices(std::span<const std::byte> source);
[[nodiscard]] Result<std::vector<ShapeReference>> decode_model_shapes(const ModelReference& model,
                                                                      std::uint32_t shape_offset);
[[nodiscard]] Result<std::vector<ShapeSource>>
decode_model_shape_sources(const ModelReference& model, std::uint32_t shape_offset);
[[nodiscard]] Result<std::vector<MaterialRecord>>
decode_model_materials(const ModelReference& model, std::uint32_t material_offset);
[[nodiscard]] Result<std::vector<MaterialAssociation>>
decode_model_material_associations(const ModelReference& model, std::uint32_t material_offset,
                                   bool texture);
[[nodiscard]] Result<TexturePack> decode_tex0(std::span<const std::byte> source);
[[nodiscard]] Result<TexturePack> decode_btx0(std::span<const std::byte> source);
[[nodiscard]] Result<TexturePack> decode_model_texture_pack(std::span<const std::byte> source);
[[nodiscard]] Result<DecodedTexture> decode_texture(const TexturePack& pack,
                                                    std::string_view texture_name,
                                                    std::optional<std::string_view> palette_name);
[[nodiscard]] Result<std::vector<std::optional<DecodedTexture>>>
decode_material_textures(std::span<const MaterialRecord> materials, const TexturePack& pack);
[[nodiscard]] Result<EncodedTextureBank>
encode_texture_bank(std::string_view texture_name, std::optional<std::string_view> palette_name,
                    const DecodedTexture& texture);
[[nodiscard]] Result<std::vector<std::byte>>
compile_static_model_bank(std::span<const ShapeReference> shapes,
                          std::span<const EvaluatedDraw> draws,
                          std::span<const MaterialRecord> materials,
                          std::span<const std::optional<DecodedTexture>> textures);
[[nodiscard]] Result<Sbc> decode_sbc(std::span<const std::byte> source);
[[nodiscard]] Result<Sbc> decode_model_sbc(const ModelReference& model, std::uint32_t sbc_offset,
                                           std::uint32_t material_offset);
[[nodiscard]] Result<std::vector<EvaluatedDraw>>
evaluate_static_draws(const ModelInfo& info, const Sbc& sbc, std::span<const Node> nodes,
                      std::span<const InverseBindMatrix> inverse_bind_matrices = {});

} // namespace portemon::runtime::nitro::g3d
