// Field-actor visuals normalization for hgss.field_actor_visuals.
#include "runtime/src/producer/field/actors_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/nitro/gx/gx.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <map>
#include <set>
#include <utility>

namespace portemon::runtime::producer::actors {
namespace {

using operation_detail::literal_array;
using operation_detail::literal_boolean;
using operation_detail::literal_number;
using operation_detail::literal_numeric_map;
using operation_detail::literal_record;
using operation_detail::literal_string;
using operation_detail::u16;
using operation_detail::u32;

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

// Zero-copy views of every member of one NARC over the pinned cartridge
// bytes; the caller must keep the source owner alive while in use.
Result<std::vector<std::span<const std::byte>>> narc_member_views(const rom::SourceOwner& source,
                                                                  const std::string& path) {
    auto directory = rom::inspect_narc(source, path);
    if (!directory)
        return Result<std::vector<std::span<const std::byte>>>::failure(directory.error());
    std::vector<std::span<const std::byte>> views;
    views.reserve(directory.value()->members.size());
    for (std::uint32_t member_id = 0; member_id < directory.value()->members.size(); ++member_id) {
        auto view = operation_detail::narc_member_view(source, path, member_id);
        if (!view)
            return Result<std::vector<std::span<const std::byte>>>::failure(view.error());
        views.push_back(view.value());
    }
    return Result<std::vector<std::span<const std::byte>>>::success(std::move(views));
}

std::uint8_t byte_at(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint8_t>(bytes[offset]);
}

std::uint32_t rgb5_to_byte(std::uint32_t channel) {
    return static_cast<std::uint32_t>(
        std::floor(static_cast<double>(channel) * 255.0 / 31.0 + 0.5));
}

std::array<std::uint32_t, 3> rgb555_bytes(std::uint32_t value) {
    return {rgb5_to_byte(value & 31U), rgb5_to_byte((value >> 5U) & 31U),
            rgb5_to_byte((value >> 10U) & 31U)};
}

constexpr std::size_t k_max_records = 4096;
constexpr std::size_t k_max_ranges = 32;
constexpr std::size_t k_record_size = 6;
constexpr std::size_t k_descriptor_size = 8;
constexpr std::size_t k_range_size = 12;

struct Locator final {
    std::uint32_t ram_address = 0;
    std::size_t size = 0;
};

Result<std::size_t> offset_for(const Locator& locator, std::uint32_t address) {
    if (address < locator.ram_address)
        return Result<std::size_t>::failure(
            invalid("field-actor address precedes the overlay load address"));
    const std::size_t offset = static_cast<std::size_t>(address - locator.ram_address);
    if (offset >= locator.size)
        return Result<std::size_t>::failure(invalid("field-actor address is outside the overlay"));
    return Result<std::size_t>::success(offset);
}

Result<std::monostate> decode_actor_key_table(const Locator& locator,
                                              std::span<const std::byte> overlay,
                                              std::uint32_t address,
                                              std::map<std::uint32_t, std::uint32_t>& by_key) {
    const auto base = offset_for(locator, address);
    if (!base)
        return Result<std::monostate>::failure(base.error());
    std::size_t cursor = base.value();
    while (true) {
        if (cursor + 4U > overlay.size())
            return Result<std::monostate>::failure(
                invalid("field-actor key table is unterminated"));
        const std::uint32_t key = u16(overlay, cursor);
        if (key == 255U)
            break;
        if (by_key.contains(key))
            return Result<std::monostate>::failure(invalid("field-actor key table repeats a key"));
        by_key.emplace(key, u16(overlay, cursor + 2U));
        cursor += 4U;
        if (by_key.size() > k_max_records)
            return Result<std::monostate>::failure(
                invalid("field-actor key table exceeds its limit"));
    }
    return Result<std::monostate>::success();
}
Result<std::monostate> decode_actor_graphics_records(const Locator& locator,
                                                     std::span<const std::byte> overlay,
                                                     const FieldActorVisualsOperation& operation,
                                                     GraphicsTables& tables,
                                                     std::size_t& terminator_offset) {
    const auto graphics_base = offset_for(locator, operation.graphics_address);
    if (!graphics_base)
        return Result<std::monostate>::failure(graphics_base.error());
    std::size_t offset = graphics_base.value();
    while (true) {
        if (offset + k_record_size > overlay.size())
            return Result<std::monostate>::failure(
                invalid("field-actor graphics table is unterminated"));
        const std::uint32_t sprite_id = u16(overlay, offset);
        if (sprite_id == 0xFFFFU)
            break;
        if (tables.by_sprite_id.contains(sprite_id))
            return Result<std::monostate>::failure(
                invalid("field-actor graphics table repeats a spriteId"));
        const std::uint32_t packed = u16(overlay, offset + 4U);
        GraphicsRecord record;
        record.sprite_id = sprite_id;
        record.map_model_id = u16(overlay, offset + 2U);
        record.packed = packed;
        record.effect_flags_index = packed % 32U;
        record.actor_family = (packed / 32U) % 32U;
        record.visual_descriptor = packed / 1024U;
        record.offset = static_cast<std::uint32_t>(offset - graphics_base.value());
        tables.by_sprite_id.emplace(sprite_id, tables.records.size());
        tables.records.push_back(record);
        offset += k_record_size;
        if (tables.records.size() > k_max_records)
            return Result<std::monostate>::failure(
                invalid("field-actor graphics table exceeds its limit"));
    }
    terminator_offset = offset - graphics_base.value();
    if (operation.expected_record_count != 0U &&
        tables.records.size() != operation.expected_record_count)
        return Result<std::monostate>::failure(
            invalid("field-actor graphics record count does not match the pinned count"));
    if (operation.expected_terminator_offset != 0U &&
        terminator_offset != operation.expected_terminator_offset)
        return Result<std::monostate>::failure(
            invalid("field-actor graphics terminator sits at an unexpected offset"));
    tables.table_offset = static_cast<std::uint32_t>(graphics_base.value());
    tables.span_bytes = static_cast<std::uint32_t>(terminator_offset + k_record_size);
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_actor_descriptors(const Locator& locator,
                                                std::span<const std::byte> overlay,
                                                const FieldActorVisualsOperation& operation,
                                                GraphicsTables& tables) {
    const auto descriptors_base = offset_for(locator, operation.descriptors_address);
    if (!descriptors_base)
        return Result<std::monostate>::failure(descriptors_base.error());
    tables.descriptors.reserve(operation.descriptor_count);
    for (std::uint32_t index = 0; index < operation.descriptor_count; ++index) {
        const std::size_t base =
            descriptors_base.value() + static_cast<std::size_t>(index) * k_descriptor_size;
        if (base + k_descriptor_size > overlay.size())
            return Result<std::monostate>::failure(
                invalid("field-actor descriptor exceeds the overlay"));
        Descriptor descriptor;
        descriptor.index = index;
        descriptor.reserved = {byte_at(overlay, base), byte_at(overlay, base + 1U)};
        descriptor.model_key = byte_at(overlay, base + 2U);
        descriptor.timeline_key = byte_at(overlay, base + 3U);
        descriptor.ranges_address = u32(overlay, base + 4U);
        const auto ranges_base = offset_for(locator, descriptor.ranges_address);
        if (!ranges_base)
            return Result<std::monostate>::failure(ranges_base.error());
        std::size_t cursor = ranges_base.value();
        while (true) {
            if (cursor + k_range_size > overlay.size())
                return Result<std::monostate>::failure(
                    invalid("field-actor animation ranges are unterminated"));
            const std::uint32_t start = u32(overlay, cursor);
            const std::uint32_t end = u32(overlay, cursor + 4U);
            const std::uint32_t end_mode = u32(overlay, cursor + 8U);
            if (start == 0U && end == 0U && end_mode == 2U)
                break;
            if (end < start)
                return Result<std::monostate>::failure(
                    invalid("field-actor animation range is inverted"));
            if (end > 0xffffU)
                return Result<std::monostate>::failure(
                    invalid("field-actor animation range end exceeds the u16 timeline"));
            descriptor.ranges.push_back(RangeRecord{start, end, end_mode, end_mode == 0U});
            cursor += k_range_size;
            if (descriptor.ranges.size() > k_max_ranges)
                return Result<std::monostate>::failure(
                    invalid("field-actor descriptor declares too many ranges"));
        }
        if (descriptor.ranges.empty())
            return Result<std::monostate>::failure(
                invalid("field-actor descriptor has no animation ranges"));
        const auto model_member = tables.model_members_by_key.find(descriptor.model_key);
        if (model_member == tables.model_members_by_key.end())
            return Result<std::monostate>::failure(
                invalid("field-actor descriptor model key is unmapped"));
        const auto timeline_member = tables.timeline_members_by_key.find(descriptor.timeline_key);
        if (timeline_member == tables.timeline_members_by_key.end())
            return Result<std::monostate>::failure(
                invalid("field-actor descriptor timeline key is unmapped"));
        descriptor.model_member_id = model_member->second;
        descriptor.timeline_member_id = timeline_member->second;
        tables.descriptors.push_back(std::move(descriptor));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_actor_static_models(const Locator& locator,
                                                  std::span<const std::byte> overlay,
                                                  const FieldActorVisualsOperation& operation,
                                                  GraphicsTables& tables) {
    if (operation.static_table_count > 0U) {
        const auto base = offset_for(locator, operation.static_table_address);
        if (!base)
            return Result<std::monostate>::failure(base.error());
        StaticModelTable table;
        table.descriptor = operation.static_descriptor;
        std::size_t cursor = base.value();
        for (std::uint32_t index = 0; index < operation.static_table_count; ++index) {
            if (cursor + 8U > overlay.size())
                return Result<std::monostate>::failure(
                    invalid("field-actor static-model table exceeds the overlay"));
            const std::uint32_t sprite_id = u32(overlay, cursor);
            const std::uint32_t member_id = u32(overlay, cursor + 4U);
            if (!table.by_sprite_id.emplace(sprite_id, member_id).second)
                return Result<std::monostate>::failure(
                    invalid("field-actor static-model table repeats a spriteId"));
            table.order.push_back(sprite_id);
            cursor += 8U;
        }
        tables.static_models = std::move(table);
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> decode_actor_effect_flags(const Locator& locator,
                                                 std::span<const std::byte> overlay,
                                                 const FieldActorVisualsOperation& operation,
                                                 GraphicsTables& tables) {
    const auto flags_base = offset_for(locator, operation.effect_flags_address);
    if (!flags_base)
        return Result<std::monostate>::failure(flags_base.error());
    const std::size_t flags_span = static_cast<std::size_t>(operation.effect_flags_count) * 2U;
    if (flags_base.value() + flags_span > overlay.size())
        return Result<std::monostate>::failure(
            invalid("field-actor effect-flags table exceeds the overlay"));
    tables.effect_flags_offset = static_cast<std::uint32_t>(flags_base.value());
    tables.effect_flags_span_bytes = static_cast<std::uint32_t>(flags_span);
    for (GraphicsRecord& record : tables.records) {
        if (record.effect_flags_index >= operation.effect_flags_count)
            return Result<std::monostate>::failure(
                invalid("field-actor record selects unknown effect flags"));
        const std::uint32_t flags = u16(
            overlay, flags_base.value() + static_cast<std::size_t>(record.effect_flags_index) * 2U);
        record.reflects = ((flags >> 11U) & 3U) != 0U;
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<GraphicsTables> decode_graphics_tables(const FieldActorVisualsOperation& operation,
                                              std::span<const std::byte> overlay,
                                              std::uint32_t ram_address) {
    const Locator locator{ram_address, overlay.size()};
    GraphicsTables tables;
    std::size_t terminator_offset = 0;
    if (auto step =
            decode_actor_graphics_records(locator, overlay, operation, tables, terminator_offset);
        !step)
        return Result<GraphicsTables>::failure(step.error());

    if (auto step = decode_actor_key_table(locator, overlay, operation.model_keys_address,
                                           tables.model_members_by_key);
        !step)
        return Result<GraphicsTables>::failure(step.error());
    if (auto step = decode_actor_key_table(locator, overlay, operation.timeline_keys_address,
                                           tables.timeline_members_by_key);
        !step)
        return Result<GraphicsTables>::failure(step.error());

    if (auto step = decode_actor_descriptors(locator, overlay, operation, tables); !step)
        return Result<GraphicsTables>::failure(step.error());

    if (auto step = decode_actor_static_models(locator, overlay, operation, tables); !step)
        return Result<GraphicsTables>::failure(step.error());

    if (auto step = decode_actor_effect_flags(locator, overlay, operation, tables); !step)
        return Result<GraphicsTables>::failure(step.error());

    return Result<GraphicsTables>::success(std::move(tables));
}
Result<Timeline> decode_timeline(std::span<const std::byte> bytes) {
    if (bytes.size() < 4U)
        return Result<Timeline>::failure(
            invalid("field-actor timeline is too short for its count"));
    const std::uint32_t count = u32(bytes, 0);
    if (count == 0U || count > 1024U)
        return Result<Timeline>::failure(invalid("field-actor timeline count is out of range"));
    if (bytes.size() != 4U + static_cast<std::size_t>(count) * 4U)
        return Result<Timeline>::failure(
            invalid("field-actor timeline size does not match its count"));
    Timeline timeline;
    timeline.entries.reserve(count);
    const std::size_t thresholds_offset = 4U;
    const std::size_t textures_offset = thresholds_offset + static_cast<std::size_t>(count) * 2U;
    const std::size_t palettes_offset = textures_offset + count;
    std::uint32_t previous = 0;
    for (std::uint32_t index = 0; index < count; ++index) {
        const std::uint32_t threshold =
            u16(bytes, thresholds_offset + static_cast<std::size_t>(index) * 2U);
        if (index > 0U && threshold < previous)
            return Result<Timeline>::failure(
                invalid("field-actor timeline thresholds are unordered"));
        previous = threshold;
        timeline.entries.push_back(TimelineEntry{threshold, byte_at(bytes, textures_offset + index),
                                                 byte_at(bytes, palettes_offset + index)});
    }
    if (timeline.entries.front().threshold != 0U)
        return Result<Timeline>::failure(
            invalid("field-actor timeline defines no slot at frame 0"));
    return Result<Timeline>::success(std::move(timeline));
}

namespace {

std::pair<std::uint32_t, std::uint32_t> timeline_at(const Timeline& timeline, std::uint32_t frame) {
    const TimelineEntry* chosen = &timeline.entries.front();
    for (const TimelineEntry& entry : timeline.entries) {
        if (entry.threshold > frame)
            break;
        chosen = &entry;
    }
    return {chosen->texture_slot, chosen->palette_slot};
}

} // namespace

Result<FrameSet> collect_frames(const Timeline& timeline, std::span<const RangeRecord> ranges,
                                std::uint32_t texture_count, std::uint32_t palette_count) {
    if (texture_count == 0U || palette_count == 0U)
        return Result<FrameSet>::failure(
            invalid("field actor needs at least one texture and palette"));
    FrameSet result;
    std::map<std::pair<std::uint32_t, std::uint32_t>, std::uint32_t> frame_index_by_slot;
    for (const RangeRecord& range : ranges) {
        if (range.end_frame < range.start_frame)
            return Result<FrameSet>::failure(invalid("field-actor animation range is inverted"));
        if (range.end_frame > 0xffffU)
            return Result<FrameSet>::failure(
                invalid("field-actor animation range end exceeds the u16 timeline"));
        std::vector<DisplayedFrame> mapped;
        for (std::uint32_t frame = range.start_frame;; ++frame) {
            const auto [texture_slot, palette_slot] = timeline_at(timeline, frame);
            const auto key = std::pair{texture_slot, palette_slot};
            const auto found = frame_index_by_slot.find(key);
            std::uint32_t frame_index = 0;
            if (found == frame_index_by_slot.end()) {
                result.frames.push_back(FrameSlot{texture_slot, palette_slot});
                frame_index = static_cast<std::uint32_t>(result.frames.size());
                frame_index_by_slot.emplace(key, frame_index);
            } else {
                frame_index = found->second;
            }
            if (!mapped.empty() && mapped.back().frame_index == frame_index)
                mapped.back().ticks += 1U;
            else
                mapped.push_back(DisplayedFrame{frame_index, 1U});
            if (frame == range.end_frame)
                break;
        }
        result.per_range.push_back(std::move(mapped));
    }
    for (const FrameSlot& frame : result.frames) {
        if (frame.texture_slot < texture_count && frame.palette_slot < palette_count)
            continue;
        if (texture_count == 1U && palette_count == 1U) {
            FrameSet static_result;
            static_result.is_static = true;
            static_result.frames = {FrameSlot{0U, 0U}};
            for (const RangeRecord& range : ranges) {
                static_result.per_range.push_back(
                    {DisplayedFrame{1U, range.end_frame - range.start_frame + 1U}});
            }
            return Result<FrameSet>::success(std::move(static_result));
        }
        return Result<FrameSet>::failure(
            invalid("field-actor timeline references an absent texture or palette slot"));
    }
    return Result<FrameSet>::success(std::move(result));
}

Result<std::vector<std::uint32_t>> zone_object_sprite_ids(std::span<const std::byte> member) {
    constexpr std::array<std::size_t, 4> record_sizes{20U, 32U, 12U, 16U};
    std::size_t offset = 0;
    std::vector<std::uint32_t> sprite_ids;
    for (std::size_t category = 0; category < record_sizes.size(); ++category) {
        if (offset + 4U > member.size())
            return Result<std::vector<std::uint32_t>>::failure(
                invalid("zone-events member is truncated"));
        const std::uint32_t count = u32(member, offset);
        offset += 4U;
        const std::size_t required = static_cast<std::size_t>(count) * record_sizes[category];
        if (required > member.size() - offset)
            return Result<std::vector<std::uint32_t>>::failure(
                invalid("zone-events member is truncated"));
        if (category == 1U) {
            for (std::uint32_t index = 0; index < count; ++index)
                sprite_ids.push_back(
                    u16(member, offset + static_cast<std::size_t>(index) * 32U + 2U));
        }
        offset += required;
    }
    if (offset != member.size())
        return Result<std::vector<std::uint32_t>>::failure(
            invalid("zone-events member carries trailing bytes"));
    return Result<std::vector<std::uint32_t>>::success(std::move(sprite_ids));
}

Result<FollowerParam> decode_follower_param(std::span<const std::byte> member) {
    if (member.size() != 4U)
        return Result<FollowerParam>::failure(invalid("follower_params member is not four bytes"));
    return Result<FollowerParam>::success(
        FollowerParam{(byte_at(member, 1U) % 16U) != 0U, (byte_at(member, 2U) % 16U) != 0U});
}

PolygonFacts decode_polygon(std::uint32_t polygon_attr_raw) {
    const auto bit = [polygon_attr_raw](unsigned index) {
        return ((polygon_attr_raw >> index) & 1U) != 0U;
    };
    const auto field = [polygon_attr_raw](unsigned shift, unsigned width) {
        return (polygon_attr_raw >> shift) & ((1U << width) - 1U);
    };
    const bool render_front = bit(7U);
    const bool render_back = bit(6U);
    PolygonFacts facts;
    facts.polygon_attr_raw = polygon_attr_raw;
    facts.polygon_alpha = field(16U, 5U);
    const std::array<const char*, 4> modes{"modulation", "decal", "toon", "shadow"};
    facts.polygon_mode = modes[field(4U, 2U)];
    facts.polygon_id = field(24U, 6U);
    facts.light_mask = field(0U, 4U);
    facts.cull_mode = render_front && render_back ? "none"
                      : render_front              ? "back"
                      : render_back               ? "front"
                                                  : "all";
    facts.translucent_depth_write = bit(11U);
    facts.depth_equal = bit(14U);
    facts.far_clip_enabled = bit(12U);
    facts.one_dot_enabled = bit(13U);
    facts.fog_enabled = bit(15U);
    return facts;
}

std::string classify_alpha(std::uint32_t polygon_alpha, std::string_view polygon_mode,
                           const std::optional<AlphaUsageFacts>& alpha_usage) {
    if (polygon_alpha == 0U)
        return "wireframe";
    if (polygon_alpha < 31U)
        return "translucent";
    if (polygon_mode == "decal")
        return "opaque";
    if (alpha_usage && alpha_usage->has_partial)
        return alpha_usage->has_opaque ? "mixed" : "translucent";
    if (alpha_usage && alpha_usage->has_zero)
        return "cutout";
    return "opaque";
}

Result<std::monostate>
apply_alternate_idle_bob(std::vector<std::pair<std::string, PoseSet>>& directions,
                         const std::vector<std::string>& direction_order, bool animated_idle) {
    if (!animated_idle)
        return Result<std::monostate>::failure(
            invalid("follower alternate idle bob requires an animated idle"));
    std::map<std::string, std::vector<std::uint32_t>> expanded;
    std::set<double> magnitudes;
    for (const std::string& direction : direction_order) {
        const auto found =
            std::find_if(directions.begin(), directions.end(),
                         [&direction](const auto& entry) { return entry.first == direction; });
        if (found == directions.end())
            return Result<std::monostate>::failure(
                invalid("follower alternate idle bob direction is missing"));
        std::vector<std::uint32_t> frame_indexes;
        for (const PoseSegment& segment : found->second.idle.frames) {
            for (std::uint32_t tick = 0; tick < segment.ticks; ++tick) {
                frame_indexes.push_back(segment.frame_index);
                if (segment.display_offset_y && *segment.display_offset_y != 0.0)
                    magnitudes.insert(*segment.display_offset_y);
            }
        }
        if (frame_indexes.size() != 20U)
            return Result<std::monostate>::failure(
                invalid("follower alternate idle bob covers a duration other than 20 ticks"));
        expanded.emplace(direction, std::move(frame_indexes));
    }
    if (magnitudes.size() != 1U)
        return Result<std::monostate>::failure(
            invalid("follower alternate idle bob magnitude is ambiguous"));
    const double magnitude = *magnitudes.begin();
    for (auto& [direction, pose_set] : directions) {
        const std::vector<std::uint32_t>& frame_indexes = expanded.at(direction);
        std::vector<PoseSegment> encoded;
        for (std::uint32_t tick = 0; tick < 20U; ++tick) {
            const bool raised = direction == "south" ? (tick <= 4U || tick >= 15U) : (tick <= 9U);
            const double offset_y = raised ? magnitude : 0.0;
            if (!encoded.empty() && encoded.back().frame_index == frame_indexes[tick] &&
                encoded.back().display_offset_y == offset_y)
                encoded.back().ticks += 1U;
            else
                encoded.push_back(PoseSegment{frame_indexes[tick], 1U, offset_y});
        }
        pose_set.idle.frames = std::move(encoded);
    }
    return Result<std::monostate>::success();
}

} // namespace portemon::runtime::producer::actors

namespace portemon::runtime::producer::actors {
namespace {

using nitro::g3d::MaterialRecord;
using nitro::g3d::ShapeReference;
using nitro::g3d::TexturePack;
using operation_detail::literal_array;
using operation_detail::literal_boolean;
using operation_detail::literal_number;
using operation_detail::literal_numeric_map;
using operation_detail::literal_record;
using operation_detail::literal_string;

struct VertexOut final {
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;
    double u = 0.0;
    double v = 0.0;
    double nx = 0.0;
    double ny = 0.0;
    double nz = 0.0;
    std::uint32_t r = 0;
    std::uint32_t g = 0;
    std::uint32_t b = 0;
    std::uint32_t a = 255;
    std::uint32_t color_source = 0;
};

struct BoundsOut final {
    double width = 0.0;
    double height = 0.0;
    double depth = 0.0;
};

struct GeometryOut final {
    std::string model_name;
    std::vector<VertexOut> vertices;
    std::vector<std::uint32_t> indices;
    std::optional<std::array<double, 16>> base_transform = std::nullopt;
    std::optional<std::array<double, 3>> anchor_tiles = std::nullopt;
    BoundsOut bounds;
    std::optional<std::array<double, 3>> center = std::nullopt;
};

struct BatchOut final {
    std::uint32_t material_index = 0;
    bool billboard = false;
    std::optional<std::array<double, 16>> base_transform = std::nullopt;
    std::vector<VertexOut> vertices;
    std::vector<std::uint32_t> indices;
    std::uint32_t polygon_attr_raw = 0;
};

struct CompiledModel final {
    std::string model_name;
    std::vector<BatchOut> batches;
    std::vector<MaterialRecord> materials;
};

struct ColorState final {
    std::optional<std::array<std::uint32_t, 3>> color = std::nullopt;
    std::optional<std::uint32_t> source = std::nullopt;
};

std::size_t dl_param_count(std::uint8_t opcode) {
    switch (opcode) {
    case 0x00:
    case 0x41:
    case 0x11:
    case 0x15:
        return 0;
    case 0x10:
    case 0x12:
    case 0x13:
    case 0x14:
    case 0x40:
    case 0x20:
    case 0x21:
    case 0x22:
    case 0x24:
    case 0x25:
    case 0x26:
    case 0x27:
    case 0x28:
    case 0x29:
    case 0x2a:
    case 0x2b:
    case 0x30:
    case 0x31:
    case 0x32:
    case 0x33:
        return 1;
    case 0x34:
        return 32;
    case 0x16:
    case 0x18:
        return 16;
    case 0x17:
    case 0x19:
        return 12;
    case 0x1a:
        return 9;
    case 0x1b:
    case 0x1c:
        return 3;
    case 0x23:
        return 2;
    default:
        return static_cast<std::size_t>(-1);
    }
}

// Mirrors the Lua static display-list color seeding: COLOR/NORMAL state is
// tracked per emitted vertex starting from the material seed (or the state
// carried from the previous draw), so vertices that issue neither command
// keep the seeded diffuse color and its field/literal source.
Result<std::pair<std::vector<ColorState>, ColorState>>
scan_dl_colors(std::span<const std::byte> display_list, const ColorState& initial) {
    std::vector<ColorState> states;
    ColorState current = initial;
    std::size_t position = 0;
    while (position < display_list.size()) {
        if (display_list.size() - position < 4U)
            return Result<std::pair<std::vector<ColorState>, ColorState>>::failure(
                invalid("field-actor display list has a truncated opcode group"));
        std::array<std::uint8_t, 4> opcodes{};
        for (std::size_t index = 0; index < opcodes.size(); ++index)
            opcodes[index] = byte_at(display_list, position + index);
        std::size_t parameter_offset = position + 4U;
        for (const std::uint8_t opcode : opcodes) {
            const std::size_t count = dl_param_count(opcode);
            if (count == static_cast<std::size_t>(-1))
                return Result<std::pair<std::vector<ColorState>, ColorState>>::failure(
                    invalid("field-actor display list uses an unsupported opcode"));
            if (parameter_offset + count * 4U > display_list.size())
                return Result<std::pair<std::vector<ColorState>, ColorState>>::failure(
                    invalid("field-actor display list parameters are out of bounds"));
            const std::uint32_t word = count > 0U ? u32(display_list, parameter_offset) : 0U;
            if (opcode == 0x20U) {
                current.color = rgb555_bytes(word);
                current.source = 0U;
            } else if (opcode == 0x21U) {
                current.source = 1U;
            } else if (opcode >= 0x23U && opcode <= 0x28U) {
                if (!current.source)
                    return Result<std::pair<std::vector<ColorState>, ColorState>>::failure(
                        invalid("field-actor vertex has no resolved color source"));
                states.push_back(current);
            }
            parameter_offset += count * 4U;
        }
        position = parameter_offset;
    }
    return Result<std::pair<std::vector<ColorState>, ColorState>>::success(
        {std::move(states), current});
}

constexpr std::uint32_t k_meaningful_poly_attr = 0x3F1FF8FFU;
constexpr std::uint32_t k_meaningful_tex_param = 0x000F0000U;

struct ResolvedMaterialFacts final {
    std::uint32_t resolved_poly_attr = 0;
    ColorState seed;
};

Result<ResolvedMaterialFacts> resolve_material(const MaterialRecord& material) {
    if ((material.polygon_attribute_mask & k_meaningful_poly_attr) != k_meaningful_poly_attr ||
        (material.texture_image_parameter_mask & k_meaningful_tex_param) != k_meaningful_tex_param)
        return Result<ResolvedMaterialFacts>::failure(
            invalid("field-actor material leaves meaningful bits to the field global"));
    ResolvedMaterialFacts facts;
    facts.resolved_poly_attr = material.polygon_attribute_raw & material.polygon_attribute_mask;
    const std::uint32_t mode = (facts.resolved_poly_attr >> 4U) & 3U;
    if (mode > 1U)
        return Result<ResolvedMaterialFacts>::failure(
            invalid("field-actor material uses an unsupported polygon mode"));
    if ((material.diffuse_ambient_raw & 0x8000U) != 0U) {
        // The field policy clears diffuse ownership, so the seed source is
        // the field diffuse and the bytes come from the raw diffuse word.
        facts.seed.color = rgb555_bytes(material.diffuse_ambient_raw & 0x7FFFU);
        facts.seed.source = 2U;
    }
    return Result<ResolvedMaterialFacts>::success(facts);
}

std::array<double, 16> matrix_to_tiles(const std::array<float, 16>& matrix, double units_per_tile) {
    std::array<double, 16> out{};
    for (std::size_t index = 0; index < out.size(); ++index)
        out[index] = static_cast<double>(matrix[index]);
    out[12] /= units_per_tile;
    out[13] /= units_per_tile;
    out[14] /= units_per_tile;
    return out;
}

Result<CompiledModel> compile_model_batches(std::span<const std::byte> model_bytes,
                                            std::uint32_t units_per_tile) {
    using namespace nitro::g3d;
    auto file = decode_file(model_bytes, "BMD0");
    if (!file)
        return Result<CompiledModel>::failure(file.error());
    auto models = decode_mdl0_models(file.value());
    if (!models)
        return Result<CompiledModel>::failure(models.error());
    if (models.value().size() != 1U)
        return Result<CompiledModel>::failure(
            invalid("field-actor model member must hold exactly one model"));
    const ModelReference& model = models.value().front();
    auto header = decode_model_header_info(model);
    if (!header)
        return Result<CompiledModel>::failure(header.error());
    auto nodes = decode_model_nodes(model, header.value().info.scaling_rule);
    if (!nodes)
        return Result<CompiledModel>::failure(nodes.error());
    auto shapes = decode_model_shapes(model, header.value().shape_offset);
    if (!shapes)
        return Result<CompiledModel>::failure(shapes.error());
    auto materials = decode_model_materials(model, header.value().material_offset);
    if (!materials)
        return Result<CompiledModel>::failure(materials.error());
    auto sbc = decode_model_sbc(model, header.value().sbc_offset, header.value().material_offset);
    if (!sbc)
        return Result<CompiledModel>::failure(sbc.error());
    auto draws = evaluate_static_draws(header.value().info, sbc.value(), nodes.value());
    if (!draws)
        return Result<CompiledModel>::failure(draws.error());

    CompiledModel compiled;
    compiled.model_name = model.name;
    compiled.materials = materials.value();
    const double tile_scale = 1.0 / static_cast<double>(units_per_tile);
    std::optional<ColorState> carried;
    for (const EvaluatedDraw& draw : draws.value()) {
        const auto shape = std::find_if(shapes.value().begin(), shapes.value().end(),
                                        [&draw](const ShapeReference& candidate) {
                                            return candidate.index == draw.shape_index;
                                        });
        if (shape == shapes.value().end())
            return Result<CompiledModel>::failure(
                invalid("field-actor draw references an absent shape"));
        const auto material = std::find_if(materials.value().begin(), materials.value().end(),
                                           [&draw](const MaterialRecord& candidate) {
                                               return candidate.index == draw.material_index;
                                           });
        if (material == materials.value().end())
            return Result<CompiledModel>::failure(
                invalid("field-actor draw references an absent material"));
        auto resolved = resolve_material(*material);
        if (!resolved)
            return Result<CompiledModel>::failure(resolved.error());
        const ColorState initial =
            (draw.material_reapplied || !carried) ? resolved.value().seed : *carried;
        auto scanned = scan_dl_colors(shape->display_list, initial);
        if (!scanned)
            return Result<CompiledModel>::failure(scanned.error());
        if (scanned.value().first.size() != shape->geometry.vertices.size())
            return Result<CompiledModel>::failure(
                invalid("field-actor display list vertex count disagrees with its geometry"));
        carried = scanned.value().second;
        BatchOut batch;
        batch.material_index = draw.material_index;
        batch.billboard = draw.billboard;
        batch.polygon_attr_raw = resolved.value().resolved_poly_attr;
        if (draw.base_transform)
            batch.base_transform =
                matrix_to_tiles(*draw.base_transform, static_cast<double>(units_per_tile));
        const auto& matrix = draw.matrix;
        for (std::size_t index = 0; index < shape->geometry.vertices.size(); ++index) {
            const auto& source = shape->geometry.vertices[index];
            const ColorState& state = scanned.value().first[index];
            VertexOut vertex;
            const double px = static_cast<double>(source.position[0]);
            const double py = static_cast<double>(source.position[1]);
            const double pz = static_cast<double>(source.position[2]);
            vertex.x = (static_cast<double>(matrix[0]) * px + static_cast<double>(matrix[4]) * py +
                        static_cast<double>(matrix[8]) * pz + static_cast<double>(matrix[12])) *
                       tile_scale;
            vertex.y = (static_cast<double>(matrix[1]) * px + static_cast<double>(matrix[5]) * py +
                        static_cast<double>(matrix[9]) * pz + static_cast<double>(matrix[13])) *
                       tile_scale;
            vertex.z = (static_cast<double>(matrix[2]) * px + static_cast<double>(matrix[6]) * py +
                        static_cast<double>(matrix[10]) * pz + static_cast<double>(matrix[14])) *
                       tile_scale;
            vertex.u = static_cast<double>(source.texture_coordinate[0]);
            vertex.v = static_cast<double>(source.texture_coordinate[1]);
            double nx = static_cast<double>(matrix[0]) * source.normal[0] +
                        static_cast<double>(matrix[4]) * source.normal[1] +
                        static_cast<double>(matrix[8]) * source.normal[2];
            double ny = static_cast<double>(matrix[1]) * source.normal[0] +
                        static_cast<double>(matrix[5]) * source.normal[1] +
                        static_cast<double>(matrix[9]) * source.normal[2];
            double nz = static_cast<double>(matrix[2]) * source.normal[0] +
                        static_cast<double>(matrix[6]) * source.normal[1] +
                        static_cast<double>(matrix[10]) * source.normal[2];
            const double length = std::sqrt(nx * nx + ny * ny + nz * nz);
            if (length > 0.0) {
                nx /= length;
                ny /= length;
                nz /= length;
            }
            vertex.nx = nx;
            vertex.ny = ny;
            vertex.nz = nz;
            const std::array<std::uint32_t, 3> color =
                state.color.value_or(std::array<std::uint32_t, 3>{255, 255, 255});
            vertex.r = color[0];
            vertex.g = color[1];
            vertex.b = color[2];
            vertex.a = 255;
            vertex.color_source = state.source.value_or(0U);
            batch.vertices.push_back(vertex);
        }
        batch.indices = shape->geometry.indices;
        compiled.batches.push_back(std::move(batch));
    }
    return Result<CompiledModel>::success(std::move(compiled));
}

BoundsOut bounds_of(const std::vector<VertexOut>& vertices) {
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double min_z = std::numeric_limits<double>::max();
    double max_x = -std::numeric_limits<double>::max();
    double max_y = -std::numeric_limits<double>::max();
    double max_z = -std::numeric_limits<double>::max();
    for (const VertexOut& vertex : vertices) {
        min_x = std::min(min_x, vertex.x);
        max_x = std::max(max_x, vertex.x);
        min_y = std::min(min_y, vertex.y);
        max_y = std::max(max_y, vertex.y);
        min_z = std::min(min_z, vertex.z);
        max_z = std::max(max_z, vertex.z);
    }
    return BoundsOut{max_x - min_x, max_y - min_y, max_z - min_z};
}

std::array<double, 3> center_of(const std::vector<VertexOut>& vertices) {
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double min_z = std::numeric_limits<double>::max();
    double max_x = -std::numeric_limits<double>::max();
    double max_y = -std::numeric_limits<double>::max();
    double max_z = -std::numeric_limits<double>::max();
    for (const VertexOut& vertex : vertices) {
        min_x = std::min(min_x, vertex.x);
        max_x = std::max(max_x, vertex.x);
        min_y = std::min(min_y, vertex.y);
        max_y = std::max(max_y, vertex.y);
        min_z = std::min(min_z, vertex.z);
        max_z = std::max(max_z, vertex.z);
    }
    return {(min_x + max_x) / 2.0, (min_y + max_y) / 2.0, (min_z + max_z) / 2.0};
}

bool near(double actual, double expected) { return std::abs(actual - expected) <= 1e-6; }

const BatchOut* single_billboard_batch(const CompiledModel& compiled) {
    if (compiled.batches.size() != 1U)
        return nullptr;
    const BatchOut& batch = compiled.batches.front();
    if (!batch.billboard || !batch.base_transform || batch.vertices.size() != 4U ||
        batch.indices.size() != 6U)
        return nullptr;
    if (decode_polygon(batch.polygon_attr_raw).cull_mode == "all")
        return nullptr;
    return &batch;
}

struct AtlasOut final {
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t frame_width = 0;
    std::uint32_t frame_height = 0;
    std::uint32_t texture_format = 0;
    AlphaUsageFacts alpha_usage;
    std::vector<std::uint8_t> pixels;
};

Result<AtlasOut> decode_atlas(const TexturePack& pack, std::span<const FrameSlot> frames) {
    AtlasOut atlas;
    std::vector<nitro::g3d::DecodedTexture> decoded_frames;
    decoded_frames.reserve(frames.size());
    for (const FrameSlot& frame : frames) {
        if (frame.texture_slot >= pack.textures.size())
            return Result<AtlasOut>::failure(
                invalid("field-actor frame references an absent texture slot"));
        if (frame.palette_slot >= pack.palettes.size())
            return Result<AtlasOut>::failure(
                invalid("field-actor frame references an absent palette slot"));
        const auto& texture = pack.textures[frame.texture_slot];
        const auto& palette = pack.palettes[frame.palette_slot];
        if (decoded_frames.empty()) {
            atlas.frame_width = texture.width;
            atlas.frame_height = texture.height;
            atlas.texture_format = texture.format;
        } else {
            if (texture.width != atlas.frame_width || texture.height != atlas.frame_height)
                return Result<AtlasOut>::failure(
                    invalid("field-actor frames do not share one size"));
            if (texture.format != atlas.texture_format)
                return Result<AtlasOut>::failure(
                    invalid("field-actor frames do not share one texture format"));
        }
        auto decoded = texture.format == 7
                           ? nitro::g3d::decode_texture(pack, texture.name, std::nullopt)
                           : nitro::g3d::decode_texture(pack, texture.name, palette.name);
        if (!decoded)
            return Result<AtlasOut>::failure(decoded.error());
        atlas.alpha_usage.has_zero = atlas.alpha_usage.has_zero || decoded.value().has_zero_alpha;
        atlas.alpha_usage.has_partial =
            atlas.alpha_usage.has_partial || decoded.value().has_partial_alpha;
        atlas.alpha_usage.has_opaque =
            atlas.alpha_usage.has_opaque || decoded.value().has_opaque_alpha;
        decoded_frames.push_back(std::move(decoded).value());
    }
    atlas.width = atlas.frame_width * static_cast<std::uint32_t>(frames.size());
    atlas.height = atlas.frame_height;
    atlas.pixels.assign(static_cast<std::size_t>(atlas.width) * atlas.height * 4U, 0U);
    const std::size_t stride = static_cast<std::size_t>(atlas.frame_width) * 4U;
    for (std::size_t frame_index = 0; frame_index < decoded_frames.size(); ++frame_index) {
        const auto& decoded = decoded_frames[frame_index];
        for (std::uint32_t row = 0; row < atlas.frame_height; ++row) {
            const std::byte* source = decoded.rgba.data() + static_cast<std::size_t>(row) * stride;
            std::uint8_t* destination =
                atlas.pixels.data() +
                (static_cast<std::size_t>(row) * atlas.width + frame_index * atlas.frame_width) *
                    4U;
            for (std::size_t byte_index = 0; byte_index < stride; ++byte_index)
                destination[byte_index] = std::to_integer<std::uint8_t>(source[byte_index]);
        }
    }
    return Result<AtlasOut>::success(std::move(atlas));
}

struct PartOut final {
    bool textured = false;
    std::string alpha_class;
    PolygonFacts polygon;
    GeometryOut geometry;
};

struct ReflectionOut final {
    std::string alpha_class;
    PolygonFacts polygon;
    GeometryOut geometry;
};

struct IdleProfileOut final {
    std::string mode = "static";
    std::uint32_t cadence = 0;
    bool free_running = false;
    std::vector<std::pair<std::string, std::array<double, 2>>> facing_offsets;
};

struct GestureOut final {
    std::string name;
    Pose pose;
    std::array<double, 3> offset{0.0, 0.0, 0.0};
};

struct VisualOut final {
    bool is_static = false;
    std::string animation_mode;
    AtlasOut atlas;
    std::string alpha_class;
    PolygonFacts polygon;
    GeometryOut geometry;
    std::optional<ReflectionOut> reflection = std::nullopt;
    std::vector<PartOut> parts;
    BoundsOut render_bounds;
    std::vector<FrameSlot> frames;
    std::vector<std::pair<std::string, PoseSet>> directions;
    IdleProfileOut idle;
    std::vector<GestureOut> gestures;
};

double idle_display_offset(double follower_offset, std::uint32_t tick) {
    if ((tick >= 5U && tick <= 9U) || (tick >= 15U && tick <= 19U))
        return follower_offset;
    return 0.0;
}

Pose build_animated_pose(const Pose& source, bool looping, double follower_offset) {
    std::vector<PoseSegment> encoded;
    std::uint32_t tick_index = 0;
    for (const PoseSegment& segment : source.frames) {
        for (std::uint32_t tick = 0; tick < segment.ticks; ++tick) {
            const double offset_y =
                looping ? 0.0 : idle_display_offset(follower_offset, tick_index);
            if (!encoded.empty() && encoded.back().frame_index == segment.frame_index &&
                encoded.back().display_offset_y == offset_y)
                encoded.back().ticks += 1U;
            else
                encoded.push_back(PoseSegment{segment.frame_index, 1U, offset_y});
            ++tick_index;
        }
    }
    Pose pose;
    pose.frames = std::move(encoded);
    pose.loop = source.loop;
    pose.duration_ticks = source.duration_ticks;
    pose.source_range = source.source_range;
    return pose;
}

Pose actor_pose_for(const std::vector<std::vector<DisplayedFrame>>& per_range,
                    std::span<const RangeRecord> ranges, std::size_t index) {
    Pose pose;
    for (const DisplayedFrame& frame : per_range[index])
        pose.frames.push_back(PoseSegment{frame.frame_index, frame.ticks, std::nullopt});
    pose.loop = ranges[index].loop;
    std::uint32_t ticks = 0;
    for (const DisplayedFrame& frame : per_range[index])
        ticks += frame.ticks;
    pose.duration_ticks = ticks;
    pose.source_range = ranges[index];
    return pose;
}

Result<Pose> actor_animated_pose(const FieldActorVisualsOperation& operation, bool looping,
                                 const Pose& source) {
    if (!looping && source.duration_ticks != 20U)
        return Result<Pose>::failure(
            invalid("field-actor animated source duration must be 20 ticks"));
    return Result<Pose>::success(
        build_animated_pose(source, looping, operation.follower_display_offset));
}

Pose actor_static_idle(const Pose& source) {
    Pose pose;
    pose.frames = {PoseSegment{source.frames.front().frame_index, 1U, 0.0}};
    pose.loop = true;
    pose.duration_ticks = 1;
    return pose;
}

Result<PoseSet> build_actor_pose_set(const FieldActorVisualsOperation& operation, const Pose& base,
                                     const std::optional<Pose>& run_source, bool animated,
                                     bool looping) {
    PoseSet set;
    if (animated) {
        auto idle = actor_animated_pose(operation, looping, base);
        if (!idle)
            return Result<PoseSet>::failure(idle.error());
        auto walk = actor_animated_pose(operation, looping, base);
        if (!walk)
            return Result<PoseSet>::failure(walk.error());
        set.idle = std::move(idle).value();
        set.walk = std::move(walk).value();
        if (run_source) {
            auto run = actor_animated_pose(operation, looping, *run_source);
            if (!run)
                return Result<PoseSet>::failure(run.error());
            set.run = std::move(run).value();
        }
    } else {
        set.idle = actor_static_idle(base);
        set.walk = base;
        if (run_source)
            set.run = *run_source;
    }
    return Result<PoseSet>::success(std::move(set));
}
Result<std::pair<std::vector<std::pair<std::string, PoseSet>>, IdleProfileOut>>
build_poses(const FieldActorVisualsOperation& operation,
            const std::vector<std::vector<DisplayedFrame>>& per_range,
            std::span<const RangeRecord> ranges, const std::string& idle_mode,
            std::uint32_t model_key, bool looping) {
    const bool animated = idle_mode == "animated";
    std::vector<std::pair<std::string, PoseSet>> directions;
    if (ranges.size() < operation.direction_order.size()) {
        Pose pose = actor_pose_for(per_range, ranges, 0);
        for (const std::string& direction : operation.direction_order) {
            auto set = build_actor_pose_set(operation, pose, std::nullopt, animated, looping);
            if (!set)
                return Result<std::pair<std::vector<std::pair<std::string, PoseSet>>,
                                        IdleProfileOut>>::failure(set.error());
            directions.emplace_back(direction, std::move(set).value());
        }
    } else {
        for (std::size_t index = 0; index < operation.direction_order.size(); ++index) {
            Pose walk = actor_pose_for(per_range, ranges, index);
            std::optional<Pose> run_source;
            if (ranges.size() == 8U)
                run_source =
                    actor_pose_for(per_range, ranges, index + operation.direction_order.size());
            auto set = build_actor_pose_set(operation, walk, run_source, animated, looping);
            if (!set)
                return Result<std::pair<std::vector<std::pair<std::string, PoseSet>>,
                                        IdleProfileOut>>::failure(set.error());
            directions.emplace_back(operation.direction_order[index], std::move(set).value());
        }
    }
    IdleProfileOut profile;
    profile.mode = idle_mode;
    profile.cadence = animated ? 1U : 0U;
    if (animated) {
        const auto& shifts = model_key == operation.large_model_key
                                 ? operation.facing_shifts_large
                                 : operation.facing_shifts_standard;
        for (const FieldActorFacingShift& shift : shifts) {
            const double scale = 1.0 / static_cast<double>(operation.source_units_per_tile);
            profile.facing_offsets.emplace_back(
                shift.direction,
                std::array<double, 2>{looping ? 0.0 : static_cast<double>(shift.x) * scale,
                                      looping ? 0.0 : static_cast<double>(shift.z) * scale});
        }
        profile.free_running = looping;
    }
    return Result<std::pair<std::vector<std::pair<std::string, PoseSet>>, IdleProfileOut>>::success(
        {std::move(directions), std::move(profile)});
}

Result<std::vector<GestureOut>>
build_gestures(const FieldActorVisualsOperation& operation, const GraphicsRecord& record,
               const std::vector<std::vector<DisplayedFrame>>& per_range,
               std::span<const RangeRecord> ranges) {
    std::vector<GestureOut> gestures;
    const std::string key =
        std::to_string(record.actor_family) + ":" + std::to_string(record.visual_descriptor);
    const auto group = std::find_if(
        operation.gesture_groups.begin(), operation.gesture_groups.end(),
        [&key](const FieldActorGestureGroup& candidate) { return candidate.key == key; });
    if (group == operation.gesture_groups.end())
        return Result<std::vector<GestureOut>>::success(std::move(gestures));
    for (const FieldActorGestureBinding& binding : group->gestures) {
        if (binding.range_index == 0U || binding.range_index > per_range.size())
            return Result<std::vector<GestureOut>>::failure(
                invalid("field-actor gesture range is absent from its descriptor"));
        const std::size_t index = binding.range_index - 1U;
        GestureOut gesture;
        gesture.name = binding.name;
        gesture.offset = {binding.offset_x, binding.offset_y, binding.offset_z};
        std::uint32_t ticks = 0;
        for (const DisplayedFrame& frame : per_range[index]) {
            gesture.pose.frames.push_back(
                PoseSegment{frame.frame_index, frame.ticks, std::nullopt});
            ticks += frame.ticks;
        }
        gesture.pose.loop = ranges[index].loop;
        gesture.pose.duration_ticks = ticks;
        gestures.push_back(std::move(gesture));
    }
    return Result<std::vector<GestureOut>>::success(std::move(gestures));
}

std::vector<std::pair<std::string, PoseSet>>
static_directions(const std::vector<std::string>& direction_order) {
    std::vector<std::pair<std::string, PoseSet>> directions;
    Pose pose;
    pose.frames = {PoseSegment{1U, 1U, 0.0}};
    pose.loop = true;
    pose.duration_ticks = 1;
    directions.reserve(direction_order.size());
    for (const std::string& direction : direction_order)
        directions.emplace_back(direction, PoseSet{pose, pose, std::nullopt});
    return directions;
}

struct MaterialTexture final {
    bool has_texture = false;
    std::string texture_name;
    std::optional<std::string> palette_name = std::nullopt;
    std::uint32_t format_raw = 0;
    AlphaUsageFacts alpha_usage;
    nitro::g3d::DecodedTexture decoded{0, 0, {}, false, false, false};
};

Result<std::map<std::uint32_t, MaterialTexture>>
resolve_static_materials(const CompiledModel& compiled, const TexturePack& pack) {
    std::map<std::uint32_t, MaterialTexture> resolved;
    for (const MaterialRecord& material : compiled.materials) {
        MaterialTexture entry;
        if (material.texture_name) {
            const auto texture =
                std::find_if(pack.textures.begin(), pack.textures.end(),
                             [&material](const nitro::g3d::TextureRecord& candidate) {
                                 return candidate.name == *material.texture_name;
                             });
            if (texture == pack.textures.end())
                return Result<std::map<std::uint32_t, MaterialTexture>>::failure(
                    invalid("field-actor static model texture is unresolved"));
            const bool needs_palette = texture->format >= 1U && texture->format <= 6U;
            std::optional<std::string> palette_name;
            if (needs_palette) {
                if (!material.palette_name)
                    return Result<std::map<std::uint32_t, MaterialTexture>>::failure(
                        invalid("field-actor static model palette is unresolved"));
                const bool palette_found =
                    std::any_of(pack.palettes.begin(), pack.palettes.end(),
                                [&material](const nitro::g3d::PaletteRecord& candidate) {
                                    return candidate.name == *material.palette_name;
                                });
                if (!palette_found)
                    return Result<std::map<std::uint32_t, MaterialTexture>>::failure(
                        invalid("field-actor static model palette is unresolved"));
                palette_name = material.palette_name;
            }
            auto decoded = nitro::g3d::decode_texture(pack, *material.texture_name, palette_name);
            if (!decoded)
                return Result<std::map<std::uint32_t, MaterialTexture>>::failure(decoded.error());
            if (material.original_width > 0U && (material.original_width != texture->width ||
                                                 material.original_height != texture->height))
                return Result<std::map<std::uint32_t, MaterialTexture>>::failure(invalid(
                    "field-actor static material original size does not match its texture"));
            entry.has_texture = true;
            entry.texture_name = *material.texture_name;
            entry.palette_name = palette_name;
            entry.format_raw = texture->format;
            entry.alpha_usage =
                AlphaUsageFacts{decoded.value().has_zero_alpha, decoded.value().has_partial_alpha,
                                decoded.value().has_opaque_alpha};
            entry.decoded = std::move(decoded).value();
        }
        resolved.emplace(material.index, std::move(entry));
    }
    return Result<std::map<std::uint32_t, MaterialTexture>>::success(std::move(resolved));
}

Result<VisualOut> compile_static_from_batches(const CompiledModel& compiled,
                                              const TexturePack& pack,
                                              const FieldActorVisualsOperation& operation) {
    auto materials = resolve_static_materials(compiled, pack);
    if (!materials)
        return Result<VisualOut>::failure(materials.error());
    struct AtlasEntry final {
        std::string key;
        std::uint32_t x = 0;
        const MaterialTexture* texture = nullptr;
    };
    std::vector<AtlasEntry> order;
    std::map<std::string, std::size_t> entry_by_key;
    AtlasOut atlas;
    for (const BatchOut& batch : compiled.batches) {
        const auto found = materials.value().find(batch.material_index);
        if (found == materials.value().end())
            return Result<VisualOut>::failure(
                invalid("field-actor static draw material is absent"));
        const MaterialTexture& texture = found->second;
        if (!texture.has_texture)
            continue;
        const std::string key = texture.texture_name + "\n" + texture.palette_name.value_or("");
        if (entry_by_key.contains(key))
            continue;
        AtlasEntry entry;
        entry.key = key;
        entry.x = atlas.width;
        entry.texture = &texture;
        atlas.width += texture.decoded.width;
        atlas.height = std::max(atlas.height, static_cast<std::uint32_t>(texture.decoded.height));
        entry_by_key.emplace(key, order.size());
        order.push_back(entry);
    }
    if (order.empty())
        return Result<VisualOut>::failure(
            invalid("field-actor static model needs at least one textured draw"));
    atlas.frame_width = atlas.width;
    atlas.frame_height = atlas.height;
    atlas.pixels.assign(static_cast<std::size_t>(atlas.width) * atlas.height * 4U, 0U);
    for (const AtlasEntry& entry : order) {
        const auto& decoded = entry.texture->decoded;
        const std::size_t stride = static_cast<std::size_t>(decoded.width) * 4U;
        for (std::uint32_t row = 0; row < decoded.height; ++row) {
            const std::byte* source = decoded.rgba.data() + static_cast<std::size_t>(row) * stride;
            std::uint8_t* destination =
                atlas.pixels.data() + (static_cast<std::size_t>(row) * atlas.width + entry.x) * 4U;
            for (std::size_t byte_index = 0; byte_index < stride; ++byte_index)
                destination[byte_index] = std::to_integer<std::uint8_t>(source[byte_index]);
        }
    }
    VisualOut visual;
    visual.is_static = true;
    visual.atlas = std::move(atlas);
    visual.frames = {FrameSlot{0U, 0U}};
    visual.directions = static_directions(operation.direction_order);
    visual.idle.mode = "static";
    visual.idle.cadence = 0;
    std::vector<VertexOut> all_vertices;
    for (const BatchOut& batch : compiled.batches) {
        const MaterialTexture& texture = materials.value().at(batch.material_index);
        const PolygonFacts polygon = decode_polygon(batch.polygon_attr_raw);
        PartOut part;
        part.textured = texture.has_texture;
        part.alpha_class = classify_alpha(
            polygon.polygon_alpha, polygon.polygon_mode,
            part.textured ? std::optional<AlphaUsageFacts>(texture.alpha_usage) : std::nullopt);
        part.polygon = polygon;
        part.geometry.model_name = compiled.model_name;
        part.geometry.anchor_tiles = std::array<double, 3>{0.0, 0.0, 0.0};
        const AtlasEntry* entry = nullptr;
        if (part.textured) {
            const std::string key = texture.texture_name + "\n" + texture.palette_name.value_or("");
            entry = &order[entry_by_key.at(key)];
        }
        for (VertexOut vertex : batch.vertices) {
            if (entry != nullptr) {
                vertex.u = (static_cast<double>(entry->x) + vertex.u) /
                           static_cast<double>(visual.atlas.width);
                vertex.v = vertex.v / static_cast<double>(visual.atlas.height);
            } else {
                vertex.u = 0.0;
                vertex.v = 0.0;
            }
            part.geometry.vertices.push_back(vertex);
            all_vertices.push_back(vertex);
        }
        part.geometry.indices = batch.indices;
        part.geometry.bounds = bounds_of(batch.vertices);
        part.geometry.center = center_of(batch.vertices);
        visual.parts.push_back(std::move(part));
    }
    visual.render_bounds = bounds_of(all_vertices);
    return Result<VisualOut>::success(std::move(visual));
}

Result<GeometryOut> compile_billboard_geometry(
    const CompiledModel& compiled, std::uint32_t frame_width, std::uint32_t frame_height,
    std::uint32_t texture_format, const AlphaUsageFacts& alpha_usage,
    const FieldActorVisualsOperation& operation, std::string& alpha_class_out) {
    const BatchOut* batch = single_billboard_batch(compiled);
    if (batch == nullptr)
        return Result<GeometryOut>::failure(
            invalid("field-actor shared model is not exactly one billboard quad"));
    const double tile = static_cast<double>(operation.source_units_per_tile);
    const double expected_width = static_cast<double>(frame_width) / tile;
    const double expected_height = static_cast<double>(frame_height) / tile;
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double min_z = std::numeric_limits<double>::max();
    double max_x = -std::numeric_limits<double>::max();
    double max_y = -std::numeric_limits<double>::max();
    double max_z = -std::numeric_limits<double>::max();
    double min_u = std::numeric_limits<double>::max();
    double min_v = std::numeric_limits<double>::max();
    double max_u = -std::numeric_limits<double>::max();
    double max_v = -std::numeric_limits<double>::max();
    for (const VertexOut& vertex : batch->vertices) {
        min_x = std::min(min_x, vertex.x);
        max_x = std::max(max_x, vertex.x);
        min_y = std::min(min_y, vertex.y);
        max_y = std::max(max_y, vertex.y);
        min_z = std::min(min_z, vertex.z);
        max_z = std::max(max_z, vertex.z);
        min_u = std::min(min_u, vertex.u);
        max_u = std::max(max_u, vertex.u);
        min_v = std::min(min_v, vertex.v);
        max_v = std::max(max_v, vertex.v);
    }
    if (!(near(min_x, -expected_width / 2.0) && near(max_x, expected_width / 2.0) &&
          near(min_y, 0.0) && near(max_y, expected_height) && near(min_z, 0.0) && near(max_z, 0.0)))
        return Result<GeometryOut>::failure(
            invalid("field-actor quad is not the expected bottom-centered plane"));
    if (!(near(min_u, 0.0) && near(max_u, static_cast<double>(frame_width)) && near(min_v, 0.0) &&
          near(max_v, static_cast<double>(frame_height))))
        return Result<GeometryOut>::failure(
            invalid("field-actor quad UVs do not cover the whole texture"));
    GeometryOut geometry;
    geometry.model_name = compiled.model_name;
    geometry.vertices = batch->vertices;
    for (VertexOut& vertex : geometry.vertices) {
        vertex.u /= static_cast<double>(frame_width);
        vertex.v /= static_cast<double>(frame_height);
    }
    geometry.indices = batch->indices;
    geometry.base_transform = batch->base_transform;
    const double tile_scale = 1.0 / tile;
    geometry.anchor_tiles = std::array<double, 3>{operation.model_offset_x * tile_scale,
                                                  operation.model_offset_y * tile_scale,
                                                  operation.model_offset_z * tile_scale};
    geometry.bounds = BoundsOut{max_x - min_x, max_y - min_y, max_z - min_z};
    const PolygonFacts polygon = decode_polygon(batch->polygon_attr_raw);
    alpha_class_out = classify_alpha(
        polygon.polygon_alpha, polygon.polygon_mode,
        AlphaUsageFacts{alpha_usage.has_zero, alpha_usage.has_partial, alpha_usage.has_opaque});
    (void)texture_format;
    return Result<GeometryOut>::success(std::move(geometry));
}

Result<ReflectionOut> decode_reflection_geometry(std::span<const std::byte> model_bytes,
                                                 std::uint32_t units_per_tile) {
    auto compiled = compile_model_batches(model_bytes, units_per_tile);
    if (!compiled)
        return Result<ReflectionOut>::failure(compiled.error());
    const BatchOut* batch = single_billboard_batch(compiled.value());
    if (batch == nullptr)
        return Result<ReflectionOut>::failure(
            invalid("field-actor reflection model is not exactly one billboard quad"));
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double min_z = std::numeric_limits<double>::max();
    double max_x = -std::numeric_limits<double>::max();
    double max_y = -std::numeric_limits<double>::max();
    double min_u = std::numeric_limits<double>::max();
    double min_v = std::numeric_limits<double>::max();
    double max_u = -std::numeric_limits<double>::max();
    double max_v = -std::numeric_limits<double>::max();
    for (const VertexOut& vertex : batch->vertices) {
        min_x = std::min(min_x, vertex.x);
        max_x = std::max(max_x, vertex.x);
        min_y = std::min(min_y, vertex.y);
        max_y = std::max(max_y, vertex.y);
        min_z = std::min(min_z, vertex.z);
        min_u = std::min(min_u, vertex.u);
        max_u = std::max(max_u, vertex.u);
        min_v = std::min(min_v, vertex.v);
        max_v = std::max(max_v, vertex.v);
    }
    constexpr double epsilon = 1e-6;
    if (!(near(min_x, -max_x) && max_x > epsilon && near(max_y, 0.0) && min_y < -epsilon &&
          near(min_z, 0.0)))
        return Result<ReflectionOut>::failure(
            invalid("field-actor reflection quad does not hang below its origin"));
    const auto material =
        std::find_if(compiled.value().materials.begin(), compiled.value().materials.end(),
                     [batch](const MaterialRecord& candidate) {
                         return candidate.index == batch->material_index;
                     });
    if (material == compiled.value().materials.end() || material->original_width == 0U ||
        material->original_height == 0U)
        return Result<ReflectionOut>::failure(
            invalid("field-actor reflection material carries no authored texture size"));
    const double size_w = static_cast<double>(material->original_width);
    const double size_h = static_cast<double>(material->original_height);
    if (!(near(min_u, 0.0) && near(max_u, size_w) && near(min_v, 0.0) && near(max_v, size_h)))
        return Result<ReflectionOut>::failure(
            invalid("field-actor reflection UVs do not cover the authored texture"));
    ReflectionOut reflection;
    reflection.polygon = decode_polygon(batch->polygon_attr_raw);
    reflection.geometry.model_name = compiled.value().model_name;
    reflection.geometry.vertices = batch->vertices;
    for (VertexOut& vertex : reflection.geometry.vertices) {
        vertex.u /= size_w;
        vertex.v /= size_h;
    }
    reflection.geometry.indices = batch->indices;
    reflection.geometry.base_transform = batch->base_transform;
    reflection.geometry.bounds = bounds_of(batch->vertices);
    reflection.geometry.center = center_of(batch->vertices);
    return Result<ReflectionOut>::success(std::move(reflection));
}

struct CompileInputs final {
    GraphicsTables graphics;
    std::span<const std::span<const std::byte>> models;
    std::span<const std::span<const std::byte>> statics;
    ReflectionOut reflection_standard;
    ReflectionOut reflection_large;
    std::set<std::uint32_t> ripe_apricorn;
};

std::string actor_magic(std::span<const std::byte> bytes) {
    return bytes.size() >= 4U
               ? std::string{static_cast<const char*>(static_cast<const void*>(bytes.data())), 4U}
               : std::string{};
}
Result<VisualOut> compile_static_sprite(const FieldActorVisualsOperation& operation,
                                        const CompileInputs& inputs, std::uint32_t sprite_id) {
    if (!inputs.graphics.static_models)
        return Result<VisualOut>::failure(invalid("field-actor static-model sprite has no table"));
    const auto member = inputs.graphics.static_models->by_sprite_id.find(sprite_id);
    if (member == inputs.graphics.static_models->by_sprite_id.end())
        return Result<VisualOut>::failure(invalid("field-actor static-model sprite is unmapped"));
    if (member->second >= inputs.statics.size())
        return Result<VisualOut>::failure(invalid("field-actor static model member is absent"));
    const std::span<const std::byte> model_bytes = inputs.statics[member->second];
    auto pack = nitro::g3d::decode_model_texture_pack(model_bytes);
    if (!pack)
        return Result<VisualOut>::failure(pack.error());
    auto compiled = compile_model_batches(model_bytes, operation.source_units_per_tile);
    if (!compiled)
        return Result<VisualOut>::failure(compiled.error());
    nitro::g3d::TexturePack resolved_pack{};
    if (const auto& resolved = pack.value(); resolved)
        resolved_pack = *resolved;
    return compile_static_from_batches(compiled.value(), resolved_pack, operation);
}

Result<std::string> actor_idle_mode(const FieldActorVisualsOperation& operation,
                                    const GraphicsRecord& record, bool looping) {
    std::string idle_mode;
    if (looping) {
        idle_mode = "animated";
    } else {
        const auto mode = std::find_if(operation.idle_modes.begin(), operation.idle_modes.end(),
                                       [&record](const FieldActorIdleMode& candidate) {
                                           return candidate.family == record.actor_family;
                                       });
        if (mode == operation.idle_modes.end())
            return Result<std::string>::failure(
                invalid("field-actor family has no normalized idle behavior"));
        idle_mode = mode->mode;
    }
    return Result<std::string>::success(std::move(idle_mode));
}

Result<std::vector<std::uint32_t>>
collect_actor_alternate_frames(const FieldActorVisualsOperation& operation,
                               const CompileInputs& inputs, const std::vector<RangeRecord>& ranges,
                               FrameSet& frame_set) {
    std::vector<std::uint32_t> alternate_frame_by_direction;
    const auto alternate_member = inputs.graphics.timeline_members_by_key.find(22U);
    if (alternate_member == inputs.graphics.timeline_members_by_key.end())
        return Result<std::vector<std::uint32_t>>::failure(
            invalid("field-actor alternate standing sequence is absent from the timeline table"));
    if (alternate_member->second >= inputs.models.size())
        return Result<std::vector<std::uint32_t>>::failure(
            invalid("field-actor alternate standing sequence member is absent"));
    auto alternate_timeline = decode_timeline(inputs.models[alternate_member->second]);
    if (!alternate_timeline)
        return Result<std::vector<std::uint32_t>>::failure(alternate_timeline.error());
    for (std::size_t index = 0; index < operation.direction_order.size(); ++index) {
        const RangeRecord& range = index < ranges.size() ? ranges[index] : ranges.front();
        const std::uint32_t texture_slot =
            timeline_at(alternate_timeline.value(), range.start_frame).first;
        constexpr std::uint32_t palette_slot = 1;
        std::uint32_t frame_index = 0;
        for (std::size_t frame = 0; frame < frame_set.frames.size(); ++frame) {
            if (frame_set.frames[frame].texture_slot == texture_slot &&
                frame_set.frames[frame].palette_slot == palette_slot) {
                frame_index = static_cast<std::uint32_t>(frame + 1U);
                break;
            }
        }
        if (frame_index == 0) {
            frame_set.frames.push_back(FrameSlot{texture_slot, palette_slot});
            frame_index = static_cast<std::uint32_t>(frame_set.frames.size());
        }
        alternate_frame_by_direction.push_back(frame_index);
    }
    return Result<std::vector<std::uint32_t>>::success(std::move(alternate_frame_by_direction));
}

Result<std::optional<ReflectionOut>> actor_reflection(const CompileInputs& inputs, bool large,
                                                      std::uint32_t sprite_id, bool reflects,
                                                      bool has_zero, bool has_partial,
                                                      bool has_opaque) {
    if (!reflects)
        return Result<std::optional<ReflectionOut>>::success(std::nullopt);
    const ReflectionOut& source = large ? inputs.reflection_large : inputs.reflection_standard;
    ReflectionOut reflection = source;
    reflection.alpha_class =
        classify_alpha(reflection.polygon.polygon_alpha, reflection.polygon.polygon_mode,
                       AlphaUsageFacts{has_zero, has_partial, has_opaque});
    if (reflection.alpha_class != "opaque" && reflection.alpha_class != "cutout")
        return Result<std::optional<ReflectionOut>>::failure(
            invalid("field-actor sprite " + std::to_string(sprite_id) +
                    " reflection alpha class is not opaque or cutout"));
    return Result<std::optional<ReflectionOut>>::success(std::move(reflection));
}

Result<VisualOut> compile_sprite(const FieldActorVisualsOperation& operation,
                                 const CompileInputs& inputs, std::uint32_t sprite_id, bool large,
                                 bool alternate_standing = false) {
    const auto record_found = inputs.graphics.by_sprite_id.find(sprite_id);
    if (record_found == inputs.graphics.by_sprite_id.end())
        return Result<VisualOut>::failure(invalid("field-actor sprite " +
                                                  std::to_string(sprite_id) +
                                                  " is absent from the graphics table"));
    const GraphicsRecord& record = inputs.graphics.records[record_found->second];
    if (record.visual_descriptor == operation.static_descriptor && alternate_standing)
        return Result<VisualOut>::failure(invalid(
            "field-actor alternate standing sequence is unsupported for static-model sprites"));
    if (record.visual_descriptor == operation.static_descriptor) {
        return compile_static_sprite(operation, inputs, sprite_id);
    }

    if (record.visual_descriptor >= inputs.graphics.descriptors.size())
        return Result<VisualOut>::failure(
            invalid("field-actor sprite selects an undefined descriptor"));
    const Descriptor& descriptor = inputs.graphics.descriptors[record.visual_descriptor];
    const std::string actor_key =
        std::to_string(record.actor_family) + ":" + std::to_string(record.visual_descriptor);
    const bool looping =
        std::find(operation.legend_bird_keys.begin(), operation.legend_bird_keys.end(),
                  actor_key) != operation.legend_bird_keys.end();
    auto idle_mode_result = actor_idle_mode(operation, record, looping);
    if (!idle_mode_result)
        return Result<VisualOut>::failure(idle_mode_result.error());
    std::string idle_mode = std::move(idle_mode_result).value();

    if (descriptor.model_member_id >= inputs.models.size() ||
        record.map_model_id >= inputs.models.size() ||
        descriptor.timeline_member_id >= inputs.models.size())
        return Result<VisualOut>::failure(invalid("field-actor resource member is absent"));
    const std::span<const std::byte> model_bytes = inputs.models[descriptor.model_member_id];
    const std::span<const std::byte> texture_bytes = inputs.models[record.map_model_id];
    const std::span<const std::byte> timeline_bytes = inputs.models[descriptor.timeline_member_id];
    if (actor_magic(model_bytes) != "BMD0")
        return Result<VisualOut>::failure(
            invalid("field-actor model member is not a BMD0 resource"));
    if (actor_magic(texture_bytes) != "BTX0")
        return Result<VisualOut>::failure(
            invalid("field-actor texture member is not a BTX0 resource"));
    auto timeline = decode_timeline(timeline_bytes);
    if (!timeline)
        return Result<VisualOut>::failure(timeline.error());
    auto pack = nitro::g3d::decode_btx0(texture_bytes);
    if (!pack)
        return Result<VisualOut>::failure(pack.error());
    auto compiled = compile_model_batches(model_bytes, operation.source_units_per_tile);
    if (!compiled)
        return Result<VisualOut>::failure(compiled.error());
    bool all_billboard = !compiled.value().batches.empty();
    bool all_static = !compiled.value().batches.empty();
    for (const BatchOut& batch : compiled.value().batches) {
        all_billboard = all_billboard && batch.billboard;
        all_static = all_static && !batch.billboard;
    }
    if (all_static) {
        if (alternate_standing)
            return Result<VisualOut>::failure(invalid(
                "field-actor alternate standing sequence is unsupported for static-model sprites"));
        return compile_static_from_batches(compiled.value(), pack.value(), operation);
    }
    if (!all_billboard)
        return Result<VisualOut>::failure(invalid("field-actor model draw mode is unsupported"));
    std::vector<RangeRecord> ranges = descriptor.ranges;
    const bool ripe = inputs.ripe_apricorn.contains(sprite_id);
    if (ripe)
        ranges = {ranges.front()};
    auto frame_set = collect_frames(timeline.value(), ranges,
                                    static_cast<std::uint32_t>(pack.value().textures.size()),
                                    static_cast<std::uint32_t>(pack.value().palettes.size()));
    if (!frame_set)
        return Result<VisualOut>::failure(frame_set.error());
    // Alternate standing sequence (follower sprites): the alt timeline
    // member (key 22) is the normal timeline with palette slot 1, and
    // each facing's standing frame is its first range frame there.
    // Append unseen texture/palette pairs so normal indices stay put.
    std::vector<std::uint32_t> alternate_frame_by_direction;
    if (alternate_standing) {
        auto alternate =
            collect_actor_alternate_frames(operation, inputs, ranges, frame_set.value());
        if (!alternate)
            return Result<VisualOut>::failure(alternate.error());
        alternate_frame_by_direction = std::move(alternate).value();
    }

    auto atlas = decode_atlas(pack.value(), frame_set.value().frames);
    if (!atlas)
        return Result<VisualOut>::failure(atlas.error());
    std::vector<std::vector<DisplayedFrame>> per_range = frame_set.value().per_range;
    if (ripe)
        per_range.resize(1U);
    auto poses =
        build_poses(operation, per_range, ranges, idle_mode, descriptor.model_key, looping);
    if (!poses)
        return Result<VisualOut>::failure(poses.error());
    auto gestures = ripe ? Result<std::vector<GestureOut>>::success(std::vector<GestureOut>{})
                         : build_gestures(operation, record, per_range, ranges);
    if (!gestures)
        return Result<VisualOut>::failure(gestures.error());
    VisualOut visual;
    visual.is_static = false;
    visual.animation_mode = frame_set.value().is_static ? "static" : "timeline";
    visual.atlas = atlas.value();
    visual.frames = frame_set.value().frames;
    visual.directions = std::move(poses.value().first);
    if (alternate_standing) {
        for (std::size_t index = 0; index < visual.directions.size(); ++index) {
            Pose shiny;
            shiny.frames = {PoseSegment{alternate_frame_by_direction[index], 1U, 0.0}};
            shiny.loop = true;
            shiny.duration_ticks = 1;
            visual.directions[index].second.shiny_idle = std::move(shiny);
        }
    }
    visual.idle = std::move(poses.value().second);
    visual.gestures = std::move(gestures).value();
    visual.polygon = decode_polygon(compiled.value().batches.front().polygon_attr_raw);
    auto geometry = compile_billboard_geometry(
        compiled.value(), visual.atlas.frame_width, visual.atlas.frame_height,
        visual.atlas.texture_format, visual.atlas.alpha_usage, operation, visual.alpha_class);
    if (!geometry)
        return Result<VisualOut>::failure(geometry.error());
    visual.geometry = std::move(geometry).value();
    auto reflection = actor_reflection(
        inputs, large, sprite_id, record.reflects, visual.atlas.alpha_usage.has_zero,
        visual.atlas.alpha_usage.has_partial, visual.atlas.alpha_usage.has_opaque);
    if (!reflection)
        return Result<VisualOut>::failure(reflection.error());
    visual.reflection = std::move(reflection).value();

    return Result<VisualOut>::success(std::move(visual));
}

LiteralValue polygon_literal(const PolygonFacts& polygon) {
    return literal_record({
        {"polygonAttrRaw", literal_number(polygon.polygon_attr_raw)},
        {"polygonAlpha", literal_number(polygon.polygon_alpha)},
        {"polygonMode", literal_string(polygon.polygon_mode)},
        {"polygonId", literal_number(polygon.polygon_id)},
        {"lightMask", literal_number(polygon.light_mask)},
        {"cullMode", literal_string(polygon.cull_mode)},
        {"translucentDepthWrite", literal_boolean(polygon.translucent_depth_write)},
        {"depthEqual", literal_boolean(polygon.depth_equal)},
        {"farClipEnabled", literal_boolean(polygon.far_clip_enabled)},
        {"oneDotEnabled", literal_boolean(polygon.one_dot_enabled)},
        {"fogEnabled", literal_boolean(polygon.fog_enabled)},
    });
}

LiteralValue bounds_literal(const BoundsOut& bounds) {
    return literal_record({
        {"width", literal_number(bounds.width)},
        {"height", literal_number(bounds.height)},
        {"depth", literal_number(bounds.depth)},
    });
}

LiteralValue vertex_literal(const VertexOut& vertex) {
    return literal_record({
        {"x", literal_number(vertex.x)},
        {"y", literal_number(vertex.y)},
        {"z", literal_number(vertex.z)},
        {"u", literal_number(vertex.u)},
        {"v", literal_number(vertex.v)},
        {"nx", literal_number(vertex.nx)},
        {"ny", literal_number(vertex.ny)},
        {"nz", literal_number(vertex.nz)},
        {"r", literal_number(vertex.r)},
        {"g", literal_number(vertex.g)},
        {"b", literal_number(vertex.b)},
        {"a", literal_number(vertex.a)},
        {"colorSource", literal_number(vertex.color_source)},
    });
}

LiteralValue number_array(const std::vector<double>& values) {
    std::vector<LiteralValue> entries;
    entries.reserve(values.size());
    for (const double value : values)
        entries.push_back(literal_number(value));
    return literal_array(std::move(entries));
}

LiteralValue geometry_literal(const GeometryOut& geometry, bool is_atlas) {
    std::vector<LiteralValue> vertices;
    vertices.reserve(geometry.vertices.size());
    for (const VertexOut& vertex : geometry.vertices)
        vertices.push_back(vertex_literal(vertex));
    std::vector<LiteralValue> indices;
    indices.reserve(geometry.indices.size());
    for (const std::uint32_t index : geometry.indices)
        indices.push_back(literal_number(index));
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"modelName", literal_string(geometry.model_name)},
        {"vertices", literal_array(std::move(vertices))},
        {"indices", literal_array(std::move(indices))},
    };
    if (is_atlas) {
        std::vector<double> transform;
        if (geometry.base_transform)
            transform.assign(geometry.base_transform->begin(), geometry.base_transform->end());
        fields.emplace_back("baseTransform", number_array(transform));
    }
    if (geometry.anchor_tiles) {
        fields.emplace_back("anchorTiles",
                            literal_record({{"x", literal_number(geometry.anchor_tiles->at(0U))},
                                            {"y", literal_number(geometry.anchor_tiles->at(1U))},
                                            {"z", literal_number(geometry.anchor_tiles->at(2U))}}));
    }
    fields.emplace_back("bounds", bounds_literal(geometry.bounds));
    if (geometry.center)
        fields.emplace_back("center",
                            number_array({geometry.center->at(0U), geometry.center->at(1U),
                                          geometry.center->at(2U)}));
    return literal_record(std::move(fields));
}

LiteralValue pose_literal(const Pose& pose) {
    std::vector<LiteralValue> frames;
    frames.reserve(pose.frames.size());
    for (const PoseSegment& segment : pose.frames) {
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"frameIndex", literal_number(segment.frame_index)},
            {"ticks", literal_number(segment.ticks)},
        };
        if (segment.display_offset_y)
            fields.emplace_back("displayOffsetY", literal_number(*segment.display_offset_y));
        frames.push_back(literal_record(std::move(fields)));
    }
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"frames", literal_array(std::move(frames))},
        {"loop", literal_boolean(pose.loop)},
        {"durationTicks", literal_number(pose.duration_ticks)},
    };
    if (pose.source_range) {
        fields.emplace_back(
            "sourceRange",
            literal_record({{"startFrame", literal_number(pose.source_range->start_frame)},
                            {"endFrame", literal_number(pose.source_range->end_frame)},
                            {"endMode", literal_number(pose.source_range->end_mode)}}));
    }
    return literal_record(std::move(fields));
}

LiteralValue visual_literal(const FieldActorVisualsOperation& operation, const VisualOut& visual,
                            std::uint32_t final_id, const std::string& atlas_path) {
    LiteralValue render;
    if (visual.is_static) {
        std::vector<LiteralValue> parts;
        parts.reserve(visual.parts.size());
        for (const PartOut& part : visual.parts) {
            parts.push_back(literal_record({
                {"textured", literal_boolean(part.textured)},
                {"alphaClass", literal_string(part.alpha_class)},
                {"polygon", polygon_literal(part.polygon)},
                {"geometry", geometry_literal(part.geometry, false)},
            }));
        }
        render = literal_record({
            {"kind", literal_string("staticModel")},
            {"image", literal_string(atlas_path)},
            {"frameWidth", literal_number(visual.atlas.frame_width)},
            {"frameHeight", literal_number(visual.atlas.frame_height)},
            {"frameCount", literal_number(1U)},
            {"parts", literal_array(std::move(parts))},
            {"bounds", bounds_literal(visual.render_bounds)},
        });
    } else {
        std::vector<std::pair<std::string, LiteralValue>> render_fields{
            {"kind", literal_string("atlas")},
            {"animationMode", literal_string(visual.animation_mode)},
            {"image", literal_string(atlas_path)},
            {"frameWidth", literal_number(visual.atlas.frame_width)},
            {"frameHeight", literal_number(visual.atlas.frame_height)},
            {"frameCount", literal_number(static_cast<std::uint32_t>(visual.frames.size()))},
            {"billboardMode", literal_string(operation.billboard_mode)},
            {"mirrorEastWest", literal_boolean(operation.mirror_east_west)},
            {"alphaUsage",
             literal_record({{"hasZero", literal_boolean(visual.atlas.alpha_usage.has_zero)},
                             {"hasPartial", literal_boolean(visual.atlas.alpha_usage.has_partial)},
                             {"hasOpaque", literal_boolean(visual.atlas.alpha_usage.has_opaque)}})},
            {"textureFormat", literal_number(visual.atlas.texture_format)},
            {"alphaClass", literal_string(visual.alpha_class)},
            {"polygon", polygon_literal(visual.polygon)},
            {"geometry", geometry_literal(visual.geometry, true)},
        };
        if (visual.reflection) {
            render_fields.emplace_back(
                "reflection", literal_record({
                                  {"alphaClass", literal_string(visual.reflection->alpha_class)},
                                  {"polygon", polygon_literal(visual.reflection->polygon)},
                                  {"geometry", geometry_literal(visual.reflection->geometry, true)},
                              }));
        }
        render = literal_record(std::move(render_fields));
    }
    std::vector<LiteralValue> frame_values;
    frame_values.reserve(visual.frames.size());
    for (const FrameSlot& frame : visual.frames) {
        frame_values.push_back(
            literal_record({{"textureSlot", literal_number(frame.texture_slot)},
                            {"paletteSlot", literal_number(frame.palette_slot)}}));
    }
    std::vector<std::pair<std::string, LiteralValue>> direction_fields;
    for (const auto& [direction, pose_set] : visual.directions) {
        std::vector<std::pair<std::string, LiteralValue>> set_fields{
            {"idle", pose_literal(pose_set.idle)},
            {"walk", pose_literal(pose_set.walk)},
        };
        if (pose_set.run)
            set_fields.emplace_back("run", pose_literal(*pose_set.run));
        if (pose_set.shiny_idle)
            set_fields.emplace_back("shiny_idle", pose_literal(*pose_set.shiny_idle));
        direction_fields.emplace_back(direction, literal_record(std::move(set_fields)));
    }
    std::vector<std::pair<std::string, LiteralValue>> idle_fields{
        {"mode", literal_string(visual.idle.mode)},
        {"cadence", literal_number(visual.idle.cadence)},
    };
    if (!visual.idle.facing_offsets.empty()) {
        std::vector<std::pair<std::string, LiteralValue>> offsets;
        offsets.reserve(visual.idle.facing_offsets.size());
        for (const auto& [direction, offset] : visual.idle.facing_offsets) {
            offsets.emplace_back(direction, literal_record({{"x", literal_number(offset[0U])},
                                                            {"z", literal_number(offset[1U])}}));
        }
        idle_fields.emplace_back("facingOffsets", literal_record(std::move(offsets)));
    }
    if (visual.idle.free_running)
        idle_fields.emplace_back("freeRunning", literal_boolean(true));
    std::vector<std::pair<std::string, LiteralValue>> gesture_fields;
    gesture_fields.reserve(visual.gestures.size());
    for (const GestureOut& gesture : visual.gestures) {
        gesture_fields.emplace_back(
            gesture.name,
            literal_record({
                {"pose", pose_literal(gesture.pose)},
                {"displayOffset", literal_record({{"x", literal_number(gesture.offset[0U])},
                                                  {"y", literal_number(gesture.offset[1U])},
                                                  {"z", literal_number(gesture.offset[2U])}})},
            }));
    }
    const BoundsOut bounds{static_cast<double>(visual.atlas.frame_width),
                           static_cast<double>(visual.atlas.frame_height), 0.0};
    const double pivot_x = visual.is_static ? 0.5 : operation.pivot_x;
    const double pivot_y = visual.is_static ? 1.0 : operation.pivot_y;
    return literal_record({
        {"schema", literal_string(operation.visual_schema)},
        {"spriteId", literal_number(final_id)},
        {"render", std::move(render)},
        {"bounds", bounds_literal(bounds)},
        {"pivot", literal_record({{"x", literal_number(pivot_x)}, {"y", literal_number(pivot_y)}})},
        {"frames", literal_array(std::move(frame_values))},
        {"directions", literal_record(std::move(direction_fields))},
        {"idlePresentation", literal_record(std::move(idle_fields))},
        {"gestures", literal_record(std::move(gesture_fields))},
    });
}

LiteralValue archive_fact_literal(const FieldActorArchiveFact& fact) {
    return literal_record({
        {"symbol", literal_string(fact.symbol)},
        {"alias", literal_string(fact.alias)},
        {"narcId", literal_number(fact.narc_id)},
        {"fileId", literal_number(fact.file_id)},
        {"path", literal_string(fact.path)},
        {"sha1", literal_string(fact.sha1)},
    });
}

LiteralValue dependencies_literal(
    const FieldActorVisualsOperation& operation, const std::string& rom_sha1,
    const std::string& overlay_cpu, std::uint32_t overlay_id, std::uint32_t ram_address,
    const GraphicsTables& graphics, const std::string& overlay_span_sha1,
    const std::string& effect_flags_sha1, const FieldActorArchiveFact& archive,
    const FieldActorArchiveFact& static_archive, bool merged,
    const std::vector<std::uint32_t>& actor_sprite_ids,
    const std::vector<std::uint32_t>& param_indexes, const FieldActorArchiveFact& follower_params) {
    auto fragment = [&]() {
        return std::vector<std::pair<std::string, LiteralValue>>{
            {"cacheFormat", literal_string(operation.cache_format)},
            {"schema", literal_string(operation.visual_schema)},
            {"manifestSchema", literal_number(operation.manifest_schema)},
            {"versionRomSha1", literal_string(rom_sha1)},
            {"overlay", literal_record({{"cpu", literal_string(overlay_cpu)},
                                        {"overlayId", literal_number(overlay_id)},
                                        {"ramAddress", literal_number(ram_address)},
                                        {"tableOffset", literal_number(graphics.table_offset)},
                                        {"spanBytes", literal_number(graphics.span_bytes)},
                                        {"spanSha1", literal_string(overlay_span_sha1)},
                                        {"effectFlagsSha1", literal_string(effect_flags_sha1)}})},
            {"reflectionMembers",
             literal_record(
                 {{"memberId", literal_number(operation.reflection_member_id)},
                  {"largeMemberId", literal_number(operation.large_reflection_member_id)}})},
            {"archive", archive_fact_literal(archive)},
            {"staticArchive", archive_fact_literal(static_archive)},
        };
    };
    if (!merged)
        return literal_record(fragment());
    std::vector<LiteralValue> sprite_ids;
    sprite_ids.reserve(actor_sprite_ids.size() + param_indexes.size());
    for (const std::uint32_t sprite_id : actor_sprite_ids)
        sprite_ids.push_back(literal_number(sprite_id));
    // The retired compiler aliased the index sprite list into the
    // dependencies fragment, so the merged marker covers the follower
    // visual ids appended after the actor ids.
    for (const std::uint32_t param_index : param_indexes)
        sprite_ids.push_back(literal_number(operation.follower_visual_base + param_index));
    std::vector<LiteralValue> params;
    params.reserve(param_indexes.size());
    for (const std::uint32_t param_index : param_indexes)
        params.push_back(literal_number(param_index));
    auto fields = fragment();
    fields.emplace_back("mapCatalogVersion", literal_string(operation.map_catalog_version));
    fields.emplace_back("spriteIds", literal_array(std::move(sprite_ids)));
    fields.emplace_back("follower",
                        literal_record({
                            {"cacheFormat", literal_string(operation.cache_format)},
                            {"schema", literal_string(operation.visual_schema)},
                            {"followerRangeBase", literal_number(operation.follower_visual_base)},
                            {"spriteBase", literal_number(operation.follower_sprite_base)},
                            {"paramIndexes", literal_array(std::move(params))},
                            {"actorInputs", literal_record(fragment())},
                            {"followerParams", archive_fact_literal(follower_params)},
                        }));
    return literal_record(std::move(fields));
}

} // namespace
} // namespace portemon::runtime::producer::actors

namespace portemon::runtime::producer::operation_detail {
namespace {

using actors::AlphaUsageFacts;
using actors::BoundsOut;
using actors::CompileInputs;
using actors::GraphicsTables;
using actors::ReflectionOut;
using actors::VisualOut;

Error invalid_ctx(std::string context) {
    return Error{ErrorCode::invalid_input, std::move(context)};
}

bool input_double(const InputValue* value, double& output) {
    if (value == nullptr || !value->is_number())
        return false;
    const double number = value->as_number();
    if (!std::isfinite(number))
        return false;
    output = number;
    return true;
}

bool read_archive_info(const InputValue* value, FieldActorArchiveInfo& info) {
    return value != nullptr && exact_fields(*value, {"symbol", "alias", "narcId"}) &&
           input_string(field(value->as_table(), "symbol"), info.symbol) && !info.symbol.empty() &&
           input_string(field(value->as_table(), "alias"), info.alias) && !info.alias.empty() &&
           input_u32(field(value->as_table(), "narcId"), info.narc_id);
}

bool read_id_output(const InputValue& outputs, std::string_view role, std::string_view directory,
                    std::string_view suffix, IdOutput& output) {
    const InputValue* binding = field(outputs.as_table(), role);
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix", "minDigits"}))
        return false;
    const InputValue* kind = field(binding->as_table(), "kind");
    std::string bound_directory;
    std::string bound_suffix;
    std::uint32_t min_digits = 0;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
        !input_string(field(binding->as_table(), "directory"), bound_directory) ||
        !input_string(field(binding->as_table(), "suffix"), bound_suffix) ||
        !input_u32(field(binding->as_table(), "minDigits"), min_digits) || min_digits != 4U ||
        bound_directory != directory || bound_suffix != suffix)
        return false;
    output = IdOutput{bound_directory, bound_suffix, static_cast<std::uint8_t>(min_digits), 0U, {}};
    return true;
}

bool strictly_ascending(const std::vector<std::uint32_t>& values) {
    for (std::size_t index = 1; index < values.size(); ++index)
        if (values[index - 1U] >= values[index])
            return false;
    return true;
}

bool is_hex_sha1(const std::string& digest) {
    return digest.size() == 40U &&
           std::all_of(digest.begin(), digest.end(), [](unsigned char character) {
               return (character >= '0' && character <= '9') ||
                      (character >= 'a' && character <= 'f');
           });
}

} // namespace

static bool read_actor_rows(const InputValue::Table& table, std::string_view name,
                            std::vector<const InputValue*>& rows) {
    return input_array(field(table, name), rows);
}

static bool read_actor_shifts(const InputValue::Table& table, std::string_view name,
                              std::vector<FieldActorFacingShift>& output) {
    std::vector<const InputValue*> shift_rows;
    if (!input_array(field(table, name), shift_rows) || shift_rows.size() != 4U)
        return false;
    for (const InputValue* row : shift_rows) {
        FieldActorFacingShift shift;
        if (row == nullptr || !exact_fields(*row, {"direction", "x", "z"}) ||
            !input_string(field(row->as_table(), "direction"), shift.direction) ||
            shift.direction.empty() || !input_i32(field(row->as_table(), "x"), shift.x) ||
            !input_i32(field(row->as_table(), "z"), shift.z))
            return false;
        output.push_back(std::move(shift));
    }
    return true;
}

static bool read_actor_pairs(const InputValue::Table& table, std::string_view name,
                             std::vector<FieldActorApricornPair>& output) {
    std::vector<const InputValue*> pair_rows;
    if (!input_array(field(table, name), pair_rows) || pair_rows.empty())
        return false;
    for (const InputValue* row : pair_rows) {
        FieldActorApricornPair pair;
        if (row == nullptr || !exact_fields(*row, {"key", "spriteId"}) ||
            !input_string(field(row->as_table(), "key"), pair.key) || pair.key.empty() ||
            !input_u32(field(row->as_table(), "spriteId"), pair.sprite_id))
            return false;
        output.push_back(std::move(pair));
    }
    return true;
}
static Result<std::monostate> decode_actor_visuals_layout(const InputValue& parameters,
                                                          FieldActorVisualsOperation& operation) {
    const auto& table = parameters.as_table();
    const auto read_u32 = [&table](std::string_view name, std::uint32_t& output) {
        return input_u32(field(table, name), output);
    };
    const auto read_string = [&table](std::string_view name, std::string& output,
                                      bool allow_empty = false) {
        return input_string(field(table, name), output) && (allow_empty || !output.empty());
    };
    const auto read_double = [&table](std::string_view name, double& output) {
        return input_double(field(table, name), output);
    };
    bool layout_ok =
        read_string("cacheFormat", operation.cache_format) &&
        read_string("mapCatalogVersion", operation.map_catalog_version) &&
        read_string("visualSchema", operation.visual_schema) &&
        read_string("indexSchema", operation.index_schema) &&
        read_string("provenanceSchema", operation.provenance_schema) &&
        read_string("provenanceRepo", operation.provenance_repo) &&
        read_string("romVersionId", operation.rom_version_id) &&
        (operation.rom_version_id == "heartgold" || operation.rom_version_id == "soulsilver") &&
        read_u32("manifestSchema", operation.manifest_schema) &&
        read_u32("graphicsAddress", operation.graphics_address) &&
        read_u32("expectedRecordCount", operation.expected_record_count) &&
        read_u32("expectedTerminatorOffset", operation.expected_terminator_offset) &&
        read_u32("descriptorsAddress", operation.descriptors_address) &&
        read_u32("descriptorCount", operation.descriptor_count) &&
        operation.descriptor_count > 0U && operation.descriptor_count <= 256U &&
        read_u32("modelKeysAddress", operation.model_keys_address) &&
        read_u32("timelineKeysAddress", operation.timeline_keys_address) &&
        read_u32("effectFlagsAddress", operation.effect_flags_address) &&
        read_u32("effectFlagsCount", operation.effect_flags_count) &&
        operation.effect_flags_count > 0U &&
        read_u32("staticDescriptor", operation.static_descriptor) &&
        read_u32("staticTableAddress", operation.static_table_address) &&
        read_u32("staticTableCount", operation.static_table_count) &&
        read_u32("reflectionMemberId", operation.reflection_member_id) &&
        read_u32("largeReflectionMemberId", operation.large_reflection_member_id) &&
        read_u32("noVisualSpriteId", operation.no_visual_sprite_id) &&
        read_u32("variableFirst", operation.variable_first) &&
        read_u32("variableLast", operation.variable_last) &&
        operation.variable_first <= operation.variable_last &&
        read_string("billboardMode", operation.billboard_mode) &&
        input_boolean(field(table, "mirrorEastWest"), operation.mirror_east_west) &&
        read_u32("sourceUnitsPerTile", operation.source_units_per_tile) &&
        operation.source_units_per_tile > 0U && read_double("pivotX", operation.pivot_x) &&
        read_double("pivotY", operation.pivot_y) &&
        read_double("modelOffsetX", operation.model_offset_x) &&
        read_double("modelOffsetY", operation.model_offset_y) &&
        read_double("modelOffsetZ", operation.model_offset_z) &&
        read_double("followerDisplayOffset", operation.follower_display_offset) &&
        read_u32("largeModelKey", operation.large_model_key) &&
        read_u32("followerSpriteBase", operation.follower_sprite_base) &&
        read_u32("followerVisualBase", operation.follower_visual_base) &&
        read_u32("apricornDepletedTreeSpriteId", operation.apricorn_depleted_tree_sprite_id) &&
        read_u32("variableBase", operation.variable_base) &&
        read_archive_info(field(table, "modelsInfo"), operation.models_info) &&
        read_archive_info(field(table, "staticsInfo"), operation.statics_info) &&
        read_archive_info(field(table, "followerParamsInfo"), operation.follower_params_info);
    if (!layout_ok)
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals layout is invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_actor_visuals_selections(const InputValue::Table& table,
                                FieldActorVisualsOperation& operation) {
    if (!input_string_array(field(table, "directionOrder"), operation.direction_order) ||
        operation.direction_order.size() != 4U)
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals direction order is invalid"));
    {
        std::set<std::string> seen;
        for (const std::string& direction : operation.direction_order) {
            if ((direction != "north" && direction != "south" && direction != "west" &&
                 direction != "east") ||
                !seen.insert(direction).second)
                return Result<std::monostate>::failure(
                    invalid_ctx("field-actor-visuals direction order is invalid"));
        }
    }
    if (!input_u32_array(field(table, "avatarSpriteIds"), operation.avatar_sprite_ids) ||
        !input_u32_array(field(table, "ripeApricornSpriteIds"),
                         operation.ripe_apricorn_sprite_ids) ||
        !input_u32_array(field(table, "apricornSelectionSpriteIds"),
                         operation.apricorn_selection_sprite_ids) ||
        !input_u32_array(field(table, "mapEventMemberIds"), operation.map_event_member_ids) ||
        !input_u32_array(field(table, "paramIndexes"), operation.param_indexes) ||
        operation.param_indexes.empty() || !strictly_ascending(operation.param_indexes) ||
        !input_string_array(field(table, "legendBirdKeys"), operation.legend_bird_keys) ||
        operation.legend_bird_keys.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals selections are invalid"));
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_actor_idle_modes(const InputValue::Table& table,
                                                      FieldActorVisualsOperation& operation) {
    std::vector<const InputValue*> rows;
    if (!read_actor_rows(table, "idleModes", rows) || rows.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals idle modes are invalid"));
    for (const InputValue* row : rows) {
        FieldActorIdleMode mode;
        if (row == nullptr || !exact_fields(*row, {"family", "mode"}) ||
            !input_u32(field(row->as_table(), "family"), mode.family) ||
            !input_string(field(row->as_table(), "mode"), mode.mode) ||
            (mode.mode != "static" && mode.mode != "animated"))
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor-visuals idle mode is invalid"));
        operation.idle_modes.push_back(std::move(mode));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_actor_gesture_bindings(const InputValue::Table& table,
                                                            FieldActorVisualsOperation& operation) {
    std::vector<const InputValue*> rows;
    if (!read_actor_rows(table, "gestureBindings", rows) || rows.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals gestures are invalid"));
    for (const InputValue* row : rows) {
        FieldActorGestureGroup group;
        if (row == nullptr || !exact_fields(*row, {"key", "gestures"}) ||
            !input_string(field(row->as_table(), "key"), group.key) || group.key.empty())
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor-visuals gesture group is invalid"));
        std::vector<const InputValue*> gesture_rows;
        if (!input_array(field(row->as_table(), "gestures"), gesture_rows) || gesture_rows.empty())
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor-visuals gesture group is invalid"));
        for (const InputValue* gesture_row : gesture_rows) {
            FieldActorGestureBinding binding;
            const InputValue* offset =
                gesture_row == nullptr ? nullptr : field(gesture_row->as_table(), "displayOffset");
            if (gesture_row == nullptr ||
                !exact_fields(*gesture_row, {"rangeIndex", "name", "displayOffset"}) ||
                !input_u32(field(gesture_row->as_table(), "rangeIndex"), binding.range_index) ||
                binding.range_index == 0U ||
                !input_string(field(gesture_row->as_table(), "name"), binding.name) ||
                binding.name.empty() || offset == nullptr ||
                !exact_fields(*offset, {"x", "y", "z"}) ||
                !input_double(field(offset->as_table(), "x"), binding.offset_x) ||
                !input_double(field(offset->as_table(), "y"), binding.offset_y) ||
                !input_double(field(offset->as_table(), "z"), binding.offset_z))
                return Result<std::monostate>::failure(
                    invalid_ctx("field-actor-visuals gesture binding is invalid"));
            group.gestures.push_back(std::move(binding));
        }
        operation.gesture_groups.push_back(std::move(group));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_actor_avatars(const InputValue::Table& table,
                                                   FieldActorVisualsOperation& operation) {
    std::vector<const InputValue*> rows;
    if (!read_actor_rows(table, "avatars", rows) || rows.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals avatars are invalid"));
    for (const InputValue* row : rows) {
        FieldActorAvatar avatar;
        if (row == nullptr || !exact_fields(*row, {"id", "gender", "states"}) ||
            !input_string(field(row->as_table(), "id"), avatar.id) || avatar.id.empty() ||
            !input_u32(field(row->as_table(), "gender"), avatar.gender) || avatar.gender > 1U)
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor-visuals avatar is invalid"));
        std::vector<const InputValue*> state_rows;
        if (!input_array(field(row->as_table(), "states"), state_rows) || state_rows.empty())
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor-visuals avatar states are invalid"));
        for (const InputValue* state_row : state_rows) {
            FieldActorAvatarState state;
            if (state_row == nullptr || !exact_fields(*state_row, {"state", "spriteId"}) ||
                !input_string(field(state_row->as_table(), "state"), state.state) ||
                state.state.empty() ||
                !input_u32(field(state_row->as_table(), "spriteId"), state.sprite_id))
                return Result<std::monostate>::failure(
                    invalid_ctx("field-actor-visuals avatar state is invalid"));
            avatar.states.push_back(std::move(state));
        }
        operation.avatars.push_back(std::move(avatar));
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_field_actor_visuals(const InputValue& sources,
                                             const InputValue& parameters,
                                             const InputValue& outputs) {
    if (!exact_fields(sources, {"overlay", "models", "statics", "followerParams", "zoneEvents"}) ||
        !exact_fields(parameters,
                      {
                          "cacheFormat",
                          "mapCatalogVersion",
                          "visualSchema",
                          "indexSchema",
                          "provenanceSchema",
                          "provenanceRepo",
                          "romVersionId",
                          "manifestSchema",
                          "graphicsAddress",
                          "expectedRecordCount",
                          "expectedTerminatorOffset",
                          "descriptorsAddress",
                          "descriptorCount",
                          "modelKeysAddress",
                          "timelineKeysAddress",
                          "effectFlagsAddress",
                          "effectFlagsCount",
                          "staticDescriptor",
                          "staticTableAddress",
                          "staticTableCount",
                          "reflectionMemberId",
                          "largeReflectionMemberId",
                          "noVisualSpriteId",
                          "variableFirst",
                          "variableLast",
                          "variableBase",
                          "directionOrder",
                          "pivotX",
                          "pivotY",
                          "modelOffsetX",
                          "modelOffsetY",
                          "modelOffsetZ",
                          "billboardMode",
                          "mirrorEastWest",
                          "sourceUnitsPerTile",
                          "followerDisplayOffset",
                          "avatarSpriteIds",
                          "ripeApricornSpriteIds",
                          "apricornSelectionSpriteIds",
                          "mapEventMemberIds",
                          "paramIndexes",
                          "followerSpriteBase",
                          "followerVisualBase",
                          "largeModelKey",
                          "idleModes",
                          "legendBirdKeys",
                          "gestureBindings",
                          "facingShiftsLarge",
                          "facingShiftsStandard",
                          "avatars",
                          "apricornDepletedTreeSpriteId",
                          "apricornTreePairs",
                          "apricornFruitPairs",
                          "modelsInfo",
                          "staticsInfo",
                          "followerParamsInfo",
                      }) ||
        !exact_fields(outputs, {"visuals", "atlases"}))
        return Result<Operation>::failure(invalid_ctx("field-actor-visuals profile is invalid"));
    FieldActorVisualsOperation operation{};
    const InputValue* overlay = field(sources.as_table(), "overlay");
    if (overlay == nullptr || !exact_fields(*overlay, {"kind", "cpu", "overlayId"}))
        return Result<Operation>::failure(
            invalid_ctx("field-actor-visuals overlay source is invalid"));
    const InputValue* overlay_kind = field(overlay->as_table(), "kind");
    if (overlay_kind == nullptr || !overlay_kind->is_string() ||
        overlay_kind->as_string() != "overlay" ||
        !input_string(field(overlay->as_table(), "cpu"), operation.overlay_cpu) ||
        (operation.overlay_cpu != "arm9" && operation.overlay_cpu != "arm7") ||
        !input_u32(field(overlay->as_table(), "overlayId"), operation.overlay_id))
        return Result<Operation>::failure(
            invalid_ctx("field-actor-visuals overlay source is invalid"));
    if (!input_source_path(field(sources.as_table(), "models"), operation.models_path) ||
        !input_source_path(field(sources.as_table(), "statics"), operation.statics_path) ||
        !input_source_path(field(sources.as_table(), "followerParams"),
                           operation.follower_params_path) ||
        !input_source_path(field(sources.as_table(), "zoneEvents"), operation.zone_events_path))
        return Result<Operation>::failure(
            invalid_ctx("field-actor-visuals archive sources are invalid"));
    if (!read_id_output(outputs, "visuals", "data/generated/field/actors/visuals/", ".lua",
                        operation.visuals_output) ||
        !read_id_output(outputs, "atlases", "assets/generated/field/actors/", ".g4im",
                        operation.atlases_output))
        return Result<Operation>::failure(invalid_ctx("field-actor-visuals outputs are invalid"));

    if (auto step = decode_actor_visuals_layout(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    const auto& table = parameters.as_table();

    if (auto step = decode_actor_visuals_selections(table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_actor_idle_modes(table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_actor_gesture_bindings(table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_actor_shifts(table, "facingShiftsLarge", operation.facing_shifts_large) ||
        !read_actor_shifts(table, "facingShiftsStandard", operation.facing_shifts_standard))
        return Result<Operation>::failure(
            invalid_ctx("field-actor-visuals facing shifts are invalid"));
    if (auto step = decode_actor_avatars(table, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_actor_pairs(table, "apricornTreePairs", operation.apricorn_tree_pairs) ||
        !read_actor_pairs(table, "apricornFruitPairs", operation.apricorn_fruit_pairs))
        return Result<Operation>::failure(
            invalid_ctx("field-actor-visuals apricorn identities are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_field_actor_visuals_result(const FieldActorVisualsOperation&,
                                                           const OperationResult& result) {
    const auto* visuals = std::get_if<FieldActorVisualsResult>(&result);
    bool valid = visuals != nullptr;
    if (valid) {
        const auto* index_table = std::get_if<LiteralValue::TableOwner>(&visuals->index.value);
        const auto* provenance_table =
            std::get_if<LiteralValue::TableOwner>(&visuals->provenance.value);
        valid = index_table != nullptr && *index_table != nullptr &&
                !(*index_table)->entries.empty() && provenance_table != nullptr &&
                *provenance_table != nullptr && !(*provenance_table)->entries.empty() &&
                is_hex_sha1(visuals->overlay_span_sha1) &&
                is_hex_sha1(visuals->effect_flags_sha1) && is_hex_sha1(visuals->archive.sha1) &&
                is_hex_sha1(visuals->static_archive.sha1) &&
                is_hex_sha1(visuals->follower_params.sha1) &&
                strictly_ascending(visuals->actor_sprite_ids) &&
                strictly_ascending(visuals->follower_visual_ids) &&
                strictly_ascending(visuals->param_indexes) &&
                visuals->param_indexes.size() == visuals->follower_visual_ids.size() &&
                visuals->follower_facts.size() == visuals->follower_visual_ids.size() &&
                visuals->visual_paths.size() ==
                    visuals->actor_sprite_ids.size() + visuals->follower_visual_ids.size() &&
                visuals->atlas_paths.size() == visuals->visual_paths.size();
    }
    if (valid) {
        std::set<std::uint32_t> actor_set(visuals->actor_sprite_ids.begin(),
                                          visuals->actor_sprite_ids.end());
        for (const std::uint32_t visual_id : visuals->follower_visual_ids)
            valid = valid && !actor_set.contains(visual_id);
        for (std::size_t index = 0; index < visuals->follower_facts.size() && valid; ++index)
            valid = visuals->follower_facts[index].visual_id == visuals->follower_visual_ids[index];
        for (const std::string& path : visuals->visual_paths)
            valid = valid && valid_generated_file_path(path);
        for (const std::string& path : visuals->atlas_paths)
            valid = valid && valid_generated_file_path(path);
    }
    if (!valid)
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_field_actor_visuals_result_paths(const OperationResult& result,
                                          const std::vector<std::string>& output_paths) {
    const auto* visuals = std::get_if<FieldActorVisualsResult>(&result);
    if (visuals == nullptr)
        return Result<std::monostate>::failure(
            invalid_ctx("field-actor-visuals output paths are invalid"));
    std::set<std::string> expected(visuals->visual_paths.begin(), visuals->visual_paths.end());
    expected.insert(visuals->atlas_paths.begin(), visuals->atlas_paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == expected && output_paths.size() == expected.size() &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid_ctx("field-actor-visuals output paths are invalid"));
}

namespace {

Result<FieldActorArchiveFact> archive_fact(const FieldActorArchiveInfo& info,
                                           const std::string& path,
                                           const rom::SourceOwner& source_owner,
                                           std::span<const std::byte> bytes) {
    auto file_id = rom::file_id_for_path(source_owner, path);
    if (!file_id)
        return Result<FieldActorArchiveFact>::failure(file_id.error());
    FieldActorArchiveFact fact;
    fact.symbol = info.symbol;
    fact.alias = info.alias;
    fact.narc_id = info.narc_id;
    fact.file_id = file_id.value();
    fact.path = path;
    fact.sha1 = codec::sha1_hex(bytes);
    return Result<FieldActorArchiveFact>::success(std::move(fact));
}

std::string id_path(const IdOutput& output, std::uint32_t id) {
    return output.directory + zero_padded(id + output.id_base, output.min_digits) + output.suffix;
}

LiteralValue provenance_literal(const FieldActorVisualsOperation& operation,
                                const GraphicsTables& graphics, const LiteralValue& dependencies) {
    std::vector<std::pair<std::uint32_t, LiteralValue>> record_entries;
    record_entries.reserve(graphics.records.size());
    for (const auto& [sprite_id, position] : graphics.by_sprite_id) {
        const actors::GraphicsRecord& record = graphics.records[position];
        record_entries.emplace_back(
            sprite_id, literal_record({
                           {"spriteId", literal_number(record.sprite_id)},
                           {"mapModelId", literal_number(record.map_model_id)},
                           {"packed", literal_number(record.packed)},
                           {"effectFlagsIndex", literal_number(record.effect_flags_index)},
                           {"actorFamily", literal_number(record.actor_family)},
                           {"visualDescriptor", literal_number(record.visual_descriptor)},
                           {"offset", literal_number(record.offset)},
                           {"reflects", literal_boolean(record.reflects)},
                       }));
    }
    std::vector<std::pair<std::uint32_t, LiteralValue>> descriptor_entries;
    for (const actors::Descriptor& descriptor : graphics.descriptors) {
        std::vector<LiteralValue> ranges;
        ranges.reserve(descriptor.ranges.size());
        for (const actors::RangeRecord& range : descriptor.ranges) {
            ranges.push_back(literal_record({{"startFrame", literal_number(range.start_frame)},
                                             {"endFrame", literal_number(range.end_frame)},
                                             {"endMode", literal_number(range.end_mode)},
                                             {"loop", literal_boolean(range.loop)}}));
        }
        descriptor_entries.emplace_back(
            descriptor.index,
            literal_record({
                {"index", literal_number(descriptor.index)},
                {"reserved", literal_array({literal_number(descriptor.reserved[0U]),
                                            literal_number(descriptor.reserved[1U])})},
                {"modelKey", literal_number(descriptor.model_key)},
                {"timelineKey", literal_number(descriptor.timeline_key)},
                {"rangesAddress", literal_number(descriptor.ranges_address)},
                {"ranges", literal_array(std::move(ranges))},
                {"modelMemberId", literal_number(descriptor.model_member_id)},
                {"timelineMemberId", literal_number(descriptor.timeline_member_id)},
            }));
    }
    const auto numeric_values = [](const std::map<std::uint32_t, std::uint32_t>& values) {
        std::vector<std::pair<std::uint32_t, LiteralValue>> entries;
        entries.reserve(values.size());
        for (const auto& [key, value] : values)
            entries.emplace_back(key, literal_number(value));
        return literal_numeric_map(std::move(entries));
    };
    std::vector<std::pair<std::string, LiteralValue>> static_fields;
    if (graphics.static_models) {
        std::vector<std::pair<std::uint32_t, LiteralValue>> by_sprite;
        for (const auto& [sprite_id, member_id] : graphics.static_models->by_sprite_id)
            by_sprite.emplace_back(sprite_id, literal_number(member_id));
        std::vector<LiteralValue> order;
        for (const std::uint32_t sprite_id : graphics.static_models->order)
            order.push_back(literal_number(sprite_id));
        static_fields = {
            {"descriptor", literal_number(graphics.static_models->descriptor)},
            {"bySpriteId", literal_numeric_map(std::move(by_sprite))},
            {"order", literal_array(std::move(order))},
        };
    }
    return literal_record({
        {"schema", literal_string(operation.provenance_schema)},
        {"source", literal_record({{"repo", literal_string(operation.provenance_repo)}})},
        {"dependencies", dependencies},
        {"records", literal_numeric_map(std::move(record_entries))},
        {"descriptors", literal_numeric_map(std::move(descriptor_entries))},
        {"modelKeys", numeric_values(graphics.model_members_by_key)},
        {"timelineKeys", numeric_values(graphics.timeline_members_by_key)},
        {"staticModels", literal_record(std::move(static_fields))},
    });
}

LiteralValue index_literal(const FieldActorVisualsOperation& operation,
                           const std::vector<std::uint32_t>& merged_ids,
                           const std::vector<std::uint32_t>& deferred, std::uint32_t record_count) {
    const auto id_array = [](const std::vector<std::uint32_t>& ids) {
        std::vector<LiteralValue> values;
        values.reserve(ids.size());
        for (const std::uint32_t id : ids)
            values.push_back(literal_number(id));
        return literal_array(std::move(values));
    };
    std::vector<LiteralValue> avatars;
    for (const FieldActorAvatar& avatar : operation.avatars) {
        std::vector<std::pair<std::string, LiteralValue>> states;
        states.reserve(avatar.states.size());
        for (const FieldActorAvatarState& state : avatar.states)
            states.emplace_back(state.state, literal_number(state.sprite_id));
        avatars.push_back(literal_record({
            {"id", literal_string(avatar.id)},
            {"gender", literal_number(avatar.gender)},
            {"states", literal_record(std::move(states))},
        }));
    }
    const auto pair_record = [](const std::vector<FieldActorApricornPair>& pairs) {
        std::vector<std::pair<std::string, LiteralValue>> fields;
        fields.reserve(pairs.size());
        for (const FieldActorApricornPair& pair : pairs)
            fields.emplace_back(pair.key, literal_number(pair.sprite_id));
        return literal_record(std::move(fields));
    };
    return literal_record({
        {"schema", literal_string(operation.index_schema)},
        {"romVersion", literal_string(operation.rom_version_id)},
        {"spriteIds", id_array(merged_ids)},
        {"variableSprites", id_array(deferred)},
        {"recordCount", literal_number(record_count)},
        {"runtime",
         literal_record({
             {"avatars", literal_array(std::move(avatars))},
             {"variableSprites",
              literal_record({{"first", literal_number(operation.variable_first)},
                              {"last", literal_number(operation.variable_last)},
                              {"variableBase", literal_number(operation.variable_base)}})},
             {"apricorn", literal_record({
                              {"depletedTreeSpriteId",
                               literal_number(operation.apricorn_depleted_tree_sprite_id)},
                              {"treeSpriteIdByKey", pair_record(operation.apricorn_tree_pairs)},
                              {"fruitSpriteIdByKey", pair_record(operation.apricorn_fruit_pairs)},
                          })},
         })},
    });
}

} // namespace

Result<ReflectionOut> static decode_actor_reflection_member(
    std::span<const std::span<const std::byte>> statics_members, std::uint32_t member_id,
    std::uint32_t source_units_per_tile) {
    if (member_id >= statics_members.size())
        return Result<ReflectionOut>::failure(
            invalid_ctx("field-actor reflection member is absent"));
    return actors::decode_reflection_geometry(statics_members[member_id], source_units_per_tile);
}
Result<std::monostate> static collect_actor_wanted_sprites(
    const FieldActorVisualsOperation& operation, const actors::GraphicsTables& graphics,
    std::span<const std::span<const std::byte>> zone_members, std::set<std::uint32_t>& wanted,
    std::set<std::uint32_t>& deferred) {
    for (const actors::GraphicsRecord& record : graphics.records) {
        if (record.sprite_id == operation.no_visual_sprite_id)
            continue;
        if (record.sprite_id >= operation.variable_first &&
            record.sprite_id <= operation.variable_last)
            continue;
        if (record.visual_descriptor == operation.static_descriptor) {
            if (!graphics.static_models ||
                !graphics.static_models->by_sprite_id.contains(record.sprite_id))
                return Result<std::monostate>::failure(
                    invalid_ctx("field-actor sprite has no static model mapping"));
        } else if (record.visual_descriptor >= graphics.descriptors.size()) {
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor sprite selects an undefined descriptor"));
        }
        wanted.insert(record.sprite_id);
    }
    for (const std::uint32_t sprite_id : operation.avatar_sprite_ids)
        wanted.insert(sprite_id);
    for (const std::uint32_t sprite_id : operation.apricorn_selection_sprite_ids)
        wanted.insert(sprite_id);
    for (const std::uint32_t member_id : operation.map_event_member_ids) {
        if (member_id >= zone_members.size())
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor zone-events member is absent"));
        auto object_ids = actors::zone_object_sprite_ids(zone_members[member_id]);
        if (!object_ids)
            return Result<std::monostate>::failure(object_ids.error());
        for (const std::uint32_t sprite_id : object_ids.value()) {
            if (sprite_id >= operation.variable_first && sprite_id <= operation.variable_last)
                deferred.insert(sprite_id);
            else
                wanted.insert(sprite_id);
        }
    }
    return Result<std::monostate>::success();
}

Result<std::map<std::uint32_t, VisualOut>> static compile_actor_visuals(
    const FieldActorVisualsOperation& operation, const CompileInputs& inputs,
    std::span<const std::span<const std::byte>> follower_members, FieldActorVisualsResult& result) {
    std::map<std::uint32_t, VisualOut> visuals;
    for (const std::uint32_t sprite_id : result.actor_sprite_ids) {
        auto visual = actors::compile_sprite(operation, inputs, sprite_id, false);
        if (!visual)
            return Result<std::map<std::uint32_t, VisualOut>>::failure(visual.error());
        visuals.emplace(sprite_id, std::move(visual).value());
    }
    for (const std::uint32_t param_index : operation.param_indexes) {
        if (param_index >= follower_members.size())
            return Result<std::map<std::uint32_t, VisualOut>>::failure(
                invalid_ctx("follower_params member is absent"));
        auto param = actors::decode_follower_param(follower_members[param_index]);
        if (!param)
            return Result<std::map<std::uint32_t, VisualOut>>::failure(param.error());
        const std::uint32_t sprite_id = operation.follower_sprite_base + param_index;
        const std::uint32_t visual_id = operation.follower_visual_base + param_index;
        auto visual =
            actors::compile_sprite(operation, inputs, sprite_id, param.value().large, true);
        if (!visual)
            return Result<std::map<std::uint32_t, VisualOut>>::failure(visual.error());
        VisualOut compiled = std::move(visual).value();
        if (param.value().alternate_idle_bob) {
            auto bob = actors::apply_alternate_idle_bob(
                compiled.directions, operation.direction_order, compiled.idle.mode == "animated");
            if (!bob)
                return Result<std::map<std::uint32_t, VisualOut>>::failure(bob.error());
        }
        FieldActorFollowerFact fact;
        fact.visual_id = visual_id;
        fact.sprite_id = sprite_id;
        fact.kind = compiled.is_static ? "staticModel" : "atlas";
        std::set<std::uint32_t> distinct_frames;
        bool all_directions = true;
        bool all_directions_shiny_idle = true;
        for (const std::string& direction : operation.direction_order) {
            const auto found =
                std::find_if(compiled.directions.begin(), compiled.directions.end(),
                             [&direction](const auto& entry) { return entry.first == direction; });
            if (found == compiled.directions.end()) {
                all_directions = false;
                continue;
            }
            if (!found->second.shiny_idle)
                all_directions_shiny_idle = false;
            for (const actors::PoseSegment& segment : found->second.idle.frames)
                distinct_frames.insert(segment.frame_index);
            for (const actors::PoseSegment& segment : found->second.walk.frames)
                distinct_frames.insert(segment.frame_index);
        }
        fact.all_directions_idle_walk = all_directions;
        fact.all_directions_shiny_idle = all_directions && all_directions_shiny_idle;
        fact.distinct_idle_walk_frames = static_cast<std::uint32_t>(distinct_frames.size());
        result.follower_facts.push_back(std::move(fact));
        result.follower_visual_ids.push_back(visual_id);
        visuals.emplace(visual_id, std::move(compiled));
    }
    return Result<std::map<std::uint32_t, VisualOut>>::success(std::move(visuals));
}

static Result<PreparedArtifact> finish_actor_visuals_artifact(
    const FieldActorVisualsOperation& operation, OperationExecutionContext context,
    FieldActorVisualsResult result, const std::map<std::uint32_t, VisualOut>& visuals,
    const std::set<std::uint32_t>& deferred, const std::string& rom_sha1,
    const actors::GraphicsTables& graphics, std::uint32_t ram_address,
    const std::string& overlay_span_sha1, const std::string& effect_flags_sha1) {
    std::vector<std::uint32_t> merged_ids = result.actor_sprite_ids;
    merged_ids.insert(merged_ids.end(), result.follower_visual_ids.begin(),
                      result.follower_visual_ids.end());
    const std::vector<std::uint32_t> deferred_ids(deferred.begin(), deferred.end());
    result.index = index_literal(operation, merged_ids, deferred_ids,
                                 static_cast<std::uint32_t>(graphics.records.size()));
    const LiteralValue dependencies = actors::dependencies_literal(
        operation, rom_sha1, operation.overlay_cpu, operation.overlay_id, ram_address, graphics,
        overlay_span_sha1, effect_flags_sha1, result.archive, result.static_archive, true,
        result.actor_sprite_ids, result.param_indexes, result.follower_params);
    result.provenance = provenance_literal(operation, graphics, dependencies);

    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const auto add_output = [&](const std::string& path,
                                std::string_view bytes) -> Result<std::monostate> {
        if (!valid_generated_file_path(path) ||
            std::find(output_paths.begin(), output_paths.end(), path) != output_paths.end())
            return Result<std::monostate>::failure(
                invalid_ctx("field-actor output path is invalid or duplicated"));
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<std::monostate>::failure(packed.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
        return Result<std::monostate>::success();
    };
    for (const std::uint32_t final_id : merged_ids) {
        const VisualOut& visual = visuals.at(final_id);
        const std::string visual_path = id_path(operation.visuals_output, final_id);
        const std::string atlas_path = id_path(operation.atlases_output, final_id);
        result.visual_paths.push_back(visual_path);
        result.atlas_paths.push_back(atlas_path);
        auto visual_bytes =
            codec::encode_lua_data(actors::visual_literal(operation, visual, final_id, atlas_path));
        if (!visual_bytes)
            return Result<PreparedArtifact>::failure(visual_bytes.error());
        if (auto added = add_output(visual_path, visual_bytes.value()); !added)
            return Result<PreparedArtifact>::failure(added.error());
        auto atlas_bytes = raster::encode_g4im(
            raster::Image{visual.atlas.width, visual.atlas.height, visual.atlas.pixels});
        if (!atlas_bytes)
            return Result<PreparedArtifact>::failure(atlas_bytes.error());
        if (auto added = add_output(atlas_path, atlas_bytes.value()); !added)
            return Result<PreparedArtifact>::failure(added.error());
    }

    OperationResult operation_result{std::move(result)};
    auto valid_paths = validate_operation_result_paths(operation_result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

FieldActorVisualsOperation static make_shared_actor_visuals_operation(
    const FieldActorLoaderVisualsOperation& operation) {
    FieldActorVisualsOperation shared{};
    shared.overlay_cpu = operation.overlay_cpu;
    shared.overlay_id = operation.overlay_id;
    shared.models_path = operation.models_path;
    shared.statics_path = operation.statics_path;
    shared.models_info = operation.models_info;
    shared.statics_info = operation.statics_info;
    shared.graphics_address = operation.graphics_address;
    shared.expected_record_count = operation.expected_record_count;
    shared.expected_terminator_offset = operation.expected_terminator_offset;
    shared.descriptors_address = operation.descriptors_address;
    shared.descriptor_count = operation.descriptor_count;
    shared.model_keys_address = operation.model_keys_address;
    shared.timeline_keys_address = operation.timeline_keys_address;
    shared.effect_flags_address = operation.effect_flags_address;
    shared.effect_flags_count = operation.effect_flags_count;
    shared.static_descriptor = operation.static_descriptor;
    shared.static_table_address = operation.static_table_address;
    shared.static_table_count = operation.static_table_count;
    shared.reflection_member_id = operation.reflection_member_id;
    shared.large_reflection_member_id = operation.reflection_member_id;
    shared.direction_order = operation.direction_order;
    shared.pivot_x = operation.pivot_x;
    shared.pivot_y = operation.pivot_y;
    shared.model_offset_x = operation.model_offset_x;
    shared.model_offset_y = operation.model_offset_y;
    shared.model_offset_z = operation.model_offset_z;
    shared.follower_display_offset = operation.follower_display_offset;
    shared.billboard_mode = operation.billboard_mode;
    shared.mirror_east_west = operation.mirror_east_west;
    shared.source_units_per_tile = operation.source_units_per_tile;
    shared.large_model_key = operation.large_model_key;
    shared.idle_modes = operation.idle_modes;
    shared.legend_bird_keys = operation.legend_bird_keys;
    shared.gesture_groups = operation.gesture_groups;
    shared.facing_shifts_large = operation.facing_shifts_large;
    shared.facing_shifts_standard = operation.facing_shifts_standard;
    return shared;
}

Result<PreparedArtifact> static finish_actor_loader_artifact(
    const FieldActorLoaderVisualsOperation& operation, const FieldActorVisualsOperation& shared,
    const CompileInputs& inputs, OperationExecutionContext context,
    FieldActorLoaderVisualsResult result) {
    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    const auto add_output = [&](const std::string& path,
                                std::string_view bytes) -> Result<std::monostate> {
        if (!valid_generated_file_path(path) ||
            std::find(output_paths.begin(), output_paths.end(), path) != output_paths.end())
            return Result<std::monostate>::failure(
                invalid_ctx("startup-loader-visuals output path is invalid or duplicated"));
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<std::monostate>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<std::monostate>::failure(packed.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
        return Result<std::monostate>::success();
    };

    for (const FieldActorLoaderSubject& subject : operation.subjects) {
        auto visual = actors::compile_sprite(shared, inputs, subject.sprite_id, false);
        if (!visual)
            return Result<PreparedArtifact>::failure(visual.error());
        const VisualOut& compiled = visual.value();
        const std::string path =
            operation.atlases_output.directory + subject.key + operation.atlases_output.suffix;
        auto atlas_bytes = raster::encode_g4im(
            raster::Image{compiled.atlas.width, compiled.atlas.height, compiled.atlas.pixels});
        if (!atlas_bytes)
            return Result<PreparedArtifact>::failure(atlas_bytes.error());
        FieldActorLoaderSubjectFact fact;
        fact.key = subject.key;
        fact.path = path;
        fact.sprite_id = subject.sprite_id;
        fact.kind = compiled.is_static ? "staticModel" : "atlas";
        fact.frame_width = compiled.atlas.frame_width;
        fact.frame_height = compiled.atlas.frame_height;
        fact.frame_count =
            compiled.is_static ? 1U : static_cast<std::uint32_t>(compiled.frames.size());
        for (const std::pair<std::string, actors::PoseSet>& direction : compiled.directions) {
            if (direction.first == "east")
                fact.east_walk = actors::pose_literal(direction.second.walk);
        }
        const std::string& encoded = atlas_bytes.value();
        fact.atlas_sha1 = codec::sha1_hex(std::span<const std::byte>(
            static_cast<const std::byte*>(static_cast<const void*>(encoded.data())),
            encoded.size()));
        result.subjects.push_back(std::move(fact));
        result.atlas_paths.push_back(path);
        if (auto added = add_output(path, encoded); !added)
            return Result<PreparedArtifact>::failure(added.error());
    }

    OperationResult operation_result{std::move(result)};
    auto valid_paths = validate_operation_result_paths(operation_result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

Result<PreparedArtifact> execute_field_actor_visuals(const FieldActorVisualsOperation& operation,
                                                     OperationExecutionContext context) {
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("field-actor-visuals compilation requires a verified ROM"));
    auto overlay_info =
        rom::overlay_info(context.source_owner, operation.overlay_cpu, operation.overlay_id);
    if (!overlay_info)
        return Result<PreparedArtifact>::failure(overlay_info.error());
    auto overlay_buffer = rom::read_overlay(context.source_owner, operation.overlay_cpu,
                                            operation.overlay_id, context.accounting);
    if (!overlay_buffer)
        return Result<PreparedArtifact>::failure(overlay_buffer.error());
    const std::span<const std::byte> overlay = overlay_buffer.value()->bytes();
    const std::uint32_t ram_address = overlay_info.value().record.ram_address;
    auto graphics = actors::decode_graphics_tables(operation, overlay, ram_address);
    if (!graphics)
        return Result<PreparedArtifact>::failure(graphics.error());

    const auto read_archive = [&](const std::string& path) {
        return rom::read_file(context.source_owner, path, context.accounting);
    };
    auto models_buffer = read_archive(operation.models_path);
    auto statics_buffer = read_archive(operation.statics_path);
    auto follower_buffer = read_archive(operation.follower_params_path);
    auto zone_buffer = read_archive(operation.zone_events_path);
    if (!models_buffer || !statics_buffer || !follower_buffer || !zone_buffer)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("field-actor-visuals source archive is missing"));
    auto models_members = actors::narc_member_views(context.source_owner, operation.models_path);
    auto statics_members = actors::narc_member_views(context.source_owner, operation.statics_path);
    auto follower_members =
        actors::narc_member_views(context.source_owner, operation.follower_params_path);
    auto zone_members = actors::narc_member_views(context.source_owner, operation.zone_events_path);
    if (!models_members || !statics_members || !follower_members || !zone_members)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("field-actor-visuals archive is malformed"));

    auto archive = archive_fact(operation.models_info, operation.models_path, context.source_owner,
                                models_buffer.value()->bytes());
    auto static_archive = archive_fact(operation.statics_info, operation.statics_path,
                                       context.source_owner, statics_buffer.value()->bytes());
    auto follower_params =
        archive_fact(operation.follower_params_info, operation.follower_params_path,
                     context.source_owner, follower_buffer.value()->bytes());
    if (!archive || !static_archive || !follower_params)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("field-actor-visuals archive fact is unavailable"));

    const std::string rom_sha1 = context.source_owner->sha1();
    const std::string overlay_span_sha1 = codec::sha1_hex(
        overlay.subspan(graphics.value().table_offset, graphics.value().span_bytes));
    const std::string effect_flags_sha1 = codec::sha1_hex(overlay.subspan(
        graphics.value().effect_flags_offset, graphics.value().effect_flags_span_bytes));

    auto reflection_standard = decode_actor_reflection_member(
        statics_members.value(), operation.reflection_member_id, operation.source_units_per_tile);
    auto reflection_large = decode_actor_reflection_member(statics_members.value(),
                                                           operation.large_reflection_member_id,
                                                           operation.source_units_per_tile);
    if (!reflection_standard || !reflection_large)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("field-actor reflection model is invalid"));

    std::set<std::uint32_t> wanted;
    std::set<std::uint32_t> deferred;
    if (auto step = collect_actor_wanted_sprites(operation, graphics.value(), zone_members.value(),
                                                 wanted, deferred);
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    CompileInputs inputs;
    inputs.graphics = graphics.value();
    inputs.models = std::span<const std::span<const std::byte>>(models_members.value().data(),
                                                                models_members.value().size());
    inputs.statics = std::span<const std::span<const std::byte>>(statics_members.value().data(),
                                                                 statics_members.value().size());
    inputs.reflection_standard = std::move(reflection_standard).value();
    inputs.reflection_large = std::move(reflection_large).value();
    for (const std::uint32_t sprite_id : operation.ripe_apricorn_sprite_ids)
        inputs.ripe_apricorn.insert(sprite_id);

    FieldActorVisualsResult result;
    result.overlay_cpu = operation.overlay_cpu;
    result.overlay_id = operation.overlay_id;
    result.ram_address = ram_address;
    result.table_offset = graphics.value().table_offset;
    result.span_bytes = graphics.value().span_bytes;
    result.overlay_span_sha1 = overlay_span_sha1;
    result.effect_flags_sha1 = effect_flags_sha1;
    result.archive = std::move(archive).value();
    result.static_archive = std::move(static_archive).value();
    result.follower_params = std::move(follower_params).value();
    result.actor_sprite_ids.assign(wanted.begin(), wanted.end());
    result.param_indexes = operation.param_indexes;

    auto visuals_result =
        compile_actor_visuals(operation, inputs, follower_members.value(), result);
    if (!visuals_result)
        return Result<PreparedArtifact>::failure(visuals_result.error());
    auto visuals = std::move(visuals_result).value();

    return finish_actor_visuals_artifact(operation, std::move(context), std::move(result), visuals,
                                         deferred, rom_sha1, graphics.value(), ram_address,
                                         overlay_span_sha1, effect_flags_sha1);
}

namespace {

bool valid_loader_subject_key(const std::string& key) {
    if (key.empty() || key.front() == '/' || key.back() == '/' ||
        key.find('\\') != std::string::npos)
        return false;
    std::size_t start = 0;
    while (start < key.size()) {
        const std::size_t end = key.find('/', start);
        const std::string_view segment = std::string_view(key).substr(
            start, (end == std::string::npos ? key.size() : end) - start);
        if (segment.empty() || segment == "." || segment == "..")
            return false;
        if (end == std::string::npos)
            return true;
        start = end + 1U;
    }
    return false;
}

bool read_loader_key_output(const InputValue& outputs,
                            FieldActorLoaderVisualsOperation& operation) {
    const InputValue* binding = field(outputs.as_table(), "atlases");
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}))
        return false;
    const InputValue* kind = field(binding->as_table(), "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
        !input_string(field(binding->as_table(), "directory"),
                      operation.atlases_output.directory) ||
        !input_string(field(binding->as_table(), "suffix"), operation.atlases_output.suffix) ||
        operation.atlases_output.directory != "assets/generated/startup/loader/subjects/" ||
        operation.atlases_output.suffix != ".g4im" ||
        !valid_generated_file_path(operation.atlases_output.directory + "key" +
                                   operation.atlases_output.suffix))
        return false;
    return true;
}

Result<std::monostate> read_loader_visuals_header(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs,
                                                  FieldActorLoaderVisualsOperation& operation) {
    if (!exact_fields(sources, {"overlay", "models", "statics"}) ||
        !exact_fields(parameters,
                      {
                          "graphicsAddress",
                          "expectedRecordCount",
                          "expectedTerminatorOffset",
                          "descriptorsAddress",
                          "descriptorCount",
                          "modelKeysAddress",
                          "timelineKeysAddress",
                          "effectFlagsAddress",
                          "effectFlagsCount",
                          "staticDescriptor",
                          "staticTableAddress",
                          "staticTableCount",
                          "reflectionMemberId",
                          "billboardMode",
                          "mirrorEastWest",
                          "sourceUnitsPerTile",
                          "pivotX",
                          "pivotY",
                          "modelOffsetX",
                          "modelOffsetY",
                          "modelOffsetZ",
                          "followerDisplayOffset",
                          "largeModelKey",
                          "directionOrder",
                          "legendBirdKeys",
                          "idleModes",
                          "gestureBindings",
                          "facingShiftsLarge",
                          "facingShiftsStandard",
                          "subjects",
                          "modelsInfo",
                          "staticsInfo",
                      }) ||
        !exact_fields(outputs, {"atlases"}))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals profile is invalid"));
    const InputValue* overlay = field(sources.as_table(), "overlay");
    if (overlay == nullptr || !exact_fields(*overlay, {"kind", "cpu", "overlayId"}))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals overlay source is invalid"));
    const InputValue* overlay_kind = field(overlay->as_table(), "kind");
    if (overlay_kind == nullptr || !overlay_kind->is_string() ||
        overlay_kind->as_string() != "overlay" ||
        !input_string(field(overlay->as_table(), "cpu"), operation.overlay_cpu) ||
        (operation.overlay_cpu != "arm9" && operation.overlay_cpu != "arm7") ||
        !input_u32(field(overlay->as_table(), "overlayId"), operation.overlay_id))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals overlay source is invalid"));
    if (!input_source_path(field(sources.as_table(), "models"), operation.models_path) ||
        !input_source_path(field(sources.as_table(), "statics"), operation.statics_path))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals archive sources are invalid"));
    if (!read_loader_key_output(outputs, operation))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals outputs are invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> read_loader_visuals_layout(const InputValue& parameters,
                                                  FieldActorLoaderVisualsOperation& operation) {
    const auto& table = parameters.as_table();
    const auto read_u32 = [&table](std::string_view name, std::uint32_t& output) {
        return input_u32(field(table, name), output);
    };
    const auto read_string = [&table](std::string_view name, std::string& output,
                                      bool allow_empty = false) {
        return input_string(field(table, name), output) && (allow_empty || !output.empty());
    };
    const auto read_double = [&table](std::string_view name, double& output) {
        return input_double(field(table, name), output);
    };
    bool layout_ok = read_u32("graphicsAddress", operation.graphics_address) &&
                     read_u32("expectedRecordCount", operation.expected_record_count) &&
                     read_u32("expectedTerminatorOffset", operation.expected_terminator_offset) &&
                     read_u32("descriptorsAddress", operation.descriptors_address) &&
                     read_u32("descriptorCount", operation.descriptor_count) &&
                     operation.descriptor_count > 0U && operation.descriptor_count <= 256U &&
                     read_u32("modelKeysAddress", operation.model_keys_address) &&
                     read_u32("timelineKeysAddress", operation.timeline_keys_address) &&
                     read_u32("effectFlagsAddress", operation.effect_flags_address) &&
                     read_u32("effectFlagsCount", operation.effect_flags_count) &&
                     operation.effect_flags_count > 0U &&
                     read_u32("staticDescriptor", operation.static_descriptor) &&
                     read_u32("staticTableAddress", operation.static_table_address) &&
                     read_u32("staticTableCount", operation.static_table_count) &&
                     read_u32("reflectionMemberId", operation.reflection_member_id) &&
                     read_string("billboardMode", operation.billboard_mode) &&
                     input_boolean(field(table, "mirrorEastWest"), operation.mirror_east_west) &&
                     read_u32("sourceUnitsPerTile", operation.source_units_per_tile) &&
                     operation.source_units_per_tile > 0U &&
                     read_double("pivotX", operation.pivot_x) &&
                     read_double("pivotY", operation.pivot_y) &&
                     read_double("modelOffsetX", operation.model_offset_x) &&
                     read_double("modelOffsetY", operation.model_offset_y) &&
                     read_double("modelOffsetZ", operation.model_offset_z) &&
                     read_double("followerDisplayOffset", operation.follower_display_offset) &&
                     read_u32("largeModelKey", operation.large_model_key) &&
                     read_archive_info(field(table, "modelsInfo"), operation.models_info) &&
                     read_archive_info(field(table, "staticsInfo"), operation.statics_info);
    if (!layout_ok)
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals layout is invalid"));

    if (!input_string_array(field(table, "directionOrder"), operation.direction_order) ||
        operation.direction_order.size() != 4U)
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals direction order is invalid"));
    {
        std::set<std::string> seen;
        for (const std::string& direction : operation.direction_order) {
            if ((direction != "north" && direction != "south" && direction != "west" &&
                 direction != "east") ||
                !seen.insert(direction).second)
                return Result<std::monostate>::failure(
                    invalid_ctx("startup-loader-visuals direction order is invalid"));
        }
    }
    if (!input_string_array(field(table, "legendBirdKeys"), operation.legend_bird_keys))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals legend bird keys are invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
read_loader_visuals_idle_and_gestures(const InputValue& parameters,
                                      FieldActorLoaderVisualsOperation& operation) {
    const auto& table = parameters.as_table();
    const auto read_rows = [&table](std::string_view name, std::vector<const InputValue*>& rows) {
        return input_array(field(table, name), rows);
    };
    std::vector<const InputValue*> rows;
    if (!read_rows("idleModes", rows) || rows.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals idle modes are invalid"));
    for (const InputValue* row : rows) {
        FieldActorIdleMode mode;
        if (row == nullptr || !exact_fields(*row, {"family", "mode"}) ||
            !input_u32(field(row->as_table(), "family"), mode.family) ||
            !input_string(field(row->as_table(), "mode"), mode.mode) ||
            (mode.mode != "static" && mode.mode != "animated"))
            return Result<std::monostate>::failure(
                invalid_ctx("startup-loader-visuals idle mode is invalid"));
        operation.idle_modes.push_back(std::move(mode));
    }
    rows.clear();
    if (!read_rows("gestureBindings", rows))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals gestures are invalid"));
    for (const InputValue* row : rows) {
        FieldActorGestureGroup group;
        if (row == nullptr || !exact_fields(*row, {"key", "gestures"}) ||
            !input_string(field(row->as_table(), "key"), group.key) || group.key.empty())
            return Result<std::monostate>::failure(
                invalid_ctx("startup-loader-visuals gesture group is invalid"));
        std::vector<const InputValue*> gesture_rows;
        if (!input_array(field(row->as_table(), "gestures"), gesture_rows) || gesture_rows.empty())
            return Result<std::monostate>::failure(
                invalid_ctx("startup-loader-visuals gesture group is invalid"));
        for (const InputValue* gesture_row : gesture_rows) {
            FieldActorGestureBinding binding;
            const InputValue* offset =
                gesture_row == nullptr ? nullptr : field(gesture_row->as_table(), "displayOffset");
            if (gesture_row == nullptr ||
                !exact_fields(*gesture_row, {"rangeIndex", "name", "displayOffset"}) ||
                !input_u32(field(gesture_row->as_table(), "rangeIndex"), binding.range_index) ||
                binding.range_index == 0U ||
                !input_string(field(gesture_row->as_table(), "name"), binding.name) ||
                binding.name.empty() || offset == nullptr ||
                !exact_fields(*offset, {"x", "y", "z"}) ||
                !input_double(field(offset->as_table(), "x"), binding.offset_x) ||
                !input_double(field(offset->as_table(), "y"), binding.offset_y) ||
                !input_double(field(offset->as_table(), "z"), binding.offset_z))
                return Result<std::monostate>::failure(
                    invalid_ctx("startup-loader-visuals gesture binding is invalid"));
            group.gestures.push_back(std::move(binding));
        }
        operation.gesture_groups.push_back(std::move(group));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
read_loader_visuals_shifts_and_subjects(const InputValue& parameters,
                                        FieldActorLoaderVisualsOperation& operation) {
    const auto& table = parameters.as_table();
    const auto read_rows = [&table](std::string_view name, std::vector<const InputValue*>& rows) {
        return input_array(field(table, name), rows);
    };
    std::vector<const InputValue*> rows;
    const auto read_shifts = [&table](std::string_view name,
                                      std::vector<FieldActorFacingShift>& output) {
        std::vector<const InputValue*> shift_rows;
        if (!input_array(field(table, name), shift_rows) || shift_rows.size() != 4U)
            return false;
        for (const InputValue* row : shift_rows) {
            FieldActorFacingShift shift;
            if (row == nullptr || !exact_fields(*row, {"direction", "x", "z"}) ||
                !input_string(field(row->as_table(), "direction"), shift.direction) ||
                shift.direction.empty() || !input_i32(field(row->as_table(), "x"), shift.x) ||
                !input_i32(field(row->as_table(), "z"), shift.z))
                return false;
            output.push_back(std::move(shift));
        }
        return true;
    };
    if (!read_shifts("facingShiftsLarge", operation.facing_shifts_large) ||
        !read_shifts("facingShiftsStandard", operation.facing_shifts_standard))
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals facing shifts are invalid"));
    rows.clear();
    if (!read_rows("subjects", rows) || rows.empty())
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals subjects are invalid"));
    std::set<std::string> seen_keys;
    for (const InputValue* row : rows) {
        FieldActorLoaderSubject subject;
        if (row == nullptr || !exact_fields(*row, {"key", "spriteId"}) ||
            !input_string(field(row->as_table(), "key"), subject.key) ||
            !valid_loader_subject_key(subject.key) || !seen_keys.insert(subject.key).second ||
            !input_u32(field(row->as_table(), "spriteId"), subject.sprite_id) ||
            !valid_generated_file_path(operation.atlases_output.directory + subject.key +
                                       operation.atlases_output.suffix))
            return Result<std::monostate>::failure(
                invalid_ctx("startup-loader-visuals subject is invalid"));
        operation.subjects.push_back(std::move(subject));
    }
    return Result<std::monostate>::success();
}

} // namespace
Result<Operation> decode_field_actor_loader_visuals(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs) {
    FieldActorLoaderVisualsOperation operation{};
    if (auto step = read_loader_visuals_header(sources, parameters, outputs, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = read_loader_visuals_layout(parameters, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = read_loader_visuals_idle_and_gestures(parameters, operation); !step)
        return Result<Operation>::failure(step.error());
    if (auto step = read_loader_visuals_shifts_and_subjects(parameters, operation); !step)
        return Result<Operation>::failure(step.error());
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate>
validate_field_actor_loader_visuals_result(const FieldActorLoaderVisualsOperation& operation,
                                           const OperationResult& result) {
    const auto* loader = std::get_if<FieldActorLoaderVisualsResult>(&result);
    bool valid = loader != nullptr && !loader->subjects.empty() &&
                 loader->subjects.size() == loader->atlas_paths.size() &&
                 loader->subjects.size() == operation.subjects.size() &&
                 is_hex_sha1(loader->overlay_span_sha1) && is_hex_sha1(loader->effect_flags_sha1) &&
                 is_hex_sha1(loader->archive.sha1) && is_hex_sha1(loader->static_archive.sha1);
    if (valid) {
        std::set<std::string> paths;
        for (std::size_t index = 0; index < loader->subjects.size() && valid; ++index) {
            const FieldActorLoaderSubjectFact& fact = loader->subjects[index];
            const FieldActorLoaderSubject& subject = operation.subjects[index];
            valid = fact.key == subject.key && fact.sprite_id == subject.sprite_id &&
                    fact.path == loader->atlas_paths[index] &&
                    (fact.kind == "atlas" || fact.kind == "staticModel") && fact.frame_width > 0U &&
                    fact.frame_height > 0U && fact.frame_count > 0U &&
                    is_hex_sha1(fact.atlas_sha1) && valid_generated_file_path(fact.path) &&
                    paths.insert(fact.path).second;
            if (fact.east_walk) {
                const auto* table = std::get_if<LiteralValue::TableOwner>(&fact.east_walk->value);
                valid =
                    valid && table != nullptr && *table != nullptr && !(*table)->entries.empty();
            }
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
validate_field_actor_loader_visuals_result_paths(const OperationResult& result,
                                                 const std::vector<std::string>& output_paths) {
    const auto* loader = std::get_if<FieldActorLoaderVisualsResult>(&result);
    if (loader == nullptr)
        return Result<std::monostate>::failure(
            invalid_ctx("startup-loader-visuals output paths are invalid"));
    const std::set<std::string> expected(loader->atlas_paths.begin(), loader->atlas_paths.end());
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return actual == expected && output_paths.size() == expected.size() &&
                   std::all_of(
                       actual.begin(), actual.end(),
                       [](const std::string& path) { return valid_generated_file_path(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(
                     invalid_ctx("startup-loader-visuals output paths are invalid"));
}

Result<PreparedArtifact>
execute_field_actor_loader_visuals(const FieldActorLoaderVisualsOperation& operation,
                                   OperationExecutionContext context) {
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals compilation requires a verified ROM"));
    FieldActorVisualsOperation shared = make_shared_actor_visuals_operation(operation);

    auto overlay_info =
        rom::overlay_info(context.source_owner, operation.overlay_cpu, operation.overlay_id);
    if (!overlay_info)
        return Result<PreparedArtifact>::failure(overlay_info.error());
    auto overlay_buffer = rom::read_overlay(context.source_owner, operation.overlay_cpu,
                                            operation.overlay_id, context.accounting);
    if (!overlay_buffer)
        return Result<PreparedArtifact>::failure(overlay_buffer.error());
    const std::span<const std::byte> overlay = overlay_buffer.value()->bytes();
    const std::uint32_t ram_address = overlay_info.value().record.ram_address;
    auto graphics = actors::decode_graphics_tables(shared, overlay, ram_address);
    if (!graphics)
        return Result<PreparedArtifact>::failure(graphics.error());

    auto models_buffer =
        rom::read_file(context.source_owner, operation.models_path, context.accounting);
    auto statics_buffer =
        rom::read_file(context.source_owner, operation.statics_path, context.accounting);
    if (!models_buffer || !statics_buffer)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals source archive is missing"));
    auto models_members = actors::narc_member_views(context.source_owner, operation.models_path);
    auto statics_members = actors::narc_member_views(context.source_owner, operation.statics_path);
    if (!models_members || !statics_members)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals archive is malformed"));

    auto archive = archive_fact(operation.models_info, operation.models_path, context.source_owner,
                                models_buffer.value()->bytes());
    auto static_archive = archive_fact(operation.statics_info, operation.statics_path,
                                       context.source_owner, statics_buffer.value()->bytes());
    if (!archive || !static_archive)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals archive fact is unavailable"));

    const std::string overlay_span_sha1 = codec::sha1_hex(
        overlay.subspan(graphics.value().table_offset, graphics.value().span_bytes));
    const std::string effect_flags_sha1 = codec::sha1_hex(overlay.subspan(
        graphics.value().effect_flags_offset, graphics.value().effect_flags_span_bytes));

    if (operation.reflection_member_id >= statics_members.value().size())
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals reflection member is absent"));
    auto reflection_standard = actors::decode_reflection_geometry(
        statics_members.value()[operation.reflection_member_id], operation.source_units_per_tile);
    if (!reflection_standard)
        return Result<PreparedArtifact>::failure(
            invalid_ctx("startup-loader-visuals reflection model is invalid"));

    CompileInputs inputs;
    inputs.graphics = graphics.value();
    inputs.models = std::span<const std::span<const std::byte>>(models_members.value().data(),
                                                                models_members.value().size());
    inputs.statics = std::span<const std::span<const std::byte>>(statics_members.value().data(),
                                                                 statics_members.value().size());
    inputs.reflection_standard = std::move(reflection_standard).value();

    FieldActorLoaderVisualsResult result;
    result.overlay_span_sha1 = overlay_span_sha1;
    result.effect_flags_sha1 = effect_flags_sha1;
    result.archive = std::move(archive).value();
    result.static_archive = std::move(static_archive).value();

    return finish_actor_loader_artifact(operation, shared, inputs, std::move(context),
                                        std::move(result));
}

} // namespace portemon::runtime::producer::operation_detail
