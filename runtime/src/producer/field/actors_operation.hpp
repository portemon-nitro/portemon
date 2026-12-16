// Field-actor visuals operation arms and pure decoders.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::producer::actors {

struct RangeRecord final {
    std::uint32_t start_frame = 0;
    std::uint32_t end_frame = 0;
    std::uint32_t end_mode = 0;
    bool loop = false;
    friend bool operator==(const RangeRecord&, const RangeRecord&) = default;
};

struct GraphicsRecord final {
    std::uint32_t sprite_id = 0;
    std::uint32_t map_model_id = 0;
    std::uint32_t packed = 0;
    std::uint32_t effect_flags_index = 0;
    std::uint32_t actor_family = 0;
    std::uint32_t visual_descriptor = 0;
    std::uint32_t offset = 0;
    bool reflects = false;
    friend bool operator==(const GraphicsRecord&, const GraphicsRecord&) = default;
};

struct Descriptor final {
    std::uint32_t index = 0;
    std::array<std::uint32_t, 2> reserved{0, 0};
    std::uint32_t model_key = 0;
    std::uint32_t timeline_key = 0;
    std::uint32_t ranges_address = 0;
    std::vector<RangeRecord> ranges;
    std::uint32_t model_member_id = 0;
    std::uint32_t timeline_member_id = 0;
    friend bool operator==(const Descriptor&, const Descriptor&) = default;
};

struct StaticModelTable final {
    std::uint32_t descriptor = 0;
    std::map<std::uint32_t, std::uint32_t> by_sprite_id;
    std::vector<std::uint32_t> order;
    friend bool operator==(const StaticModelTable&, const StaticModelTable&) = default;
};

struct GraphicsTables final {
    std::vector<GraphicsRecord> records;
    std::map<std::uint32_t, std::size_t> by_sprite_id;
    std::vector<Descriptor> descriptors;
    std::map<std::uint32_t, std::uint32_t> model_members_by_key;
    std::map<std::uint32_t, std::uint32_t> timeline_members_by_key;
    std::optional<StaticModelTable> static_models;
    std::uint32_t table_offset = 0;
    std::uint32_t span_bytes = 0;
    std::uint32_t effect_flags_offset = 0;
    std::uint32_t effect_flags_span_bytes = 0;
};

struct TimelineEntry final {
    std::uint32_t threshold = 0;
    std::uint32_t texture_slot = 0;
    std::uint32_t palette_slot = 0;
    friend bool operator==(const TimelineEntry&, const TimelineEntry&) = default;
};

struct Timeline final {
    std::vector<TimelineEntry> entries;
};

struct FrameSlot final {
    std::uint32_t texture_slot = 0;
    std::uint32_t palette_slot = 0;
    friend bool operator==(const FrameSlot&, const FrameSlot&) = default;
};

struct DisplayedFrame final {
    std::uint32_t frame_index = 0;
    std::uint32_t ticks = 0;
    friend bool operator==(const DisplayedFrame&, const DisplayedFrame&) = default;
};

struct FrameSet final {
    bool is_static = false;
    std::vector<FrameSlot> frames;
    std::vector<std::vector<DisplayedFrame>> per_range;
};

struct PoseSegment final {
    std::uint32_t frame_index = 0;
    std::uint32_t ticks = 0;
    std::optional<double> display_offset_y = std::nullopt;
    friend bool operator==(const PoseSegment&, const PoseSegment&) = default;
};

struct Pose final {
    std::vector<PoseSegment> frames;
    bool loop = false;
    std::uint32_t duration_ticks = 0;
    std::optional<RangeRecord> source_range = std::nullopt;
    friend bool operator==(const Pose&, const Pose&) = default;
};

struct PoseSet final {
    Pose idle;
    Pose walk;
    std::optional<Pose> run = std::nullopt;
    friend bool operator==(const PoseSet&, const PoseSet&) = default;
};

struct PolygonFacts final {
    std::uint32_t polygon_attr_raw = 0;
    std::uint32_t polygon_alpha = 0;
    std::string polygon_mode;
    std::uint32_t polygon_id = 0;
    std::uint32_t light_mask = 0;
    std::string cull_mode;
    bool translucent_depth_write = false;
    bool depth_equal = false;
    bool far_clip_enabled = false;
    bool one_dot_enabled = false;
    bool fog_enabled = false;
    friend bool operator==(const PolygonFacts&, const PolygonFacts&) = default;
};

struct AlphaUsageFacts final {
    bool has_zero = false;
    bool has_partial = false;
    bool has_opaque = false;
    friend bool operator==(const AlphaUsageFacts&, const AlphaUsageFacts&) = default;
};

struct FollowerParam final {
    bool large = false;
    bool alternate_idle_bob = false;
    friend bool operator==(const FollowerParam&, const FollowerParam&) = default;
};

[[nodiscard]] Result<GraphicsTables>
decode_graphics_tables(const FieldActorVisualsOperation& operation,
                       std::span<const std::byte> overlay, std::uint32_t ram_address);
[[nodiscard]] Result<Timeline> decode_timeline(std::span<const std::byte> bytes);
[[nodiscard]] Result<FrameSet> collect_frames(const Timeline& timeline,
                                              std::span<const RangeRecord> ranges,
                                              std::uint32_t texture_count,
                                              std::uint32_t palette_count);
[[nodiscard]] Result<std::vector<std::uint32_t>>
zone_object_sprite_ids(std::span<const std::byte> member);
[[nodiscard]] Result<FollowerParam> decode_follower_param(std::span<const std::byte> member);
[[nodiscard]] PolygonFacts decode_polygon(std::uint32_t polygon_attr_raw);
[[nodiscard]] std::string classify_alpha(std::uint32_t polygon_alpha, std::string_view polygon_mode,
                                         const std::optional<AlphaUsageFacts>& alpha_usage);
[[nodiscard]] Result<std::monostate>
apply_alternate_idle_bob(std::vector<std::pair<std::string, PoseSet>>& directions,
                         const std::vector<std::string>& direction_order, bool animated_idle);

} // namespace portemon::runtime::producer::actors

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_field_actor_visuals(const InputValue& sources,
                                                           const InputValue& parameters,
                                                           const InputValue& outputs);

[[nodiscard]] Result<std::monostate>
validate_field_actor_visuals_result(const FieldActorVisualsOperation& operation,
                                    const OperationResult& result);

[[nodiscard]] Result<std::monostate>
validate_field_actor_visuals_result_paths(const OperationResult& result,
                                          const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_field_actor_visuals(const FieldActorVisualsOperation& operation,
                            OperationExecutionContext context);

[[nodiscard]] Result<Operation> decode_field_actor_loader_visuals(const InputValue& sources,
                                                                  const InputValue& parameters,
                                                                  const InputValue& outputs);

[[nodiscard]] Result<std::monostate>
validate_field_actor_loader_visuals_result(const FieldActorLoaderVisualsOperation& operation,
                                           const OperationResult& result);

[[nodiscard]] Result<std::monostate>
validate_field_actor_loader_visuals_result_paths(const OperationResult& result,
                                                 const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_field_actor_loader_visuals(const FieldActorLoaderVisualsOperation& operation,
                                   OperationExecutionContext context);

[[nodiscard]] bool valid_field_actor_loader_visuals_configuration(
    const FieldActorLoaderVisualsOperation& configuration);
void hash_field_actor_loader_visuals_configuration(
    codec::Sha256& producer_context, const FieldActorLoaderVisualsOperation& configuration);

[[nodiscard]] bool
valid_field_actor_visuals_configuration(const FieldActorVisualsOperation& configuration);
void hash_field_actor_visuals_configuration(codec::Sha256& producer_context,
                                            const FieldActorVisualsOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
