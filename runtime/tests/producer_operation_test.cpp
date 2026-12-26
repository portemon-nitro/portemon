// Typed operation decoding, profile identity and emission behavior.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/lz.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/src/producer/battle/effect_detail.hpp"
#include "runtime/src/producer/field/actors_operation.hpp"
#include "runtime/src/producer/field/effects.hpp"
#include "runtime/src/producer/field/follower_operation.hpp"
#include "runtime/src/producer/g2d.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/selector.hpp"
#include "runtime/src/producer/ui/easy_chat_data.hpp"
#include "runtime/src/producer/ui/fonts.hpp"
#include "runtime/src/producer/ui/footprint_atlas.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/picture_tracks.hpp"
#include "runtime/src/producer/ui/pokedex_data.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <numbers>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct JobExecutorTestAccess final {
    static bool queue_source_inspection(JobExecutor& executor,
                                        const std::shared_ptr<rom::SourceInspectionState>& state,
                                        rom::SourceOwner source,
                                        std::shared_ptr<storage::ByteAccounting> accounting) {
        std::lock_guard lock(executor.mutex_);
        if (executor.tasks_.size() >= executor.queue_capacity_)
            return false;
        executor.tasks_.push_back(JobExecutor::SourceInspectionTask{
            state, std::move(source), rom::SourceInspectionQuery{}, std::move(accounting)});
        return true;
    }

    static bool cancel_queued_inspection(JobExecutor& executor,
                                         const std::shared_ptr<rom::SourceInspectionState>& state,
                                         rom::SourceOwner source) {
        std::optional<JobExecutor::SourceInspectionTask> removed;
        {
            std::lock_guard lock(executor.mutex_);
            executor.tasks_.push_back(JobExecutor::SourceInspectionTask{
                state, std::move(source), rom::SourceInspectionQuery{}, nullptr});
            InspectionTicket ticket(state, [] { return false; });
            PORTEMON_CHECK(ticket.status().state == "pending");
            removed = executor.cancel_source_inspection_locked(state);
        }
        return removed.has_value();
    }

    static void
    publish_inspection_completion(JobExecutor& executor,
                                  const std::shared_ptr<rom::SourceInspectionState>& state) {
        auto created = storage::BufferBuilder::create(0);
        if (!created)
            return;
        auto sealed = std::move(created).value().seal();
        if (!sealed)
            return;
        rom::SourceInspectionResult result{
            rom::FileInspection{0, std::move(sealed).value(), "", ""}};
        executor.publish_finished(JobExecutor::SourceInspectionFinished{
            state, Result<rom::SourceInspectionResult>::success(std::move(result))});
    }
};

} // namespace portemon::runtime::producer

namespace portemon::runtime::tests {

namespace {

producer::LiteralValue literal_table(std::vector<producer::LiteralEntry> entries);
producer::LiteralValue literal_array(std::vector<producer::LiteralValue> values);
const producer::LiteralValue* literal_field(const producer::LiteralValue& value,
                                            std::string_view key);

void field_effect_pattern_decoder_matches_source_layout() {
    const std::array<std::byte, 12> bytes{std::byte{2}, std::byte{0}, std::byte{0}, std::byte{0},
                                          std::byte{0}, std::byte{0}, std::byte{5}, std::byte{0},
                                          std::byte{1}, std::byte{4}, std::byte{3}, std::byte{5}};
    auto decoded = producer::field_effects::decode_pattern_animation(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().size() == 2);
        PORTEMON_CHECK(decoded.value()[0].frame == 0);
        PORTEMON_CHECK(decoded.value()[0].texture_index == 1);
        PORTEMON_CHECK(decoded.value()[0].palette_index == 3);
        PORTEMON_CHECK(decoded.value()[1].frame == 5);
        PORTEMON_CHECK(decoded.value()[1].texture_index == 4);
        PORTEMON_CHECK(decoded.value()[1].palette_index == 5);
    }

    const std::array<std::byte, 12> unordered{
        std::byte{2}, std::byte{0}, std::byte{0}, std::byte{0}, std::byte{5}, std::byte{0},
        std::byte{5}, std::byte{0}, std::byte{1}, std::byte{4}, std::byte{3}, std::byte{5}};
    PORTEMON_CHECK(!producer::field_effects::decode_pattern_animation(unordered));
    PORTEMON_CHECK(!producer::field_effects::decode_pattern_animation(
        std::span<const std::byte>(bytes).first(10)));
}

void field_actor_decoders_match_source_layouts() {
    namespace actors = portemon::runtime::producer::actors;
    const auto put_u16 = [](std::vector<std::byte>& bytes, std::size_t offset,
                            std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value % 256U);
        bytes[offset + 1U] = static_cast<std::byte>(value / 256U);
    };
    const auto put_u32 = [](std::vector<std::byte>& bytes, std::size_t offset,
                            std::uint32_t value) {
        for (std::size_t index = 0; index < 4U; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xFFU);
    };
    const auto timeline_bytes =
        [&put_u16, &put_u32](std::initializer_list<std::array<std::uint32_t, 3>> entries) {
            std::vector<std::byte> bytes(4U + entries.size() * 4U, std::byte{0});
            put_u32(bytes, 0U, static_cast<std::uint32_t>(entries.size()));
            std::size_t index = 0;
            for (const auto& entry : entries) {
                put_u16(bytes, 4U + index * 2U, static_cast<std::uint16_t>(entry[0]));
                bytes[4U + entries.size() * 2U + index] = static_cast<std::byte>(entry[1]);
                bytes[4U + entries.size() * 3U + index] = static_cast<std::byte>(entry[2]);
                ++index;
            }
            return bytes;
        };

    // Timeline layout: strict count, ordering and origin.
    auto timeline = actors::decode_timeline(timeline_bytes({{0, 1, 0}, {5, 2, 1}}));
    PORTEMON_CHECK(timeline);
    if (timeline) {
        PORTEMON_CHECK(timeline.value().entries.size() == 2U);
        PORTEMON_CHECK(timeline.value().entries[1].texture_slot == 2U);
        PORTEMON_CHECK(timeline.value().entries[1].palette_slot == 1U);
    }
    PORTEMON_CHECK(!actors::decode_timeline(timeline_bytes({{0, 0, 0}, {5, 0, 0}, {3, 0, 0}})));
    PORTEMON_CHECK(!actors::decode_timeline(timeline_bytes({{1, 0, 0}})));
    {
        auto short_bytes = timeline_bytes({{0, 0, 0}});
        short_bytes.pop_back();
        PORTEMON_CHECK(!actors::decode_timeline(short_bytes));
        std::vector<std::byte> zero_count(4U, std::byte{0});
        PORTEMON_CHECK(!actors::decode_timeline(zero_count));
    }

    // Frame collection dedups slots, collapses ticks, falls back only for
    // the intrinsic 1-texture/1-palette static resource.
    if (timeline) {
        const std::array<actors::RangeRecord, 1> ranges{actors::RangeRecord{0, 9, 0, true}};
        auto collected = actors::collect_frames(timeline.value(), ranges, 4U, 2U);
        PORTEMON_CHECK(collected);
        if (collected) {
            PORTEMON_CHECK(!collected.value().is_static);
            PORTEMON_CHECK(collected.value().frames.size() == 2U);
            PORTEMON_CHECK(collected.value().per_range.size() == 1U);
            PORTEMON_CHECK(collected.value().per_range[0].size() == 2U);
            PORTEMON_CHECK(collected.value().per_range[0][0] == (actors::DisplayedFrame{1U, 5U}));
            PORTEMON_CHECK(collected.value().per_range[0][1] == (actors::DisplayedFrame{2U, 5U}));
        }
        PORTEMON_CHECK(!actors::collect_frames(timeline.value(), ranges, 1U, 2U));
        // Timeline thresholds are u16: a range end above 0xFFFF is rejected
        // rather than iterated tick by tick.
        const std::array<actors::RangeRecord, 1> oversized_range{
            actors::RangeRecord{0, 0x10000U, 0, true}};
        PORTEMON_CHECK(!actors::collect_frames(timeline.value(), oversized_range, 4U, 2U));
        auto fallback = actors::collect_frames(timeline.value(), ranges, 1U, 1U);
        PORTEMON_CHECK(fallback);
        if (fallback) {
            PORTEMON_CHECK(fallback.value().is_static);
            PORTEMON_CHECK(fallback.value().frames.size() == 1U);
            PORTEMON_CHECK(fallback.value().per_range[0][0].ticks == 10U);
        }
    }

    // Zone-events walk extracts object spriteIds and rejects truncation.
    {
        std::vector<std::byte> member(4U + 4U + 64U + 4U + 4U, std::byte{0});
        put_u32(member, 4U, 2U);
        put_u16(member, 8U + 2U, 29U);
        put_u16(member, 8U + 32U + 2U, 101U);
        auto ids = actors::zone_object_sprite_ids(member);
        PORTEMON_CHECK(ids);
        if (ids)
            PORTEMON_CHECK(ids.value() == (std::vector<std::uint32_t>{29U, 101U}));
        auto trailing = member;
        trailing.push_back(std::byte{0});
        PORTEMON_CHECK(!actors::zone_object_sprite_ids(trailing));
        auto truncated = member;
        truncated.resize(truncated.size() - 8U);
        PORTEMON_CHECK(!actors::zone_object_sprite_ids(truncated));
    }

    // Follower parameter nibbles: byte 1 large, byte 2 alternate bob.
    {
        const std::array<std::byte, 4> member{std::byte{0}, std::byte{0x11}, std::byte{0x20},
                                              std::byte{0}};
        auto param = actors::decode_follower_param(member);
        PORTEMON_CHECK(param);
        if (param)
            PORTEMON_CHECK(param.value().large && !param.value().alternate_idle_bob);
        const std::array<std::byte, 4> alternate{std::byte{0}, std::byte{0}, std::byte{1},
                                                 std::byte{0}};
        auto alt = actors::decode_follower_param(alternate);
        PORTEMON_CHECK(alt);
        if (alt)
            PORTEMON_CHECK(alt.value().alternate_idle_bob && !alt.value().large);
        PORTEMON_CHECK(
            !actors::decode_follower_param(std::span<const std::byte>(member).first(3U)));
    }

    // Polygon record and alpha classification mirror the Lua classifier.
    {
        const auto polygon = actors::decode_polygon(0x001F8081U);
        PORTEMON_CHECK(polygon.polygon_alpha == 31U);
        PORTEMON_CHECK(polygon.polygon_mode == "modulation");
        PORTEMON_CHECK(polygon.cull_mode == "back");
        PORTEMON_CHECK(polygon.light_mask == 1U);
        PORTEMON_CHECK(polygon.fog_enabled);
        PORTEMON_CHECK(!polygon.far_clip_enabled);
        PORTEMON_CHECK(actors::classify_alpha(0U, "modulation", std::nullopt) == "wireframe");
        PORTEMON_CHECK(actors::classify_alpha(30U, "modulation", std::nullopt) == "translucent");
        PORTEMON_CHECK(actors::classify_alpha(
                           31U, "decal", actors::AlphaUsageFacts{true, false, true}) == "opaque");
        PORTEMON_CHECK(
            actors::classify_alpha(31U, "modulation", actors::AlphaUsageFacts{true, false, true}) ==
            "cutout");
        PORTEMON_CHECK(
            actors::classify_alpha(31U, "modulation", actors::AlphaUsageFacts{true, true, true}) ==
            "mixed");
    }

    // Alternate idle bob moves only the vertical schedule: south rests
    // mid-loop while the other facings rest in the second half.
    {
        const auto pose_set = [](std::uint32_t frame, double second_magnitude) {
            actors::PoseSet set;
            set.idle.frames = {actors::PoseSegment{frame, 5U, 0.0},
                               actors::PoseSegment{frame, 5U, -0.125},
                               actors::PoseSegment{frame, 5U, 0.0},
                               actors::PoseSegment{frame, 5U, second_magnitude}};
            set.idle.loop = true;
            set.idle.duration_ticks = 20U;
            set.walk = set.idle;
            return set;
        };
        std::vector<std::pair<std::string, actors::PoseSet>> directions{
            {"north", pose_set(1U, -0.125)},
            {"south", pose_set(2U, -0.125)},
            {"west", pose_set(3U, -0.125)},
            {"east", pose_set(4U, -0.125)}};
        const std::vector<std::string> order{"north", "south", "west", "east"};
        auto bobbed = actors::apply_alternate_idle_bob(directions, order, true);
        PORTEMON_CHECK(bobbed);
        if (bobbed) {
            PORTEMON_CHECK(directions[0].second.idle.frames.size() == 2U);
            PORTEMON_CHECK(directions[0].second.idle.frames[0].display_offset_y ==
                           std::optional<double>{-0.125});
            PORTEMON_CHECK(directions[0].second.idle.frames[0].ticks == 10U);
            PORTEMON_CHECK(directions[1].second.idle.frames.size() == 3U);
            PORTEMON_CHECK(directions[1].second.idle.frames[1].display_offset_y ==
                           std::optional<double>{0.0});
            PORTEMON_CHECK(directions[1].second.idle.frames[1].ticks == 10U);
        }
        std::vector<std::pair<std::string, actors::PoseSet>> ambiguous{
            {"north", pose_set(1U, -0.25)},
            {"south", pose_set(2U, -0.125)},
            {"west", pose_set(3U, -0.125)},
            {"east", pose_set(4U, -0.125)}};
        PORTEMON_CHECK(!actors::apply_alternate_idle_bob(ambiguous, order, true));
        PORTEMON_CHECK(!actors::apply_alternate_idle_bob(directions, order, false));
    }

    // Graphics tables decode once at the pinned layout and reject the
    // corrupt shapes the Lua decoder rejects.
    {
        portemon::runtime::producer::FieldActorVisualsOperation operation{};
        operation.graphics_address = 0x02000100U;
        operation.expected_record_count = 2U;
        operation.expected_terminator_offset = 12U;
        operation.descriptors_address = 0x02000200U;
        operation.descriptor_count = 1U;
        operation.model_keys_address = 0x02000300U;
        operation.timeline_keys_address = 0x02000320U;
        operation.effect_flags_address = 0x02000340U;
        operation.effect_flags_count = 2U;
        operation.static_descriptor = 63U;
        operation.static_table_address = 0x02000360U;
        operation.static_table_count = 1U;
        const auto build_overlay = [&put_u16, &put_u32]() {
            std::vector<std::byte> overlay(0x500U, std::byte{0});
            // Records at graphics address: sprite 5 (desc 0, reflects), sprite 8192 (desc 63).
            put_u16(overlay, 0x100U, 5U);
            put_u16(overlay, 0x102U, 69U);
            put_u16(overlay, 0x104U, 0U);
            put_u16(overlay, 0x106U, 8192U);
            put_u16(overlay, 0x108U, 69U);
            put_u16(overlay, 0x10AU, static_cast<std::uint16_t>(1U + 63U * 1024U));
            put_u16(overlay, 0x10CU, 0xFFFFU);
            // Descriptor 0 at 0x200: modelKey 3, timelineKey 4, ranges at 0x02000400.
            overlay[0x202U] = std::byte{3};
            overlay[0x203U] = std::byte{4};
            put_u32(overlay, 0x204U, 0x02000400U);
            // Ranges at offset 0x400: [0,19,0], terminator [0,0,2].
            put_u32(overlay, 0x400U, 0U);
            put_u32(overlay, 0x404U, 19U);
            put_u32(overlay, 0x408U, 0U);
            put_u32(overlay, 0x40CU, 0U);
            put_u32(overlay, 0x410U, 0U);
            put_u32(overlay, 0x414U, 2U);
            // Key tables.
            put_u16(overlay, 0x300U, 3U);
            put_u16(overlay, 0x302U, 266U);
            put_u16(overlay, 0x304U, 255U);
            put_u16(overlay, 0x320U, 4U);
            put_u16(overlay, 0x322U, 280U);
            put_u16(overlay, 0x324U, 255U);
            // Effect flags: word 0 reflects.
            put_u16(overlay, 0x340U, 0x0800U);
            // Static table: sprite 8192 -> member 7.
            put_u32(overlay, 0x360U, 8192U);
            put_u32(overlay, 0x364U, 7U);
            return overlay;
        };
        auto overlay = build_overlay();
        auto decoded = actors::decode_graphics_tables(operation, overlay, 0x02000000U);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            PORTEMON_CHECK(decoded.value().records.size() == 2U);
            PORTEMON_CHECK(decoded.value().records[0].reflects);
            PORTEMON_CHECK(!decoded.value().records[1].reflects);
            PORTEMON_CHECK(decoded.value().descriptors[0].model_member_id == 266U);
            PORTEMON_CHECK(decoded.value().descriptors[0].timeline_member_id == 280U);
            PORTEMON_CHECK(decoded.value().descriptors[0].ranges.size() == 1U);
            PORTEMON_CHECK(decoded.value().static_models.has_value());
        }
        {
            auto duplicate = build_overlay();
            put_u16(duplicate, 0x106U, 5U);
            PORTEMON_CHECK(!actors::decode_graphics_tables(operation, duplicate, 0x02000000U));
        }
        {
            auto counted = operation;
            counted.expected_record_count = 3U;
            PORTEMON_CHECK(!actors::decode_graphics_tables(counted, overlay, 0x02000000U));
        }
        {
            auto inverted = build_overlay();
            put_u32(inverted, 0x404U, 0U);
            put_u32(inverted, 0x400U, 9U);
            PORTEMON_CHECK(!actors::decode_graphics_tables(operation, inverted, 0x02000000U));
        }
        {
            auto unmapped = build_overlay();
            unmapped[0x202U] = std::byte{9};
            PORTEMON_CHECK(!actors::decode_graphics_tables(operation, unmapped, 0x02000000U));
        }
    }
}

void follower_interaction_decoders_match_source_layouts() {
    const auto bytes_of = [](std::initializer_list<std::uint16_t> values) {
        std::vector<std::byte> bytes;
        bytes.reserve(values.size());
        for (const std::uint16_t value : values)
            bytes.push_back(static_cast<std::byte>(value));
        return bytes;
    };
    const auto put_u16 = [](std::vector<std::byte>& bytes, std::size_t offset,
                            std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value % 256U);
        bytes[offset + 1U] = static_cast<std::byte>(value / 256U);
    };

    // Rule packing keeps each source predicate and boundary selector.
    std::vector<std::byte> rule_bytes(20U, std::byte{0});
    const std::array<std::pair<std::size_t, std::uint16_t>, 20> rule_fields{{
        {0U, 2U},     {1U, 0xABU}, {2U, 0xE9U},  {3U, 17U},    {4U, 223U},
        {5U, 2U},     {6U, 252U},  {7U, 3U},     {8U, 5U},     {9U, 160U},
        {10U, 0x8DU}, {11U, 8U},   {12U, 0x34U}, {13U, 0x12U}, {14U, 0x78U},
        {15U, 0x56U}, {16U, 157U}, {17U, 73U},   {18U, 0x84U}, {19U, 3U},
    }};
    for (const auto& [offset, value] : rule_fields)
        rule_bytes[offset] = static_cast<std::byte>(value);
    auto rule = producer::follower::decode_rule(rule_bytes, 20U);
    PORTEMON_CHECK(rule);
    if (rule) {
        const producer::follower::Rule& decoded = rule.value();
        PORTEMON_CHECK(decoded.interaction_id == 34U);
        PORTEMON_CHECK(decoded.percentage == 73U);
        PORTEMON_CHECK(decoded.required_flag_id == std::optional<std::uint32_t>{900U});
        PORTEMON_CHECK(decoded.criteria.hp_class == 2U);
        PORTEMON_CHECK(decoded.criteria.mood_class == 11U);
        PORTEMON_CHECK(decoded.criteria.friendship_class == 10U);
        PORTEMON_CHECK(decoded.criteria.nature_class == 1U);
        PORTEMON_CHECK(decoded.criteria.gender_class == 1U);
        PORTEMON_CHECK(decoded.criteria.status_class == 7U);
        PORTEMON_CHECK(decoded.criteria.held_item_class == 17U);
        PORTEMON_CHECK(decoded.criteria.type_class == 31U);
        PORTEMON_CHECK(decoded.criteria.pokeathlon_class == 6U);
        PORTEMON_CHECK(decoded.criteria.encounter_class == 2U);
        PORTEMON_CHECK(decoded.criteria.species_class == 252U);
        PORTEMON_CHECK(decoded.criteria.leaf_class == 3U);
        PORTEMON_CHECK(decoded.criteria.weather_class == 5U);
        PORTEMON_CHECK(decoded.criteria.facing_class == 5U);
        PORTEMON_CHECK(decoded.criteria.nearby_object_class == 5U);
        PORTEMON_CHECK(decoded.criteria.time_class == 1U);
        PORTEMON_CHECK(decoded.criteria.map_id == std::optional<std::uint32_t>{0x1233U});
        PORTEMON_CHECK(decoded.criteria.metatile_behavior_id ==
                       std::optional<std::uint32_t>{0x5678U});
        PORTEMON_CHECK(decoded.criteria.level_class == 2U);
        PORTEMON_CHECK(decoded.criteria.special_sprite_class == 3U);
        PORTEMON_CHECK(decoded.criteria.hidden_item_class == 4U);
    }
    PORTEMON_CHECK(
        !producer::follower::decode_rule(std::span<const std::byte>(rule_bytes).first(19U), 20U));

    // Program steps stop at 0xFFFF and preserve signed rewards/continuations.
    std::vector<std::byte> program_bytes(52U, std::byte{0});
    put_u16(program_bytes, 0U, 3U);
    put_u16(program_bytes, 2U, 0x123U);
    put_u16(program_bytes, 4U, 0x456U);
    program_bytes[6U] = std::byte{2};
    program_bytes[7U] = std::byte{2};
    put_u16(program_bytes, 8U, 0xFFFFU);
    program_bytes[0x28U] = std::byte{1};
    put_u16(program_bytes, 0x2CU, 0x3FEU);
    put_u16(program_bytes, 0x2EU, 0x2FDU);
    program_bytes[0x30U] = std::byte{0xFE};
    program_bytes[0x31U] = std::byte{3};
    program_bytes[0x32U] = std::byte{100};
    program_bytes[0x33U] = std::byte{5};
    auto program = producer::follower::decode_program(program_bytes, 52U);
    PORTEMON_CHECK(program);
    if (program) {
        const producer::follower::Program& decoded = program.value();
        PORTEMON_CHECK(decoded.steps.size() == 1U);
        if (decoded.steps.size() == 1U) {
            PORTEMON_CHECK(decoded.steps[0].motion_id == std::optional<std::uint32_t>{3U});
            PORTEMON_CHECK(decoded.steps[0].message_id == std::optional<std::uint32_t>{0x122U});
            PORTEMON_CHECK(decoded.steps[0].sound.has_value() && !decoded.steps[0].sound->cry &&
                           decoded.steps[0].sound->value == 0x456U);
            PORTEMON_CHECK(decoded.steps[0].reaction_id == 2U);
            PORTEMON_CHECK(decoded.steps[0].delay_ticks == 2U);
        }
        PORTEMON_CHECK(decoded.continuation.has_value() && decoded.continuation->first == 0x3FEU &&
                       decoded.continuation->second == 0x2FDU);
        PORTEMON_CHECK(decoded.friendship_delta == -2);
        PORTEMON_CHECK(decoded.mood_delta == 3);
        PORTEMON_CHECK(decoded.fashion_accessory_id == std::optional<std::uint32_t>{99U});
        PORTEMON_CHECK(decoded.shiny_leaf_id == std::optional<std::uint32_t>{5U});
    }

    // Effect/cry sound boundaries normalize at 2378/2379.
    std::vector<std::byte> sounds_bytes(52U, std::byte{0});
    const std::array<std::uint16_t, 5> sound_values{0U, 1U, 2378U, 2379U, 2380U};
    for (std::size_t step = 0U; step < sound_values.size(); ++step) {
        put_u16(sounds_bytes, step * 8U, 1U);
        put_u16(sounds_bytes, step * 8U + 2U, 1U);
        put_u16(sounds_bytes, step * 8U + 4U, sound_values[step]);
        sounds_bytes[step * 8U + 6U] = std::byte{1};
    }
    auto sounds = producer::follower::decode_program(sounds_bytes, 52U);
    PORTEMON_CHECK(sounds);
    if (sounds && sounds.value().steps.size() == 5U) {
        const auto& steps = sounds.value().steps;
        PORTEMON_CHECK(!steps[0].sound.has_value());
        PORTEMON_CHECK(steps[1].sound.has_value() && !steps[1].sound->cry &&
                       steps[1].sound->value == 1U);
        PORTEMON_CHECK(steps[2].sound.has_value() && !steps[2].sound->cry &&
                       steps[2].sound->value == 2378U);
        PORTEMON_CHECK(steps[3].sound.has_value() && steps[3].sound->cry &&
                       steps[3].sound->value == 0U);
        PORTEMON_CHECK(steps[4].sound.has_value() && steps[4].sound->cry &&
                       steps[4].sound->value == 11U);
    }

    // Decoder rejects mirror the oracle bounds.
    auto bad_reaction = program_bytes;
    bad_reaction[6U] = std::byte{15};
    PORTEMON_CHECK(!producer::follower::decode_program(bad_reaction, 52U));
    auto bad_continuation = program_bytes;
    put_u16(bad_continuation, 0x2CU, 1024U);
    PORTEMON_CHECK(!producer::follower::decode_program(bad_continuation, 52U));
    auto bad_accessory = program_bytes;
    bad_accessory[0x32U] = std::byte{101};
    PORTEMON_CHECK(!producer::follower::decode_program(bad_accessory, 52U));
    auto bad_leaf = program_bytes;
    bad_leaf[0x33U] = std::byte{6};
    PORTEMON_CHECK(!producer::follower::decode_program(bad_leaf, 52U));
    PORTEMON_CHECK(!producer::follower::decode_program(
        std::span<const std::byte>(program_bytes).first(51U), 52U));

    // Motion records decode signed offsets until the 0xFF terminator.
    std::vector<std::byte> motion_bytes(80U, std::byte{0});
    const auto record = bytes_of({2U, 7U, 0xFEU, 3U, 0x81U, 1U, 0xAAU, 0x55U});
    std::copy(record.begin(), record.end(), motion_bytes.begin());
    motion_bytes[8U] = std::byte{0xFF};
    auto motion = producer::follower::decode_motion(motion_bytes, 80U);
    PORTEMON_CHECK(motion);
    if (motion && motion.value().size() == 1U) {
        const producer::follower::MotionRecord& decoded = motion.value()[0];
        PORTEMON_CHECK(decoded.facing == 2U);
        PORTEMON_CHECK(decoded.ticks == 7U);
        PORTEMON_CHECK(decoded.x == -0.125);
        PORTEMON_CHECK(decoded.y == 0.1875);
        PORTEMON_CHECK(decoded.z == -127.0 / 16.0);
        PORTEMON_CHECK(decoded.sound);
    }
    PORTEMON_CHECK(!producer::follower::decode_motion(
        std::span<const std::byte>(motion_bytes).first(79U), 80U));
}

void queued_source_inspection_cancellation_releases_its_source_owner() {
    auto accounting = std::make_shared<storage::ByteAccounting>();
    auto created = storage::BufferBuilder::create(4, accounting, storage::ByteCategory::source);
    PORTEMON_CHECK(created);
    if (!created)
        return;
    const std::array<std::byte, 4> bytes{std::byte{1}, std::byte{2}, std::byte{3}, std::byte{4}};
    PORTEMON_CHECK(created.value().append(bytes));
    auto sealed = std::move(created).value().seal();
    PORTEMON_CHECK(sealed);
    if (!sealed)
        return;
    auto source = std::make_shared<const rom::VerifiedSource>(std::move(sealed).value());
    std::weak_ptr<const rom::VerifiedSource> source_lifetime = source;
    auto state = std::make_shared<rom::SourceInspectionState>();
    producer::JobExecutor executor(1, 2);
    PORTEMON_CHECK(accounting->get(storage::ByteCategory::source) > 0);

    const bool cancelled = producer::JobExecutorTestAccess::cancel_queued_inspection(
        executor, state, std::move(source));
    PORTEMON_CHECK(cancelled);
    PORTEMON_CHECK(source_lifetime.expired());
    PORTEMON_CHECK(accounting->get(storage::ByteCategory::source) == 0);
    {
        std::lock_guard lock(state->mutex);
        PORTEMON_CHECK(state->state == "cancelled");
        PORTEMON_CHECK(!state->result.has_value());
    }
    executor.shutdown();
}

void executor_shutdown_settles_queued_source_inspection_owners() {
    auto accounting = std::make_shared<storage::ByteAccounting>();
    auto created = storage::BufferBuilder::create(4, accounting, storage::ByteCategory::source);
    PORTEMON_CHECK(created);
    if (!created)
        return;
    const std::array<std::byte, 4> bytes{std::byte{4}, std::byte{3}, std::byte{2}, std::byte{1}};
    PORTEMON_CHECK(created.value().append(bytes));
    auto sealed = std::move(created).value().seal();
    PORTEMON_CHECK(sealed);
    if (!sealed)
        return;
    auto source = std::make_shared<const rom::VerifiedSource>(std::move(sealed).value());
    std::weak_ptr<const rom::VerifiedSource> source_lifetime = source;
    auto state = std::make_shared<rom::SourceInspectionState>();
    producer::JobExecutor executor(1, 2);
    const bool queued = producer::JobExecutorTestAccess::queue_source_inspection(
        executor, state, std::move(source), accounting);
    PORTEMON_CHECK(queued);
    if (!queued)
        return;
    PORTEMON_CHECK(!source_lifetime.expired());
    executor.shutdown();

    PORTEMON_CHECK(source_lifetime.expired());
    PORTEMON_CHECK(accounting->get(storage::ByteCategory::source) == 0);
    {
        std::lock_guard lock(state->mutex);
        PORTEMON_CHECK(state->state == "failed");
        PORTEMON_CHECK(!state->result.has_value());
        PORTEMON_CHECK(state->error.has_value());
    }
}

void running_source_inspection_cancellation_discards_its_completion() {
    auto state = std::make_shared<rom::SourceInspectionState>();
    state->in_flight = true;
    state->state = "running";
    auto executor = std::make_shared<producer::JobExecutor>(1, 2);
    std::weak_ptr<producer::JobExecutor> executor_owner = executor;
    std::weak_ptr<rom::SourceInspectionState> state_owner = state;
    producer::InspectionTicket ticket(state, [executor_owner, state_owner] {
        auto owner = executor_owner.lock();
        auto inspection = state_owner.lock();
        return owner != nullptr && inspection != nullptr &&
               owner->cancel_source_inspection(inspection);
    });

    PORTEMON_CHECK(ticket.status().state == "running");
    PORTEMON_CHECK(ticket.cancel());
    {
        std::lock_guard lock(state->mutex);
        PORTEMON_CHECK(state->state == "running");
        PORTEMON_CHECK(state->cancellation_requested);
        PORTEMON_CHECK(!state->result.has_value());
    }
    producer::JobExecutorTestAccess::publish_inspection_completion(*executor, state);
    eventually([&] { return ticket.status().state != "running"; });
    PORTEMON_CHECK(ticket.status().state == "cancelled");
    {
        std::lock_guard lock(state->mutex);
        PORTEMON_CHECK(!state->result.has_value());
    }
    executor->shutdown();
}

void follower_reaction_pattern_uses_cumulative_source_durations() {
    const std::array<std::byte, 8> base{std::byte{1}, std::byte{0}, std::byte{0}, std::byte{0},
                                        std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}};
    const std::array<std::byte, 12> reaction{
        std::byte{2}, std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0},
        std::byte{2}, std::byte{0}, std::byte{0}, std::byte{1}, std::byte{0}, std::byte{0}};
    const std::array<std::string, 2> textures{"base", "spark"};
    const std::array<std::string, 1> palettes{"palette"};
    auto clip = producer::field_effects::compile_follower_reaction_pattern(base, reaction, "mat0",
                                                                           textures, palettes);
    PORTEMON_CHECK(clip);
    if (clip) {
        PORTEMON_CHECK(clip.value().name == "follower-reaction-pattern");
        PORTEMON_CHECK(clip.value().frame_count == 3);
        PORTEMON_CHECK(clip.value().targets.size() == 1);
        PORTEMON_CHECK(clip.value().targets.front().name == "mat0");
        PORTEMON_CHECK(clip.value().targets.front().keys.size() == 2);
        PORTEMON_CHECK(clip.value().targets.front().keys[0].frame == 0);
        PORTEMON_CHECK(clip.value().targets.front().keys[1].frame == 1);
        PORTEMON_CHECK(clip.value().targets.front().keys[1].texture_index == 1);
    }
}

void building_model_key_matches_map_identity_for_static_descriptors() {
    const auto descriptor = literal_table(
        {{producer::LiteralKey{std::string("schema")},
          producer::LiteralValue{std::string("g4-model-v7")}},
         {producer::LiteralKey{std::string("key")},
          producer::LiteralValue{std::string("field-effect:temporary")}},
         {producer::LiteralKey{std::string("memberId")}, producer::LiteralValue{37.0}},
         {producer::LiteralKey{std::string("kind")}, producer::LiteralValue{std::string("static")}},
         {producer::LiteralKey{std::string("batches")}, literal_table({})},
         {producer::LiteralKey{std::string("materials")}, literal_table({})}});
    const auto key = producer::model::building_model_key("indoor", 37, descriptor);
    PORTEMON_CHECK(key);
    if (!key)
        return;
    const auto identity = literal_table(
        {{producer::LiteralKey{std::string("schema")},
          producer::LiteralValue{std::string("g4-model-v7")}},
         {producer::LiteralKey{std::string("memberId")}, producer::LiteralValue{37.0}},
         {producer::LiteralKey{std::string("kind")}, producer::LiteralValue{std::string("static")}},
         {producer::LiteralKey{std::string("batches")}, literal_table({})},
         {producer::LiteralKey{std::string("materials")}, literal_table({})}});
    auto encoded = codec::encode_lua_data(identity);
    PORTEMON_CHECK(encoded);
    if (encoded) {
        const auto bytes = std::as_bytes(std::span(encoded.value().data(), encoded.value().size()));
        const std::string expected = "indoor:37:" + codec::sha1_hex(bytes).substr(0, 12);
        PORTEMON_CHECK(key.value() == expected);
        const auto key_without_descriptor_key =
            producer::model::building_model_key("indoor", 37, identity);
        PORTEMON_CHECK(key_without_descriptor_key &&
                       key_without_descriptor_key.value() == key.value());
    }
    PORTEMON_CHECK(!producer::model::building_model_key("indoor", 65536, descriptor));
}

void building_animation_list_preserves_header_and_resource_order() {
    std::array<std::byte, 0x18> bytes{};
    bytes[0] = std::byte{1};
    bytes[1] = std::byte{8};
    bytes[2] = std::byte{2};
    bytes[3] = std::byte{3};
    bytes[4] = std::byte{4};
    const auto u32le = [&bytes](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    u32le(8, 13);
    u32le(12, 0);
    u32le(16, 0xffffffffU);
    u32le(20, 99);
    auto decoded = producer::model::decode_build_model_animation_list(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        const std::vector<std::uint32_t> expected_ids{13, 0};
        PORTEMON_CHECK(decoded.value().resource_ids == expected_ids);
        PORTEMON_CHECK(decoded.value().registration == 1);
        PORTEMON_CHECK(decoded.value().policy == 8);
        PORTEMON_CHECK(decoded.value().control == 2);
        PORTEMON_CHECK(decoded.value().area_gate == 3);
        PORTEMON_CHECK(decoded.value().door_sound_type == 4);
        PORTEMON_CHECK(decoded.value().banded);
    }
    bytes[0] = std::byte{0xff};
    bytes[1] = std::byte{0xff};
    decoded = producer::model::decode_build_model_animation_list(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded)
        PORTEMON_CHECK(decoded.value().resource_ids.empty());
    PORTEMON_CHECK(!producer::model::decode_build_model_animation_list(
        std::span<const std::byte>(bytes).first(0x17)));
}

using producer::InputKey;
using producer::InputValue;

InputValue table(std::vector<InputKey> keys, std::vector<InputValue> values) {
    auto result = InputValue::table(std::move(keys), std::move(values));
    PORTEMON_CHECK(result);
    return std::move(result).value();
}

template <typename... Values> InputValue record(std::vector<InputKey> keys, Values&&... values) {
    std::vector<InputValue> fields;
    fields.reserve(sizeof...(Values));
    (fields.push_back(std::forward<Values>(values)), ...);
    return table(std::move(keys), std::move(fields));
}

InputValue field(std::string key, InputValue value) {
    std::vector<InputValue> values;
    values.push_back(std::move(value));
    return table({InputKey{std::move(key)}}, std::move(values));
}

storage::ImmutableBuffer bytes(std::string_view source) {
    auto created = storage::BufferBuilder::create(source.size());
    PORTEMON_CHECK(created);
    if (!created)
        return {};
    auto builder = std::move(created).value();
    const auto appended = builder.append(std::as_bytes(std::span(source)));
    PORTEMON_CHECK(appended);
    if (!appended)
        return {};
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : storage::ImmutableBuffer{};
}

producer::LiteralValue literal_table(std::vector<producer::LiteralEntry> entries) {
    auto owner = std::make_shared<producer::LiteralValue::Table>();
    owner->entries = std::move(entries);
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(owner))};
}

producer::LiteralValue literal_array(std::vector<producer::LiteralValue> values) {
    std::vector<producer::LiteralEntry> entries;
    entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        entries.push_back({producer::LiteralKey{static_cast<std::int64_t>(index + 1U)},
                           std::move(values[index])});
    return literal_table(std::move(entries));
}

const producer::LiteralValue* literal_field(const producer::LiteralValue& value,
                                            std::string_view key) {
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || !*table)
        return nullptr;
    for (const producer::LiteralEntry& entry : (*table)->entries) {
        const auto* name = std::get_if<std::string>(&entry.key.value);
        if (name != nullptr && *name == key)
            return &entry.value;
    }
    return nullptr;
}

producer::Profile profile_with(producer::Operation operation) {
    producer::Profile profile;
    profile.version_id = "synthetic-version";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families.push_back(
        producer::Family{"fixture", std::move(operation), producer::JobSize::normal});
    return profile;
}

producer::EmitBytes byte_operation(storage::ImmutableBuffer source,
                                   std::string path = "data/generated/fixture.bin") {
    return producer::EmitBytes{std::move(source), producer::FileOutput{std::move(path)}};
}

class TestHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<std::monostate> submit(producer::IoToken, producer::IoRequest) override {
        return Result<std::monostate>::failure(
            Error{ErrorCode::terminal, "unexpected operation-test host request"});
    }
    std::vector<producer::IoCompletion> drain(std::size_t) override { return {}; }
    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }
};

void profile_identity_tests() {
    auto original_bytes = bytes("payload");
    auto original = profile_with(byte_operation(original_bytes));
    auto first = producer::validate_profile(original);
    PORTEMON_CHECK(first);
    if (!first)
        return;

    auto relocated = profile_with(byte_operation(bytes("payload")));
    auto same = producer::validate_profile(relocated);
    PORTEMON_CHECK(same);
    if (same) {
        PORTEMON_CHECK(same.value().producer_id == first.value().producer_id);
        PORTEMON_CHECK(same.value().generation_id == first.value().generation_id);
    }

    auto changed_input = profile_with(byte_operation(bytes("payload!")));
    auto changed_input_identity = producer::validate_profile(changed_input);
    PORTEMON_CHECK(changed_input_identity);
    if (changed_input_identity) {
        PORTEMON_CHECK(changed_input_identity.value().producer_id != first.value().producer_id);
        PORTEMON_CHECK(changed_input_identity.value().generation_id != first.value().generation_id);
    }

    auto changed_destination =
        profile_with(byte_operation(bytes("payload"), "data/generated/relocated.bin"));
    auto changed_destination_identity = producer::validate_profile(changed_destination);
    PORTEMON_CHECK(changed_destination_identity);
    if (changed_destination_identity) {
        PORTEMON_CHECK(changed_destination_identity.value().producer_id !=
                       first.value().producer_id);
    }

    // The embedded native contract subset is strict: unknown domains,
    // unknown fields, and missing native fields all reject the profile.
    auto changed_definition = original;
    auto definitions = std::make_shared<producer::LiteralValue::Table>();
    definitions->entries.push_back(
        producer::LiteralEntry{producer::LiteralKey{std::string("schema")},
                               producer::LiteralValue{std::string("changed")}});
    changed_definition.asset_contract.definitions =
        producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(definitions))};
    PORTEMON_CHECK(!producer::validate_profile(changed_definition));

    const auto* valid_table =
        std::get_if<producer::LiteralValue::TableOwner>(&original.asset_contract.definitions.value);
    PORTEMON_CHECK(valid_table != nullptr && *valid_table != nullptr);
    if (valid_table != nullptr && *valid_table != nullptr) {
        auto with_extra = original;
        auto extra_entries = std::make_shared<producer::LiteralValue::Table>(**valid_table);
        auto extra_domain = std::make_shared<producer::LiteralValue::Table>();
        extra_domain->entries.push_back(
            producer::LiteralEntry{producer::LiteralKey{std::string("schema")},
                                   producer::LiteralValue{std::string("unexpected")}});
        extra_entries->entries.push_back(producer::LiteralEntry{
            producer::LiteralKey{std::string("unexpected")},
            producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(extra_domain))}});
        with_extra.asset_contract.definitions =
            producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(extra_entries))};
        PORTEMON_CHECK(!producer::validate_profile(with_extra));

        auto with_missing = original;
        auto missing_entries = std::make_shared<producer::LiteralValue::Table>(**valid_table);
        missing_entries->entries.erase(missing_entries->entries.begin());
        with_missing.asset_contract.definitions =
            producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(missing_entries))};
        PORTEMON_CHECK(!producer::validate_profile(with_missing));
    }

    auto invalid_path = profile_with(byte_operation(bytes("payload"), "data/generated/../bad"));
    const auto invalid_path_result = producer::validate_profile(invalid_path);
    PORTEMON_CHECK(!invalid_path_result);
    if (!invalid_path_result) {
        PORTEMON_CHECK(invalid_path_result.error().code == ErrorCode::invalid_input);
    }

    auto invalid_identity = original;
    invalid_identity.rom_sha1[0] = 'A';
    PORTEMON_CHECK(!producer::validate_profile(invalid_identity));

    auto mismatched_contract = original;
    mismatched_contract.asset_contract.source_digest[0] =
        mismatched_contract.asset_contract.source_digest[0] == '0' ? '1' : '0';
    PORTEMON_CHECK(!producer::validate_profile(mismatched_contract));

    auto duplicate = original;
    duplicate.families.push_back(duplicate.families.front());
    PORTEMON_CHECK(!producer::validate_profile(duplicate));

    auto null_bytes = profile_with(byte_operation({}));
    PORTEMON_CHECK(!producer::validate_profile(null_bytes));

    producer::Producer producer(std::make_shared<TestHostIo>());
    auto active = producer.select(profile_with(byte_operation(bytes("active"))), std::nullopt,
                                  producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(active);
    if (active) {
        auto rejected = producer.select(invalid_path, std::nullopt, producer::Mode::interactive,
                                        producer::Restore{});
        PORTEMON_CHECK(!rejected);
        PORTEMON_CHECK(!active.value()->status().retired);
    }
    PORTEMON_CHECK(producer.shutdown());
}

void startup_loader_decode_rejects_invalid_subjects() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto arr = [](std::vector<InputValue> values) {
        std::vector<InputKey> keys;
        keys.reserve(values.size());
        for (std::size_t index = 0; index < values.size(); ++index)
            keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
        return table(std::move(keys), std::move(values));
    };
    const auto shift_rows = [&]() {
        std::vector<InputValue> rows;
        for (const char* direction : {"north", "south", "west", "east"}) {
            rows.push_back(record({std::string("direction"), std::string("x"), std::string("z")},
                                  InputValue::string(direction), num(0), num(0)));
        }
        return arr(std::move(rows));
    };
    const auto subject_row = [&num](const std::string& key, double sprite_id) {
        return record({std::string("key"), std::string("spriteId")}, InputValue::string(key),
                      num(sprite_id));
    };
    const auto make_sources = [&num]() {
        return record({std::string("overlay"), std::string("models"), std::string("statics")},
                      record({std::string("kind"), std::string("cpu"), std::string("overlayId")},
                             InputValue::string("overlay"), InputValue::string("arm9"), num(1)),
                      record({std::string("kind"), std::string("path")},
                             InputValue::string("rom_file"), InputValue::string("a/0/8/1")),
                      record({std::string("kind"), std::string("path")},
                             InputValue::string("rom_file"), InputValue::string("a/1/0/3")));
    };
    const auto make_parameters = [&](std::vector<InputValue> subjects) {
        std::vector<InputValue> idle_modes;
        idle_modes.push_back(record({std::string("family"), std::string("mode")}, num(16),
                                    InputValue::string("animated")));
        std::vector<InputValue> gesture_rows;
        gesture_rows.push_back(
            record({std::string("rangeIndex"), std::string("name"), std::string("displayOffset")},
                   num(2), InputValue::string("legend_flap"),
                   record({std::string("x"), std::string("y"), std::string("z")}, num(0), num(0),
                          num(0))));
        std::vector<InputValue> gesture_groups;
        gesture_groups.push_back(record({std::string("key"), std::string("gestures")},
                                        InputValue::string("13:17"), arr(std::move(gesture_rows))));
        std::vector<InputValue> directions;
        for (const char* direction : {"north", "south", "west", "east"})
            directions.push_back(InputValue::string(direction));
        std::vector<InputValue> legend_keys;
        legend_keys.push_back(InputValue::string("13:17"));
        const auto archive_info = [&num]() {
            return record({std::string("symbol"), std::string("alias"), std::string("narcId")},
                          InputValue::string("symbol"), InputValue::string("alias"), num(0));
        };
        return record({std::string("graphicsAddress"),
                       std::string("expectedRecordCount"),
                       std::string("expectedTerminatorOffset"),
                       std::string("descriptorsAddress"),
                       std::string("descriptorCount"),
                       std::string("modelKeysAddress"),
                       std::string("timelineKeysAddress"),
                       std::string("effectFlagsAddress"),
                       std::string("effectFlagsCount"),
                       std::string("staticDescriptor"),
                       std::string("staticTableAddress"),
                       std::string("staticTableCount"),
                       std::string("reflectionMemberId"),
                       std::string("directionOrder"),
                       std::string("legendBirdKeys"),
                       std::string("pivotX"),
                       std::string("pivotY"),
                       std::string("modelOffsetX"),
                       std::string("modelOffsetY"),
                       std::string("modelOffsetZ"),
                       std::string("followerDisplayOffset"),
                       std::string("billboardMode"),
                       std::string("mirrorEastWest"),
                       std::string("sourceUnitsPerTile"),
                       std::string("largeModelKey"),
                       std::string("idleModes"),
                       std::string("gestureBindings"),
                       std::string("facingShiftsLarge"),
                       std::string("facingShiftsStandard"),
                       std::string("subjects"),
                       std::string("modelsInfo"),
                       std::string("staticsInfo")},
                      num(0x02200000), num(901), num(3608), num(0x02201000), num(24),
                      num(0x02202000), num(0x02203000), num(0x02204000), num(10), num(63),
                      num(0x02208E30), num(12), num(35), arr(std::move(directions)),
                      arr(std::move(legend_keys)), num(0.5), num(1), num(0), num(0), num(6),
                      num(-0.125), InputValue::string("cameraFacingFull"),
                      InputValue::boolean(false), num(16), num(0), arr(std::move(idle_modes)),
                      arr(std::move(gesture_groups)), shift_rows(), shift_rows(),
                      arr(std::move(subjects)), archive_info(), archive_info());
    };
    const auto make_outputs = [](const std::string& directory) {
        return record({std::string("atlases")},
                      record({std::string("kind"), std::string("directory"), std::string("suffix")},
                             InputValue::string("key"), InputValue::string(directory),
                             InputValue::string(".g4im")));
    };
    const std::string directory = "assets/generated/startup/loader/subjects/";
    std::vector<InputValue> one_subject;
    one_subject.push_back(subject_row("heroes/ethan", 0));
    auto decoded = producer::decode_operation("hgss.startup_loader_visuals", make_sources(),
                                              make_parameters(std::move(one_subject)),
                                              make_outputs(directory));
    PORTEMON_CHECK(decoded);
    if (decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::FieldActorLoaderVisualsOperation>(decoded.value()));

    std::vector<InputValue> duplicate_subjects;
    duplicate_subjects.push_back(subject_row("heroes/ethan", 0));
    duplicate_subjects.push_back(subject_row("heroes/ethan", 97));
    PORTEMON_CHECK(!producer::decode_operation("hgss.startup_loader_visuals", make_sources(),
                                               make_parameters(std::move(duplicate_subjects)),
                                               make_outputs(directory)));

    std::vector<InputValue> escaping_subjects;
    escaping_subjects.push_back(subject_row("../escape", 0));
    PORTEMON_CHECK(!producer::decode_operation("hgss.startup_loader_visuals", make_sources(),
                                               make_parameters(std::move(escaping_subjects)),
                                               make_outputs(directory)));

    std::vector<InputValue> trailing_subjects;
    trailing_subjects.push_back(subject_row("heroes/", 0));
    PORTEMON_CHECK(!producer::decode_operation("hgss.startup_loader_visuals", make_sources(),
                                               make_parameters(std::move(trailing_subjects)),
                                               make_outputs(directory)));

    PORTEMON_CHECK(!producer::decode_operation("hgss.startup_loader_visuals", make_sources(),
                                               make_parameters({}), make_outputs(directory)));

    std::vector<InputValue> valid_subjects;
    valid_subjects.push_back(subject_row("heroes/ethan", 0));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.startup_loader_visuals", make_sources(), make_parameters(std::move(valid_subjects)),
        make_outputs("assets/generated/startup/elsewhere/")));
}

void intro_resdat_screen_animation_decode_rejects() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto arr = [](std::vector<InputValue> values) {
        std::vector<InputKey> keys;
        keys.reserve(values.size());
        for (std::size_t index = 0; index < values.size(); ++index)
            keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
        return table(std::move(keys), std::move(values));
    };
    const auto member_ref = [&num](const char* path, double member_id) {
        return record({std::string("kind"), std::string("path"), std::string("memberId")},
                      InputValue::string("narc_member"), InputValue::string(path), num(member_id));
    };
    const auto bytes_source = [](const std::string& content) {
        auto data = InputValue::bytes(bytes(content));
        PORTEMON_CHECK(data);
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      std::move(data).value());
    };
    const auto append_u32 = [](std::string& out, std::uint32_t value) {
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            out.push_back(static_cast<char>((value >> shift) & 0xffU));
    };
    const auto append_u16 = [](std::string& out, std::uint16_t value) {
        out.push_back(static_cast<char>(value & 0xffU));
        out.push_back(static_cast<char>((value >> 8U) & 0xffU));
    };
    const auto list_bytes = [&append_u32](bool duplicate, std::uint32_t compressed) {
        std::string out;
        append_u32(out, duplicate ? 2U : 1U);
        const auto record_row = [&out, &append_u32](std::uint32_t object_id,
                                                    std::uint32_t compressed_flag) {
            append_u32(out, 120U);
            append_u32(out, 0U);
            append_u32(out, compressed_flag);
            append_u32(out, object_id);
            append_u32(out, 1U);
            append_u32(out, 1U);
        };
        record_row(1U, compressed);
        if (duplicate)
            record_row(1U, 0U);
        append_u32(out, 0xFFFFFFFEU);
        for (int index = 0; index < 5; ++index)
            append_u32(out, 0U);
        return out;
    };
    const auto header_bytes = [&append_u32]() {
        std::string out;
        for (const std::uint32_t id : {1U, 1U, 1U, 1U}) {
            append_u32(out, id);
        }
        for (int index = 0; index < 4; ++index)
            append_u32(out, 0U);
        for (const std::uint32_t id : {2U, 3U, 4U, 5U}) {
            append_u32(out, id);
        }
        for (int index = 0; index < 4; ++index)
            append_u32(out, 0U);
        return out;
    };
    const auto narc_bytes = [&append_u32, &append_u16]() {
        std::string out = "NARC";
        append_u16(out, 0xFEFFU);
        append_u16(out, 0x0100U);
        append_u32(out, 72U);
        append_u16(out, 16U);
        append_u16(out, 2U);
        out += "BTAF";
        append_u32(out, 44U);
        append_u16(out, 4U);
        append_u16(out, 0U);
        for (std::uint32_t index = 0; index < 4U; ++index) {
            append_u32(out, index);
            append_u32(out, index + 1U);
        }
        out += "GMIF";
        append_u32(out, 12U);
        out += std::string(4U, '\0');
        return out;
    };
    const auto resdat_sources = [&](const std::string& character_list) {
        const std::string list = list_bytes(false, 0U);
        return record({std::string("characterList"), std::string("paletteList"),
                       std::string("cellList"), std::string("animationList"), std::string("header"),
                       std::string("archive")},
                      bytes_source(character_list), bytes_source(list), bytes_source(list),
                      bytes_source(list), bytes_source(header_bytes()), bytes_source(narc_bytes()));
    };
    const auto resdat_parameters = [&](bool absolute, const char* engine, bool with_override,
                                       bool union_canvas, const char* empty_cell) {
        std::vector<InputKey> sequence_fields;
        sequence_fields.push_back(InputKey{std::string("sequenceId")});
        std::vector<InputValue> sequence_values;
        sequence_values.push_back(num(0));
        if (with_override) {
            sequence_fields.push_back(InputKey{std::string("paletteOverride")});
            sequence_values.push_back(num(1));
        }
        sequence_fields.push_back(InputKey{std::string("name")});
        sequence_values.push_back(InputValue::string("gender_male"));
        InputValue sequence = table(std::move(sequence_fields), std::move(sequence_values));
        std::vector<InputKey> parameter_fields;
        parameter_fields.push_back(InputKey{std::string("setIndex")});
        parameter_fields.push_back(InputKey{std::string("expectedNarcId")});
        parameter_fields.push_back(InputKey{std::string("sequences")});
        parameter_fields.push_back(InputKey{std::string("projectRecords")});
        parameter_fields.push_back(InputKey{std::string("unionCanvas")});
        std::vector<InputValue> parameter_values;
        parameter_values.push_back(num(1));
        parameter_values.push_back(num(120));
        std::vector<InputValue> sequence_list;
        sequence_list.push_back(std::move(sequence));
        parameter_values.push_back(arr(std::move(sequence_list)));
        parameter_values.push_back(InputValue::boolean(true));
        parameter_values.push_back(InputValue::boolean(union_canvas));
        if (absolute) {
            parameter_fields.push_back(InputKey{std::string("absolutePalette")});
            parameter_values.push_back(record({std::string("engine"), std::string("paletteNumber")},
                                              InputValue::string(engine), num(0)));
        }
        if (empty_cell != nullptr) {
            parameter_fields.push_back(InputKey{std::string("emptyCell")});
            parameter_values.push_back(InputValue::string(empty_cell));
        }
        return table(std::move(parameter_fields), std::move(parameter_values));
    };
    const auto resdat_outputs = [&num]() {
        return record(
            {std::string("frames")},
            record({std::string("kind"), std::string("directory"), std::string("separator"),
                    std::string("suffix"), std::string("minDigits"), std::string("idBase")},
                   InputValue::string("id"), InputValue::string("assets/generated/intro/"),
                   InputValue::string("-"), InputValue::string(".g4im"), num(1), num(1)));
    };
    auto resdat_decoded = producer::decode_operation(
        "nitro.g2d.resdat_frames", resdat_sources(list_bytes(false, 0U)),
        resdat_parameters(true, "sub", false, true, nullptr), resdat_outputs());
    PORTEMON_CHECK(resdat_decoded);
    if (resdat_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::G2dResdatFramesOperation>(resdat_decoded.value()));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.resdat_frames", resdat_sources(list_bytes(false, 0U)),
        resdat_parameters(true, "sub", true, true, nullptr), resdat_outputs()));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.resdat_frames", resdat_sources(list_bytes(false, 0U)),
        resdat_parameters(true, "middle", false, true, nullptr), resdat_outputs()));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.resdat_frames", resdat_sources(list_bytes(false, 0U)),
        resdat_parameters(true, "sub", false, true, "transparent_pixel"), resdat_outputs()));

    const auto exec_resdat = [&](const std::string& character_list) {
        auto decoded = producer::decode_operation(
            "nitro.g2d.resdat_frames", resdat_sources(character_list),
            resdat_parameters(false, "", false, false, nullptr), resdat_outputs());
        PORTEMON_CHECK(decoded);
        if (!decoded)
            return false;
        // Duplicate object ids, an invalid compressed flag, and a
        // truncated list (no sentinel row) all fail at exec record
        // parsing; the valid archive and header isolate the list parse.
        return producer::execute_operation(std::move(decoded).value(),
                                           producer::JobRef{"fixture", ""}, {}, {})
            .has_value();
    };
    PORTEMON_CHECK(!exec_resdat(list_bytes(true, 0U)));
    PORTEMON_CHECK(!exec_resdat(list_bytes(false, 2U)));
    PORTEMON_CHECK(!exec_resdat(list_bytes(false, 0U).substr(0, 12U)));

    const auto screen_parameters = [&](bool alpha_crop, bool gradient) {
        return record({std::string("transparentZero"), std::string("backdrop"),
                       std::string("alphaCropUnion"), std::string("gradientReduce")},
                      InputValue::boolean(true), InputValue::boolean(false),
                      InputValue::boolean(alpha_crop), InputValue::boolean(gradient));
    };
    const auto screen_frames_outputs = [&num]() {
        return record({std::string("frames")},
                      record({std::string("kind"), std::string("directory"), std::string("suffix"),
                              std::string("minDigits"), std::string("idBase")},
                             InputValue::string("id"),
                             InputValue::string("assets/generated/intro/oak-"),
                             InputValue::string(".g4im"), num(1), num(1)));
    };
    const auto screen_file_outputs = []() {
        return record({std::string("image")},
                      record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                             InputValue::string("assets/generated/intro/background.g4im")));
    };
    const auto two_characters = [&]() {
        std::vector<InputValue> characters;
        characters.push_back(member_ref("a/1/2/0", 22));
        characters.push_back(member_ref("a/1/2/0", 23));
        return characters;
    };
    const auto frames_sources =
        record({std::string("characters"), std::string("palette"), std::string("screen")},
               arr(two_characters()), member_ref("a/1/2/0", 16), member_ref("a/1/2/0", 9));
    auto screen_decoded =
        producer::decode_operation("nitro.g2d.screen", frames_sources,
                                   screen_parameters(true, false), screen_frames_outputs());
    PORTEMON_CHECK(screen_decoded);
    if (screen_decoded)
        PORTEMON_CHECK(std::holds_alternative<producer::G2dScreen>(screen_decoded.value()));
    const auto both_character_sources = record({std::string("character"), std::string("characters"),
                                                std::string("palette"), std::string("screen")},
                                               member_ref("a/1/2/0", 22), arr(two_characters()),
                                               member_ref("a/1/2/0", 16), member_ref("a/1/2/0", 9));
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", both_character_sources,
                                               screen_parameters(true, false),
                                               screen_frames_outputs()));
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", frames_sources,
                                               screen_parameters(true, true),
                                               screen_frames_outputs()));
    const auto single_sources =
        record({std::string("character"), std::string("palette"), std::string("screen")},
               member_ref("a/1/2/0", 0), member_ref("a/1/2/0", 1), member_ref("a/1/2/0", 3));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.screen", single_sources, screen_parameters(true, false), screen_file_outputs()));
    auto gradient_decoded = producer::decode_operation(
        "nitro.g2d.screen", single_sources, screen_parameters(false, true), screen_file_outputs());
    PORTEMON_CHECK(gradient_decoded);

    const auto animation_sources = record({std::string("character"), std::string("palette"),
                                           std::string("cells"), std::string("animation")},
                                          member_ref("a/0/3/1", 10), member_ref("a/0/3/1", 1),
                                          member_ref("a/0/3/1", 12), member_ref("a/0/3/1", 14));
    const auto animation_outputs = [&num]() {
        return record({std::string("frames")},
                      record({std::string("kind"), std::string("directory"), std::string("suffix"),
                              std::string("minDigits"), std::string("idBase")},
                             InputValue::string("id"),
                             InputValue::string("assets/generated/intro/naming_male-"),
                             InputValue::string(".g4im"), num(1), num(1)));
    };
    const auto animation_parameters = [&](bool union_canvas, const char* empty_cell) {
        std::vector<InputKey> fields{InputKey{std::string("sequenceId")},
                                     InputKey{std::string("paletteOverride")},
                                     InputKey{std::string("unionCanvas")}};
        std::vector<InputValue> values;
        values.push_back(num(48));
        values.push_back(num(9));
        values.push_back(InputValue::boolean(union_canvas));
        if (empty_cell != nullptr) {
            fields.push_back(InputKey{std::string("emptyCell")});
            values.push_back(InputValue::string(empty_cell));
        }
        return table(std::move(fields), std::move(values));
    };
    auto animation_decoded =
        producer::decode_operation("nitro.g2d.animation", animation_sources,
                                   animation_parameters(true, nullptr), animation_outputs());
    PORTEMON_CHECK(animation_decoded);
    if (animation_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::G2dAnimationOperation>(animation_decoded.value()));
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.animation", animation_sources,
                                               animation_parameters(true, "transparent_pixel"),
                                               animation_outputs()));
}

void ending_blank_and_picture_script_decode_rejects() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto member_ref = [&num](const char* path, double member_id) {
        return record({std::string("kind"), std::string("path"), std::string("memberId")},
                      InputValue::string("narc_member"), InputValue::string(path), num(member_id));
    };
    const auto animation_sources = record({std::string("character"), std::string("palette"),
                                           std::string("cells"), std::string("animation")},
                                          member_ref("a/2/6/3", 1), member_ref("a/2/6/3", 0),
                                          member_ref("a/2/6/3", 2), member_ref("a/2/6/3", 3));
    const auto sha1_frames_outputs = []() {
        return record({std::string("frames")},
                      record({std::string("kind"), std::string("directory"), std::string("suffix")},
                             InputValue::string("sha1_file"),
                             InputValue::string("data/generated/ending/images/"),
                             InputValue::string(".g4im")));
    };
    const auto animation_parameters = [&](const char* empty_cell, bool all_sequences,
                                          bool pixels_sha1) {
        std::vector<InputKey> fields;
        std::vector<InputValue> values;
        if (all_sequences) {
            fields.push_back(InputKey{std::string("allSequences")});
            values.push_back(InputValue::boolean(true));
        } else {
            fields.push_back(InputKey{std::string("sequenceId")});
            values.push_back(num(0));
        }
        if (empty_cell != nullptr) {
            fields.push_back(InputKey{std::string("emptyCell")});
            values.push_back(InputValue::string(empty_cell));
        }
        if (pixels_sha1) {
            fields.push_back(InputKey{std::string("pixelsSha1")});
            values.push_back(InputValue::boolean(true));
        }
        return table(std::move(fields), std::move(values));
    };
    // The blank policy decodes for the single-sequence sha1_file form
    // the ending choreography publishes.
    auto blank_decoded = producer::decode_operation("nitro.g2d.animation", animation_sources,
                                                    animation_parameters("blank", false, false),
                                                    sha1_frames_outputs());
    PORTEMON_CHECK(blank_decoded);
    if (blank_decoded) {
        const auto* operation =
            std::get_if<producer::G2dAnimationOperation>(&blank_decoded.value());
        PORTEMON_CHECK(operation != nullptr);
        if (operation != nullptr)
            PORTEMON_CHECK(operation->empty_cell == producer::G2dEmptyCellPolicy::blank);
    }
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.animation", animation_sources,
                                               animation_parameters("bogus", false, false),
                                               sha1_frames_outputs()));
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.animation", animation_sources,
                                               animation_parameters("blank", false, true),
                                               sha1_frames_outputs()));
    // Blank rejects the whole-bank form...
    const auto bank_frames_outputs = [&num]() {
        return record({std::string("frames")},
                      record({std::string("kind"), std::string("directory"), std::string("suffix"),
                              std::string("minDigits"), std::string("sequenceSeparator")},
                             InputValue::string("id"),
                             InputValue::string("assets/generated/ending/dance-"),
                             InputValue::string(".g4im"), num(1), InputValue::string("-seq-")));
    };
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.animation", animation_sources,
                                               animation_parameters("blank", true, false),
                                               bank_frames_outputs()));
    // ...and the atlas form.
    const auto atlas_outputs = []() {
        return record({std::string("atlas")},
                      record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                             InputValue::string("assets/generated/ending/atlas.g4im")));
    };
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.animation", animation_sources,
                                               animation_parameters("blank", false, false),
                                               atlas_outputs()));

    // The picture-tracks script projection is opt-in and must be true
    // when present; the absent form keeps the summary result shape.
    const auto picture_sources =
        record({std::string("metadata"), std::string("motion")},
               record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string("a/1/8/0")),
               record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string("a/0/9/0")));
    const auto picture_parameters = [&](const char* project_script) {
        std::vector<InputValue> selections;
        selections.push_back(record({std::string("key"), std::string("species")},
                                    InputValue::string("BULBASAUR"), num(1)));
        std::vector<InputKey> fields{InputKey{std::string("selections")}};
        std::vector<InputValue> values;
        values.push_back(table({std::int64_t{1}}, std::move(selections)));
        if (project_script != nullptr) {
            fields.push_back(InputKey{std::string("projectScript")});
            values.push_back(InputValue::boolean(std::string(project_script) == "true"));
        }
        return table(std::move(fields), std::move(values));
    };
    const auto no_outputs = table({}, {});
    auto script_decoded = producer::decode_operation("nitro.g2d.picture_tracks", picture_sources,
                                                     picture_parameters("true"), no_outputs);
    PORTEMON_CHECK(script_decoded);
    if (script_decoded) {
        const auto* operation =
            std::get_if<producer::PictureTracksOperation>(&script_decoded.value());
        PORTEMON_CHECK(operation != nullptr);
        if (operation != nullptr)
            PORTEMON_CHECK(operation->project_script);
    }
    auto plain_decoded = producer::decode_operation("nitro.g2d.picture_tracks", picture_sources,
                                                    picture_parameters(nullptr), no_outputs);
    PORTEMON_CHECK(plain_decoded);
    if (plain_decoded) {
        const auto* operation =
            std::get_if<producer::PictureTracksOperation>(&plain_decoded.value());
        PORTEMON_CHECK(operation != nullptr && !operation->project_script);
    }
    PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.picture_tracks", picture_sources,
                                               picture_parameters("false"), no_outputs));
}

void operation_decode_tests() {
    auto decoded_bytes = InputValue::bytes(bytes("decoded"));
    PORTEMON_CHECK(decoded_bytes);
    std::vector<InputValue> source_values;
    if (decoded_bytes)
        source_values.push_back(std::move(decoded_bytes).value());
    auto byte_source = table({std::string("bytes")}, std::move(source_values));
    std::vector<InputValue> file_values;
    file_values.push_back(InputValue::string("file"));
    file_values.push_back(InputValue::string("data/generated/decoded.bin"));
    auto file = table({std::string("kind"), std::string("path")}, std::move(file_values));
    std::vector<InputValue> output_values;
    output_values.push_back(std::move(file));
    auto output = table({std::string("file")}, std::move(output_values));
    auto parameters = table({}, {});
    auto decoded = producer::decode_operation("emit.bytes", byte_source, parameters, output);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(std::holds_alternative<producer::EmitBytes>(decoded.value()));
        if (const auto* emit = std::get_if<producer::EmitBytes>(&decoded.value())) {
            PORTEMON_CHECK(emit->bytes->bytes().size() == 7);
            PORTEMON_CHECK(emit->output.path == "data/generated/decoded.bin");
        }
    }

    auto invalid_name = producer::decode_operation("unknown", byte_source, parameters, output);
    PORTEMON_CHECK(!invalid_name);

    auto extra_bytes = InputValue::bytes(bytes("x"));
    PORTEMON_CHECK(extra_bytes);
    std::vector<InputValue> extra_values;
    if (extra_bytes)
        extra_values.push_back(std::move(extra_bytes).value());
    extra_values.push_back(InputValue::boolean(true));
    auto unknown_source_key =
        table({std::string("bytes"), std::string("extra")}, std::move(extra_values));
    auto extra = producer::decode_operation("emit.bytes", unknown_source_key, parameters, output);
    PORTEMON_CHECK(!extra);

    std::vector<InputValue> literal_values;
    literal_values.push_back(InputValue::string(std::string("line\n\0\xff", 7)));
    auto literal = table({std::string("quote\"\n")}, std::move(literal_values));
    auto lua_parameters = field("value", std::move(literal));
    std::vector<InputValue> lua_output_fields;
    lua_output_fields.push_back(InputValue::string("file"));
    lua_output_fields.push_back(InputValue::string("data/generated/decoded.lua"));
    auto lua_file = table({std::string("kind"), std::string("path")}, std::move(lua_output_fields));
    std::vector<InputValue> lua_outputs_fields;
    lua_outputs_fields.push_back(std::move(lua_file));
    auto lua_outputs = table({std::string("file")}, std::move(lua_outputs_fields));
    auto lua_sources = table({}, {});
    auto decoded_lua =
        producer::decode_operation("emit.lua_data", lua_sources, lua_parameters, lua_outputs);
    PORTEMON_CHECK(decoded_lua);
    if (decoded_lua) {
        const auto* emit = std::get_if<producer::EmitLuaData>(&decoded_lua.value());
        PORTEMON_CHECK(emit != nullptr);
        if (emit != nullptr) {
            PORTEMON_CHECK(emit->output.path == "data/generated/decoded.lua");
            const auto* owner = std::get_if<producer::LiteralValue::TableOwner>(&emit->value.value);
            PORTEMON_CHECK(owner != nullptr && *owner != nullptr);
            if (owner != nullptr && *owner != nullptr) {
                PORTEMON_CHECK((*owner)->entries.size() == 1);
                if ((*owner)->entries.size() == 1) {
                    PORTEMON_CHECK(std::get<std::string>((*owner)->entries[0].key.value) ==
                                   "quote\"\n");
                    PORTEMON_CHECK(std::get<std::string>((*owner)->entries[0].value.value) ==
                                   std::string("line\n\0\xff", 7));
                }
            }
        }
    }

    const auto rom_source = [](std::string path) {
        std::vector<InputValue> values;
        values.push_back(InputValue::string("rom_file"));
        values.push_back(InputValue::string(std::move(path)));
        return table({std::string("kind"), std::string("path")}, std::move(values));
    };
    const auto number = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    {
        const auto narc_member = [](std::string path, std::uint32_t member_id) {
            auto member = InputValue::number(static_cast<double>(member_id));
            PORTEMON_CHECK(member);
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("narc_member"));
            fields.push_back(InputValue::string(std::move(path)));
            fields.push_back(std::move(member).value());
            return table({std::string("kind"), std::string("path"), std::string("memberId")},
                         std::move(fields));
        };
        std::vector<InputValue> source_fields;
        source_fields.push_back(narc_member("data/ui/naming.narc", 2));
        source_fields.push_back(narc_member("data/ui/naming.narc", 0));
        source_fields.push_back(narc_member("data/ui/naming.narc", 4));
        auto g2d_sources =
            table({std::string("character"), std::string("palette"), std::string("screen")},
                  std::move(source_fields));
        std::vector<InputValue> parameter_fields;
        parameter_fields.push_back(InputValue::boolean(false));
        parameter_fields.push_back(InputValue::boolean(false));
        auto g2d_parameters = table({std::string("transparentZero"), std::string("backdrop")},
                                    std::move(parameter_fields));
        std::vector<InputValue> output_fields;
        output_fields.push_back(InputValue::string("file"));
        output_fields.push_back(
            InputValue::string("assets/generated/field/ui/naming-screen-base.g4im"));
        auto image_output =
            table({std::string("kind"), std::string("path")}, std::move(output_fields));
        std::vector<InputValue> image_fields;
        image_fields.push_back(std::move(image_output));
        auto g2d_outputs = table({std::string("image")}, std::move(image_fields));
        auto g2d_decoded = producer::decode_operation("nitro.g2d.screen", g2d_sources,
                                                      g2d_parameters, g2d_outputs);
        PORTEMON_CHECK(g2d_decoded);
        if (g2d_decoded) {
            const auto* screen = std::get_if<producer::G2dScreen>(&g2d_decoded.value());
            PORTEMON_CHECK(screen != nullptr);
            if (screen != nullptr) {
                PORTEMON_CHECK(screen->character_path && screen->character_path->member_id == 2U);
                PORTEMON_CHECK(screen->palette_path && screen->palette_path->member_id == 0U);
                PORTEMON_CHECK(screen->screen_path && screen->screen_path->member_id == 4U);
            }
        }
    }
    std::vector<InputValue> cell_source_values;
    for (const char* path :
         {"map_matrices.narc", "area_data.narc", "area_build_config.narc", "land_data.narc",
          "map_textures.narc", "building_textures.narc", "interior_build_models.narc",
          "interior_build_anim_list.narc", "exterior_build_models.narc",
          "exterior_build_anim_list.narc", "build_anim.narc", "field_texture_animations.narc",
          "field_area_texture_srt.narc"})
        cell_source_values.push_back(rom_source(path));
    auto cell_sources =
        table({std::string("mapMatrices"), std::string("areaData"), std::string("areaBuildConfig"),
               std::string("landData"), std::string("mapTextures"), std::string("buildingTextures"),
               std::string("interiorBuildModels"), std::string("interiorBuildAnimList"),
               std::string("exteriorBuildModels"), std::string("exteriorBuildAnimList"),
               std::string("buildAnim"), std::string("fieldTextureAnimations"),
               std::string("fieldAreaTextureSrt")},
              std::move(cell_source_values));
    const auto make_map_catalog = [&] {
        std::vector<InputValue> map_values;
        map_values.push_back(number(100));
        map_values.push_back(InputValue::string("MAP_TEST"));
        map_values.push_back(InputValue::string("100"));
        map_values.push_back(number(0));
        map_values.push_back(number(2));
        map_values.push_back(number(0));
        map_values.push_back(number(0));
        map_values.push_back(number(0));
        map_values.push_back(number(11));
        map_values.push_back(number(0));
        map_values.push_back(number(0));
        map_values.push_back(number(0));
        map_values.push_back(InputValue::string("DUMMY"));
        map_values.push_back(InputValue::string("DUMMY"));
        map_values.push_back(number(0));
        map_values.push_back(InputValue::string("TEST"));
        map_values.push_back(number(1));
        map_values.push_back(number(0));
        map_values.push_back(number(0));
        map_values.push_back(InputValue::string("JOHTO"));
        map_values.push_back(number(0));
        map_values.push_back(InputValue::string("ROUTE"));
        map_values.push_back(number(0));
        map_values.push_back(InputValue::string("walk"));
        map_values.push_back(InputValue::string("FOREST"));
        map_values.push_back(InputValue::boolean(true));
        map_values.push_back(InputValue::boolean(false));
        map_values.push_back(InputValue::boolean(true));
        map_values.push_back(InputValue::boolean(true));
        map_values.push_back(InputValue::boolean(false));
        map_values.push_back(InputValue::boolean(false));
        map_values.push_back(InputValue::boolean(false));
        auto map_record = table({std::string("id"),
                                 std::string("symbol"),
                                 std::string("mapCode"),
                                 std::string("wildEncounterMemberId"),
                                 std::string("areaDataMemberId"),
                                 std::string("moveModelBank"),
                                 std::string("worldMapX"),
                                 std::string("worldMapY"),
                                 std::string("matrixMemberId"),
                                 std::string("scriptsMemberId"),
                                 std::string("scriptHeaderMemberId"),
                                 std::string("messageMemberId"),
                                 std::string("dayMusic"),
                                 std::string("nightMusic"),
                                 std::string("eventMemberId"),
                                 std::string("mapSection"),
                                 std::string("mapSectionNativeId"),
                                 std::string("areaIcon"),
                                 std::string("momCallIntroParam"),
                                 std::string("region"),
                                 std::string("weather"),
                                 std::string("mapType"),
                                 std::string("cameraType"),
                                 std::string("followMode"),
                                 std::string("battleBackground"),
                                 std::string("bikeAllowed"),
                                 std::string("runningAllowedUnused"),
                                 std::string("escapeRopeAllowed"),
                                 std::string("flyAllowed"),
                                 std::string("outgoingCalls"),
                                 std::string("incomingCalls"),
                                 std::string("radioSignal")},
                                std::move(map_values));
        std::vector<InputValue> map_records;
        map_records.push_back(std::move(map_record));
        auto catalog = table({std::int64_t{1}}, std::move(map_records));
        return catalog;
    };
    auto catalog = make_map_catalog();
    auto cell_parameters = field("mapCatalog", std::move(catalog));
    auto output_file = [](std::string path) {
        std::vector<InputValue> values;
        values.push_back(InputValue::string("file"));
        values.push_back(InputValue::string(std::move(path)));
        return table({std::string("kind"), std::string("path")}, std::move(values));
    };
    auto output_id = [number](std::string directory, std::string suffix) {
        std::vector<InputValue> values;
        values.push_back(InputValue::string("id"));
        values.push_back(InputValue::string(std::move(directory)));
        values.push_back(InputValue::string(std::move(suffix)));
        values.push_back(number(0));
        return table({std::string("kind"), std::string("directory"), std::string("suffix"),
                      std::string("minDigits")},
                     std::move(values));
    };
    auto output_key = [](std::string directory, std::string suffix) {
        std::vector<InputValue> values;
        values.push_back(InputValue::string("key"));
        values.push_back(InputValue::string(std::move(directory)));
        values.push_back(InputValue::string(std::move(suffix)));
        return table({std::string("kind"), std::string("directory"), std::string("suffix")},
                     std::move(values));
    };
    std::vector<InputValue> cell_output_values;
    cell_output_values.push_back(output_id("data/generated/field/cells", "/cell.lua"));
    cell_output_values.push_back(output_id("data/generated/field/cells", "/collision.g4collision"));
    cell_output_values.push_back(output_id("data/generated/field/cells", "/terrain.lua"));
    cell_output_values.push_back(output_id("data/generated/field/cells", "/dependencies.lua"));
    cell_output_values.push_back(output_id("data/generated/field/cells", "/complete"));
    cell_output_values.push_back(output_key("assets/generated/maps/models/", ".g4gx"));
    cell_output_values.push_back(output_key("assets/generated/maps/texture-banks/", ".g4tx"));
    cell_output_values.push_back(output_key("data/generated/models/", ".lua"));
    auto cell_outputs =
        table({std::string("cell"), std::string("collision"), std::string("terrain"),
               std::string("dependencies"), std::string("marker"), std::string("modelBank"),
               std::string("textureBank"), std::string("model")},
              std::move(cell_output_values));
    auto field_cell =
        producer::decode_operation("hgss.field_cell", cell_sources, cell_parameters, cell_outputs);
    PORTEMON_CHECK(field_cell);
    if (field_cell) {
        PORTEMON_CHECK(std::holds_alternative<producer::FieldCellOperation>(field_cell.value()));
        const auto& decoded_cell = std::get<producer::FieldCellOperation>(field_cell.value());
        PORTEMON_CHECK(decoded_cell.cell.directory == "data/generated/field/cells");
        PORTEMON_CHECK(decoded_cell.cell.suffix == "/cell.lua");
        PORTEMON_CHECK(decoded_cell.marker.suffix == "/complete");
    }
    auto extra_cell_source = table({std::string("mapMatrices"), std::string("extra")}, [&] {
        std::vector<InputValue> values;
        values.push_back(rom_source("map_matrices.narc"));
        values.push_back(InputValue::boolean(true));
        return values;
    }());
    PORTEMON_CHECK(!producer::decode_operation("hgss.field_cell", extra_cell_source,
                                               cell_parameters, cell_outputs));
    std::vector<InputValue> mismatched_outputs;
    mismatched_outputs.push_back(output_id("data/generated/field/cells/other", "/cell.lua"));
    mismatched_outputs.push_back(output_id("data/generated/field/cells", "/collision.g4collision"));
    mismatched_outputs.push_back(output_id("data/generated/field/cells", "/terrain.lua"));
    mismatched_outputs.push_back(output_id("data/generated/field/cells", "/dependencies.lua"));
    mismatched_outputs.push_back(output_id("data/generated/field/cells", "/complete"));
    mismatched_outputs.push_back(output_key("assets/generated/maps/models/", ".g4gx"));
    mismatched_outputs.push_back(output_key("assets/generated/maps/texture-banks/", ".g4tx"));
    mismatched_outputs.push_back(output_key("data/generated/models/", ".lua"));
    auto mismatched_cell_outputs =
        table({std::string("cell"), std::string("collision"), std::string("terrain"),
               std::string("dependencies"), std::string("marker"), std::string("modelBank"),
               std::string("textureBank"), std::string("model")},
              std::move(mismatched_outputs));
    PORTEMON_CHECK(!producer::decode_operation("hgss.field_cell", cell_sources, cell_parameters,
                                               mismatched_cell_outputs));
    const producer::FieldCellOperation cell_operation{};
    std::vector<InputValue> selector_values;
    selector_values.push_back(number(11));
    selector_values.push_back(number(3));
    auto selector =
        table({std::string("matrixMemberId"), std::string("index")}, std::move(selector_values));
    PORTEMON_CHECK(producer::validate_selector(cell_operation, selector));
    PORTEMON_CHECK(!producer::validate_selector(cell_operation, table({}, {})));
    PORTEMON_CHECK(!producer::validate_selector(
        cell_operation,
        table({std::string("matrixMemberId"), std::string("index"), std::string("extra")}, [&] {
            std::vector<InputValue> values;
            values.push_back(number(11));
            values.push_back(number(3));
            values.push_back(InputValue::boolean(true));
            return values;
        }())));

    std::vector<InputValue> map_source_values;
    map_source_values.push_back(rom_source("area_data.narc"));
    auto map_sources = table({std::string("areaData")}, std::move(map_source_values));
    std::vector<InputValue> map_directory_fields;
    map_directory_fields.push_back(InputValue::string("id"));
    map_directory_fields.push_back(InputValue::string("data/generated/maps/"));
    map_directory_fields.push_back(InputValue::string(""));
    map_directory_fields.push_back(number(4));
    auto map_directory = table({std::string("kind"), std::string("directory"),
                                std::string("suffix"), std::string("minDigits")},
                               std::move(map_directory_fields));
    auto map_outputs = table({std::string("mapDirectory")}, [&] {
        std::vector<InputValue> values;
        values.push_back(std::move(map_directory));
        return values;
    }());
    const auto fog_preset = [&] {
        std::vector<InputValue> fields;
        fields.push_back(InputValue::boolean(false));
        fields.push_back(number(0));
        fields.push_back(number(0));
        fields.push_back(number(0));
        fields.push_back(number(0));
        fields.push_back(InputValue::boolean(false));
        return table({std::string("enabled"), std::string("slope"), std::string("offset"),
                      std::string("color"), std::string("alpha"), std::string("flashTable")},
                     std::move(fields));
    };
    auto fog_presets =
        table({std::int64_t{1}, std::int64_t{2}, std::int64_t{3}, std::int64_t{4}, std::int64_t{5},
               std::int64_t{6}, std::int64_t{7}, std::int64_t{8}, std::int64_t{9}, std::int64_t{10},
               std::int64_t{11}, std::int64_t{12}, std::int64_t{13}, std::int64_t{14}},
              [&] {
                  std::vector<InputValue> values;
                  for (int index = 0; index < 14; ++index)
                      values.push_back(fog_preset());
                  return values;
              }());
    auto map_parameters = table({InputKey{"mapCatalog"}, InputKey{"fogPresets"}}, [&] {
        std::vector<InputValue> values;
        values.push_back(make_map_catalog());
        values.push_back(std::move(fog_presets));
        return values;
    }());
    auto map_operation =
        producer::decode_operation("hgss.map", map_sources, map_parameters, map_outputs);
    PORTEMON_CHECK(map_operation);
    if (map_operation) {
        PORTEMON_CHECK(std::holds_alternative<producer::MapOperation>(map_operation.value()));
        PORTEMON_CHECK(
            producer::validate_selector(map_operation.value(), table({std::string("mapId")}, [&] {
                                            std::vector<InputValue> values;
                                            values.push_back(number(100));
                                            return values;
                                        }())));
        PORTEMON_CHECK(!producer::validate_selector(map_operation.value(), table({}, {})));
        PORTEMON_CHECK(!producer::validate_selector(
            map_operation.value(), table({std::string("mapId"), std::string("extra")}, [&] {
                std::vector<InputValue> values;
                values.push_back(number(100));
                values.push_back(InputValue::boolean(true));
                return values;
            }())));
        PORTEMON_CHECK(
            !producer::validate_selector(map_operation.value(), table({std::string("mapId")}, [&] {
                                             std::vector<InputValue> values;
                                             values.push_back(number(999));
                                             return values;
                                         }())));
    }

    // Starter-lab selection: both profiles accept the optional catalogued
    // runtime-prop selection and decode it verbatim.
    {
        auto& parameters_table = const_cast<InputValue::Table&>(cell_parameters.as_table());
        auto catalog_value = std::move(parameters_table.values.front());
        const auto starter_position = [&](std::int64_t x, std::int64_t y, std::int64_t z) {
            std::vector<InputValue> values;
            values.push_back(number(static_cast<double>(x)));
            values.push_back(number(static_cast<double>(y)));
            values.push_back(number(static_cast<double>(z)));
            return table({InputKey{"x"}, InputKey{"y"}, InputKey{"z"}}, std::move(values));
        };
        std::vector<InputValue> positions;
        positions.push_back(starter_position(131, 0, 65));
        positions.push_back(starter_position(141, 0, 65));
        auto starter_lab =
            table({InputKey{"symbol"}, InputKey{"modelMemberId"}, InputKey{"positions"}}, [&] {
                std::vector<InputValue> values;
                values.push_back(InputValue::string("MAP_NEW_BARK_ELMS_LAB_1F"));
                values.push_back(number(141));
                values.push_back(table({std::int64_t{1}, std::int64_t{2}}, std::move(positions)));
                return values;
            }());
        std::vector<InputValue> starter_values;
        starter_values.push_back(std::move(catalog_value));
        starter_values.push_back(std::move(starter_lab));
        auto starter_parameters =
            table({InputKey{"mapCatalog"}, InputKey{"starterLab"}}, std::move(starter_values));
        auto starter_cell = producer::decode_operation("hgss.field_cell", cell_sources,
                                                       starter_parameters, cell_outputs);
        PORTEMON_CHECK(starter_cell);
        if (starter_cell) {
            PORTEMON_CHECK(
                std::holds_alternative<producer::FieldCellOperation>(starter_cell.value()));
            const auto& decoded_starter_cell =
                std::get<producer::FieldCellOperation>(starter_cell.value());
            PORTEMON_CHECK(decoded_starter_cell.starter_lab.has_value());
            if (decoded_starter_cell.starter_lab) {
                PORTEMON_CHECK(decoded_starter_cell.starter_lab->symbol ==
                               "MAP_NEW_BARK_ELMS_LAB_1F");
                PORTEMON_CHECK(decoded_starter_cell.starter_lab->model_member_id == 141U);
                PORTEMON_CHECK(decoded_starter_cell.starter_lab->positions.size() == 2U);
                PORTEMON_CHECK(decoded_starter_cell.starter_lab->positions[0][0] == 131);
                PORTEMON_CHECK(decoded_starter_cell.starter_lab->positions[0][2] == 65);
            }
        }
        auto starter_map_parameters =
            table({InputKey{"mapCatalog"}, InputKey{"starterLab"}, InputKey{"fogPresets"}}, [&] {
                std::vector<InputValue> values;
                values.push_back(make_map_catalog());
                auto& starter_table = const_cast<InputValue::Table&>(starter_parameters.as_table());
                values.push_back(std::move(starter_table.values[1]));
                auto& map_table = const_cast<InputValue::Table&>(map_parameters.as_table());
                values.push_back(std::move(map_table.values[1]));
                return values;
            }());
        auto starter_map = producer::decode_operation("hgss.map", map_sources,
                                                      starter_map_parameters, map_outputs);
        PORTEMON_CHECK(starter_map);
        if (starter_map) {
            PORTEMON_CHECK(std::holds_alternative<producer::MapOperation>(starter_map.value()));
            const auto& decoded_starter_map = std::get<producer::MapOperation>(starter_map.value());
            PORTEMON_CHECK(decoded_starter_map.starter_lab.has_value());
            if (decoded_starter_map.starter_lab)
                PORTEMON_CHECK(decoded_starter_map.starter_lab->positions.size() == 2U);
        }
        producer::FieldCellOperation invalid_cell{};
        invalid_cell.starter_lab =
            producer::StarterLabSelection{"MAP_NEW_BARK_ELMS_LAB_1F", 141U, {}};
        PORTEMON_CHECK(!producer::operation_detail::valid_field_cell_configuration(invalid_cell));
    }

    std::vector<InputValue> index_source_values;
    index_source_values.push_back(rom_source("map_matrices.narc"));
    auto index_sources = table({std::string("mapMatrices")}, std::move(index_source_values));
    std::vector<InputValue> index_map_values;
    index_map_values.push_back(number(100));
    index_map_values.push_back(InputValue::string("MAP_TEST"));
    index_map_values.push_back(InputValue::string("100"));
    index_map_values.push_back(number(11));
    index_map_values.push_back(number(2));
    index_map_values.push_back(InputValue::string("TEST"));
    index_map_values.push_back(number(1));
    index_map_values.push_back(InputValue::string("ALLOW"));
    index_map_values.push_back(number(0));
    index_map_values.push_back(InputValue::boolean(false));
    index_map_values.push_back(InputValue::boolean(false));
    auto index_map = table({std::string("id"), std::string("symbol"), std::string("mapCode"),
                            std::string("matrixMemberId"), std::string("areaDataMemberId"),
                            std::string("mapSection"), std::string("mapSectionNativeId"),
                            std::string("followMode"), std::string("momCallIntroParam"),
                            std::string("outgoingCalls"), std::string("incomingCalls")},
                           std::move(index_map_values));
    std::vector<InputValue> index_map_records;
    index_map_records.push_back(std::move(index_map));
    auto index_catalog = table({std::int64_t{1}}, std::move(index_map_records));
    auto index_parameters = field("mapCatalog", std::move(index_catalog));
    std::vector<InputValue> index_output_values;
    index_output_values.push_back(output_file("data/generated/field/cells/index.lua"));
    auto index_outputs = table({std::string("index")}, std::move(index_output_values));
    auto field_cell_index = producer::decode_operation("hgss.field_cell_index", index_sources,
                                                       index_parameters, index_outputs);
    PORTEMON_CHECK(field_cell_index);

    std::vector<InputValue> world_source_values;
    world_source_values.push_back(rom_source("map_matrices.narc"));
    auto world_sources = table({std::string("mapMatrices")}, std::move(world_source_values));
    std::vector<InputValue> world_map_values;
    world_map_values.push_back(number(100));
    world_map_values.push_back(InputValue::string("MAP_TEST"));
    world_map_values.push_back(InputValue::string("100"));
    world_map_values.push_back(number(11));
    world_map_values.push_back(number(2));
    world_map_values.push_back(InputValue::string("TEST"));
    world_map_values.push_back(number(1));
    world_map_values.push_back(InputValue::string("ALLOW"));
    world_map_values.push_back(number(0));
    world_map_values.push_back(InputValue::boolean(false));
    world_map_values.push_back(InputValue::boolean(false));
    auto world_map = table({std::string("id"), std::string("symbol"), std::string("mapCode"),
                            std::string("matrixMemberId"), std::string("areaDataMemberId"),
                            std::string("mapSection"), std::string("mapSectionNativeId"),
                            std::string("followMode"), std::string("momCallIntroParam"),
                            std::string("outgoingCalls"), std::string("incomingCalls")},
                           std::move(world_map_values));
    std::vector<InputValue> world_map_records;
    world_map_records.push_back(std::move(world_map));
    auto world_catalog = table({std::int64_t{1}}, std::move(world_map_records));
    auto world_parameters = field("mapCatalog", std::move(world_catalog));
    std::vector<InputValue> world_output_values;
    world_output_values.push_back(output_file("data/generated/world.lua"));
    auto world_outputs = table({std::string("world")}, std::move(world_output_values));
    auto world_operation = producer::decode_operation("hgss.world_catalog", world_sources,
                                                      world_parameters, world_outputs);
    PORTEMON_CHECK(world_operation);
    auto invalid_world_output = producer::decode_operation(
        "hgss.world_catalog", world_sources, world_parameters, table({std::string("world")}, [&] {
            std::vector<InputValue> values;
            values.push_back(output_file("data/generated/not-world.lua"));
            return values;
        }()));
    PORTEMON_CHECK(!invalid_world_output);

    std::vector<InputValue> overlay_fields;
    overlay_fields.push_back(InputValue::string("overlay"));
    overlay_fields.push_back(InputValue::string("arm9"));
    overlay_fields.push_back(number(1));
    auto camera_overlay = table({std::string("kind"), std::string("cpu"), std::string("overlayId")},
                                std::move(overlay_fields));
    auto camera_sources = table({std::string("overlay")}, [&] {
        std::vector<InputValue> values;
        values.push_back(std::move(camera_overlay));
        return values;
    }());
    auto camera_offsets = table({std::int64_t{1}, std::int64_t{2}}, [&] {
        std::vector<InputValue> values;
        values.push_back(number(0x532c));
        values.push_back(number(0x547c));
        return values;
    }());
    auto camera_parameters =
        table({std::string("pointerFileOffsets"), std::string("recordCount"),
               std::string("recordSize"), std::string("expectedTableRamAddress")},
              [&] {
                  std::vector<InputValue> values;
                  values.push_back(std::move(camera_offsets));
                  values.push_back(number(17));
                  values.push_back(number(0x24));
                  values.push_back(number(0x02206478));
                  return values;
              }());
    auto camera_outputs =
        table({std::string("profiles"), std::string("provenance"), std::string("marker")}, [&] {
            std::vector<InputValue> values;
            values.push_back(output_file("data/generated/field/camera/profiles.lua"));
            values.push_back(output_file("data/generated/field/camera/provenance.lua"));
            values.push_back(output_file("data/generated/field/camera/complete"));
            return values;
        }());
    auto camera_operation = producer::decode_operation("hgss.field_camera", camera_sources,
                                                       camera_parameters, camera_outputs);
    PORTEMON_CHECK(camera_operation);
    if (camera_operation) {
        PORTEMON_CHECK(
            std::holds_alternative<producer::FieldCameraOperation>(camera_operation.value()));
        const auto& config = std::get<producer::FieldCameraOperation>(camera_operation.value());
        PORTEMON_CHECK(config.cpu == "arm9");
        PORTEMON_CHECK(config.overlay_id == 1);
        const std::vector<std::uint32_t> expected_offsets{0x532c, 0x547c};
        PORTEMON_CHECK(config.pointer_file_offsets == expected_offsets);
        PORTEMON_CHECK(config.record_count == 17);
        PORTEMON_CHECK(config.record_size == 0x24);
    }
    PORTEMON_CHECK(!producer::decode_operation("hgss.field_camera", camera_sources,
                                               camera_parameters, world_outputs));

    PORTEMON_CHECK(!producer::decode_operation("hgss.field_weather", table({}, {}), table({}, {}),
                                               table({}, {})));

    const auto message_glyph = [&](std::uint32_t code, std::string value) {
        return record({std::string("id"), std::string("value")}, number(code),
                      InputValue::string(std::move(value)));
    };
    const auto message_control = [&](std::uint32_t code, std::string value) {
        return record({std::string("id"), std::string("value")}, number(code),
                      InputValue::string(std::move(value)));
    };
    auto one_message_glyph = [&] {
        std::vector<InputValue> values;
        values.push_back(message_glyph(0x41, "A"));
        return table({std::int64_t{1}}, std::move(values));
    };
    auto one_message_control = [&] {
        std::vector<InputValue> values;
        values.push_back(message_control(0x0100, "STRVAR_1"));
        return table({std::int64_t{1}}, std::move(values));
    };
    auto message_charmap =
        record({std::string("schema"), std::string("glyphs"), std::string("controlNames")},
               number(1), one_message_glyph(), one_message_control());
    std::vector<InputValue> message_source_values;
    message_source_values.push_back(rom_source("data/msgdata/msg.narc"));
    auto message_sources = table({std::string("archive")}, std::move(message_source_values));
    auto message_parameters =
        record({std::string("charmapVersion"), std::string("charmap")},
               InputValue::string("hgss-charmap-v1"), std::move(message_charmap));
    auto message_output =
        record({std::string("kind"), std::string("directory"), std::string("suffix"),
                std::string("minDigits")},
               InputValue::string("id"), InputValue::string("data/generated/field/messages/banks/"),
               InputValue::string(".g4msg"), number(4));
    std::vector<InputValue> message_output_values;
    message_output_values.push_back(std::move(message_output));
    auto message_outputs = table({std::string("bank")}, std::move(message_output_values));
    auto message_operation = producer::decode_operation("hgss.message_bank", message_sources,
                                                        message_parameters, message_outputs);
    PORTEMON_CHECK(message_operation);
    if (message_operation) {
        const auto* config =
            std::get_if<producer::FieldMessageBankOperation>(&message_operation.value());
        PORTEMON_CHECK(config != nullptr);
        if (config != nullptr) {
            PORTEMON_CHECK(config->archive_path == "data/msgdata/msg.narc");
            PORTEMON_CHECK(config->charmap_version == "hgss-charmap-v1");
            PORTEMON_CHECK(config->glyphs.size() == 1 && config->glyphs[0].code == 0x41);
            PORTEMON_CHECK(config->control_names.size() == 1 &&
                           config->control_names[0].name == "STRVAR_1");
            PORTEMON_CHECK(std::holds_alternative<producer::IdOutput>(config->bank_output));
        }
        auto selected_message_bank = producer::validate_selector(
            message_operation.value(), record({std::string("bankId")}, number(40)));
        PORTEMON_CHECK(
            selected_message_bank &&
            std::get<producer::MessageBankSelector>(selected_message_bank.value()).bank_id == 40);
        PORTEMON_CHECK(selected_message_bank &&
                       producer::validate_operation_result(
                           message_operation.value(), selected_message_bank.value(),
                           producer::OperationResult{std::monostate{}}));
    }
    std::vector<InputValue> duplicate_glyph_values;
    duplicate_glyph_values.push_back(message_glyph(0x41, "A"));
    duplicate_glyph_values.push_back(message_glyph(0x41, "B"));
    auto duplicate_message_glyphs = record(
        {std::string("schema"), std::string("glyphs"), std::string("controlNames")}, number(1),
        table({std::int64_t{1}, std::int64_t{2}}, std::move(duplicate_glyph_values)),
        one_message_control());
    auto duplicate_message_parameters =
        record({std::string("charmapVersion"), std::string("charmap")},
               InputValue::string("hgss-charmap-v1"), std::move(duplicate_message_glyphs));
    PORTEMON_CHECK(!producer::decode_operation("hgss.message_bank", message_sources,
                                               duplicate_message_parameters, message_outputs));

    std::vector<InputValue> audio_source_values;
    audio_source_values.push_back(rom_source("data/sound/gs_sound_data.sdat"));
    auto audio_sources = table({std::string("sound")}, std::move(audio_source_values));
    auto audio_parameters = table({}, {});
    const auto id_output = [&number](std::string directory, std::string suffix) {
        return record({std::string("kind"), std::string("directory"), std::string("suffix"),
                       std::string("minDigits")},
                      InputValue::string("id"), InputValue::string(std::move(directory)),
                      InputValue::string(std::move(suffix)), number(4));
    };
    const auto key_output = [](std::string directory, std::string suffix) {
        return record({std::string("kind"), std::string("directory"), std::string("suffix")},
                      InputValue::string("key"), InputValue::string(std::move(directory)),
                      InputValue::string(std::move(suffix)));
    };
    auto audio_outputs = record({std::string("bank"), std::string("sequences"),
                                 std::string("samples"), std::string("sampleMetadata")},
                                id_output("data/generated/audio/banks/", ".lua"),
                                id_output("data/generated/audio/sequences/", ".lua"),
                                key_output("data/generated/audio/samples/", ".pcm16le"),
                                key_output("data/generated/audio/sample-metadata/", ".lua"));
    auto audio_operation = producer::decode_operation("hgss.audio_bank", audio_sources,
                                                      audio_parameters, audio_outputs);
    PORTEMON_CHECK(audio_operation);
    if (audio_operation) {
        const auto* config = std::get_if<producer::AudioBankOperation>(&audio_operation.value());
        PORTEMON_CHECK(config != nullptr);
        if (config != nullptr) {
            PORTEMON_CHECK(config->sound_path == "data/sound/gs_sound_data.sdat");
            PORTEMON_CHECK(config->bank_output.directory == "data/generated/audio/banks/");
            PORTEMON_CHECK(config->sequences_output.directory == "data/generated/audio/sequences/");
        }
        auto selected_audio_bank = producer::validate_selector(
            audio_operation.value(), record({std::string("bankId")}, number(17)));
        PORTEMON_CHECK(selected_audio_bank &&
                       std::get<producer::AudioBankSelector>(selected_audio_bank.value()).bank_id ==
                           17);
        PORTEMON_CHECK(!producer::validate_selector(
            audio_operation.value(),
            record({std::string("bankId"), std::string("unexpected")}, number(17), number(1))));

        producer::SourceInventory inventory{};
        inventory.audio_bank_ids = {17};
        inventory.audio_sequences = {{4, std::string("SEQ_FIXTURE"), 17}};
        const producer::JobRef source_plan_job{"source-plan", ""};
        std::vector<producer::DependencyArtifact> audio_dependencies;
        audio_dependencies.push_back(
            {source_plan_job,
             std::make_shared<const producer::OperationResult>(std::move(inventory)),
             {}});
        auto unselected_audio_bank = producer::execute_operation(
            audio_operation.value(), producer::JobRef{"audio-bank", "audio-bank:99"},
            {source_plan_job}, {}, audio_dependencies, {},
            producer::OperationSelector{producer::AudioBankSelector{99}});
        PORTEMON_CHECK(!unselected_audio_bank);
        if (!unselected_audio_bank)
            PORTEMON_CHECK(unselected_audio_bank.error().context.find("not source selected") !=
                           std::string::npos);
        auto selected_without_source = producer::execute_operation(
            audio_operation.value(), producer::JobRef{"audio-bank", "audio-bank:17"},
            {source_plan_job}, {}, audio_dependencies, {},
            producer::OperationSelector{producer::AudioBankSelector{17}});
        PORTEMON_CHECK(!selected_without_source);
        if (!selected_without_source)
            PORTEMON_CHECK(selected_without_source.error().context.find("verified ROM") !=
                           std::string::npos);
    }
}

void audio_catalog_requires_one_source_plan_result() {
    auto sound = record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                        InputValue::string("data/sound/gs_sound_data.sdat"));
    auto sources = record({std::string("sound")}, std::move(sound));
    auto parameters = table({}, {});
    auto outputs =
        record({std::string("file")},
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/audio/index.lua")));
    auto operation = producer::decode_operation("hgss.audio_catalog", sources, parameters, outputs);
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::AudioCatalogOperation>(operation.value()));
    PORTEMON_CHECK(producer::validate_selector(operation.value(), table({}, {})));
    auto extra_value = InputValue::number(1);
    PORTEMON_CHECK(extra_value);
    if (!extra_value)
        return;
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.audio_catalog", sources,
        record({std::string("extra")}, std::move(extra_value).value()), outputs));

    const producer::JobRef source_plan{"source-plan", ""};
    const producer::JobRef catalog{"audio-catalog", ""};
    auto missing = producer::execute_operation(operation.value(), catalog, {}, {}, {}, {});
    PORTEMON_CHECK(!missing);
    if (!missing)
        PORTEMON_CHECK(missing.error().context.find("exactly one source-plan") !=
                       std::string::npos);

    std::vector<producer::DependencyArtifact> wrong_result{
        {source_plan, std::make_shared<const producer::OperationResult>(std::monostate{}), {}}};
    auto wrong = producer::execute_operation(operation.value(), catalog, {source_plan}, {},
                                             wrong_result, {});
    PORTEMON_CHECK(!wrong);
    if (!wrong)
        PORTEMON_CHECK(wrong.error().context.find("source-plan result is invalid") !=
                       std::string::npos);

    producer::SourceInventory inventory{};
    std::vector<producer::DependencyArtifact> valid_result{
        {source_plan, std::make_shared<const producer::OperationResult>(inventory), {}}};
    auto no_source = producer::execute_operation(operation.value(), catalog, {source_plan}, {},
                                                 valid_result, {});
    PORTEMON_CHECK(!no_source);
    if (!no_source)
        PORTEMON_CHECK(no_source.error().context.find("verified ROM") != std::string::npos);
}

void mon_catalog_operation_uses_closed_source_and_output_bindings() {
    const auto source = [](std::string path) {
        return record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string(std::move(path)));
    };
    auto sources = record(
        {std::string("personal"), std::string("performance"), std::string("growthTables"),
         std::string("levelUpMoves"), std::string("evolutions"), std::string("moves"),
         std::string("messages"), std::string("followerParams"), std::string("pokemonGraphics"),
         std::string("pokemonGraphicsOther"), std::string("weights")},
        source("a/0/0/2"), source("a/0/1/8"), source("a/0/0/5"), source("a/0/0/3"),
        source("a/0/0/4"), source("a/0/0/6"), source("a/0/0/7"), source("a/0/0/8"),
        source("a/0/0/9"), source("a/0/0/10"), source("a/0/7/4"));
    auto species_row = record({std::string("nativeId"), std::string("key")},
                              std::move(InputValue::number(0)).value(), InputValue::string("NONE"));
    std::vector<InputValue> species_rows;
    species_rows.push_back(std::move(species_row));
    auto form_row =
        record({std::string("speciesId"), std::string("speciesKey"), std::string("form"),
                std::string("personalMember"), std::string("iconSelector"),
                std::string("malePortraitSelector"), std::string("malePortraitOther"),
                std::string("malePortraitMember"), std::string("femalePortraitSelector"),
                std::string("femalePortraitOther"), std::string("femalePortraitMember")},
               std::move(InputValue::number(0)).value(), InputValue::string("NONE"),
               std::move(InputValue::number(0)).value(), std::move(InputValue::number(0)).value(),
               InputValue::string("icon:NONE:0"), InputValue::string("portrait:NONE:0:male"),
               InputValue::boolean(false), std::move(InputValue::number(0)).value(),
               InputValue::string("portrait:NONE:0:female"), InputValue::boolean(false),
               std::move(InputValue::number(1)).value());
    std::vector<InputValue> form_rows;
    form_rows.push_back(std::move(form_row));
    auto move_row =
        record({std::string("nativeId"), std::string("key")},
               std::move(InputValue::number(1)).value(), InputValue::string("MOVE_ONE"));
    std::vector<InputValue> move_rows;
    move_rows.push_back(std::move(move_row));
    auto binding_row =
        record({std::string("nativeId"), std::string("key"), std::string("behavior")},
               std::move(InputValue::number(1)).value(), InputValue::string("MOVE_ONE"),
               InputValue::string("move_one"));
    std::vector<InputValue> binding_rows;
    binding_rows.push_back(std::move(binding_row));
    auto glyph_row = record({std::string("code"), std::string("text")},
                            std::move(InputValue::number(65)).value(), InputValue::string("A"));
    std::vector<InputValue> glyph_rows;
    glyph_rows.push_back(std::move(glyph_row));
    auto control_row =
        record({std::string("code"), std::string("name")},
               std::move(InputValue::number(0x0100)).value(), InputValue::string("STRVAR_1"));
    std::vector<InputValue> control_rows;
    control_rows.push_back(std::move(control_row));
    auto source_config = record(
        {std::string("language"), std::string("species"), std::string("moves"),
         std::string("abilities"), std::string("items"), std::string("types"),
         std::string("eggGroups"), std::string("growthCurves"), std::string("evolutionMethods"),
         std::string("machineMoves"), std::string("forms"), std::string("weightMemberId"),
         std::string("messageBanks"), std::string("messageCounts"), std::string("moveBindings"),
         std::string("charmapVersion"), std::string("glyphs"), std::string("damageCategories"),
         std::string("textControls")},
        InputValue::string("english"), table({InputKey{std::int64_t{1}}}, std::move(species_rows)),
        table({InputKey{std::int64_t{1}}}, std::move(move_rows)), table({}, {}), table({}, {}),
        table({}, {}), table({}, {}), table({}, {}), table({}, {}), table({}, {}),
        table({InputKey{std::int64_t{1}}}, std::move(form_rows)),
        std::move(InputValue::number(1)).value(),
        record(
            {std::string("species"), std::string("moveName"), std::string("moveDescription"),
             std::string("abilityName"), std::string("abilityDescription")},
            std::move(InputValue::number(237)).value(), std::move(InputValue::number(750)).value(),
            std::move(InputValue::number(749)).value(), std::move(InputValue::number(720)).value(),
            std::move(InputValue::number(722)).value()),
        record(
            {std::string("species"), std::string("moveName"), std::string("moveDescription"),
             std::string("abilityName"), std::string("abilityDescription")},
            std::move(InputValue::number(496)).value(), std::move(InputValue::number(468)).value(),
            std::move(InputValue::number(468)).value(), std::move(InputValue::number(124)).value(),
            std::move(InputValue::number(124)).value()),
        table({InputKey{std::int64_t{1}}}, std::move(binding_rows)),
        InputValue::string("hgss-charmap-v1"),
        table({InputKey{std::int64_t{1}}}, std::move(glyph_rows)), table({}, {}),
        table({InputKey{std::int64_t{1}}}, std::move(control_rows)));
    auto parameters = record({std::string("versionId"), std::string("sourceConfig")},
                             InputValue::string("heartgold"), std::move(source_config));
    auto outputs =
        record({std::string("catalog"), std::string("marker")},
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/mon/catalog.lua")),
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/mon/catalog.complete")));

    const auto operation =
        producer::decode_operation("hgss.mon_catalog", sources, parameters, outputs);
    if (!operation)
        std::cerr << "mon-catalog decode diagnostic: " << operation.error().context << '\n';
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::MonCatalogOperation>(operation.value()));
    const auto& mon_operation = std::get<producer::MonCatalogOperation>(operation.value());
    PORTEMON_CHECK(mon_operation.config.species.size() == 1U);
    PORTEMON_CHECK(mon_operation.config.species.front().native_id == 0U);
    PORTEMON_CHECK(mon_operation.config.species.front().key == "NONE");
    PORTEMON_CHECK(mon_operation.config.move_bindings.size() == 1U);
    PORTEMON_CHECK(mon_operation.config.move_bindings.front().behavior == "move_one");
    PORTEMON_CHECK(producer::validate_selector(operation.value(), table({}, {})));
    auto missing_species_config = record({std::string("language")}, InputValue::string("english"));
    auto missing_species_parameters =
        record({std::string("versionId"), std::string("sourceConfig")},
               InputValue::string("heartgold"), std::move(missing_species_config));
    PORTEMON_CHECK(!producer::decode_operation("hgss.mon_catalog", sources,
                                               missing_species_parameters, outputs));
    auto unknown_row = record({std::string("nativeId"), std::string("key")},
                              std::move(InputValue::number(0)).value(), InputValue::string("NONE"));
    std::vector<InputValue> unknown_rows;
    unknown_rows.push_back(std::move(unknown_row));
    auto unknown_species_config = record(
        {std::string("language"), std::string("species"), std::string("moves"),
         std::string("abilities"), std::string("items"), std::string("types"),
         std::string("eggGroups"), std::string("growthCurves"), std::string("evolutionMethods"),
         std::string("machineMoves"), std::string("forms"), std::string("extra")},
        InputValue::string("english"), table({InputKey{std::int64_t{1}}}, std::move(unknown_rows)),
        table({}, {}), table({}, {}), table({}, {}), table({}, {}), table({}, {}), table({}, {}),
        table({}, {}), table({}, {}), table({}, {}), InputValue::boolean(true));
    auto unknown_species_parameters =
        record({std::string("versionId"), std::string("sourceConfig")},
               InputValue::string("heartgold"), std::move(unknown_species_config));
    PORTEMON_CHECK(!producer::decode_operation("hgss.mon_catalog", sources,
                                               unknown_species_parameters, outputs));
    producer::MonCatalogResult result{"heartgold",
                                      "english",
                                      std::string(40, 'a'),
                                      {{"BULBASAUR", 1U, 31U, {0U}}, {"EGG", 494U, 255U, {0U}}}};
    const producer::OperationResult operation_result{result};
    PORTEMON_CHECK(producer::validate_operation_result(operation.value(), operation_result));
    PORTEMON_CHECK(producer::validate_operation_result_paths(
        operation_result,
        {"data/generated/mon/catalog.lua", "data/generated/mon/catalog.complete"}));
    PORTEMON_CHECK(!producer::validate_operation_result_paths(operation_result,
                                                              {"data/generated/mon/catalog.lua"}));
}

void mon_layout_operation_uses_closed_source_and_output_bindings() {
    const auto source = [](std::string path) {
        return record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string(std::move(path)));
    };
    auto sources = record({std::string("pokemonIcons"), std::string("pokemonGraphics"),
                           std::string("pokemonGraphicsOther")},
                          source("a/0/0/1"), source("a/0/0/9"), source("a/0/0/10"));
    auto icon_row =
        record({std::string("selector"), std::string("naix"), std::string("palette")},
               InputValue::string("icon:NONE:0"), std::move(InputValue::number(0)).value(),
               std::move(InputValue::number(0)).value());
    std::vector<InputValue> icons;
    icons.push_back(std::move(icon_row));
    auto portrait_row =
        record({std::string("selector"), std::string("speciesId"), std::string("form"),
                std::string("facing"), std::string("gender"), std::string("shiny"),
                std::string("probeNarc"), std::string("probeMemberId"), std::string("narc"),
                std::string("charMemberId"), std::string("palMemberId")},
               InputValue::string("portrait:NONE:0:male"), std::move(InputValue::number(0)).value(),
               std::move(InputValue::number(0)).value(), std::move(InputValue::number(2)).value(),
               InputValue::string("male"), InputValue::boolean(false),
               InputValue::string("pokemon_graphics"), std::move(InputValue::number(0)).value(),
               InputValue::string("pokemon_graphics"), std::move(InputValue::number(0)).value(),
               std::move(InputValue::number(0)).value());
    std::vector<InputValue> portraits;
    portraits.push_back(std::move(portrait_row));
    const auto selectors = [](std::string value) {
        std::vector<InputValue> rows;
        rows.push_back(InputValue::string(std::move(value)));
        return table({InputKey{std::int64_t{1}}}, std::move(rows));
    };
    auto spinda_spot_rows = [] {
        std::vector<InputValue> coordinates;
        coordinates.push_back(std::move(InputValue::number(15)).value());
        coordinates.push_back(std::move(InputValue::number(27)).value());
        coordinates.push_back(std::move(InputValue::number(30)).value());
        std::vector<InputValue> rows;
        rows.push_back(
            table({InputKey{std::int64_t{1}}, InputKey{std::int64_t{2}}, InputKey{std::int64_t{3}}},
                  std::move(coordinates)));
        std::vector<InputValue> groups;
        groups.push_back(table({InputKey{std::int64_t{1}}}, std::move(rows)));
        return table({InputKey{std::int64_t{1}}}, std::move(groups));
    }();
    auto config =
        record({std::string("language"), std::string("icons"), std::string("portraits"),
                std::string("iconRepresentatives"), std::string("portraitRepresentatives"),
                std::string("iconPage"), std::string("portraitPage"), std::string("visualsPerPage"),
                std::string("spinda")},
               InputValue::string("english"), table({InputKey{std::int64_t{1}}}, std::move(icons)),
               table({InputKey{std::int64_t{1}}}, std::move(portraits)), selectors("icon:NONE:0"),
               selectors("portrait:NONE:0:male"),
               record({std::string("width"), std::string("height"), std::string("cell")},
                      std::move(InputValue::number(256)).value(),
                      std::move(InputValue::number(128)).value(),
                      std::move(InputValue::number(32)).value()),
               record({std::string("width"), std::string("height"), std::string("cell")},
                      std::move(InputValue::number(640)).value(),
                      std::move(InputValue::number(320)).value(),
                      std::move(InputValue::number(80)).value()),
               std::move(InputValue::number(16)).value(),
               record({std::string("spotRows"), std::string("secondFrameXOffset")},
                      std::move(spinda_spot_rows), std::move(InputValue::number(-14)).value()));
    auto parameters = record({std::string("versionId"), std::string("sourceConfig")},
                             InputValue::string("heartgold"), std::move(config));
    auto outputs =
        record({std::string("icons"), std::string("portraits"), std::string("marker")},
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/mon/icons.lua")),
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/mon/portraits.lua")),
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/mon/layout.complete")));
    const auto operation =
        producer::decode_operation("hgss.mon_layout", sources, parameters, outputs);
    if (!operation)
        std::cerr << "mon-layout decode diagnostic: " << operation.error().context << '\n';
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::MonLayoutOperation>(operation.value()));
    PORTEMON_CHECK(std::get<producer::MonLayoutOperation>(operation.value())
                       .config.spinda_second_frame_x_offset == -14);
    PORTEMON_CHECK(
        std::get<producer::MonLayoutOperation>(operation.value()).config.spinda_spot_rows ==
        (std::vector<std::vector<std::array<std::uint32_t, 3>>>{{{15U, 27U, 30U}}}));
    producer::MonLayoutResult layout_result;
    layout_result.version_id = "heartgold";
    layout_result.marker = "mon-cache-v5:" + std::string(40, 'a') + ":" + std::string(40, 'b');
    layout_result.icon_manifest_digest = std::string(40, 'c');
    layout_result.portrait_manifest_digest = std::string(40, 'd');
    layout_result.icon_page_ids = {0U};
    layout_result.portrait_page_ids = {0U};
    layout_result.page_plans = {
        {0U, 256U, 128U, 32U, false, {{0U, 0U, false, 0U, 0U, {"icon:NONE:0"}}}},
        {0U, 640U, 320U, 80U, true, {{0U, 0U, false, 0U, 0U, {"portrait:NONE:0:male"}}}}};
    layout_result.icon_page_markers = {"mon-cache-v5:" + std::string(40, 'a') + ":" +
                                       std::string(40, 'b')};
    layout_result.portrait_page_markers = layout_result.icon_page_markers;
    PORTEMON_CHECK(producer::validate_operation_result(operation.value(),
                                                       producer::OperationResult{layout_result}));
}

void audio_summary_requires_catalog_and_complete_bank_closures() {
    auto operation = producer::decode_operation("hgss.audio_summary", table({}, {}), table({}, {}),
                                                table({}, {}));
    PORTEMON_CHECK(operation);
    if (!operation)
        return;
    PORTEMON_CHECK(std::holds_alternative<producer::AudioSummaryOperation>(operation.value()));
    PORTEMON_CHECK(producer::validate_selector(operation.value(), table({}, {})));
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.audio_summary", table({}, {}),
        record({std::string("unexpected")}, InputValue::string("value")), table({}, {})));

    const producer::JobRef source_plan{"source-plan", ""};
    const producer::JobRef catalog_job{"audio-catalog", ""};
    const producer::JobRef bank_job{"audio-bank", "audio-bank:17"};
    const producer::JobRef summary_job{"audio-summary", ""};
    const std::vector<producer::JobRef> dependencies{source_plan, catalog_job, bank_job};
    auto missing = producer::execute_operation(operation.value(), summary_job, {}, {}, {}, {});
    PORTEMON_CHECK(!missing);
    if (!missing)
        PORTEMON_CHECK(missing.error().context.find("SourcePlan and catalog") != std::string::npos);

    producer::SourceInventory inventory{};
    inventory.audio_bank_ids = {17};
    inventory.audio_sequences = {{4, std::string("SEQ_FIXTURE"), 17}};
    std::vector<producer::DependencyArtifact> artifacts;
    artifacts.push_back(
        {source_plan, std::make_shared<const producer::OperationResult>(inventory), {}});
    auto catalog_body = storage::StoredBlob::pack(bytes("catalog-index"));
    auto bank_body = storage::StoredBlob::pack(bytes("bank"));
    auto sequence_body = storage::StoredBlob::pack(bytes("sequence"));
    PORTEMON_CHECK(catalog_body && bank_body && sequence_body);
    if (!catalog_body || !bank_body || !sequence_body)
        return;
    artifacts.push_back({catalog_job,
                         std::make_shared<const producer::OperationResult>(
                             producer::AudioCatalogResult{"g4-audio-cache-v1:rom:catalog"}),
                         {{"data/generated/audio/index.lua", std::move(catalog_body).value()}}});
    artifacts.push_back(
        {bank_job,
         std::make_shared<const producer::OperationResult>(std::monostate{}),
         {{"data/generated/audio/banks/0017.lua", std::move(bank_body).value()},
          {"data/generated/audio/sequences/0004.lua", std::move(sequence_body).value()}}});

    auto missing_sequence_artifacts = artifacts;
    missing_sequence_artifacts.back().outputs.pop_back();
    auto missing_sequence = producer::execute_operation(
        operation.value(), summary_job, dependencies, {}, missing_sequence_artifacts, {});
    PORTEMON_CHECK(!missing_sequence);
    if (!missing_sequence)
        PORTEMON_CHECK(missing_sequence.error().context.find("sequence asset is missing") !=
                       std::string::npos);

    auto duplicate_dependencies = dependencies;
    duplicate_dependencies.push_back(bank_job);
    auto duplicate = producer::execute_operation(operation.value(), summary_job,
                                                 duplicate_dependencies, {}, artifacts, {});
    PORTEMON_CHECK(!duplicate);

    auto duplicate_artifacts = artifacts;
    duplicate_artifacts.push_back(artifacts.back());
    auto repeated_bank = producer::execute_operation(operation.value(), summary_job, dependencies,
                                                     {}, duplicate_artifacts, {});
    PORTEMON_CHECK(!repeated_bank);

    auto noncanonical_artifacts = artifacts;
    noncanonical_artifacts.back().job.selector = "17";
    auto noncanonical_bank = producer::execute_operation(
        operation.value(), summary_job, dependencies, {}, noncanonical_artifacts, {});
    PORTEMON_CHECK(!noncanonical_bank);

    auto corrupted_artifacts = artifacts;
    corrupted_artifacts.back().outputs.back().blob = storage::StoredBlob{};
    auto corrupted = producer::execute_operation(operation.value(), summary_job, dependencies, {},
                                                 corrupted_artifacts, {});
    PORTEMON_CHECK(!corrupted);
    if (!corrupted)
        PORTEMON_CHECK(corrupted.error().context.find("bank output is corrupt") !=
                       std::string::npos);

    auto compiled = producer::execute_operation(operation.value(), summary_job, dependencies, {},
                                                artifacts, {});
    PORTEMON_CHECK(compiled);
    if (!compiled)
        return;
    PORTEMON_CHECK(compiled.value().outputs.empty());
    const auto* summary = std::get_if<producer::AudioSummaryResult>(&compiled.value().result);
    PORTEMON_CHECK(summary != nullptr);
    if (summary == nullptr)
        return;
    PORTEMON_CHECK(summary->covered_bank_ids == std::vector<std::uint32_t>{17});
    auto expected_payload =
        literal_table({{producer::LiteralKey{std::string("cacheFormat")},
                        producer::LiteralValue{std::string("g4-audio-cache-v1")}},
                       {producer::LiteralKey{std::string("coveredBankIds")},
                        literal_array({producer::LiteralValue{17.0}})},
                       {producer::LiteralKey{std::string("catalogMarker")},
                        producer::LiteralValue{std::string("g4-audio-cache-v1:rom:catalog")}}});
    auto expected_bytes = codec::encode_lua_data(expected_payload);
    PORTEMON_CHECK(expected_bytes);
    if (expected_bytes)
        PORTEMON_CHECK(summary->marker ==
                       codec::sha1_hex(std::as_bytes(std::span(expected_bytes.value().data(),
                                                               expected_bytes.value().size()))));

    std::vector<producer::DependencyArtifact> empty_artifacts{
        {source_plan,
         std::make_shared<const producer::OperationResult>(producer::SourceInventory{}),
         {}},
        {catalog_job,
         std::make_shared<const producer::OperationResult>(
             producer::AudioCatalogResult{"g4-audio-cache-v1:rom:catalog"}),
         {{"data/generated/audio/index.lua",
           storage::StoredBlob::pack(bytes("catalog-index")).value()}}},
    };
    const std::vector<producer::JobRef> empty_dependencies{source_plan, catalog_job};
    auto empty = producer::execute_operation(operation.value(), summary_job, empty_dependencies, {},
                                             empty_artifacts, {});
    PORTEMON_CHECK(empty);
    if (empty) {
        const auto* empty_summary =
            std::get_if<producer::AudioSummaryResult>(&empty.value().result);
        PORTEMON_CHECK(empty_summary != nullptr);
        PORTEMON_CHECK(empty_summary != nullptr && empty_summary->covered_bank_ids.empty());
    }
}

void script_member_variant_movement_and_reachability_tests() {
    const auto put16 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value & 0xffU);
        bytes[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto put32 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    // Member layout:entry rel32 (body at 8), 0xfd13 sentinel at 4, script
    // body, then the movement block ApplyMovement references.
    std::vector<std::byte> member(8U);
    put32(member, 0, 4U);
    put16(member, 4, 0xfd13U);
    const auto append16 = [&](std::uint16_t value) {
        member.push_back(static_cast<std::byte>(value & 0xffU));
        member.push_back(static_cast<std::byte>(value >> 8U));
    };
    const auto append32 = [&](std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            member.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
    };
    const auto append8 = [&](std::uint8_t value) {
        member.push_back(static_cast<std::byte>(value));
    };
    // 400 equal=2 variant (extra u16), no-match variant, min=5 variant.
    append16(400);
    append8(2);
    append16(0x1234U);
    append16(400);
    append8(1);
    append16(400);
    append8(7);
    append8(9);
    append8(8);
    // Deferred opcode 4: raw args 0x41, 0x4243.
    append16(4);
    append8(0x41U);
    append16(0x4243U);
    // 582 carries classification in the catalog row and decodes {2,2,2}.
    append16(582);
    append16(1);
    append16(2);
    append16(3);
    const std::size_t goto_offset = member.size();
    append16(22);
    append32(0);
    // Unreachable deferred instruction skipped by the GoTo.
    append16(4);
    append8(0x55U);
    append16(0x6666U);
    const std::size_t movement_call_offset = member.size();
    append16(94);
    append16(255);
    append32(0);
    append16(95);
    append16(2);
    const std::size_t block_offset = member.size();
    append16(12);
    append16(3);
    append16(0);
    append16(1);
    append16(67);
    append16(2);
    append16(105);
    append16(2);
    append16(84);
    append16(1);
    append16(254);
    append16(0);
    put32(member, goto_offset + 2U,
          static_cast<std::uint32_t>(movement_call_offset - (goto_offset + 6U)));
    put32(member, movement_call_offset + 4U,
          static_cast<std::uint32_t>(block_offset - (movement_call_offset + 8U)));

    const auto make_narc = [&](const std::vector<std::byte>& body) {
        const std::size_t btaf_size = 12U + 8U;
        const std::size_t gmif_offset = 16U + btaf_size;
        std::vector<std::byte> narc(gmif_offset + 8U + body.size());
        const auto put_magic = [&](std::size_t offset, std::string_view value) {
            for (std::size_t index = 0; index < value.size(); ++index)
                narc[offset + index] = static_cast<std::byte>(value[index]);
        };
        put_magic(0, "NARC");
        put16(narc, 4, 0xfffeU);
        put16(narc, 6, 0x0100U);
        put32(narc, 8, static_cast<std::uint32_t>(narc.size()));
        put16(narc, 12, 16);
        put16(narc, 14, 2);
        put_magic(16, "BTAF");
        put32(narc, 20, static_cast<std::uint32_t>(btaf_size));
        put16(narc, 24, 1);
        put32(narc, 28, 0);
        put32(narc, 32, static_cast<std::uint32_t>(body.size()));
        put_magic(gmif_offset, "GMIF");
        put32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + body.size()));
        std::copy(body.begin(), body.end(),
                  narc.begin() + static_cast<std::ptrdiff_t>(gmif_offset + 8U));
        return narc;
    };
    const std::string file_name = "scripts.narc";
    const auto narc = make_narc(member);
    constexpr std::size_t fnt_offset = 0x200;
    constexpr std::size_t fat_offset = 0x300;
    constexpr std::size_t data_offset = 0x400;
    const std::size_t fnt_size = 8U + 1U + file_name.size() + 1U;
    std::vector<std::byte> rom(data_offset + narc.size());
    for (std::size_t index = 0; index < 4; ++index)
        rom[0x0c + index] = static_cast<std::byte>("HNIJ"[index]);
    put32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
    put32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
    put32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
    put32(rom, 0x4c, 8U);
    put32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
    put32(rom, fnt_offset, 8U);
    put16(rom, fnt_offset + 4U, 0U);
    put16(rom, fnt_offset + 6U, 1U);
    std::size_t cursor = fnt_offset + 8U;
    rom[cursor++] = static_cast<std::byte>(file_name.size());
    for (const char character : file_name)
        rom[cursor++] = static_cast<std::byte>(character);
    rom[cursor] = std::byte{0};
    put32(rom, fat_offset, static_cast<std::uint32_t>(data_offset));
    put32(rom, fat_offset + 4U, static_cast<std::uint32_t>(data_offset + narc.size()));
    std::copy(narc.begin(), narc.end(), rom.begin() + static_cast<std::ptrdiff_t>(data_offset));
    auto source_buffer = storage::BufferBuilder::create(rom.size());
    PORTEMON_CHECK(source_buffer);
    if (!source_buffer)
        return;
    PORTEMON_CHECK(source_buffer.value().append(std::as_bytes(std::span(rom))));
    auto sealed_source = std::move(source_buffer).value().seal();
    PORTEMON_CHECK(sealed_source);
    if (!sealed_source)
        return;
    const std::string rom_sha1 = codec::sha1_hex(sealed_source.value()->bytes());
    const rom::CartridgeVersion version{"script-fixture", rom_sha1,  "HNIJ",
                                        rom.size(),       "Fixture", "Script fixture"};
    auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version}, version.id,
                                          "script-fixture.nds");
    PORTEMON_CHECK(verified);
    if (!verified)
        return;

    producer::ScriptMemberOperation operation;
    operation.scripts_path = "scripts.narc";
    operation.command_catalog = {
        {2U,
         "ScrCmd_End",
         {},
         std::string("stop"),
         {},
         std::nullopt,
         std::nullopt,
         std::nullopt,
         std::nullopt},
        {4U,
         "ScrCmd_DeferredThing",
         {1, 2},
         std::string("continue_same_tick"),
         {},
         std::string("mons"),
         std::string("deferred"),
         std::string("test_deferred_reason"),
         std::string("test deferred note")},
        {22U,
         "ScrCmd_GoTo",
         {4},
         std::string("continue_same_tick"),
         {},
         std::nullopt,
         std::nullopt,
         std::nullopt,
         std::nullopt},
        {94U,
         "ScrCmd_ApplyMovement",
         {2, 4},
         std::string("continue_same_tick"),
         {},
         std::nullopt,
         std::nullopt,
         std::nullopt,
         std::nullopt},
        {95U,
         "ScrCmd_WaitMovement",
         {},
         std::string("native_wait"),
         {},
         std::nullopt,
         std::nullopt,
         std::nullopt,
         std::nullopt},
        {400U,
         "ScrCmd_VariantThing",
         {1},
         std::string("continue_same_tick"),
         {producer::ScriptCommandVariant{
              {2}, 2U, std::nullopt, std::nullopt, std::nullopt, {}, false},
          producer::ScriptCommandVariant{
              {1, 1}, std::nullopt, std::nullopt, 5U, std::nullopt, {}, false}},
         std::nullopt,
         std::string("deferred"),
         std::string("test_deferred_reason"),
         std::string("test deferred note")},
        {582U,
         "ScrCmd_SetSpecialSpawnWarp",
         {2, 2, 2},
         std::string("continue_same_tick"),
         {},
         std::nullopt,
         std::nullopt,
         std::nullopt,
         std::nullopt},
    };
    operation.movement_catalog = {
        {0U, "FaceNorth", 1U},         {12U, "WalkNormalNorth", 1U}, {67U, "WarpOut", 1U},
        {84U, "WalkFastestNorth", 1U}, {105U, "MoveAction_105", 1U}, {254U, "EndMovement", 1U},
    };
    operation.production_needs = {
        {"legend_cutscene_bell_begin", {"field-effect:ho_oh_appearance"}}};
    operation.bundle = producer::SelectorIdOutput{"data/generated/script/generations/", ".lua"};

    constexpr std::string_view key = "0123456789abcdef0123456789abcdef01234567";
    producer::SourceInventory inventory;
    inventory.script_member_ids = {0U};
    inventory.script_members = {{0U, {{0U, "vanilla.hgss.scr_seq.0000.script_000"}}}};
    inventory.script_generation_key = std::string(key);
    inventory.script_marker = "script-cache-v8:" + std::string(40, 'a') + ":" + std::string(key);
    inventory.script_member_schema = "g4-script-member-v2";
    const std::vector<producer::DependencyArtifact> dependencies{
        {producer::JobRef{"source-plan", ""},
         std::make_shared<const producer::OperationResult>(inventory),
         {}}};
    auto artifact = producer::execute_operation(
        producer::Operation{operation}, producer::JobRef{"script-member", "script-member:0"},
        {producer::JobRef{"source-plan", ""}}, verified.value().source, dependencies, nullptr,
        producer::OperationSelector{producer::ScriptMemberSelector{0U}});
    PORTEMON_CHECK(artifact);
    if (!artifact)
        return;
    const auto* result = std::get_if<producer::ScriptMemberResult>(&artifact.value().result);
    PORTEMON_CHECK(result != nullptr);
    if (result == nullptr)
        return;
    // 9 walked instructions; decoding stops at the GoTo, so the deferred
    // copy past it is never walked.
    PORTEMON_CHECK(result->instruction_count == 9U);
    PORTEMON_CHECK(result->reachable_instruction_count == 9U);
    // Variant opcodes have no native handler (unsupported nodes), plus the
    // reachable deferred copy; 582 lowers to set_special_spawn.
    PORTEMON_CHECK(result->unsupported.size() == 4U);
    PORTEMON_CHECK(std::count_if(result->unsupported.begin(), result->unsupported.end(),
                                 [](const producer::ScriptUnsupported& entry) {
                                     return entry.opcode == 4U;
                                 }) == 1);
    PORTEMON_CHECK(result->resource_facts.size() == 1U &&
                   result->resource_facts.front().reachable_instruction_count == 9U);
    const auto& opcodes = result->resource_facts.front().opcodes;
    const auto coverage_of = [&](std::uint32_t opcode) {
        const auto found = std::find_if(
            opcodes.begin(), opcodes.end(),
            [&](const producer::ScriptOpcodeCoverage& entry) { return entry.opcode == opcode; });
        return found == opcodes.end() ? std::nullopt : std::optional(*found);
    };
    PORTEMON_CHECK(coverage_of(400U) && coverage_of(400U)->occurrences == 3U &&
                   coverage_of(400U)->unsupported_occurrences == 3U);
    PORTEMON_CHECK(coverage_of(4U) && coverage_of(4U)->occurrences == 1U &&
                   coverage_of(4U)->unsupported_occurrences == 1U);
    PORTEMON_CHECK(coverage_of(582U) && coverage_of(582U)->occurrences == 1U &&
                   coverage_of(582U)->unsupported_occurrences == 0U);

    auto materialized = artifact.value().outputs.front().blob.materialize();
    PORTEMON_CHECK(materialized);
    if (!materialized)
        return;
    const auto bundle_bytes = materialized.value()->bytes();
    const std::string bundle(bundle_bytes.begin(), bundle_bytes.end());
    const auto contains = [&](std::string_view needle) {
        return bundle.find(needle) != std::string::npos;
    };
    PORTEMON_CHECK(contains("reason = \"test_deferred_reason: test deferred note\""));
    PORTEMON_CHECK(contains("arguments = { [1] = 65, [2] = 16963,"));
    PORTEMON_CHECK(contains("arguments = { [1] = 2, [2] = 4660,"));
    PORTEMON_CHECK(contains("arguments = { [1] = 7, [2] = 9, [3] = 8,"));
    PORTEMON_CHECK(
        contains("{ op = \"apply_movement\", actor = { ref = \"actor\", special = \"player\" }"));
    PORTEMON_CHECK(
        contains("{ action = \"walk\", direction = \"north\", speed = \"normal\", tiles = 3 }"));
    PORTEMON_CHECK(contains("{ action = \"face\", direction = \"north\", count = 1 }"));
    PORTEMON_CHECK(contains("{ action = \"gesture\", name = \"warp_out\", count = 2 }"));
    PORTEMON_CHECK(contains(
        "{ action = \"unsupported\", code = 84, count = 1, originalName = \"WalkFastestNorth\" }"));
    PORTEMON_CHECK(contains("{ op = \"wait_movement\""));
    PORTEMON_CHECK(contains("{ op = \"set_special_spawn\", map = 1, fieldX = 2, fieldZ = 3"));
    PORTEMON_CHECK(contains("reachableInstructions = 9"));
    std::size_t trajectory_count = 0;
    for (std::size_t at = bundle.find("trajectory_segment"); at != std::string::npos;
         at = bundle.find("trajectory_segment", at + 1U))
        ++trajectory_count;
    PORTEMON_CHECK(trajectory_count == 10U);
}

void script_member_branch_order_restart_and_unsupported_tests() {
    const auto put16 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value & 0xffU);
        bytes[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto put32 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    struct BodyBuilder final {
        std::vector<std::byte> bytes;
        void u16(std::uint16_t value) {
            bytes.push_back(static_cast<std::byte>(value & 0xffU));
            bytes.push_back(static_cast<std::byte>(value >> 8U));
        }
        void u8(std::uint8_t value) { bytes.push_back(static_cast<std::byte>(value)); }
        void u32(std::uint32_t value) {
            for (std::size_t index = 0; index < 4; ++index)
                u8(static_cast<std::uint8_t>((value >> (index * 8U)) & 0xffU));
        }
        // Absolute member offset of the next byte to append (8-byte header).
        [[nodiscard]] std::size_t here() const { return 8U + bytes.size(); }
        void rel32_to(std::uint32_t target) {
            const auto target_signed = static_cast<std::int64_t>(target);
            const auto from = static_cast<std::int64_t>(here() + 4U);
            u32(static_cast<std::uint32_t>(target_signed - from));
        }
    };
    const auto record = [](std::uint32_t opcode, std::string name,
                           std::vector<std::uint8_t> widths) {
        return producer::ScriptCommandRecord{
            opcode,      std::move(name), std::move(widths), std::string("continue_same_tick"),
            {},          std::nullopt,    std::nullopt,      std::nullopt,
            std::nullopt};
    };
    struct RunResult final {
        bool ok = false;
        std::string bundle;
        producer::ScriptMemberResult result{};
        bool has_result = false;
    };
    const auto run_member = [&](const std::vector<std::byte>& body,
                                std::vector<producer::ScriptCommandRecord> catalog,
                                std::vector<producer::ScriptMovementRecord> movement_catalog) {
        RunResult run;
        std::vector<std::byte> member(8U);
        put32(member, 0, 4U);
        put16(member, 4, 0xfd13U);
        member.insert(member.end(), body.begin(), body.end());
        const std::string file_name = "scripts.narc";
        const auto make_narc = [&](const std::vector<std::byte>& member_bytes) {
            const std::size_t btaf_size = 12U + 8U;
            const std::size_t gmif_offset = 16U + btaf_size;
            std::vector<std::byte> narc(gmif_offset + 8U + member_bytes.size());
            const auto put_magic = [&](std::size_t offset, std::string_view value) {
                for (std::size_t index = 0; index < value.size(); ++index)
                    narc[offset + index] = static_cast<std::byte>(value[index]);
            };
            put_magic(0, "NARC");
            put16(narc, 4, 0xfffeU);
            put16(narc, 6, 0x0100U);
            put32(narc, 8, static_cast<std::uint32_t>(narc.size()));
            put16(narc, 12, 16);
            put16(narc, 14, 2);
            put_magic(16, "BTAF");
            put32(narc, 20, static_cast<std::uint32_t>(btaf_size));
            put16(narc, 24, 1);
            put32(narc, 28, 0);
            put32(narc, 32, static_cast<std::uint32_t>(member_bytes.size()));
            put_magic(gmif_offset, "GMIF");
            put32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + member_bytes.size()));
            std::copy(member_bytes.begin(), member_bytes.end(),
                      narc.begin() + static_cast<std::ptrdiff_t>(gmif_offset + 8U));
            return narc;
        };
        const auto narc = make_narc(member);
        constexpr std::size_t fnt_offset = 0x200;
        constexpr std::size_t fat_offset = 0x300;
        constexpr std::size_t data_offset = 0x400;
        const std::size_t fnt_size = 8U + 1U + file_name.size() + 1U;
        std::vector<std::byte> rom(data_offset + narc.size());
        for (std::size_t index = 0; index < 4; ++index)
            rom[0x0c + index] = static_cast<std::byte>("HNIJ"[index]);
        put32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
        put32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
        put32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
        put32(rom, 0x4c, 8U);
        put32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
        put32(rom, fnt_offset, 8U);
        put16(rom, fnt_offset + 4U, 0U);
        put16(rom, fnt_offset + 6U, 1U);
        std::size_t cursor = fnt_offset + 8U;
        rom[cursor++] = static_cast<std::byte>(file_name.size());
        for (const char character : file_name)
            rom[cursor++] = static_cast<std::byte>(character);
        rom[cursor] = std::byte{0};
        put32(rom, fat_offset, static_cast<std::uint32_t>(data_offset));
        put32(rom, fat_offset + 4U, static_cast<std::uint32_t>(data_offset + narc.size()));
        std::copy(narc.begin(), narc.end(), rom.begin() + static_cast<std::ptrdiff_t>(data_offset));
        auto source_buffer = storage::BufferBuilder::create(rom.size());
        if (!source_buffer || !source_buffer.value().append(std::as_bytes(std::span(rom))))
            return run;
        auto sealed_source = std::move(source_buffer).value().seal();
        if (!sealed_source)
            return run;
        const std::string rom_sha1 = codec::sha1_hex(sealed_source.value()->bytes());
        const rom::CartridgeVersion version{"script-fixture", rom_sha1,  "HNIJ",
                                            rom.size(),       "Fixture", "Script fixture"};
        auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version},
                                              version.id, "script-fixture.nds");
        if (!verified)
            return run;
        producer::ScriptMemberOperation operation;
        operation.scripts_path = "scripts.narc";
        operation.command_catalog = std::move(catalog);
        operation.movement_catalog = std::move(movement_catalog);
        operation.bundle = producer::SelectorIdOutput{"data/generated/script/generations/", ".lua"};
        constexpr std::string_view key = "0123456789abcdef0123456789abcdef01234567";
        producer::SourceInventory inventory;
        inventory.script_member_ids = {0U};
        inventory.script_members = {{0U, {{0U, "vanilla.hgss.scr_seq.0000.script_000"}}}};
        inventory.script_generation_key = std::string(key);
        inventory.script_marker =
            "script-cache-v8:" + std::string(40, 'a') + ":" + std::string(key);
        inventory.script_member_schema = "g4-script-member-v2";
        const std::vector<producer::DependencyArtifact> dependencies{
            {producer::JobRef{"source-plan", ""},
             std::make_shared<const producer::OperationResult>(inventory),
             {}}};
        auto artifact = producer::execute_operation(
            producer::Operation{operation}, producer::JobRef{"script-member", "script-member:0"},
            {producer::JobRef{"source-plan", ""}}, verified.value().source, dependencies, nullptr,
            producer::OperationSelector{producer::ScriptMemberSelector{0U}});
        if (!artifact)
            return run;
        const auto* result = std::get_if<producer::ScriptMemberResult>(&artifact.value().result);
        if (result == nullptr)
            return run;
        run.result = *result;
        run.has_result = true;
        auto materialized = artifact.value().outputs.front().blob.materialize();
        if (!materialized)
            return run;
        const auto bundle_bytes = materialized.value()->bytes();
        run.bundle.assign(bundle_bytes.begin(), bundle_bytes.end());
        run.ok = true;
        return run;
    };
    const auto hex_label = [](std::size_t offset) {
        char buffer[16];
        std::snprintf(buffer, sizeof(buffer), "_%04zX", offset);
        return std::string(buffer);
    };
    const auto deferred_record = [](std::uint32_t opcode, std::string name,
                                    std::vector<std::uint8_t> widths) {
        return producer::ScriptCommandRecord{opcode,
                                             std::move(name),
                                             std::move(widths),
                                             std::string("continue_same_tick"),
                                             {},
                                             std::string("test_feature"),
                                             std::string("deferred"),
                                             std::string("test_deferred_reason"),
                                             std::string("test deferred note")};
    };
    // Branch into an already-decoded block: S3 is discovered after S2 but
    // falls through into it, so emission must follow source order.
    {
        BodyBuilder body;
        body.u16(28);
        body.u16(1);
        const std::size_t goto_s2_at = body.bytes.size();
        body.u32(0);
        body.u16(28);
        body.u16(1);
        const std::size_t goto_s3_at = body.bytes.size();
        body.u32(0);
        body.u16(4);
        body.u8(0x41);
        body.u16(0x4243);
        body.u16(2);
        const std::size_t s3_offset = body.here();
        body.u16(4);
        body.u8(0x42);
        body.u16(0x1111);
        const std::size_t s2_offset = body.here();
        body.u16(4);
        body.u8(0x43);
        body.u16(0x2222);
        body.u16(2);
        BodyBuilder patch;
        patch.bytes = body.bytes;
        // Recompute relative operands against absolute member offsets.
        const auto write_rel = [&](std::size_t body_at, std::size_t target_member_offset) {
            const std::int64_t from = static_cast<std::int64_t>(8U + body_at + 4U);
            const std::int64_t rel = static_cast<std::int64_t>(target_member_offset) - from;
            put32(patch.bytes, body_at, static_cast<std::uint32_t>(rel));
        };
        write_rel(goto_s2_at, s2_offset);
        write_rel(goto_s3_at, s3_offset);
        auto run = run_member(patch.bytes,
                              {record(2, "ScrCmd_End", {}),
                               deferred_record(4, "ScrCmd_DeferredThing", {1, 2}),
                               record(28, "ScrCmd_GoToIf", {2, 4})},
                              {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.result.instruction_count == 7U);
            const std::size_t s3_step = run.bundle.find("[1] = 66");
            const std::size_t s2_step = run.bundle.find("[1] = 67");
            PORTEMON_CHECK(s3_step != std::string::npos && s2_step != std::string::npos &&
                           s3_step < s2_step);
            PORTEMON_CHECK(run.bundle.find("test_deferred_reason: test deferred note") !=
                           std::string::npos);
        }
    }
    // RestartCurrentScript falls through to the End that follows it.
    {
        BodyBuilder body;
        body.u16(21);
        body.u16(2);
        body.u16(4);
        body.u8(0x7e);
        body.u16(0x7777);
        auto run = run_member(body.bytes,
                              {record(2, "ScrCmd_End", {}),
                               deferred_record(4, "ScrCmd_DeferredThing", {1, 2}),
                               record(21, "ScrCmd_RestartCurrentScript", {})},
                              {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.result.instruction_count == 2U);
            const std::size_t signal_at = run.bundle.find("signal_caller");
            const std::size_t stop_at = run.bundle.find("{ op = \"stop\"", signal_at);
            PORTEMON_CHECK(signal_at != std::string::npos && stop_at != std::string::npos);
            PORTEMON_CHECK(run.bundle.find("[1] = 126") == std::string::npos);
        }
    }
    // An opcode with no lowering emits an unsupported step, not a failure.
    {
        BodyBuilder body;
        body.u16(4);
        body.u8(9);
        body.u8(8);
        body.u16(2);
        auto run = run_member(
            body.bytes, {record(2, "ScrCmd_End", {}), record(4, "ScrCmd_LoadByte", {1, 1})}, {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.result.unsupported.size() == 1U &&
                           run.result.unsupported.front().opcode == 4U);
            PORTEMON_CHECK(run.bundle.find("originalName = \"ScrCmd_LoadByte\"") !=
                           std::string::npos);
        }
    }
    // A jump to the branch half of a compare+branch pair keeps its label.
    {
        BodyBuilder body;
        body.u16(22);
        const std::size_t goto_at = body.bytes.size();
        body.u32(0);
        body.u16(10);
        body.u16(5);
        const std::size_t branch_offset = body.here();
        body.u16(28);
        body.u16(1);
        const std::size_t gotoif_rel_at = body.bytes.size();
        body.u32(0);
        const std::size_t end_offset = body.here();
        body.u16(2);
        BodyBuilder patch;
        patch.bytes = body.bytes;
        const auto write_rel = [&](std::size_t body_at, std::size_t target) {
            const std::int64_t from = static_cast<std::int64_t>(8U + body_at + 4U);
            put32(patch.bytes, body_at,
                  static_cast<std::uint32_t>(static_cast<std::int64_t>(target) - from));
        };
        write_rel(goto_at, branch_offset);
        write_rel(gotoif_rel_at, end_offset);
        auto run = run_member(patch.bytes,
                              {record(2, "ScrCmd_End", {}), record(10, "ScrCmd_CheckFlag", {2}),
                               record(22, "ScrCmd_GoTo", {4}), record(28, "ScrCmd_GoToIf", {2, 4})},
                              {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            const std::string label = hex_label(branch_offset);
            PORTEMON_CHECK(run.bundle.find("{ op = \"label\", name = \"" + label + "\"") !=
                           std::string::npos);
            PORTEMON_CHECK(run.bundle.find("target = \"" + label + "\"") != std::string::npos);
        }
    }
    // Variable-valued operands of 210/348/452 render as variable references.
    {
        BodyBuilder body;
        body.u16(210);
        body.u16(1);
        body.u16(0x4000);
        body.u16(348);
        body.u16(0x4000);
        body.u16(452);
        body.u16(0x4000);
        body.u8(1);
        body.u16(2);
        auto run =
            run_member(body.bytes,
                       {record(2, "ScrCmd_End", {}), record(210, "ScrCmd_BufferMapSecName", {2, 2}),
                        record(348, "ScrCmd_WaitButtonOrDelay", {2}),
                        record(452, "ScrCmd_ShowPokemonPicWindow", {2, 1})},
                       {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.bundle.find("value = { value = \"var\", id = 16384 }") !=
                           std::string::npos);
            PORTEMON_CHECK(run.bundle.find("ticks = { value = \"var\", id = 16384 }") !=
                           std::string::npos);
            PORTEMON_CHECK(run.bundle.find("species = { value = \"var\", id = 16384 }") !=
                           std::string::npos);
        }
    }
    // Labels keep every hex digit of offsets past 64 KiB.
    {
        BodyBuilder body;
        body.u16(22);
        const std::size_t goto_at = body.bytes.size();
        body.u32(0);
        body.bytes.resize(70000U, std::byte{0});
        const std::size_t far_offset = body.here();
        body.u16(2);
        BodyBuilder patch;
        patch.bytes = body.bytes;
        const std::int64_t from = static_cast<std::int64_t>(8U + goto_at + 4U);
        put32(patch.bytes, goto_at,
              static_cast<std::uint32_t>(static_cast<std::int64_t>(far_offset) - from));
        auto run = run_member(patch.bytes,
                              {record(2, "ScrCmd_End", {}), record(22, "ScrCmd_GoTo", {4})}, {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            const std::string label = hex_label(far_offset);
            PORTEMON_CHECK(run.bundle.find("{ op = \"label\", name = \"" + label + "\"") !=
                           std::string::npos);
        }
    }
    // A movement block whose expansions pass the fragment cap fails cleanly.
    {
        BodyBuilder body;
        body.u16(94);
        body.u16(255);
        const std::size_t apply_rel_at = body.bytes.size();
        body.u32(0);
        body.u16(95);
        body.u16(2);
        const std::size_t block_offset = body.here();
        body.u16(105);
        body.u16(4000);
        body.u16(254);
        body.u16(0);
        BodyBuilder patch;
        patch.bytes = body.bytes;
        const std::int64_t from = static_cast<std::int64_t>(8U + apply_rel_at + 4U);
        put32(patch.bytes, apply_rel_at,
              static_cast<std::uint32_t>(static_cast<std::int64_t>(block_offset) - from));
        auto run =
            run_member(patch.bytes,
                       {record(2, "ScrCmd_End", {}), record(94, "ScrCmd_ApplyMovement", {2, 4}),
                        record(95, "ScrCmd_WaitMovement", {})},
                       {{105U, "MoveAction_105", 1U}, {254U, "EndMovement", 1U}});
        PORTEMON_CHECK(!run.ok);
    }
    // GoTo with a 2-byte operand width is rejected, never dereferenced.
    {
        BodyBuilder body;
        body.u16(22);
        body.u16(0);
        body.u16(2);
        auto run = run_member(body.bytes,
                              {record(2, "ScrCmd_End", {}), record(22, "ScrCmd_GoTo", {2})}, {});
        PORTEMON_CHECK(!run.ok);
    }
}

void script_operation_schemas_are_strict_and_keep_cache_paths() {
    const auto number = [](std::uint32_t value) {
        return std::move(InputValue::number(static_cast<double>(value))).value();
    };
    const auto source = [](std::string path) {
        return record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string(std::move(path)));
    };
    const auto key_output = [](std::string directory, std::string suffix) {
        return record({std::string("kind"), std::string("directory"), std::string("suffix")},
                      InputValue::string("key"), InputValue::string(std::move(directory)),
                      InputValue::string(std::move(suffix)));
    };
    auto script_sources =
        record({std::string("mapMatrices"), std::string("scripts"), std::string("sound")},
               source("map_matrices.narc"), source("scripts.narc"), source("sound.sdat"));
    auto map =
        record({std::string("id"), std::string("symbol"), std::string("mapCode"),
                std::string("matrixMemberId"), std::string("areaDataMemberId"),
                std::string("mapSection"), std::string("mapSectionNativeId"),
                std::string("followMode"), std::string("momCallIntroParam"),
                std::string("outgoingCalls"), std::string("incomingCalls")},
               number(1), InputValue::string("MAP_TEST"), InputValue::string("TEST"), number(1),
               number(1), InputValue::string("TEST"), number(1), InputValue::string("NORMAL"),
               number(0), InputValue::boolean(false), InputValue::boolean(false));
    const auto empty_array = [] { return table({}, {}); };
    auto std_catalog =
        record({std::string("names"), std::string("groups")}, empty_array(), empty_array());
    std::vector<InputValue> map_values;
    map_values.push_back(std::move(map));
    auto map_catalog = table({std::int64_t{1}}, std::move(map_values));
    auto script_config = record(
        {std::string("cacheFormat"), std::string("indexSchema"), std::string("memberSchema"),
         std::string("commandCatalog"), std::string("stdCatalog"), std::string("memberBanks"),
         std::string("archiveSymbol"), std::string("archiveAlias"), std::string("archiveNarcId")},
        InputValue::string("script-cache-v8"), InputValue::string("g4-script-index-v6"),
        InputValue::string("g4-script-member-v2"),
        InputValue::string("hgss-script-command-catalog-v1"),
        InputValue::string("hgss-std-script-catalog-v1"),
        InputValue::string("hgss-script-member-banks-v1"),
        InputValue::string("NARC_fielddata_script_scr_seq"), InputValue::string("field_scripts"),
        number(12));
    auto parameters =
        record({std::string("mapCatalog"), std::string("messageBankIds"), std::string("mapDataIds"),
                std::string("stdScriptCatalog"), std::string("scriptMemberBanks"),
                std::string("sequenceSymbols"), std::string("scriptConfig")},
               std::move(map_catalog), empty_array(), empty_array(), std::move(std_catalog),
               empty_array(), empty_array(), std::move(script_config));
    auto outputs = table({}, {});
    auto decoded =
        producer::decode_operation("hgss.source_plan", script_sources, parameters, outputs);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        const auto* plan = std::get_if<producer::SourcePlan>(&decoded.value());
        PORTEMON_CHECK(plan != nullptr);
        if (plan != nullptr) {
            PORTEMON_CHECK(plan->script_config.cache_format == "script-cache-v8");
            PORTEMON_CHECK(plan->script_config.archive_alias == "field_scripts");
            PORTEMON_CHECK(plan->script_config.archive_narc_id == 12);
        }
    }

    auto member_outputs =
        record({std::string("bundle")}, key_output("data/generated/script/generations/", ".lua"));
    const auto command_record = [&](std::uint32_t opcode, std::string name,
                                    std::vector<std::uint32_t> command_widths,
                                    const std::string& classification = {},
                                    const std::string& disposition = {},
                                    const std::string& deferred_reason = {}) {
        std::vector<InputValue> width_values;
        std::vector<InputKey> width_keys;
        for (std::size_t index = 0; index < command_widths.size(); ++index) {
            width_keys.emplace_back(static_cast<std::int64_t>(index + 1U));
            width_values.push_back(number(command_widths[index]));
        }
        auto widths =
            std::move(InputValue::table(std::move(width_keys), std::move(width_values))).value();
        std::vector<InputKey> field_names{std::string("name"), std::string("widths")};
        std::vector<InputValue> field_values;
        field_values.push_back(InputValue::string(std::move(name)));
        field_values.push_back(std::move(widths));
        const auto append_string = [&](std::string field_name, const std::string& value) {
            if (value.empty())
                return;
            field_names.push_back(InputKey{std::move(field_name)});
            field_values.push_back(InputValue::string(value));
        };
        append_string("classification", classification);
        append_string("disposition", disposition);
        append_string("deferredReason", deferred_reason);
        auto value = table(std::move(field_names), std::move(field_values));
        return record({std::string("id"), std::string("value")}, number(opcode), std::move(value));
    };
    const auto movement_record = [&](std::uint32_t code, std::string name, std::uint32_t args) {
        return record({std::string("id"), std::string("value")}, number(code),
                      record({std::string("name"), std::string("args")},
                             InputValue::string(std::move(name)), number(args)));
    };
    std::vector<InputValue> command_records;
    command_records.push_back(command_record(2, "ScrCmd_End", {}));
    command_records.push_back(command_record(4, "ScrCmd_LoadByte", {1, 1}, "continue_same_tick",
                                             "deferred", "load_byte_reason"));
    command_records.push_back(command_record(20, "ScrCmd_CallStd", {2}));
    command_records.push_back(command_record(22, "ScrCmd_GoTo", {4}));
    auto command_catalog =
        table({std::int64_t{1}, std::int64_t{2}, std::int64_t{3}, std::int64_t{4}},
              std::move(command_records));
    std::vector<InputValue> movement_records;
    movement_records.push_back(movement_record(0, "FaceNorth", 1));
    movement_records.push_back(movement_record(254, "EndMovement", 1));
    auto movement_catalog = table({std::int64_t{1}, std::int64_t{2}}, std::move(movement_records));
    std::vector<InputValue> std_name_records;
    std_name_records.push_back(record({std::string("id"), std::string("value")}, number(2000),
                                      InputValue::string("signpost")));
    auto std_names = table({std::int64_t{1}}, std::move(std_name_records));
    std::vector<InputValue> variable_name_records;
    variable_name_records.push_back(record({std::string("id"), std::string("value")}, number(32768),
                                           InputValue::string("VAR_SPECIAL_x8000")));
    auto variable_names = table({std::int64_t{1}}, std::move(variable_name_records));
    auto bell_asset =
        record({std::string("kind"), std::string("id")}, InputValue::string("field-effect"),
               InputValue::string("ho_oh_appearance"));
    std::vector<InputValue> bell_asset_values;
    bell_asset_values.push_back(std::move(bell_asset));
    auto bell_assets = table({std::int64_t{1}}, std::move(bell_asset_values));
    auto bell_need =
        record({std::string("operation"), std::string("needs")},
               InputValue::string("legend_cutscene_bell_begin"), std::move(bell_assets));
    std::vector<InputValue> production_need_values;
    production_need_values.push_back(std::move(bell_need));
    auto production_needs = table({std::int64_t{1}}, std::move(production_need_values));
    auto member_parameters =
        record({std::string("commandCatalog"), std::string("movementCatalog"),
                std::string("productionNeeds"), std::string("stdScriptNames"),
                std::string("variableNames")},
               std::move(command_catalog), std::move(movement_catalog), std::move(production_needs),
               std::move(std_names), std::move(variable_names));
    auto member = producer::decode_operation(
        "hgss.script_member", record({std::string("scripts")}, source("scripts.narc")),
        member_parameters, member_outputs);
    PORTEMON_CHECK(member);
    if (member) {
        const auto* operation = std::get_if<producer::ScriptMemberOperation>(&member.value());
        PORTEMON_CHECK(operation != nullptr);
        if (operation != nullptr) {
            PORTEMON_CHECK(operation->scripts_path == "scripts.narc");
            PORTEMON_CHECK(operation->std_script_names.size() == 1);
            PORTEMON_CHECK(operation->std_script_names[0].id == 2000);
            PORTEMON_CHECK(operation->std_script_names[0].value == "signpost");
            PORTEMON_CHECK(operation->variable_names.size() == 1);
            PORTEMON_CHECK(operation->variable_names[0].id == 32768);
            PORTEMON_CHECK(operation->variable_names[0].value == "VAR_SPECIAL_x8000");
            PORTEMON_CHECK(operation->command_catalog.size() == 4);
            PORTEMON_CHECK(operation->command_catalog[1].classification &&
                           *operation->command_catalog[1].classification == "continue_same_tick");
            PORTEMON_CHECK(operation->command_catalog[1].disposition &&
                           *operation->command_catalog[1].disposition == "deferred");
            PORTEMON_CHECK(operation->command_catalog[1].deferred_reason &&
                           *operation->command_catalog[1].deferred_reason == "load_byte_reason");
            PORTEMON_CHECK(operation->movement_catalog.size() == 2);
            PORTEMON_CHECK(operation->movement_catalog[0].code == 0 &&
                           operation->movement_catalog[0].name == "FaceNorth" &&
                           operation->movement_catalog[0].args == 1);
            PORTEMON_CHECK(operation->bundle.directory == "data/generated/script/generations/");
            PORTEMON_CHECK(operation->bundle.suffix == ".lua");
            auto selected = producer::validate_selector(
                member.value(), record({std::string("memberId")}, number(0)));
            PORTEMON_CHECK(selected);
            PORTEMON_CHECK(selected &&
                           std::get<producer::ScriptMemberSelector>(selected.value()).member_id ==
                               0);
        }
    }

    auto malformed_asset = record({std::string("kind"), std::string("id")}, InputValue::string(""),
                                  InputValue::string("ho_oh_appearance"));
    std::vector<InputValue> malformed_assets_values;
    malformed_assets_values.push_back(std::move(malformed_asset));
    auto malformed_assets = table({std::int64_t{1}}, std::move(malformed_assets_values));
    auto malformed_need =
        record({std::string("operation"), std::string("needs")},
               InputValue::string("legend_cutscene_bell_begin"), std::move(malformed_assets));
    std::vector<InputValue> malformed_need_values;
    malformed_need_values.push_back(std::move(malformed_need));
    auto malformed_production_needs = table({std::int64_t{1}}, std::move(malformed_need_values));
    auto end_command = command_record(2, "ScrCmd_End", {});
    std::vector<InputValue> end_commands;
    end_commands.push_back(std::move(end_command));
    auto end_catalog = table({std::int64_t{1}}, std::move(end_commands));
    std::vector<InputValue> malformed_movement_records;
    malformed_movement_records.push_back(movement_record(254, "EndMovement", 1));
    auto malformed_movement_catalog =
        table({std::int64_t{1}}, std::move(malformed_movement_records));
    auto malformed_parameters =
        record({std::string("commandCatalog"), std::string("movementCatalog"),
                std::string("productionNeeds"), std::string("stdScriptNames"),
                std::string("variableNames")},
               std::move(end_catalog), std::move(malformed_movement_catalog),
               std::move(malformed_production_needs), empty_array(), empty_array());
    auto malformed_member = producer::decode_operation(
        "hgss.script_member", record({std::string("scripts")}, source("scripts.narc")),
        malformed_parameters, member_outputs);
    PORTEMON_CHECK(!malformed_member);

    auto summary_outputs =
        record({std::string("index"), std::string("coverage")},
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/script/active/index.lua")),
               record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                      InputValue::string("data/generated/script/active/coverage.md")));
    auto summary = producer::decode_operation("hgss.script_summary", empty_array(), empty_array(),
                                              summary_outputs);
    PORTEMON_CHECK(summary);
    PORTEMON_CHECK(
        !producer::decode_operation("hgss.script_member",
                                    record({std::string("scripts"), std::string("extra")},
                                           source("scripts.narc"), InputValue::boolean(true)),
                                    empty_array(), member_outputs));
}

void operation_behavior_tests() {
    const auto input = bytes("native bytes");
    producer::Operation bytes_op = byte_operation(input);
    auto selected = producer::validate_selector(bytes_op, table({}, {}));
    PORTEMON_CHECK(selected);
    std::vector<InputValue> unexpected_values;
    unexpected_values.push_back(InputValue::boolean(true));
    auto selected_with_key = producer::validate_selector(
        bytes_op, table({std::string("unexpected")}, std::move(unexpected_values)));
    PORTEMON_CHECK(!selected_with_key);

    auto accepted_result =
        producer::validate_operation_result(bytes_op, producer::OperationResult{std::monostate{}});
    PORTEMON_CHECK(accepted_result);

    const producer::JobRef dependency_ref{"dependency", "key"};
    const std::vector<producer::DependencyArtifact> dependency_artifacts{
        producer::DependencyArtifact{
            dependency_ref,
            std::make_shared<const producer::OperationResult>(std::monostate{}),
            {}}};
    auto bytes_artifact = producer::execute_operation(bytes_op, producer::JobRef{"fixture", ""},
                                                      {dependency_ref}, {}, dependency_artifacts);
    PORTEMON_CHECK(bytes_artifact);
    if (bytes_artifact) {
        const auto& artifact = bytes_artifact.value();
        const producer::JobRef expected_job{"fixture", ""};
        const std::vector<producer::JobRef> expected_dependencies{
            producer::JobRef{"dependency", "key"}};
        PORTEMON_CHECK(artifact.job == expected_job);
        PORTEMON_CHECK(artifact.depends == expected_dependencies);
        PORTEMON_CHECK(artifact.outputs.size() == 1);
        if (artifact.outputs.size() == 1) {
            PORTEMON_CHECK(artifact.outputs[0].path == "data/generated/fixture.bin");
            PORTEMON_CHECK(artifact.outputs[0].blob.logical_size == input->size());
            auto materialized = artifact.outputs[0].blob.materialize();
            PORTEMON_CHECK(materialized);
            if (materialized) {
                PORTEMON_CHECK(materialized.value()->bytes().size() == input->bytes().size());
                PORTEMON_CHECK(std::equal(materialized.value()->bytes().begin(),
                                          materialized.value()->bytes().end(),
                                          input->bytes().begin()));
                PORTEMON_CHECK(materialized.value() == input);
            }
        }
        PORTEMON_CHECK(std::holds_alternative<std::monostate>(artifact.result));
    }

    auto lua_value = literal_table({
        producer::LiteralEntry{producer::LiteralKey{std::string("a\"\\\n\0", 5)},
                               producer::LiteralValue{std::string("line\n\0\xff", 7)}},
        producer::LiteralEntry{producer::LiteralKey{std::int64_t{2}}, producer::LiteralValue{true}},
        producer::LiteralEntry{
            producer::LiteralKey{std::string("nested")},
            literal_table({producer::LiteralEntry{producer::LiteralKey{std::int64_t{1}},
                                                  producer::LiteralValue{3.5}}})},
    });
    producer::Operation lua_op =
        producer::EmitLuaData{lua_value, producer::FileOutput{"data/generated/fixture.lua"}};
    auto lua_artifact =
        producer::execute_operation(lua_op, producer::JobRef{"fixture.lua", ""}, {}, {});
    PORTEMON_CHECK(lua_artifact);
    if (lua_artifact) {
        PORTEMON_CHECK(lua_artifact.value().outputs.size() == 1);
        if (lua_artifact.value().outputs.size() == 1) {
            PORTEMON_CHECK(lua_artifact.value().outputs[0].path == "data/generated/fixture.lua");
            auto source = lua_artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(source);
            if (source) {
                const auto emitted = source.value()->bytes();
                PORTEMON_CHECK(!emitted.empty());
                PORTEMON_CHECK(emitted.back() == std::byte{static_cast<unsigned char>('\n')});
            }
        }
    }
}

void source_inventory_validation_tests() {
    producer::SourceInventory inventory;
    inventory.map_ids = {2, 7};
    inventory.message_bank_ids = {13, 219};
    inventory.map_data_ids = {2, 7};
    inventory.cells = {{11, 0}, {11, 3}};
    inventory.cell_index = {{11,
                             2,
                             2,
                             {{{11, 0}, 0, 0, 2, 0, 5, 4, false, std::nullopt},
                              {{11, 3}, 1, 1, 7, 0, 9, 4, false, std::nullopt}},
                             {}}};
    inventory.map_cells = {{2, {{11, 0}}}, {7, {{11, 3}}}};
    inventory.script_member_ids = {4, 9};
    inventory.script_members = {{4, {{0, "vanilla.hgss.scr_seq.0004.script_000"}}},
                                {9, {{0, "vanilla.hgss.scr_seq.0009.script_000"}}}};
    inventory.skipped_script_member_ids = {5};
    inventory.audio_bank_ids = {1, 6};
    inventory.audio_sequences = {{3, std::string("MUS_TEST"), 1}, {8, std::nullopt, 6}};
    inventory.excluded_maps = {{12, "unsupported layout"}};
    PORTEMON_CHECK(producer::validate_source_inventory(inventory));
    const producer::JobRef source_plan_ref{"source-plan", ""};
    const auto source_result = std::make_shared<const producer::OperationResult>(inventory);
    const std::vector<producer::DependencyArtifact> source_dependencies{
        {source_plan_ref, source_result, {}}};
    const producer::FieldCellIndexOperation index_operation{
        "map_matrices.narc",
        {{7, "MAP_TEST", "7", 11, 4, "TEST", 1, "ALLOW"}},
        {"data/generated/field/cells/index.lua"}};
    auto index_artifact =
        producer::execute_operation(producer::Operation{index_operation}, {"field-cell-index", ""},
                                    {source_plan_ref}, {}, source_dependencies);
    PORTEMON_CHECK(index_artifact);
    if (index_artifact) {
        PORTEMON_CHECK(index_artifact.value().outputs.size() == 1);
        PORTEMON_CHECK(index_artifact.value().outputs[0].path ==
                       "data/generated/field/cells/index.lua");
        auto bytes = index_artifact.value().outputs[0].blob.materialize();
        PORTEMON_CHECK(bytes);
        if (bytes) {
            const std::string source(
                static_cast<const char*>(static_cast<const void*>(bytes.value()->bytes().data())),
                bytes.value()->bytes().size());
            PORTEMON_CHECK(source.find("g4-field-cell-index-v3") != std::string::npos);
            PORTEMON_CHECK(source.find("data/generated/field/cells/11/3/cell.lua") !=
                           std::string::npos);
        }
    }
    auto noncanonical_ids = inventory;
    noncanonical_ids.message_bank_ids = {219, 13};
    PORTEMON_CHECK(!producer::validate_source_inventory(noncanonical_ids));
    auto missing_cell_index = inventory;
    missing_cell_index.cell_index.clear();
    PORTEMON_CHECK(!producer::validate_source_inventory(missing_cell_index));
    inventory.map_cells.pop_back();
    PORTEMON_CHECK(!producer::validate_source_inventory(inventory));
}

void dependency_artifact_contract_tests() {
    producer::SourceInventory inventory;
    inventory.map_ids = {7};
    inventory.cells = {{11, 3}};
    inventory.cell_index = {{11, 2, 2, {{{11, 3}, 1, 1, 7, 0, 9, 4, false, std::nullopt}}, {}}};
    inventory.map_cells = {{7, {{11, 3}}}};
    auto result = std::make_shared<const producer::OperationResult>(std::move(inventory));
    producer::DependencyArtifact dependency{
        producer::JobRef{"hgss.source_plan", ""},
        result,
        {producer::DependencyOutput{"data/generated/field/cells/index.lua", {}}}};
    const std::vector<producer::DependencyArtifact> dependencies{dependency};

    PORTEMON_CHECK(dependency.job.family == "hgss.source_plan");
    const auto lookup = producer::find_dependency_artifact(dependencies, dependency.job);
    PORTEMON_CHECK(lookup);
    PORTEMON_CHECK(
        !producer::find_dependency_artifact(dependencies, producer::JobRef{"hgss.map", ""}));
    const auto* resolved = lookup ? lookup.value() : nullptr;
    PORTEMON_CHECK(resolved != nullptr);
    PORTEMON_CHECK(resolved != nullptr && resolved->result == result);
    const auto* restored = resolved == nullptr
                               ? nullptr
                               : std::get_if<producer::SourceInventory>(resolved->result.get());
    PORTEMON_CHECK(restored != nullptr);
    if (restored != nullptr) {
        const std::vector<producer::SourceMapCells> expected{{7, {{11, 3}}}};
        PORTEMON_CHECK(restored->map_cells == expected);
    }
    PORTEMON_CHECK(dependency.outputs.size() == 1);
    if (dependency.outputs.size() == 1)
        PORTEMON_CHECK(dependency.outputs[0].path == "data/generated/field/cells/index.lua");
    PORTEMON_CHECK(producer::validate_dependency_artifacts({dependency.job}, dependencies));
    PORTEMON_CHECK(!producer::validate_dependency_artifacts({dependency.job}, {}));
    const std::vector<producer::DependencyArtifact> duplicate{dependency, dependency};
    PORTEMON_CHECK(!producer::validate_dependency_artifacts({dependency.job}, duplicate));
}

producer::FieldCellResult valid_field_cell_result() {
    producer::FieldCellResult result;
    result.schema = "g4-field-cell-v5";
    result.matrix_member_id = 11;
    result.index = 3;
    result.x = 1;
    result.z = 1;
    result.map_header_id = 61;
    result.origin = {32, -1.0, 32};
    result.altitude = 0;
    result.land_data_member_id = 9;
    result.area_data_member_id = 4;
    result.collision = {32, 32, "data/generated/field/cells/11/3/collision.g4collision"};
    result.terrain = {"g4-terrain-surfaces-v1", "data/generated/field/cells/11/3/terrain.lua"};
    result.terrain_animations.texture_srt = false;
    result.calibration = {1.0, 1.0, 0.0625};
    return result;
}

void field_cell_result_contract_tests() {
    const producer::FieldCellOperation operation{};
    producer::OperationResult result{valid_field_cell_result()};
    const producer::OperationSelector selector{producer::SourceCellSelector{11, 3}};
    PORTEMON_CHECK(
        producer::validate_operation_result(producer::Operation{operation}, selector, result));
    PORTEMON_CHECK(!producer::validate_operation_result(
        producer::Operation{operation},
        producer::OperationSelector{producer::SourceCellSelector{11, 2}}, result));
    PORTEMON_CHECK(!producer::validate_operation_result(
        producer::Operation{producer::EmitBytes{{}, producer::FileOutput{"data/generated/x"}}},
        result));

    const std::vector<std::string> paths{
        "data/generated/field/cells/11/3/cell.lua",
        "data/generated/field/cells/11/3/collision.g4collision",
        "data/generated/field/cells/11/3/terrain.lua",
    };
    PORTEMON_CHECK(producer::validate_operation_result_paths(result, paths));
    auto missing_terrain = paths;
    missing_terrain.pop_back();
    PORTEMON_CHECK(!producer::validate_operation_result_paths(result, missing_terrain));

    auto invalid = std::get<producer::FieldCellResult>(result);
    invalid.collision.file = "data/generated/field/cells/12/3/collision.g4collision";
    PORTEMON_CHECK(!producer::validate_field_cell_result(invalid));
    invalid = valid_field_cell_result();
    invalid.origin.x = 31;
    PORTEMON_CHECK(!producer::validate_field_cell_result(invalid));

    auto with_materials = valid_field_cell_result();
    producer::FieldCellMaterial textured{};
    textured.id = 0;
    textured.name = "mat0";
    textured.texture = producer::FieldCellTexture{producer::FieldCellTextureReference{
        "data/generated/map/texture-banks/texture.g4tx", "tex0", std::string("pal0")}};
    textured.wrap = {"repeat", "repeat"};
    textured.flip = {false, false};
    textured.diffuse = {255, 255, 255, 255};
    textured.texture_format = 3;
    textured.alpha_usage = producer::FieldCellAlphaUsage{true, false, true};
    textured.tex_width = 8;
    textured.tex_height = 8;
    with_materials.materials.push_back(textured);
    PORTEMON_CHECK(producer::validate_field_cell_result(with_materials));
    with_materials.materials[0].tex_width = 0;
    PORTEMON_CHECK(!producer::validate_field_cell_result(with_materials));
    with_materials.materials[0] = textured;
    with_materials.materials[0].tex_mtx_mode = 1;
    PORTEMON_CHECK(!producer::validate_field_cell_result(with_materials));
}

void field_cell_matrix_and_area_source_decoders_match_rom_layouts() {
    const std::array<std::byte, 16> matrix{
        std::byte{2},  std::byte{1}, std::byte{1},  std::byte{1}, std::byte{1}, std::byte{'x'},
        std::byte{3},  std::byte{0}, std::byte{4},  std::byte{0}, std::byte{7}, std::byte{8},
        std::byte{11}, std::byte{0}, std::byte{12}, std::byte{0},
    };
    const auto decoded = producer::map::decode_map_matrix(matrix, 99);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().width == 2);
        PORTEMON_CHECK(decoded.value().height == 1);
        PORTEMON_CHECK(decoded.value().name == "x");
        PORTEMON_CHECK(decoded.value().cells.size() == 2);
        PORTEMON_CHECK(decoded.value().cells[1].index == 1);
        PORTEMON_CHECK(decoded.value().cells[1].x == 1);
        PORTEMON_CHECK(decoded.value().cells[1].z == 0);
        PORTEMON_CHECK(decoded.value().cells[1].map_header_id == 4);
        PORTEMON_CHECK(decoded.value().cells[1].altitude == 8);
        PORTEMON_CHECK(decoded.value().cells[1].land_data_member_id == 12);
    }
    const std::array<std::byte, 8> area{
        std::byte{0x34}, std::byte{0x12}, std::byte{0x78}, std::byte{0x56},
        std::byte{0xbc}, std::byte{0x9a}, std::byte{1},    std::byte{4},
    };
    const auto decoded_area = producer::map::decode_area_data(area);
    PORTEMON_CHECK(decoded_area);
    if (decoded_area) {
        PORTEMON_CHECK(decoded_area.value().building_texture_pack_id == 0x1234);
        PORTEMON_CHECK(decoded_area.value().map_texture_pack_id == 0x5678);
        PORTEMON_CHECK(decoded_area.value().dynamic_texture_type == 0x9abc);
        PORTEMON_CHECK(decoded_area.value().area_type_raw == 1);
        PORTEMON_CHECK(decoded_area.value().light_type_raw == 4);
    }
    PORTEMON_CHECK(!producer::map::decode_area_data(std::span<const std::byte>(area).first(7)));

    std::vector<std::byte> land(16U + 4U + 3U + 0x800U + 0x30U + 16U + 4U);
    const auto set_u16 = [&](std::size_t offset, std::uint16_t value) {
        land[offset] = static_cast<std::byte>(value & 0xffU);
        land[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto set_u32 = [&](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            land[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    set_u32(0, 0x800);
    set_u32(4, 0x30);
    set_u32(8, 16);
    set_u32(12, 4);
    set_u16(16, 0x1234);
    set_u16(18, 3);
    const std::size_t permission_offset = 23;
    land[permission_offset] = std::byte{6};
    land[permission_offset + 1U] = std::byte{0x84};
    const std::size_t building_offset = permission_offset + 0x800U;
    set_u32(building_offset, 17);
    set_u16(building_offset + 4U, 0x8000);
    set_u16(building_offset + 6U, 0xfffe);
    set_u16(building_offset + 8U, 0x4000);
    set_u16(building_offset + 10U, 3);
    set_u16(building_offset + 12U, 0xc000);
    set_u16(building_offset + 14U, 0);
    set_u32(building_offset + 16U, 0x00004000);
    set_u32(building_offset + 20U, 0x00008000);
    set_u32(building_offset + 24U, 0x0000c000);
    set_u32(building_offset + 28U, 0x00001000);
    set_u32(building_offset + 32U, 0xfffff800);
    set_u32(building_offset + 36U, 0x00000800);
    const std::size_t model_offset = building_offset + 0x30U;
    land[model_offset] = std::byte{'B'};
    land[model_offset + 1U] = std::byte{'M'};
    land[model_offset + 2U] = std::byte{'D'};
    land[model_offset + 3U] = std::byte{'0'};
    const std::size_t bdhc_offset = model_offset + 16U;
    land[bdhc_offset] = std::byte{'B'};
    land[bdhc_offset + 1U] = std::byte{'D'};
    land[bdhc_offset + 2U] = std::byte{'H'};
    land[bdhc_offset + 3U] = std::byte{'C'};
    const auto decoded_land = producer::map::decode_land_data(land);
    PORTEMON_CHECK(decoded_land);
    if (decoded_land) {
        PORTEMON_CHECK(decoded_land.value().collision.size() == 1024);
        PORTEMON_CHECK(decoded_land.value().collision[0].behavior == 6);
        PORTEMON_CHECK(decoded_land.value().collision[0].terrain_response_id == 4);
        PORTEMON_CHECK(decoded_land.value().collision[0].blocked);
        PORTEMON_CHECK(decoded_land.value().buildings.size() == 1);
        PORTEMON_CHECK(decoded_land.value().buildings[0].model_member_id == 17);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].position[0] + 1.5) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].position[1] - 3.25) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].position[2] - 0.75) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].rotation[0] -
                                std::numbers::pi / 2.0) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].rotation[1] - std::numbers::pi) <
                       0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].rotation[2] -
                                3.0 * std::numbers::pi / 2.0) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].scale[0] - 1.0) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].scale[1] + 0.5) < 0.000001);
        PORTEMON_CHECK(std::abs(decoded_land.value().buildings[0].scale[2] - 0.5) < 0.000001);
        PORTEMON_CHECK(decoded_land.value().map_model_bytes.size() == 16);
        PORTEMON_CHECK(decoded_land.value().bdhc_bytes.size() == 4);
        PORTEMON_CHECK(decoded_land.value().bgs_payload.size() == 3);
        const producer::map::CollisionGrid source_grid{32, 32, decoded_land.value().collision};
        const auto encoded_collision = producer::map::encode_collision_grid(source_grid);
        PORTEMON_CHECK(encoded_collision);
        if (encoded_collision) {
            const auto& bytes = encoded_collision.value();
            PORTEMON_CHECK(bytes.size() == 10U + 32U * 32U * 3U);
            PORTEMON_CHECK(bytes[0] == std::byte{'G'} && bytes[1] == std::byte{'4'} &&
                           bytes[2] == std::byte{'C'} && bytes[3] == std::byte{'L'});
            PORTEMON_CHECK(bytes[4] == std::byte{1} && bytes[5] == std::byte{0});
            PORTEMON_CHECK(bytes[6] == std::byte{32} && bytes[7] == std::byte{0});
            PORTEMON_CHECK(bytes[8] == std::byte{32} && bytes[9] == std::byte{0});
            PORTEMON_CHECK(bytes[10] == std::byte{6} && bytes[11] == std::byte{4} &&
                           bytes[12] == std::byte{1});
            const auto decoded_collision = producer::map::decode_collision_grid(bytes);
            PORTEMON_CHECK(decoded_collision);
            if (decoded_collision) {
                PORTEMON_CHECK(decoded_collision.value().width == 32);
                PORTEMON_CHECK(decoded_collision.value().height == 32);
                PORTEMON_CHECK(decoded_collision.value().cells == source_grid.cells);
            }
            auto bad_blocked = bytes;
            bad_blocked[12] = std::byte{2};
            PORTEMON_CHECK(!producer::map::decode_collision_grid(bad_blocked));
        }
    }
    auto bad_land = land;
    bad_land[16] = std::byte{0};
    PORTEMON_CHECK(!producer::map::decode_land_data(bad_land));

    std::vector<std::byte> bdhc(16U + 2U * 8U + 12U + 4U + 8U + 8U + 2U);
    const auto set_bdhc_u16 = [&](std::size_t offset, std::uint16_t value) {
        bdhc[offset] = static_cast<std::byte>(value & 0xffU);
        bdhc[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto set_bdhc_u32 = [&](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bdhc[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    bdhc[0] = std::byte{'B'};
    bdhc[1] = std::byte{'D'};
    bdhc[2] = std::byte{'H'};
    bdhc[3] = std::byte{'C'};
    set_bdhc_u16(4, 2);
    set_bdhc_u16(6, 1);
    set_bdhc_u16(8, 1);
    set_bdhc_u16(10, 1);
    set_bdhc_u16(12, 1);
    set_bdhc_u16(14, 1);
    set_bdhc_u16(16 + 2, 0xfff8);
    set_bdhc_u16(16 + 6, 0xfff8);
    set_bdhc_u16(24 + 2, 8);
    set_bdhc_u16(24 + 6, 8);
    set_bdhc_u32(32 + 4, 0x00010000);
    set_bdhc_u32(44, 0x00010000);
    set_bdhc_u16(48, 0);
    set_bdhc_u16(50, 1);
    set_bdhc_u16(52, 0);
    set_bdhc_u16(54, 0);
    set_bdhc_u16(56 + 2, 7);
    set_bdhc_u16(56 + 4, 1);
    set_bdhc_u16(56 + 6, 0);
    set_bdhc_u16(64, 0);
    const auto decoded_bdhc = producer::map::decode_bdhc(bdhc);
    PORTEMON_CHECK(decoded_bdhc);
    if (decoded_bdhc) {
        PORTEMON_CHECK(decoded_bdhc.value().points.size() == 2);
        PORTEMON_CHECK(decoded_bdhc.value().points[0].x == -8);
        PORTEMON_CHECK(decoded_bdhc.value().points[0].local_edge_x == 8);
        PORTEMON_CHECK(decoded_bdhc.value().slopes.size() == 1);
        PORTEMON_CHECK(std::abs(decoded_bdhc.value().slopes[0].normal[1] - 1.0) < 0.000001);
        PORTEMON_CHECK(decoded_bdhc.value().heights.size() == 1);
        PORTEMON_CHECK(decoded_bdhc.value().heights[0].raw == 0x00010000);
        PORTEMON_CHECK(std::abs(decoded_bdhc.value().heights[0].distance + 1.0) < 0.000001);
        PORTEMON_CHECK(decoded_bdhc.value().plates.size() == 1);
        PORTEMON_CHECK(decoded_bdhc.value().plates[0].walkable);
        PORTEMON_CHECK(decoded_bdhc.value().plates[0].slope_class == "flat");
        PORTEMON_CHECK(std::abs(decoded_bdhc.value().plates[0].plane.distance + 1.0) < 0.000001);
        PORTEMON_CHECK(decoded_bdhc.value().strips.size() == 1);
        PORTEMON_CHECK(decoded_bdhc.value().strips[0].max_z == 7);
        PORTEMON_CHECK(decoded_bdhc.value().strips[0].access_entries ==
                       std::vector<std::uint16_t>{0});
        PORTEMON_CHECK(decoded_bdhc.value().access_entries == std::vector<std::uint16_t>{0});
    }
    auto zero_normal = bdhc;
    std::fill(zero_normal.begin() + 36, zero_normal.begin() + 44, std::byte{0});
    PORTEMON_CHECK(!producer::map::decode_bdhc(zero_normal));
    auto bad_plate_reference = bdhc;
    bad_plate_reference[52] = std::byte{2};
    PORTEMON_CHECK(!producer::map::decode_bdhc(bad_plate_reference));
    auto reversed_plate = bdhc;
    reversed_plate[48] = std::byte{1};
    reversed_plate[50] = std::byte{0};
    PORTEMON_CHECK(!producer::map::decode_bdhc(reversed_plate));
    auto bad_strip_range = bdhc;
    bad_strip_range[60] = std::byte{2};
    PORTEMON_CHECK(!producer::map::decode_bdhc(bad_strip_range));
    auto trailing_bdhc = bdhc;
    trailing_bdhc.push_back(std::byte{0});
    PORTEMON_CHECK(!producer::map::decode_bdhc(trailing_bdhc));
}

void canonical_map_scene_topology_uses_source_plan_and_centroid_cell() {
    producer::MapOperation operation{};
    producer::MapCatalogRecord record{};
    record.id = 61;
    record.matrix_member_id = 100;
    operation.map_catalog.push_back(record);
    const producer::SourceCellSelector selector{100, 0};
    const producer::SourceCellDescriptor descriptor{selector, 0, 0,     61,          0,
                                                    7,        3, false, std::nullopt};
    producer::SourceInventory inventory{};
    inventory.map_ids.push_back(61);
    inventory.cells.push_back(selector);
    inventory.cell_index.push_back(producer::SourceCellMatrix{100, 1, 1, {descriptor}, {}});
    inventory.map_cells.push_back(producer::SourceMapCells{61, {selector}});

    auto topology = producer::map::select_scene_topology(inventory, operation, 61);
    PORTEMON_CHECK(topology);
    if (topology) {
        PORTEMON_CHECK(topology.value().width == 1);
        PORTEMON_CHECK(topology.value().height == 1);
        PORTEMON_CHECK(topology.value().central == descriptor);
        PORTEMON_CHECK(topology.value().cells.size() == 1);
        PORTEMON_CHECK(topology.value().cells.front().offset_x == 0);
        PORTEMON_CHECK(topology.value().cells.front().offset_z == 0);
    }
}

void mechanism_map_center_uses_matching_region_centroid() {
    producer::map::MapMatrix matrix{
        3,
        3,
        "mechanism",
        true,
        true,
        {{0, 0, 0, 42, 0, 11}, {2, 2, 0, 42, 0, 12}, {8, 2, 2, 42, 0, 13}, {4, 1, 1, 99, 0, 14}}};
    auto selected = producer::map::select_map_center_cell(matrix, 42);
    PORTEMON_CHECK(selected);
    if (selected) {
        PORTEMON_CHECK(selected.value().index == 2);
        PORTEMON_CHECK(selected.value().land_data_member_id == 12);
    }
    PORTEMON_CHECK(!producer::map::select_map_center_cell(matrix, 5));
    // Placeholder cells (land member 0xFFFF) never represent a map when a
    // real cell with the same header exists, even at the exact centroid.
    producer::map::MapMatrix safari{
        3,        1,
        "safari", true,
        false,    {{0, 0, 0, 357, 0, 0xffffU}, {1, 1, 0, 357, 0, 0xffffU}, {2, 2, 0, 357, 0, 42U}}};
    auto representative = producer::map::select_representative_cell(safari, 357);
    PORTEMON_CHECK(representative);
    if (representative) {
        PORTEMON_CHECK(representative.value().land_data_member_id == 42U);
        PORTEMON_CHECK(representative.value().index == 2U);
    }
    auto centered = producer::map::select_map_center_cell(safari, 357);
    PORTEMON_CHECK(centered && centered.value().land_data_member_id == 42U);
    // With only placeholders, the centroid placeholder is the fallback.
    producer::map::MapMatrix placeholders{
        2, 1, "only", true, false, {{0, 0, 0, 9, 0, 0xffffU}, {1, 1, 0, 9, 0, 0xffffU}}};
    auto fallback_cell = producer::map::select_representative_cell(placeholders, 9);
    PORTEMON_CHECK(fallback_cell && fallback_cell.value().index == 0U);
}

void building_transform_places_scale_on_the_diagonal() {
    const auto transform = producer::map::building_transform(producer::map::BuildingPlacement{
        0, 17, {8.5, 1.03125, -5.0}, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0}});
    const std::array<double, 16> expected{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 8.5, 1.03125, -5, 1};
    PORTEMON_CHECK(transform == expected);
    const auto scaled = producer::map::building_transform(
        producer::map::BuildingPlacement{0, 17, {0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, {2.0, 3.0, 4.0}});
    PORTEMON_CHECK(scaled[0] == 2.0 && scaled[5] == 3.0 && scaled[10] == 4.0);
    PORTEMON_CHECK(scaled[1] == 0.0 && scaled[2] == 0.0 && scaled[4] == 0.0 && scaled[8] == 0.0);
}

void texture_swap_pack_uses_base_palette_range_shifted_by_replacement() {
    nitro::g3d::TexturePack replacement{};
    replacement.texture_data_offset = 0;
    replacement.compressed_texture_data_offset = 0;
    replacement.compressed_palette_index_offset = 0;
    replacement.palette_data_offset = 2844;
    replacement.palette_data_end = 2860;
    const std::vector<std::byte> replacement_source(100, std::byte{1});
    replacement.source = replacement_source;
    nitro::g3d::TexturePack base{};
    base.texture_data_offset = 0;
    base.compressed_texture_data_offset = 0;
    base.compressed_palette_index_offset = 0;
    base.palette_data_offset = 35552;
    base.palette_data_end = 37072;
    const std::vector<std::byte> base_source(50, std::byte{2});
    base.source = base_source;
    const nitro::g3d::PaletteRecord base_palette{0, "pal0", 35552, 0, 35552};
    auto swap =
        producer::operation_detail::synthetic_texture_swap_pack(replacement, base, base_palette);
    PORTEMON_CHECK(swap.pack.palette_data_offset == 35552U + 100U);
    PORTEMON_CHECK(swap.pack.palette_data_end == 37072U + 100U);
    PORTEMON_CHECK(swap.pack.palettes.size() == 1U);
    if (swap.pack.palettes.size() == 1U)
        PORTEMON_CHECK(swap.pack.palettes[0].data_absolute == 35552U + 100U);
    PORTEMON_CHECK(swap.source_bytes.size() == 150U);
}

void pattern_animation_compiles_to_runtime_clip_shape() {
    const nitro::g3d::PatternAnimation animation{
        "ev_effect", 12, {"tex0"}, {"pal0"}, {{0, "mat0", 0x1000, {{0, 0, 0xff}, {4, 0, 0}}}}};
    const producer::model::AnimationClipSource source{"field-effect", "FIELD_EFFECT_PATTERN",
                                                      "field-effects", 17, std::string(40, 'a')};
    const std::array<std::string, 1> semantic_names{"effect.ev_effect"};
    const producer::LiteralValue clip = producer::model::compile_pattern_clip(
        animation, "effect.ev_effect", source, semantic_names);
    const auto* id = literal_field(clip, "id");
    const auto* kind = literal_field(clip, "kind");
    const auto* compiled = literal_field(clip, "compiled");
    const auto* semantics = literal_field(clip, "semanticNames");
    const auto* clip_source = literal_field(clip, "source");
    PORTEMON_CHECK(id != nullptr && std::get<std::string>(id->value) == "effect.ev_effect");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "pattern");
    PORTEMON_CHECK(compiled != nullptr);
    PORTEMON_CHECK(semantics != nullptr);
    PORTEMON_CHECK(clip_source != nullptr);
    if (clip_source != nullptr) {
        const auto* format = literal_field(*clip_source, "format");
        PORTEMON_CHECK(format != nullptr &&
                       std::get<std::string>(format->value) == "FIELD_EFFECT_PATTERN");
    }
    if (compiled == nullptr)
        return;
    const auto* texture_names = literal_field(*compiled, "textureNames");
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(texture_names != nullptr);
    PORTEMON_CHECK(targets != nullptr);
    if (targets != nullptr) {
        const auto* target_table = std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
        PORTEMON_CHECK(target_table != nullptr && *target_table &&
                       (*target_table)->entries.size() == 1);
        if (target_table != nullptr && *target_table && (*target_table)->entries.size() == 1) {
            const auto* name = literal_field((*target_table)->entries.front().value, "name");
            PORTEMON_CHECK(name != nullptr && std::get<std::string>(name->value) == "mat0");
        }
    }
}

void srt_animation_compiles_to_runtime_clip_shape() {
    const nitro::g3d::SrtAnimation animation{
        "terrain_srt",
        2,
        {{0, "terrain_tex", std::uint32_t{0}, nitro::g3d::SrtCurve{1, 2, "fx16", {-1, 1}},
          std::uint32_t{0x1000}, std::uint32_t{0x1000}, std::uint32_t{0x1000}}}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBTA", "field-effects", 29,
                                                      std::string(40, 'b')};
    const auto projected = producer::model::compile_srt_clip(animation, "terrain.texture", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(targets != nullptr);
    if (targets == nullptr)
        return;
    const auto* target_array = std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
    PORTEMON_CHECK(target_array != nullptr && *target_array &&
                   (*target_array)->entries.size() == 1);
    if (target_array == nullptr || !*target_array || (*target_array)->entries.empty())
        return;
    const auto* channels = literal_field((*target_array)->entries.front().value, "channels");
    PORTEMON_CHECK(channels != nullptr);
    if (channels != nullptr) {
        const auto* trans_t = literal_field(*channels, "transT");
        const auto* keys = trans_t == nullptr ? nullptr : literal_field(*trans_t, "keys");
        PORTEMON_CHECK(keys != nullptr);
    }
}

void joint_animation_compiles_to_runtime_clip_shape() {
    nitro::g3d::JointTarget target{};
    target.index = 0;
    target.node_index = 3;
    target.flags = 1;
    target.trans[0].source = nitro::g3d::JointChannelSource::identity;
    target.trans[1].source = nitro::g3d::JointChannelSource::identity;
    target.trans[2].source = nitro::g3d::JointChannelSource::identity;
    target.rot.source = nitro::g3d::JointChannelSource::identity;
    target.scale[0].source = nitro::g3d::JointChannelSource::identity;
    target.scale[1].source = nitro::g3d::JointChannelSource::identity;
    target.scale[2].source = nitro::g3d::JointChannelSource::identity;
    const nitro::g3d::JointAnimation animation{"pose", 4, 3, {target}, {{0x21U, 3, -4}}, {}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBCA", "field-effects", 31,
                                                      std::string(40, 'c')};
    const auto projected = producer::model::compile_joint_clip(animation, "effect.pose", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* kind = literal_field(projected.value(), "kind");
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "trs");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* flags = literal_field(*compiled, "anmFlags");
    const auto* rot_data = literal_field(*compiled, "rotData");
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(flags != nullptr);
    const auto* rot_rows = rot_data == nullptr
                               ? nullptr
                               : std::get_if<producer::LiteralValue::TableOwner>(&rot_data->value);
    PORTEMON_CHECK(rot_rows != nullptr && *rot_rows && (*rot_rows)->entries.size() == 1);
    if (rot_rows != nullptr && *rot_rows && !(*rot_rows)->entries.empty()) {
        const auto& row = (*rot_rows)->entries.front().value;
        for (const std::string_view field : {"control", "a", "b"})
            PORTEMON_CHECK(literal_field(row, field) != nullptr);
    }
    PORTEMON_CHECK(targets != nullptr);
}

void material_animation_compiles_to_runtime_clip_shape() {
    using nitro::g3d::MaterialChannelSource;
    const nitro::g3d::MaterialTarget target{
        0,
        "mat0",
        {nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x7fff, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::curve, 0x60, 2, 2, false, {1, 2}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x1234, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::constant, 0x2345, 0, 1, false, {}},
         nitro::g3d::MaterialChannel{MaterialChannelSource::curve, 0x70, 1, 1, true, {31}}}};
    const nitro::g3d::MaterialAnimation animation{"color", 4, {target}};
    const producer::model::AnimationClipSource source{"field-effect", "NSBMA", "field-effects", 32,
                                                      std::string(40, 'd')};
    const auto projected =
        producer::model::compile_material_clip(animation, "effect.color", source);
    PORTEMON_CHECK(projected);
    if (!projected)
        return;
    const auto* kind = literal_field(projected.value(), "kind");
    const auto* compiled = literal_field(projected.value(), "compiled");
    PORTEMON_CHECK(kind != nullptr && std::get<std::string>(kind->value) == "color");
    PORTEMON_CHECK(compiled != nullptr);
    if (compiled == nullptr)
        return;
    const auto* targets = literal_field(*compiled, "targets");
    PORTEMON_CHECK(targets != nullptr);
}

void shared_g2d_screen_renderer_rejects_malformed_blocks() {
    const storage::ImmutableBuffer malformed = bytes("not-g2d");
    const auto rendered = producer::g2d::render_screen(malformed->bytes(), malformed->bytes(),
                                                       malformed->bytes(), true, false, nullptr);
    PORTEMON_CHECK(!rendered);
}

void shared_g2d_renderer_uses_canonical_rgb555_expansion() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto palette = bytes(container("NCLR", "PLTT",
                                         std::string("\x03\0", 2) + u16le(3U) + u32le(0U) +
                                             u32le(12U) + u16le(0U) + u16le(3U) + u16le(31U)));
    const auto character = bytes(container("RGCN", "CHAR",
                                           u16le(8U) + u16le(0x20U) + u32le(3U) + u16le(0U) +
                                               u16le(0U) + u32le(0U) + u32le(32U) + u32le(0x18U) +
                                               std::string("\x21", 1) + std::string(31U, '\0')));
    const auto screen =
        bytes(container("RCSN", "SCRN", u16le(8U) + u16le(8U) + u32le(0U) + u32le(2U) + u16le(0U)));
    const auto rendered = producer::g2d::render_screen(character->bytes(), palette->bytes(),
                                                       screen->bytes(), true, true, nullptr);
    PORTEMON_CHECK(rendered);
    if (!rendered)
        return;
    const auto raw = rendered.value()->bytes();
    PORTEMON_CHECK(raw.size() >= 24U + 3U * 4U + 64U);
    if (raw.size() < 24U + 3U * 4U + 64U)
        return;
    const auto channel = [&raw](std::size_t color, std::size_t component) {
        return std::to_integer<std::uint8_t>(raw[24U + color * 4U + component]);
    };
    PORTEMON_CHECK(channel(0U, 0U) == 25U && channel(0U, 3U) == 255U);
    PORTEMON_CHECK(channel(1U, 0U) == 255U && channel(1U, 3U) == 255U);
    PORTEMON_CHECK(channel(2U, 0U) == 0U && channel(2U, 3U) == 255U);
}

void message_bank_compiles_decrypted_glyphs_to_current_g4msg() {
    std::vector<std::byte> member(16);
    const auto put_u16 = [&](std::size_t offset, std::uint16_t value) {
        member[offset] = static_cast<std::byte>(value & 0xffU);
        member[offset + 1] = static_cast<std::byte>(value >> 8U);
    };
    const auto put_u32 = [&](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            member[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    const auto xor16 = [](std::uint16_t left, std::uint16_t right) {
        return static_cast<std::uint16_t>(left ^ right);
    };
    put_u16(0, 1);
    put_u16(2, 0);
    put_u32(4, 12);
    put_u32(8, 2);
    std::uint32_t seed = 596947U % 65536U;
    put_u16(12, xor16(0x0041U, static_cast<std::uint16_t>(seed)));
    seed = (seed + 18749U) % 65536U;
    put_u16(14, xor16(0xffffU, static_cast<std::uint16_t>(seed)));

    auto compiled = producer::messages::compile_bank(member, 40, {{0x0041U, "A"}});
    PORTEMON_CHECK(compiled);
    const std::vector<std::byte> expected{
        std::byte{'G'},  std::byte{'4'},  std::byte{'M'}, std::byte{'S'},  std::byte{1},
        std::byte{0},    std::byte{40},   std::byte{0},   std::byte{40},   std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{1},   std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{1},    std::byte{0},   std::byte{0},    std::byte{0},
        std::byte{40},   std::byte{0},    std::byte{0},   std::byte{0},    std::byte{48},
        std::byte{0},    std::byte{0},    std::byte{0},   std::byte{56},   std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{58},  std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{64},   std::byte{0},   std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{0},    std::byte{0},   std::byte{0},    std::byte{3},
        std::byte{0},    std::byte{0},    std::byte{0},   std::byte{0x41}, std::byte{0},
        std::byte{1},    std::byte{0},    std::byte{0},   std::byte{0},    std::byte{0},
        std::byte{0},    std::byte{'A'},  std::byte{0},   std::byte{0x41}, std::byte{0},
        std::byte{0xff}, std::byte{0xff}, std::byte{1},   std::byte{0},
    };
    PORTEMON_CHECK(compiled.value() == expected);

    constexpr std::array<std::uint16_t, 17> units{
        0x0041U, 0xe000U, 0x25bcU, 0x25bdU, 0xfffeU, 0x0201U, 0x0000U, 0xfffeU, 0x0103U,
        0x0002U, 0x0004U, 0x0005U, 0xfffeU, 0x9999U, 0x0001U, 0x0007U, 0xffffU};
    std::vector<std::byte> text_member(12U + units.size() * 2U);
    const auto write16 = [&text_member](std::size_t offset, std::uint16_t value) {
        text_member[offset] = static_cast<std::byte>(value & 0xffU);
        text_member[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto write32 = [&text_member](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4U; ++index)
            text_member[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    write16(0U, 1U);
    write16(2U, 0U);
    write32(4U, 12U);
    write32(8U, static_cast<std::uint32_t>(units.size()));
    std::uint32_t text_seed = 596947U % 65536U;
    for (std::size_t index = 0; index < units.size(); ++index) {
        write16(12U + index * 2U,
                static_cast<std::uint16_t>(units[index] ^ static_cast<std::uint16_t>(text_seed)));
        text_seed = (text_seed + 18749U) % 65536U;
    }
    const auto text = producer::messages::decode_text_bank(
        text_member, {{0x0041U, "A"}},
        {{0x0100U, "STRVAR_1"}, {0x0200U, "YESNO"}, {0x0201U, "PAUSE"}});
    PORTEMON_CHECK(text);
    if (text)
        PORTEMON_CHECK((text.value() == std::vector<std::string>{
                                            "A\n\r\f{PAUSE}{STRVAR_1 3, 4, 5}{CTRL 0x9999 7}"}));

    constexpr std::array<std::uint16_t, 2> unmapped_units{0x0042U, 0xffffU};
    text_member.resize(12U + unmapped_units.size() * 2U);
    write16(0U, 1U);
    write16(2U, 0U);
    write32(4U, 12U);
    write32(8U, static_cast<std::uint32_t>(unmapped_units.size()));
    text_seed = 596947U % 65536U;
    for (std::size_t index = 0; index < unmapped_units.size(); ++index) {
        write16(12U + index * 2U,
                static_cast<std::uint16_t>(unmapped_units[index] ^
                                           static_cast<std::uint16_t>(text_seed)));
        text_seed = (text_seed + 18749U) % 65536U;
    }
    PORTEMON_CHECK(!producer::messages::decode_text_bank(text_member, {{0x0041U, "A"}}, {}));
    {
        // UI-5 regression: an unknown control code yields no name
        // field at all (never an empty name the asset validator
        // rejects as non-canonical).
        const auto tokenized = producer::messages::tokenize_words(
            {0xfffeU, 0x9999U, 0x0001U, 0x0007U, 0xffffU}, {{0x0041U, "A"}});
        PORTEMON_CHECK(tokenized);
        if (tokenized) {
            bool saw_control_without_name = false;
            bool saw_empty_name = false;
            const auto* root =
                std::get_if<producer::LiteralValue::TableOwner>(&tokenized.value().value);
            if (root) {
                for (const producer::LiteralEntry& token_entry : (*root)->entries) {
                    const auto* record =
                        std::get_if<producer::LiteralValue::TableOwner>(&token_entry.value.value);
                    if (!record)
                        continue;
                    bool is_control = false;
                    bool has_name = false;
                    for (const producer::LiteralEntry& field_entry : (*record)->entries) {
                        if (std::holds_alternative<std::string>(field_entry.key.value) &&
                            std::get<std::string>(field_entry.key.value) == "control")
                            is_control = true;
                        if (std::holds_alternative<std::string>(field_entry.key.value) &&
                            std::get<std::string>(field_entry.key.value) == "name") {
                            has_name = true;
                            if (std::holds_alternative<std::string>(field_entry.value.value) &&
                                std::get<std::string>(field_entry.value.value).empty())
                                saw_empty_name = true;
                        }
                    }
                    if (is_control && !has_name)
                        saw_control_without_name = true;
                }
            }
            PORTEMON_CHECK(saw_control_without_name && !saw_empty_name);
        }
    }
}

void field_font_glyph_member_preserves_tile_and_pixel_order() {
    std::vector<std::byte> bytes;
    const auto u32 = [&bytes](std::uint32_t value) {
        for (unsigned shift = 0; shift < 32; shift += 8)
            bytes.push_back(static_cast<std::byte>((value >> shift) & 0xffU));
    };
    u32(16U);
    u32(80U);
    u32(1U);
    bytes.insert(bytes.end(), {std::byte{16}, std::byte{16}, std::byte{2}, std::byte{2}});
    const std::array<std::byte, 16> tile{
        std::byte{0xe4}, std::byte{0x1b}, std::byte{0xe4}, std::byte{0x1b},
        std::byte{0xe4}, std::byte{0x1b}, std::byte{0xe4}, std::byte{0x1b},
        std::byte{0xe4}, std::byte{0x1b}, std::byte{0xe4}, std::byte{0x1b},
        std::byte{0xe4}, std::byte{0x1b}, std::byte{0xe4}, std::byte{0x1b},
    };
    for (unsigned index = 0; index < 4; ++index)
        bytes.insert(bytes.end(), tile.begin(), tile.end());
    bytes.push_back(std::byte{6});
    auto decoded = producer::fonts::decode_glyph_member(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().glyph_count == 1U);
    PORTEMON_CHECK(decoded.value().fixed_width == 16U && decoded.value().fixed_height == 16U);
    PORTEMON_CHECK(decoded.value().tile_columns == 2U && decoded.value().tile_rows == 2U);
    PORTEMON_CHECK((decoded.value().widths == std::vector<std::uint8_t>{6U}));
    PORTEMON_CHECK(decoded.value().pixels.size() == 256U);
    const std::array<std::uint8_t, 16> expected_row{
        0U, 1U, 2U, 3U, 3U, 2U, 1U, 0U, 0U, 1U, 2U, 3U, 3U, 2U, 1U, 0U,
    };
    PORTEMON_CHECK(
        std::equal(expected_row.begin(), expected_row.end(), decoded.value().pixels.begin()));

    auto truncated = bytes;
    truncated.resize(80U);
    auto bad_width_table = producer::fonts::decode_glyph_member(truncated);
    PORTEMON_CHECK(!bad_width_table);
    auto bad_header = bytes;
    bad_header[4U] = std::byte{15};
    bad_header[5U] = std::byte{0};
    bad_header[6U] = std::byte{0};
    bad_header[7U] = std::byte{0};
    auto invalid_header = producer::fonts::decode_glyph_member(bad_header);
    PORTEMON_CHECK(!invalid_header);

    const auto append_u16 = [](std::vector<std::byte>& destination, std::uint16_t value) {
        destination.push_back(static_cast<std::byte>(value & 0xffU));
        destination.push_back(static_cast<std::byte>(value >> 8U));
    };
    const auto append_u32 = [](std::vector<std::byte>& destination, std::uint32_t value) {
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            destination.push_back(static_cast<std::byte>((value >> shift) & 0xffU));
    };
    std::vector<std::byte> palette_chunk;
    palette_chunk.insert(palette_chunk.end(),
                         {std::byte{'T'}, std::byte{'T'}, std::byte{'L'}, std::byte{'P'}});
    append_u32(palette_chunk, 56U);
    append_u32(palette_chunk, 3U);
    append_u32(palette_chunk, 0U);
    append_u32(palette_chunk, 32U);
    append_u32(palette_chunk, 16U);
    for (std::uint16_t color = 0; color < 16U; ++color)
        append_u16(palette_chunk, color);
    std::vector<std::byte> palette{
        std::byte{'R'},
        std::byte{'L'},
        std::byte{'C'},
        std::byte{'N'},
    };
    append_u16(palette, 0xfeffU);
    append_u16(palette, 0x0100U);
    append_u32(palette, 16U + static_cast<std::uint32_t>(palette_chunk.size()));
    append_u16(palette, 0x10U);
    append_u16(palette, 1U);
    palette.insert(palette.end(), palette_chunk.begin(), palette_chunk.end());

    std::vector<std::byte> focus_tiles;
    for (std::uint8_t slot = 11U; slot <= 14U; ++slot) {
        for (unsigned tile_index = 0; tile_index < 12U; ++tile_index)
            for (unsigned pixel = 0; pixel < 32U; ++pixel)
                focus_tiles.push_back(static_cast<std::byte>(slot | (slot << 4U)));
    }
    std::vector<std::byte> char_chunk;
    char_chunk.insert(char_chunk.end(), 4U, std::byte{0});
    append_u32(char_chunk, 3U);
    char_chunk.insert(char_chunk.end(), 8U, std::byte{0});
    append_u32(char_chunk, static_cast<std::uint32_t>(focus_tiles.size()));
    append_u32(char_chunk, 0x18U);
    char_chunk.insert(char_chunk.end(), focus_tiles.begin(), focus_tiles.end());
    std::vector<std::byte> focus_block{
        std::byte{'R'},
        std::byte{'A'},
        std::byte{'H'},
        std::byte{'C'},
    };
    append_u32(focus_block, 8U + static_cast<std::uint32_t>(char_chunk.size()));
    focus_block.insert(focus_block.end(), char_chunk.begin(), char_chunk.end());
    std::vector<std::byte> focus_member{
        std::byte{'R'},
        std::byte{'G'},
        std::byte{'C'},
        std::byte{'N'},
    };
    append_u16(focus_member, 0xfeffU);
    append_u16(focus_member, 0x0101U);
    append_u32(focus_member, 0x10U + static_cast<std::uint32_t>(focus_block.size()));
    append_u16(focus_member, 0x10U);
    append_u16(focus_member, 1U);
    focus_member.insert(focus_member.end(), focus_block.begin(), focus_block.end());

    const std::vector<producer::fonts::GlyphMapping> charmap{{1U, "A"}};
    const std::vector<std::pair<std::string, std::uint32_t>> expected_charmap{{"A", 1U}};
    const producer::fonts::FontParameters parameters{64U, 24U, 32U, 4U,
                                                     7U,  1U,  2U,  {11U, 12U, 13U, 14U}};
    for (const std::uint32_t font_id : {0U, 1U, 4U}) {
        auto projection = producer::fonts::compile_font(font_id, bytes, focus_member, palette,
                                                        parameters, charmap);
        PORTEMON_CHECK(projection);
        if (!projection)
            continue;
        PORTEMON_CHECK(projection.value().font_id == font_id);
        PORTEMON_CHECK(projection.value().atlas.width == 1024U &&
                       projection.value().atlas.height == 112U);
        PORTEMON_CHECK(projection.value().mask_atlas.width == 1024U &&
                       projection.value().mask_atlas.height == 16U);
        PORTEMON_CHECK(projection.value().focus_indicators.width == 96U &&
                       projection.value().focus_indicators.height == 128U);
        PORTEMON_CHECK(projection.value().glyphs.size() == 2U);
        PORTEMON_CHECK(projection.value().charmap == expected_charmap);
        PORTEMON_CHECK(projection.value().focus_indicators.pixels[3U] == std::byte{0xff});
        const std::size_t transparent_pixel = 0U;
        const std::size_t background_pixel = 3U * 4U;
        for (std::uint32_t variant = 0; variant < 7U; ++variant) {
            const std::size_t atlas_pixel =
                (static_cast<std::size_t>(variant * 16U) * 1024U + 1U) * 4U;
            const auto expected_red = projection.value().palette[variant * 2U + 1U].r;
            PORTEMON_CHECK(std::to_integer<std::uint8_t>(
                               projection.value().atlas.pixels[atlas_pixel]) == expected_red);
            PORTEMON_CHECK(projection.value().atlas.pixels[atlas_pixel + 3U] == std::byte{0xff});
        }
        PORTEMON_CHECK(projection.value().atlas.pixels[transparent_pixel + 3U] == std::byte{0});
        PORTEMON_CHECK(projection.value().mask_atlas.pixels[background_pixel + 2U] ==
                       std::byte{0xff});
        PORTEMON_CHECK(projection.value().mask_atlas.pixels[background_pixel + 3U] ==
                       std::byte{0xff});
    }
    {
        // UI-1 regression: extreme focus geometry must fail cleanly,
        // not wrap the size arithmetic and read past the tile block.
        auto extreme = parameters;
        extreme.focus_frame_width = 536870920U;
        extreme.focus_frame_height = 81314896U;
        extreme.focus_frame_count = 3544619572U;
        PORTEMON_CHECK(
            !producer::fonts::compile_font(0U, bytes, focus_member, palette, extreme, charmap));
        extreme = parameters;
        extreme.focus_frame_count = 0xFFFFFFFFU;
        PORTEMON_CHECK(
            !producer::fonts::compile_font(0U, bytes, focus_member, palette, extreme, charmap));
    }
}

} // namespace

void bundle_operation_tests() {
    const auto file_binding = [](std::string path) {
        std::vector<InputValue> fields;
        fields.push_back(InputValue::string("file"));
        fields.push_back(InputValue::string(std::move(path)));
        return table({std::string("kind"), std::string("path")}, std::move(fields));
    };
    const auto bundle_outputs = [&file_binding](bool reversed) {
        std::vector<InputValue> values;
        if (reversed) {
            values.push_back(file_binding("data/generated/bundle/manifest.lua"));
            values.push_back(file_binding("data/generated/bundle/complete"));
            return table({std::string("manifest"), std::string("complete")}, std::move(values));
        }
        values.push_back(file_binding("data/generated/bundle/complete"));
        values.push_back(file_binding("data/generated/bundle/manifest.lua"));
        return table({std::string("complete"), std::string("manifest")}, std::move(values));
    };
    const auto empty = table({}, {});
    auto decoded = producer::decode_operation("emit.bundle", empty, empty, bundle_outputs(true));
    PORTEMON_CHECK(decoded);
    producer::EmitBundle bundle;
    if (decoded) {
        const auto* emit = std::get_if<producer::EmitBundle>(&decoded.value());
        PORTEMON_CHECK(emit != nullptr);
        if (emit != nullptr) {
            bundle = *emit;
            PORTEMON_CHECK(bundle.outputs.size() == 2);
            if (bundle.outputs.size() == 2) {
                PORTEMON_CHECK(bundle.outputs[0].role == "complete");
                PORTEMON_CHECK(bundle.outputs[0].path == "data/generated/bundle/complete");
                PORTEMON_CHECK(bundle.outputs[1].role == "manifest");
                PORTEMON_CHECK(bundle.outputs[1].path == "data/generated/bundle/manifest.lua");
            }
        }
    }
    const auto bundle_operation = producer::Operation{
        producer::EmitBundle{{{"complete", "data/generated/bundle/complete"},
                              {"manifest", "data/generated/bundle/manifest.lua"}}}};
    {
        std::vector<InputValue> values;
        values.push_back(InputValue::boolean(true));
        auto nonempty = table({std::string("extra")}, std::move(values));
        PORTEMON_CHECK(
            !producer::decode_operation("emit.bundle", nonempty, empty, bundle_outputs(false)));
        PORTEMON_CHECK(
            !producer::decode_operation("emit.bundle", empty, nonempty, bundle_outputs(false)));
    }
    PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, empty));
    {
        std::vector<InputValue> values;
        values.push_back(file_binding("data/generated/bundle/same.bin"));
        values.push_back(file_binding("data/generated/bundle/same.bin"));
        auto duplicate = table({std::string("one"), std::string("two")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, duplicate));
    }
    {
        std::vector<InputValue> values;
        values.push_back(file_binding("data/generated/bundle/../escape.lua"));
        auto escaped = table({std::string("manifest")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_operation("emit.bundle", empty, empty, escaped));
    }
    PORTEMON_CHECK(producer::validate_selector(bundle_operation, empty));
    {
        std::vector<InputValue> values;
        values.push_back(InputValue::boolean(true));
        auto nonempty = table({std::string("selector")}, std::move(values));
        PORTEMON_CHECK(!producer::validate_selector(bundle_operation, nonempty));
    }
    {
        const auto scene_selector = [](double value) {
            std::vector<InputValue> values;
            auto number_value = InputValue::number(value);
            PORTEMON_CHECK(number_value);
            values.push_back(std::move(number_value).value());
            return table({std::string("sceneNumber")}, std::move(values));
        };
        for (const double valid : {1.0, 3.0, 5.0}) {
            auto selected = producer::validate_selector(bundle_operation, scene_selector(valid));
            PORTEMON_CHECK(selected);
            if (selected) {
                const auto* scene = std::get_if<producer::OpeningSceneSelector>(&selected.value());
                PORTEMON_CHECK(scene != nullptr);
                if (scene != nullptr)
                    PORTEMON_CHECK(scene->scene_number == static_cast<std::uint32_t>(valid));
                PORTEMON_CHECK(producer::validate_operation_result(
                    bundle_operation, selected.value(),
                    producer::OperationResult{
                        producer::BundleDefinitionResult{std::string(64, 'a')}}));
            }
        }
        for (const double invalid_value : {0.0, 6.0, 2.5, -1.0}) {
            PORTEMON_CHECK(
                !producer::validate_selector(bundle_operation, scene_selector(invalid_value)));
        }
        std::vector<InputValue> string_values;
        string_values.push_back(InputValue::string("3"));
        PORTEMON_CHECK(!producer::validate_selector(
            bundle_operation, table({std::string("sceneNumber")}, std::move(string_values))));
        std::vector<InputValue> wrong_key_values;
        auto three = InputValue::number(3);
        PORTEMON_CHECK(three);
        wrong_key_values.push_back(std::move(three).value());
        PORTEMON_CHECK(!producer::validate_selector(
            bundle_operation, table({std::string("scene")}, std::move(wrong_key_values))));
    }
    {
        const producer::Operation scene_operation{producer::EmitBundle{
            {{"manifest", "",
              producer::SelectorIdOutput{"data/generated/startup/opening/", ".lua"}}}}};
        producer::BundleFinalize scene_finalize;
        scene_finalize.records.push_back(producer::BundleRecord{
            "manifest",
            false,
            literal_table({{producer::LiteralKey{std::string("schema")},
                            producer::LiteralValue{std::string("synthetic-opening-v1")}}}),
            {}});
        auto scene_artifact = producer::execute_operation(
            scene_operation, producer::JobRef{"opening-scene", "opening-scene:3"}, {}, nullptr, {},
            nullptr, producer::OpeningSceneSelector{3}, "", "", &scene_finalize);
        PORTEMON_CHECK(scene_artifact);
        if (scene_artifact && scene_artifact.value().outputs.size() == 1)
            PORTEMON_CHECK(scene_artifact.value().outputs[0].path ==
                           "data/generated/startup/opening/3.lua");
        else
            PORTEMON_CHECK(false);
    }
    const std::string digest(64, 'a');
    PORTEMON_CHECK(producer::validate_operation_result(
        bundle_operation, producer::OperationResult{producer::BundleDefinitionResult{digest}}));
    PORTEMON_CHECK(
        !producer::validate_operation_result(bundle_operation, producer::OperationResult{}));
    const std::array<std::string, 4> bad_digests{std::string(63, 'a'), std::string(64, 'A'),
                                                 std::string(64, 'g'), std::string(65, 'a')};
    for (const std::string& bad : bad_digests) {
        PORTEMON_CHECK(!producer::validate_operation_result(
            bundle_operation, producer::OperationResult{producer::BundleDefinitionResult{bad}}));
    }
    PORTEMON_CHECK(!producer::validate_operation_result(
        producer::Operation{byte_operation(bytes("x"))},
        producer::OperationResult{producer::BundleDefinitionResult{digest}}));
    PORTEMON_CHECK(producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}},
        {"data/generated/bundle/complete", "data/generated/bundle/manifest.lua"}));
    PORTEMON_CHECK(!producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}}, {}));
    PORTEMON_CHECK(!producer::validate_operation_result_paths(
        producer::OperationResult{producer::BundleDefinitionResult{digest}},
        {"data/generated/bundle/complete", "data/generated/bundle/complete"}));

    PORTEMON_CHECK(producer::validate_profile(profile_with(bundle_operation)));
    PORTEMON_CHECK(!producer::validate_profile(profile_with(
        producer::Operation{producer::EmitBundle{{{"only", "data/generated/bundle/complete"},
                                                  {"copy", "data/generated/bundle/complete"}}}})));
    PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{
        producer::EmitBundle{{{"manifest", "data/generated/../escape.lua"}}}})));
    PORTEMON_CHECK(
        !producer::validate_profile(profile_with(producer::Operation{producer::EmitBundle{{}}})));
    {
        const auto forward = producer::validate_profile(profile_with(bundle_operation));
        const auto reversed = producer::validate_profile(profile_with(producer::Operation{
            producer::EmitBundle{{{"manifest", "data/generated/bundle/manifest.lua"},
                                  {"complete", "data/generated/bundle/complete"}}}}));
        PORTEMON_CHECK(forward && reversed);
        if (forward && reversed)
            PORTEMON_CHECK(forward.value().producer_id == reversed.value().producer_id);
    }

    const producer::LiteralValue manifest_literal =
        literal_table({{producer::LiteralKey{std::string("schema")},
                        producer::LiteralValue{std::string("synthetic-bundle-v1")}}});
    producer::BundleFinalize finalize;
    finalize.records.push_back(producer::BundleRecord{"manifest", false, manifest_literal, {}});
    finalize.records.push_back(
        producer::BundleRecord{"complete", true, {}, bytes("bundle-complete")});
    finalize.references = {"data/generated/bundle/leaf.bin"};
    auto artifact =
        producer::execute_operation(bundle_operation, producer::JobRef{"fixture.bundle", ""}, {},
                                    nullptr, {}, nullptr, {}, {}, "", &finalize);
    PORTEMON_CHECK(artifact);
    if (artifact) {
        PORTEMON_CHECK(artifact.value().outputs.size() == 2);
        if (artifact.value().outputs.size() == 2) {
            PORTEMON_CHECK(artifact.value().outputs[0].path ==
                           "data/generated/bundle/manifest.lua");
            PORTEMON_CHECK(artifact.value().outputs[1].path == "data/generated/bundle/complete");
            auto manifest_body = artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(manifest_body);
            auto expected = codec::encode_lua_data(manifest_literal);
            PORTEMON_CHECK(expected);
            if (manifest_body && expected) {
                const auto body = manifest_body.value()->bytes();
                const auto expected_bytes = std::as_bytes(std::span(expected.value()));
                PORTEMON_CHECK(body.size() == expected_bytes.size() &&
                               std::equal(body.begin(), body.end(), expected_bytes.begin()));
            }
            auto marker_body = artifact.value().outputs[1].blob.materialize();
            PORTEMON_CHECK(marker_body);
            if (marker_body) {
                const auto body = marker_body.value()->bytes();
                PORTEMON_CHECK(
                    body.size() == 15 &&
                    std::string(static_cast<const char*>(static_cast<const void*>(body.data())),
                                body.size()) == "bundle-complete");
            }
        }
        const auto* result =
            std::get_if<producer::BundleDefinitionResult>(&artifact.value().result);
        PORTEMON_CHECK(result != nullptr);
        if (result != nullptr)
            PORTEMON_CHECK(result->definition_digest ==
                           producer::bundle_definition_digest({}, finalize));
    }
    PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                producer::JobRef{"fixture.bundle", ""}, {}, nullptr,
                                                {}, nullptr, {}, {}, ""));
    {
        auto oversized = finalize;
        oversized.records[1].bytes = bytes(std::string(4097, 'a'));
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &oversized));
        auto non_ascii = finalize;
        non_ascii.records[1].bytes = bytes(std::string("mark\x80", 5));
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &non_ascii));
        auto unencodable = finalize;
        unencodable.records[0].literal =
            producer::LiteralValue{std::numeric_limits<double>::quiet_NaN()};
        PORTEMON_CHECK(
            !producer::execute_operation(bundle_operation, producer::JobRef{"fixture.bundle", ""},
                                         {}, nullptr, {}, nullptr, {}, {}, "", &unencodable));
        auto wrong_role = finalize;
        wrong_role.records[1].role = "unknown";
        PORTEMON_CHECK(!producer::execute_operation(bundle_operation,
                                                    producer::JobRef{"fixture.bundle", ""}, {},
                                                    nullptr, {}, nullptr, {}, {}, "", &wrong_role));
    }

    const producer::JobRef leaf{"fixture.leaf", ""};
    std::vector<InputValue> job_fields;
    job_fields.push_back(InputValue::string("fixture.leaf"));
    job_fields.push_back(InputValue::string(""));
    auto job_value = table({std::string("family"), std::string("selector")}, std::move(job_fields));
    std::vector<InputValue> ref_fields;
    ref_fields.push_back(std::move(job_value));
    ref_fields.push_back(InputValue::string("data/generated/bundle/leaf.bin"));
    auto asset_ref_value = table({std::string("job"), std::string("path")}, std::move(ref_fields));
    auto decoded_ref = producer::decode_asset_ref(asset_ref_value);
    PORTEMON_CHECK(decoded_ref);
    if (decoded_ref) {
        PORTEMON_CHECK(decoded_ref.value().job == leaf);
        PORTEMON_CHECK(decoded_ref.value().path == "data/generated/bundle/leaf.bin");
        PORTEMON_CHECK(producer::validate_asset_refs({decoded_ref.value()}, {leaf}));
        PORTEMON_CHECK(!producer::validate_asset_refs({decoded_ref.value()}, {{"other", ""}}));
    }
    {
        std::vector<InputValue> fields;
        fields.push_back(InputValue::string("fixture.leaf"));
        auto partial_job = table({std::string("family")}, std::move(fields));
        std::vector<InputValue> values;
        values.push_back(std::move(partial_job));
        values.push_back(InputValue::string("data/generated/bundle/leaf.bin"));
        auto partial = table({std::string("job"), std::string("path")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_asset_ref(partial));
    }
    {
        std::vector<InputValue> job_fields2;
        job_fields2.push_back(InputValue::string("fixture.leaf"));
        job_fields2.push_back(InputValue::string(""));
        auto job2 = table({std::string("family"), std::string("selector")}, std::move(job_fields2));
        std::vector<InputValue> values;
        values.push_back(std::move(job2));
        values.push_back(InputValue::string("../escape.bin"));
        auto escaped = table({std::string("job"), std::string("path")}, std::move(values));
        PORTEMON_CHECK(!producer::decode_asset_ref(escaped));
    }
    {
        auto packed_leaf = storage::StoredBlob::pack(bytes("leaf-body"));
        PORTEMON_CHECK(packed_leaf);
        if (packed_leaf) {
            const std::vector<producer::DependencyArtifact> dependencies{
                producer::DependencyArtifact{
                    leaf,
                    std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                    {{"data/generated/bundle/leaf.bin", std::move(packed_leaf).value()}}}};
            const producer::AssetRef ref{leaf, "data/generated/bundle/leaf.bin"};
            auto resolved = producer::resolve_asset_ref(dependencies, ref);
            PORTEMON_CHECK(resolved);
            if (resolved) {
                const auto body = resolved.value()->bytes();
                PORTEMON_CHECK(
                    body.size() == 9 &&
                    std::string(static_cast<const char*>(static_cast<const void*>(body.data())),
                                body.size()) == "leaf-body");
            }
            PORTEMON_CHECK(!producer::resolve_asset_ref(
                dependencies, {leaf, "data/generated/bundle/absent.bin"}));
            PORTEMON_CHECK(!producer::resolve_asset_ref(
                dependencies, {{"undeclared", ""}, "data/generated/bundle/leaf.bin"}));
        }
    }
}

void raster_operation_tests() {
    // Independent mode-2 (raw RGBA) G4IM builder/parser: the committed
    // dependency bytes and the output assertions do not share code with the
    // raster owner under test.
    const auto g4im_rgba = [](std::uint32_t width, std::uint32_t height,
                              const std::vector<std::uint8_t>& pixels) {
        std::string encoded;
        encoded.append("G4IM", 4);
        const auto append_u16 = [&encoded](std::uint32_t value) {
            encoded.push_back(static_cast<char>(value & 0xffU));
            encoded.push_back(static_cast<char>((value >> 8U) & 0xffU));
        };
        const auto append_u32 = [&encoded](std::uint32_t value) {
            for (unsigned shift = 0U; shift < 32U; shift += 8U)
                encoded.push_back(static_cast<char>((value >> shift) & 0xffU));
        };
        append_u16(1U);
        append_u16(2U);
        append_u32(width);
        append_u32(height);
        append_u32(0U);
        append_u32(static_cast<std::uint32_t>(pixels.size()));
        encoded.append(static_cast<const char*>(static_cast<const void*>(pixels.data())),
                       pixels.size());
        return bytes(std::string_view(encoded.data(), encoded.size()));
    };
    const auto read_rgba = [](const storage::ImmutableBuffer& artifact) {
        const auto body = artifact->bytes();
        const auto byte_at = [&body](std::size_t offset) {
            return std::to_integer<unsigned>(body[offset]);
        };
        const auto u16_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U);
        };
        const auto u32_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U) | (byte_at(offset + 2U) << 16U) |
                   (byte_at(offset + 3U) << 24U);
        };
        std::vector<std::uint8_t> pixels;
        if (body.size() < 24U || byte_at(0) != 'G' || byte_at(1) != '4' || byte_at(2) != 'I' ||
            byte_at(3) != 'M')
            return pixels;
        const std::size_t count = static_cast<std::size_t>(u32_at(8U)) * u32_at(12U);
        pixels.assign(count * 4U, 0U);
        if (u16_at(6U) == 2U) {
            for (std::size_t index = 0; index < count * 4U; ++index)
                pixels[index] = static_cast<std::uint8_t>(byte_at(24U + index));
        } else if (u16_at(6U) == 1U) {
            const std::size_t colors = u32_at(16U);
            for (std::size_t index = 0; index < count; ++index) {
                const std::size_t slot = byte_at(24U + colors * 4U + index);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[index * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    {
        // UI-2 regression: white alpha-128 over white alpha-1 must stay
        // 255, not wrap the unclamped 256 result to 0.
        producer::raster::PlacedLayer under;
        under.image = producer::raster::Image{1U, 1U, {255U, 255U, 255U, 1U}};
        producer::raster::PlacedLayer over;
        over.image = producer::raster::Image{1U, 1U, {255U, 255U, 255U, 128U}};
        const std::array<producer::raster::PlacedLayer, 2> layers{under, over};
        auto blended = producer::raster::compose(1U, 1U, layers);
        PORTEMON_CHECK(blended && blended.value().pixels[0] == 255U &&
                       blended.value().pixels[1] == 255U && blended.value().pixels[2] == 255U);
    }
    const std::vector<std::uint8_t> base_pixels{255, 0, 0,   255, 0,   255, 0,   255,
                                                0,   0, 255, 255, 255, 255, 255, 255};
    const std::vector<std::uint8_t> wash_pixels(16U, 0U);
    std::vector<std::uint8_t> semi_pixels;
    for (int pixel = 0; pixel < 4; ++pixel)
        semi_pixels.insert(semi_pixels.end(), {0, 0, 0, 128});
    const producer::JobRef leaf{"fixture.leaf", ""};
    const auto dependency = [&leaf](const std::string& path, storage::ImmutableBuffer body) {
        auto packed = storage::StoredBlob::pack(std::move(body));
        PORTEMON_CHECK(packed);
        return producer::DependencyArtifact{
            leaf,
            std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
            {{path, packed ? std::move(packed).value() : storage::StoredBlob{}}}};
    };
    const auto asset_layer = [](const std::string& path, producer::raster::Composition mode,
                                std::optional<producer::RasterOffset> offset = std::nullopt,
                                std::optional<producer::RasterCrop> crop = std::nullopt) {
        producer::RasterLayer layer;
        layer.asset_ref = producer::RasterAssetRef{"fixture.leaf", "", path};
        layer.composition = mode;
        layer.offset = offset;
        layer.crop = crop;
        return layer;
    };
    const std::string base_path = "assets/generated/raster/base.g4im";
    const std::string wash_path = "assets/generated/raster/wash.g4im";
    const auto packed = [](storage::ImmutableBuffer body) {
        auto blob = storage::StoredBlob::pack(std::move(body));
        PORTEMON_CHECK(blob);
        return blob ? std::move(blob).value() : storage::StoredBlob{};
    };
    const std::vector<producer::DependencyArtifact> dependencies{producer::DependencyArtifact{
        leaf,
        std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
        {{base_path, packed(g4im_rgba(2, 2, base_pixels))},
         {wash_path, packed(g4im_rgba(2, 2, semi_pixels))}}}};
    const auto compose_with = [&dependencies](producer::RasterComposeOperation operation,
                                              std::vector<producer::JobRef> depends) {
        return producer::execute_operation(
            producer::Operation{std::move(operation)}, producer::JobRef{"fixture.compose", ""},
            std::move(depends), nullptr, dependencies, nullptr, {}, {}, "");
    };
    // Alpha-over against the shared RgbaImage rounding: semi-transparent
    // black over opaque primaries halves each channel (255 -> 127).
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::alpha_over)};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 1);
            PORTEMON_CHECK(artifact.value().outputs.front().path ==
                           "assets/generated/raster/out.g4im");
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{127, 0, 0,   255, 0,   127, 0,   255,
                                                         0,   0, 127, 255, 127, 127, 127, 255};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
            const auto* result =
                std::get_if<producer::RasterComposeResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->path == "assets/generated/raster/out.g4im");
                PORTEMON_CHECK(result->width == 2 && result->height == 2);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/out.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/other.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{
                    producer::RasterComposeResult{"assets/generated/raster/out.g4im", 3, 2}}));
        }
    }
    // Replace copies source pixels verbatim, including alpha.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::replace)};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body)
                PORTEMON_CHECK(read_rgba(body.value()) == semi_pixels);
        }
    }
    // Signed negative offsets clip against the canvas.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::alpha_over,
                                        producer::RasterOffset{-1, -1})};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{255, 255, 255, 255, 0, 0, 0, 0,
                                                         0,   0,   0,   0,   0, 0, 0, 0};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
        }
    }
    // Checked crop inside a layer; escaping crops reject.
    {
        producer::RasterComposeOperation operation;
        operation.width = 1;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace,
                                        std::nullopt, producer::RasterCrop{1, 0, 1, 2})};
        auto artifact = compose_with(operation, {leaf});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            auto body = artifact.value().outputs.front().blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                const std::vector<std::uint8_t> expected{0, 255, 0, 255, 255, 255, 255, 255};
                PORTEMON_CHECK(read_rgba(body.value()) == expected);
            }
        }
        operation.layers.front().crop = producer::RasterCrop{1, 0, 2, 2};
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
        operation.layers.front().crop = producer::RasterCrop{0, 0, 0, 2};
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
    }
    // AssetRef to an undeclared dependency rejects at execution too.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace)};
        PORTEMON_CHECK(!compose_with(operation, {}));
        PORTEMON_CHECK(!compose_with(operation, {{"fixture.other", ""}}));
        operation.layers.front().asset_ref->path = "assets/generated/raster/absent.g4im";
        PORTEMON_CHECK(!compose_with(operation, {leaf}));
    }
    // Zero canvas and empty layer lists reject in profile validation.
    {
        producer::RasterComposeOperation operation;
        operation.width = 0;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace)};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.width = 2;
        operation.layers.clear();
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
    }
    // Metrics: union opaque bounds across ordered images plus the bottom
    // opaque row dominant color per image (mart semantics).
    {
        const std::vector<std::uint8_t> wide_pixels{
            0, 0, 0, 0, 9,  9,  9,  255, 0,  0,  0,  0,    // row 0: opaque at x=1
            0, 0, 0, 0, 10, 20, 30, 255, 10, 20, 30, 255}; // bottom row
        const std::vector<std::uint8_t> tall_pixels{
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 50, 60, 255, 70, 80, 90, 255, 40, 50, 60, 255};
        const std::string wide_path = "assets/generated/raster/wide.g4im";
        const std::string tall_path = "assets/generated/raster/tall.g4im";
        const std::vector<producer::DependencyArtifact> metric_dependencies{
            producer::DependencyArtifact{
                leaf,
                std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                {{wide_path, packed(g4im_rgba(3, 2, wide_pixels))},
                 {tall_path, packed(g4im_rgba(3, 2, tall_pixels))}}}};
        producer::RasterMetricsOperation operation;
        operation.images = {asset_layer(wide_path, producer::raster::Composition::alpha_over),
                            asset_layer(tall_path, producer::raster::Composition::alpha_over)};
        operation.opaque_bounds = true;
        operation.bottom_edge_colors = true;
        auto artifact = producer::execute_operation(
            producer::Operation{operation}, producer::JobRef{"fixture.metrics", ""}, {leaf},
            nullptr, metric_dependencies, nullptr, {}, {}, "");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result =
                std::get_if<producer::RasterMetricsResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->image_sizes.size() == 2);
                PORTEMON_CHECK(result->opaque_bounds.has_value());
                if (result->opaque_bounds)
                    PORTEMON_CHECK(result->opaque_bounds->x == 0 && result->opaque_bounds->y == 0 &&
                                   result->opaque_bounds->width == 3 &&
                                   result->opaque_bounds->height == 2);
                PORTEMON_CHECK(result->bottom_edge_colors.size() == 2);
                if (result->bottom_edge_colors.size() == 2) {
                    PORTEMON_CHECK(result->bottom_edge_colors[0].r == 10 &&
                                   result->bottom_edge_colors[0].g == 20 &&
                                   result->bottom_edge_colors[0].b == 30);
                    PORTEMON_CHECK(result->bottom_edge_colors[1].r == 40 &&
                                   result->bottom_edge_colors[1].g == 50 &&
                                   result->bottom_edge_colors[1].b == 60);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/out.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{producer::RasterMetricsResult{
                    {{3, 2}, {3, 2}}, std::nullopt, {{10, 20, 30}, {40, 50, 60}}}}));
        }
        // No opaque pixels anywhere cannot produce bounds.
        const std::string blank_path = "assets/generated/raster/blank.g4im";
        const std::vector<producer::DependencyArtifact> blank_dependencies{
            dependency(blank_path, g4im_rgba(2, 2, wash_pixels))};
        producer::RasterMetricsOperation blank;
        blank.images = {asset_layer(blank_path, producer::raster::Composition::alpha_over)};
        blank.opaque_bounds = true;
        PORTEMON_CHECK(!producer::execute_operation(
            producer::Operation{blank}, producer::JobRef{"fixture.metrics", ""}, {leaf}, nullptr,
            blank_dependencies, nullptr, {}, {}, ""));
        // Dimensions-only request needs no opaque pixels.
        blank.opaque_bounds = false;
        auto sized = producer::execute_operation(producer::Operation{blank},
                                                 producer::JobRef{"fixture.metrics", ""}, {leaf},
                                                 nullptr, blank_dependencies, nullptr, {}, {}, "");
        PORTEMON_CHECK(sized);
        if (sized)
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{blank},
                                                               sized.value().result));
    }
    // Decode: closed fields, explicit composition, one input per layer.
    {
        const auto number = [](double value) {
            auto parsed = InputValue::number(value);
            PORTEMON_CHECK(parsed);
            return std::move(parsed).value();
        };
        const auto asset_value = [&base_path] {
            std::vector<InputValue> job_fields;
            job_fields.push_back(InputValue::string("fixture.leaf"));
            job_fields.push_back(InputValue::string(""));
            auto job =
                table({std::string("family"), std::string("selector")}, std::move(job_fields));
            std::vector<InputValue> fields;
            fields.push_back(std::move(job));
            fields.push_back(InputValue::string(base_path));
            return table({std::string("job"), std::string("path")}, std::move(fields));
        };
        const auto layer_value = [&asset_value, &number](bool with_offset, bool bad_mode,
                                                         bool extra_input) {
            std::vector<InputValue> fields;
            std::vector<InputKey> keys;
            keys.emplace_back(std::string("kind"));
            fields.push_back(InputValue::string("asset"));
            keys.emplace_back(std::string("asset"));
            fields.push_back(asset_value());
            keys.emplace_back(std::string("composition"));
            fields.push_back(InputValue::string(bad_mode ? "blend" : "alpha-over"));
            if (with_offset) {
                std::vector<InputValue> offset_fields;
                offset_fields.push_back(number(-1));
                offset_fields.push_back(number(2));
                keys.emplace_back(std::string("offset"));
                fields.push_back(
                    table({std::string("x"), std::string("y")}, std::move(offset_fields)));
            }
            if (extra_input) {
                keys.emplace_back(std::string("crop"));
                std::vector<InputValue> crop_fields;
                crop_fields.push_back(number(0));
                crop_fields.push_back(number(0));
                crop_fields.push_back(number(1));
                crop_fields.push_back(number(1));
                fields.push_back(table({std::string("x"), std::string("y"), std::string("width"),
                                        std::string("height")},
                                       std::move(crop_fields)));
            }
            return table(std::move(keys), std::move(fields));
        };
        const auto layers_value = [&layer_value](bool bad_mode) {
            std::vector<InputValue> layers;
            layers.push_back(layer_value(false, bad_mode, false));
            return table({InputKey{std::int64_t{1}}}, std::move(layers));
        };
        const auto parameters_value = [&layers_value, &number](bool bad_mode) {
            std::vector<InputValue> fields;
            fields.push_back(number(2));
            fields.push_back(number(2));
            fields.push_back(layers_value(bad_mode));
            return table({std::string("width"), std::string("height"), std::string("layers")},
                         std::move(fields));
        };
        const auto empty = table({}, {});
        std::vector<InputValue> output_fields;
        output_fields.push_back(InputValue::string("file"));
        output_fields.push_back(InputValue::string("assets/generated/raster/out.g4im"));
        auto image_output =
            table({std::string("kind"), std::string("path")}, std::move(output_fields));
        std::vector<InputValue> outputs_fields;
        outputs_fields.push_back(std::move(image_output));
        auto compose_outputs = table({std::string("image")}, std::move(outputs_fields));
        auto decoded = producer::decode_operation("raster.compose", empty, parameters_value(false),
                                                  compose_outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::RasterComposeOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr);
            if (operation != nullptr) {
                PORTEMON_CHECK(operation->width == 2 && operation->layers.size() == 1);
                PORTEMON_CHECK(operation->layers.front().asset_ref.has_value());
                PORTEMON_CHECK(
                    producer::validate_profile(profile_with(producer::Operation{*operation})));
                PORTEMON_CHECK(producer::validate_selector(decoded.value(), empty));
            }
        }
        PORTEMON_CHECK(!producer::decode_operation("raster.compose", empty, parameters_value(true),
                                                   compose_outputs));
        PORTEMON_CHECK(!producer::decode_operation("raster.metrics", empty, parameters_value(false),
                                                   compose_outputs));
    }
    // Profile identity covers layer order, asset paths and composition.
    {
        producer::RasterComposeOperation operation;
        operation.width = 2;
        operation.height = 2;
        operation.output = {"assets/generated/raster/out.g4im"};
        operation.layers = {asset_layer(base_path, producer::raster::Composition::replace),
                            asset_layer(wash_path, producer::raster::Composition::alpha_over)};
        const auto forward =
            producer::validate_profile(profile_with(producer::Operation{operation}));
        PORTEMON_CHECK(forward);
        producer::RasterComposeOperation swapped = operation;
        std::swap(swapped.layers[0], swapped.layers[1]);
        const auto reversed =
            producer::validate_profile(profile_with(producer::Operation{swapped}));
        PORTEMON_CHECK(reversed);
        if (forward && reversed)
            PORTEMON_CHECK(forward.value().producer_id != reversed.value().producer_id);
        producer::RasterComposeOperation changed = operation;
        changed.layers[1].composition = producer::raster::Composition::replace;
        const auto altered = producer::validate_profile(profile_with(producer::Operation{changed}));
        PORTEMON_CHECK(altered);
        if (forward && altered)
            PORTEMON_CHECK(forward.value().producer_id != altered.value().producer_id);
    }
}

void g2d_extension_operation_tests() {
    // Independent synthetic NCGR/NCLR/NSCR/NCER/NANR fixtures (container
    // bytes built here, not by the code under test) plus a local G4IM
    // reader, mirroring the raster tests' independence discipline.
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    // Palette: 4bpp, 32 colors. Index 1 = red word, 2 = green, 17 = blue.
    std::string palette_words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        else if (index == 17U)
            word = 0x7c00U;
        palette_words += u16le(word);
    }
    const auto palette = bytes(
        container("NCLR", "PLTT",
                  std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + palette_words));
    // Character: tile 0 solid value 1, tile 1 solid value 2, tile 2 has
    // value 1 at x=0 and value 2 at x=1 on every row.
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto make_screen = [&](std::uint16_t width, std::uint16_t height,
                                 const std::vector<std::uint16_t>& entries) {
        std::string payload = u16le(width) + u16le(height) + u32le(0U) +
                              u32le(static_cast<std::uint32_t>(entries.size() * 2U));
        for (const std::uint16_t entry : entries)
            payload += u16le(entry);
        return bytes(container("RCSN", "SCRN", payload));
    };
    // NCER: cell 0 = one 8x8 object (tile 0, palette 0) at (0,0); cell 1 =
    // empty; cell 2 = one 8x8 object at (-8, 0).
    const auto cell_object = [&](std::uint16_t x_bits) {
        return u16le(0U) + u16le(x_bits) + u16le(0U);
    };
    const auto cells = bytes(
        container("RECN", "CEBK",
                  u16le(3U) + u16le(0U) + u32le(0x18U) + u32le(0U) + std::string(12U, '\0') +
                      u16le(1U) + u16le(0U) + u32le(0U) + u16le(0U) + u16le(0U) + u32le(0U) +
                      u16le(1U) + u16le(0U) + u32le(6U) + cell_object(0U) + cell_object(0x1f8U)));
    // NANR: one forward_loop sequence, loop start 1, frames cell 0 with
    // durations 3 and 5.
    const auto animation = bytes(container(
        "RNAN", "ABNK",
        u16le(1U) + u16le(2U) + u32le(0x18U) + u32le(0x28U) + u32le(0x38U) + std::string(8U, '\0') +
            u16le(2U) + u16le(1U) + u32le(0x00010000U) + u32le(2U) + u32le(0U) + u32le(0U) +
            u16le(3U) + u16le(0U) + u32le(2U) + u16le(5U) + u16le(0U) + u16le(0U) + u16le(0U)));
    const auto source = [](storage::ImmutableBuffer body) {
        return producer::RasterSourceInput{std::move(body), std::nullopt};
    };
    const auto read_rgba = [](const storage::StoredBlob& blob) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const auto u32_at = [&byte_at](std::size_t offset) {
            return byte_at(offset) | (byte_at(offset + 1U) << 8U) | (byte_at(offset + 2U) << 16U) |
                   (byte_at(offset + 3U) << 24U);
        };
        const std::size_t width = u32_at(8U);
        const std::size_t height = u32_at(12U);
        const std::size_t mode = byte_at(6U);
        const std::size_t colors = u32_at(16U);
        pixels.assign(width * height * 4U, 0U);
        for (std::size_t pixel = 0; pixel < width * height; ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto pixel = [](const std::vector<std::uint8_t>& pixels, std::size_t width, std::size_t x,
                          std::size_t y) {
        const std::size_t at = (y * width + x) * 4U;
        return (std::array<std::uint8_t, 4>{pixels[at], pixels[at + 1U], pixels[at + 2U],
                                            pixels[at + 3U]});
    };
    const auto execute = [](const producer::Operation& operation, const std::string& family,
                            std::vector<producer::JobRef> depends = {},
                            std::vector<producer::DependencyArtifact> dependencies = {}) {
        return producer::execute_operation(operation, producer::JobRef{family, ""},
                                           std::move(depends), nullptr, std::move(dependencies),
                                           nullptr, {}, {}, "");
    };
    // nitro.g2d.cell: render, origin, empty-cell policy, palette override.
    {
        producer::G2dCellOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.output = {"assets/generated/g2d/cell.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dCellResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr)
                PORTEMON_CHECK(result->path == "assets/generated/g2d/cell.g4im" &&
                               result->width == 8U && result->height == 8U &&
                               result->origin_x == 0 && result->origin_y == 0);
            PORTEMON_CHECK(pixel(read_rgba(artifact.value().outputs.front().blob), 8U, 3U, 3U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/cell.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.cell_id = 2U;
        auto shifted = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(shifted);
        if (shifted) {
            const auto* result = std::get_if<producer::G2dCellResult>(&shifted.value().result);
            PORTEMON_CHECK(result != nullptr && result->origin_x == -8 && result->width == 8U);
        }
        operation.cell_id = 1U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell"));
        operation.empty_cell = producer::G2dEmptyCellPolicy::transparent_pixel;
        auto transparent = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(transparent);
        if (transparent) {
            const auto* result = std::get_if<producer::G2dCellResult>(&transparent.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 1U && result->height == 1U &&
                           result->origin_x == 0 && result->origin_y == 0);
            PORTEMON_CHECK(pixel(read_rgba(transparent.value().outputs.front().blob), 1U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        operation.empty_cell = producer::G2dEmptyCellPolicy::error;
        operation.cell_id = 0U;
        operation.palette_override = 1U;
        auto overridden = execute(producer::Operation{operation}, "fixture.cell");
        PORTEMON_CHECK(overridden);
        if (overridden)
            PORTEMON_CHECK(pixel(read_rgba(overridden.value().outputs.front().blob), 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
        operation.cell_id = 9U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell"));
    }
    // nitro.g2d.cell_bank: every cell rendered in order at one palette
    // override; an empty cell in the bank fails the whole job.
    {
        const auto two_cells = bytes(container("RECN", "CEBK",
                                               u16le(2U) + u16le(0U) + u32le(0x18U) + u32le(0U) +
                                                   std::string(12U, '\0') + u16le(1U) + u16le(0U) +
                                                   u32le(0U) + u16le(1U) + u16le(0U) + u32le(6U) +
                                                   cell_object(0U) + cell_object(0x1f8U)));
        producer::G2dCellBankOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(two_cells);
        operation.palette_override = 1U;
        operation.cells_output = {"assets/generated/g2d/cells/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.cell-bank");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            const auto* result = std::get_if<producer::G2dCellBankResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->cells.size() == 2U);
            if (result != nullptr && result->cells.size() == 2U) {
                PORTEMON_CHECK(result->cells[0].path == "assets/generated/g2d/cells/0.g4im" &&
                               result->cells[0].width == 8U && result->cells[0].height == 8U &&
                               result->cells[0].origin_x == 0);
                PORTEMON_CHECK(result->cells[1].path == "assets/generated/g2d/cells/1.g4im" &&
                               result->cells[1].origin_x == -8);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result,
                {"assets/generated/g2d/cells/0.g4im", "assets/generated/g2d/cells/1.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.cells = source(cells);
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.cell-bank"));
    }
    // nitro.g2d.archive_scan: supplied expectations agree with the
    // fabricated fact set; mismatched counts reject.
    {
        producer::G2dArchiveScanOperation operation;
        operation.archive_path = "a/0/6/8";
        operation.member_count = 3;
        operation.expected_characters = 1;
        operation.expected_palettes = 1;
        operation.expected_screens = 1;
        operation.expected_compressed = 1;
        operation.expected_raw = 2;
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        producer::G2dArchiveScanResult result;
        result.members = {{0U, "character", false}, {1U, "palette", true}, {2U, "screen", false}};
        PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                           producer::OperationResult{result}));
        PORTEMON_CHECK(
            producer::validate_operation_result_paths(producer::OperationResult{result}, {}));
        result.members[2].kind = "cell";
        PORTEMON_CHECK(!producer::validate_operation_result(producer::Operation{operation},
                                                            producer::OperationResult{result}));
        PORTEMON_CHECK(!producer::validate_operation_result_paths(producer::OperationResult{result},
                                                                  {"assets/generated/x.g4im"}));
    }
    // nitro.g2d.tiles: ordered arrangement with bank/flip, bounds rejects.
    {
        producer::G2dTilesOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.width_tiles = 2;
        operation.height_tiles = 2;
        operation.entries = {{2U, 1U, 0U, 0U, true, false, {}}, {0U, 0U, 1U, 1U, false, false, {}}};
        operation.output = {"assets/generated/g2d/tiles.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.tiles");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 16U && result->height == 16U);
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            // Flipped tile 2 at dest (1,0): value 2 lands at local x=6.
            PORTEMON_CHECK(pixel(pixels, 16U, 14U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 15U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            // Tile 0 in bank 1 at dest (0,1): value 1 -> palette index 17.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 8U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            // Unfilled cells stay transparent.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/tiles.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.entries.front().dest_x = 2U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.tiles"));
        operation.entries.front().dest_x = 1U;
        operation.entries.front().source_index = 9U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.tiles"));
    }
    // nitro.g2d.animation: sequence/frame selection order and metadata.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {1U, 0U};
        operation.frames_output = {"assets/generated/g2d/frames/", ".g4im", 1, 0, {}};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 2);
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->play_mode == "forward_loop" &&
                               result->loop_start_frame_idx == 1U);
                PORTEMON_CHECK(result->frames.size() == 2);
                if (result->frames.size() == 2) {
                    PORTEMON_CHECK(
                        result->frames[0].frame_id == 1U && result->frames[0].duration == 5U &&
                        result->frames[0].path == "assets/generated/g2d/frames/1.g4im" &&
                        result->frames[0].width == 8U && result->frames[0].origin_x == 0);
                    PORTEMON_CHECK(result->frames[1].frame_id == 0U &&
                                   result->frames[1].duration == 3U &&
                                   result->frames[1].path == "assets/generated/g2d/frames/0.g4im");
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result,
                {"assets/generated/g2d/frames/1.g4im", "assets/generated/g2d/frames/0.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/g2d/frames/1.g4im"}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.frame_ids.clear();
        auto all = execute(producer::Operation{operation}, "fixture.animation");
        PORTEMON_CHECK(all);
        if (all) {
            const auto* result = std::get_if<producer::G2dAnimationResult>(&all.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 2 &&
                           result->frames[0].frame_id == 0U && result->frames[1].frame_id == 1U);
        }
        operation.frame_ids = {7U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation"));
        operation.frame_ids.clear();
        operation.sequence_id = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation"));
    }
    // nitro.g2d.animation content-keyed frames: paths are sha1 of the
    // encoded frame bytes; both fixture frames render cell 0, so they
    // share one published output while keeping two result rows.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.sha1_frames_output =
            producer::Sha1FileOutput{"assets/generated/g2d/sha1-frames/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.size() == 1);
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 2);
            if (result != nullptr && result->frames.size() == 2) {
                const auto& frame = result->frames.front();
                PORTEMON_CHECK(frame.bytes_sha1.size() == 40U &&
                               frame.path == "assets/generated/g2d/sha1-frames/" +
                                                 frame.bytes_sha1 + ".g4im" &&
                               result->frames[1].path == frame.path &&
                               result->frames[1].bytes_sha1 == frame.bytes_sha1 &&
                               artifact.value().outputs.front().path == frame.path);
                PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                                   artifact.value().result));
                PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result,
                                                                         {frame.path}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        auto again = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(again && artifact &&
                       again.value().outputs.front().path == artifact.value().outputs.front().path);
        operation.sha1_frames_output->suffix = "g4im";
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sha1_frames_output->suffix = ".g4im";
        operation.sha1_frames_output->directory = "assets/generated/../g2d/";
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sha1_frames_output->directory = "assets/generated/g2d/sha1-frames/";
        operation.atlas_output = producer::FileOutput{"assets/generated/g2d/atlas.g4im"};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        // Admission rejects this combination (above), and central
        // result validation in execute_operation rejects the result
        // a direct call would produce, failing the job instead.
        auto invalid_combo = execute(producer::Operation{operation}, "fixture.animation-sha1");
        PORTEMON_CHECK(!invalid_combo);
    }
    // raster.compose palette copies + screen edits and frame-origin
    // placement: dest 0 <- bank 1 turns value 1 blue; an out-of-range or
    // alternate-reading screen copy fails.
    {
        producer::RasterComposeOperation operation;
        operation.width = 16;
        operation.height = 8;
        operation.output = {"assets/generated/g2d/copies.g4im"};
        producer::RasterLayer layer;
        layer.composition = producer::raster::Composition::replace;
        producer::RasterScreenLayer screen;
        screen.character = source(character);
        screen.palette = source(palette);
        screen.screen = source(make_screen(16U, 8U, {0U, 0U}));
        screen.transparent_zero = true;
        screen.palette_copies = {{0U, 1U, false}, {1U, 0U, false}};
        layer.screen = std::move(screen);
        operation.layers = {layer};
        auto artifact = execute(producer::Operation{operation}, "fixture.copies");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            // Tile 0 (value 1, bank 0) now reads copied bank 1 -> blue.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
        }
        operation.layers.front().screen->palette_copies = {
            {0U, 1U, false}, {1U, 0U, false}, {0U, 0U, true}};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.copies"));
        operation.layers.front().screen->palette_copies = {{5U, 0U, false}};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.copies"));
        // Screen-layer edits replay through the shared screen-edit owner.
        operation.layers.front().screen->palette_copies.clear();
        operation.layers.front().screen->edits = {
            producer::G2dScreenEdit{1U, 1U, 1U, std::nullopt, std::nullopt, std::nullopt}};
        auto edited = execute(producer::Operation{operation}, "fixture.copies");
        PORTEMON_CHECK(edited);
        if (edited) {
            const auto pixels = read_rgba(edited.value().outputs.front().blob);
            // Tile 1 solid value 2 at bank 1 -> index 18 (black in fixture).
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
        }
    }
    // raster.compose animation layer: sequence frame renders source-backed
    // and withOrigin sums the layer offset with the frame intrinsic origin
    // (cell layer with origin -8 placed at offset 8 lands at x=0).
    {
        producer::RasterComposeOperation operation;
        operation.width = 16;
        operation.height = 8;
        operation.output = {"assets/generated/g2d/anim-layer.g4im"};
        producer::RasterLayer animation_layer;
        animation_layer.composition = producer::raster::Composition::alpha_over;
        animation_layer.offset = producer::RasterOffset{8, 0};
        animation_layer.with_origin = true;
        producer::RasterAnimationLayer anim_layer;
        anim_layer.character = source(character);
        anim_layer.palette = source(palette);
        anim_layer.cell = source(cells);
        anim_layer.animation = source(animation);
        anim_layer.sequence_id = 0;
        anim_layer.frame_id = 0;
        animation_layer.animation = std::move(anim_layer);
        operation.layers = {animation_layer};
        auto artifact = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
        }
        producer::RasterLayer cell_layer;
        cell_layer.composition = producer::raster::Composition::alpha_over;
        cell_layer.offset = producer::RasterOffset{8, 0};
        cell_layer.with_origin = true;
        producer::RasterCellLayer cell;
        cell.character = source(character);
        cell.palette = source(palette);
        cell.cell = source(cells);
        cell.cell_id = 2U;
        cell_layer.cell = std::move(cell);
        operation.layers = {cell_layer};
        auto shifted = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(shifted);
        if (shifted) {
            const auto pixels = read_rgba(shifted.value().outputs.front().blob);
            // Offset 8 + intrinsic origin -8 = placement at x=0.
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        operation.layers.front().with_origin = false;
        auto absolute = execute(producer::Operation{operation}, "fixture.anim-layer");
        PORTEMON_CHECK(absolute);
        if (absolute) {
            const auto pixels = read_rgba(absolute.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
    }
    // nitro.g2d.animation file binding: exactly one frame at a literal
    // path; empty-cell frames publish the transparent pixel and flag it.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {1U};
        operation.frames_output = {"", "", 0, 0, "assets/generated/g2d/single.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-file");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 1 &&
                           result->frames[0].path == "assets/generated/g2d/single.g4im" &&
                           !result->frames[0].empty_cell);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        operation.frame_ids = {0U, 1U};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation-file"));
    }
    // G2D-1 regression: frameMasks renders through the slot-window
    // remap (owned palette entries); cell 0 draws palette slot 1, so
    // with window [1,2) every drawn pixel masks white.
    {
        producer::G2dAnimationOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.cells = source(cells);
        operation.animation = source(animation);
        operation.sequence_id = 0;
        operation.frame_ids = {0U};
        operation.frames_output = {"assets/generated/g2d/mask-frames/", ".g4im", 1, 0, {}};
        operation.mask_frames_output =
            producer::IdOutput{"assets/generated/g2d/mask-frames-mask/", ".g4im", 1, 0, ""};
        operation.mask_slot_offset = 1U;
        operation.mask_slot_count = 1U;
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-masks");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dAnimationResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->frames.size() == 1 &&
                           result->frames[0].mask_path ==
                               "assets/generated/g2d/mask-frames-mask/0.g4im");
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            if (artifact.value().outputs.size() == 2U)
                PORTEMON_CHECK(pixel(read_rgba(artifact.value().outputs[1].blob), 8U, 3U, 3U) ==
                               (std::array<std::uint8_t, 4>{255, 255, 255, 255}));
        }
        // Slot outside the window: drawn pixels stay transparent.
        operation.mask_slot_offset = 5U;
        auto outside = execute(producer::Operation{operation}, "fixture.animation-masks");
        PORTEMON_CHECK(outside);
        if (outside && outside.value().outputs.size() == 2U)
            PORTEMON_CHECK(pixel(read_rgba(outside.value().outputs[1].blob), 8U, 3U, 3U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
    }
    // nitro.g2d.palette: ordered bank/entry selection, absolute indices.
    {
        producer::G2dPaletteOperation operation;
        operation.palette = source(palette);
        operation.banks = {1U, 0U};
        operation.entries = std::vector<std::uint32_t>{1U};
        auto artifact = execute(producer::Operation{operation}, "fixture.palette");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result = std::get_if<producer::G2dPaletteResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 2);
            if (result != nullptr && result->entries.size() == 2) {
                PORTEMON_CHECK(result->entries[0].bank == 1U && result->entries[0].index == 17U &&
                               result->entries[0].r == 0U && result->entries[0].g == 0U &&
                               result->entries[0].b == 255U && result->entries[0].a == 255U);
                PORTEMON_CHECK(result->entries[1].bank == 0U && result->entries[1].index == 1U &&
                               result->entries[1].r == 255U && result->entries[1].g == 0U);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.entries.reset();
        operation.banks = {0U};
        auto bank = execute(producer::Operation{operation}, "fixture.palette");
        PORTEMON_CHECK(bank);
        if (bank) {
            const auto* result = std::get_if<producer::G2dPaletteResult>(&bank.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 16);
        }
        operation.banks = {5U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.palette"));
    }
    // nitro.g2d.screen extensions: checked edits plus tile region.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = make_screen(16U, 16U, {0U, 0U, 0U, 0U});
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/g2d/screen.g4im"};
        operation.edits = {producer::G2dScreenEdit{1U, 2U, 0U, true, std::nullopt, std::nullopt}};
        operation.region = producer::G2dScreenRegion{1U, 0U, 1U, 2U};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixels.size() == 8U * 16U * 4U);
            if (pixels.size() == 8U * 16U * 4U) {
                // Edited tile 2 flipped at the top; plain tile 0 below.
                PORTEMON_CHECK(pixel(pixels, 8U, 6U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 8U, 7U, 0U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
                PORTEMON_CHECK(pixel(pixels, 8U, 0U, 8U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.edits.front().index = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.screen"));
        operation.edits.front().index = 1U;
        operation.region = producer::G2dScreenRegion{1U, 1U, 2U, 1U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.screen"));
    }
    // nitro.g2d.screen compose: blank plane plus an overlay blit, then
    // a palette edit on the composed plane-linear entry.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/g2d/compose.g4im"};
        producer::G2dScreenCompose compose;
        compose.width_tiles = 2;
        compose.height_tiles = 2;
        compose.blank = true;
        producer::G2dScreenOverlay overlay;
        overlay.screen = make_screen(16U, 16U, {1U, 1U, 1U, 1U});
        overlay.x = 1;
        overlay.y = 0;
        compose.overlays = {overlay};
        operation.compose = compose;
        operation.edits = {producer::G2dScreenEdit{1U, std::nullopt, 1U, std::nullopt, std::nullopt,
                                                   std::nullopt}};
        auto artifact = execute(producer::Operation{operation}, "fixture.compose");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixels.size() == 16U * 16U * 4U);
            if (pixels.size() == 16U * 16U * 4U) {
                // Blank column stays transparent; edited entry draws
                // tile 1 through palette bank 1 (index 17 = blue).
                // Fixture tile 0 is solid value 1, so blank entries draw red.
                PORTEMON_CHECK(pixel(pixels, 16U, 0U, 0U) ==
                               (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 16U, 8U, 0U) ==
                               (std::array<std::uint8_t, 4>{0, 0, 0, 255}));
                PORTEMON_CHECK(pixel(pixels, 16U, 8U, 8U) ==
                               (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.edits.front().index = 4U;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.compose"));
    }
    // nitro.g2d.screen content-keyed output: path is sha1 of the
    // encoded bytes under the declared directory/suffix.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = make_screen(16U, 16U, {0U, 0U, 0U, 0U});
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.sha1_output =
            producer::Sha1FileOutput{"assets/generated/field/effects/textures/", ".g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->bytes_sha1.size() == 40U &&
                               result->path == "assets/generated/field/effects/textures/" +
                                                   result->bytes_sha1 + ".g4im" &&
                               result->width == 16U && result->height == 16U &&
                               artifact.value().outputs.front().path == result->path);
                PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                                   artifact.value().result));
                PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result,
                                                                         {result->path}));
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        auto again = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(again && artifact &&
                       again.value().outputs.front().path == artifact.value().outputs.front().path);
        operation.output = {"assets/generated/g2d/also-file.g4im"};
        PORTEMON_CHECK(!producer::validate_profile(profile_with(producer::Operation{operation})));
        auto invalid_combo = execute(producer::Operation{operation}, "fixture.screen-sha1");
        PORTEMON_CHECK(!invalid_combo);
    }
    // hgss.message_entries: MAT archive bytes and committed G4MSG.
    {
        std::vector<std::byte> member(16U);
        const auto put_u16 = [&member](std::size_t offset, std::uint16_t value) {
            member[offset] = static_cast<std::byte>(value & 0xffU);
            member[offset + 1U] = static_cast<std::byte>(value >> 8U);
        };
        const auto put_u32 = [&member](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4U; ++index)
                member[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
        };
        put_u16(0U, 1U);
        put_u16(2U, 0U);
        put_u32(4U, 12U);
        put_u32(8U, 2U);
        std::uint32_t seed = 596947U % 65536U;
        put_u16(12U, static_cast<std::uint16_t>(0x0041U ^ seed));
        seed = (seed + 18749U) % 65536U;
        put_u16(14U, static_cast<std::uint16_t>(0xffffU ^ seed));
        // Minimal one-member NARC around the MAT member.
        std::string narc = "NARC" + u16le(0xfffeU) + u16le(0x0100U);
        const std::string btaf = "BTAF" + u32le(20U) + u16le(1U) + u16le(0U) + u32le(0U) +
                                 u32le(static_cast<std::uint32_t>(member.size()));
        const std::string gmif =
            "GMIF" + u32le(static_cast<std::uint32_t>(8U + member.size())) +
            std::string(static_cast<const char*>(static_cast<const void*>(member.data())),
                        member.size());
        narc += u32le(static_cast<std::uint32_t>(16U + btaf.size() + gmif.size())) + u16le(16U) +
                u16le(2U) + btaf + gmif;
        producer::MessageEntriesOperation operation;
        operation.archive = source(bytes(narc));
        operation.bank_id = 0U;
        operation.message_ids = {0U};
        operation.charmap_version = "fixture-v1";
        operation.glyphs = {{0x0041U, "A"}};
        operation.control_names = {{0x0201U, "PAUSE"}};
        auto artifact = execute(producer::Operation{operation}, "fixture.messages");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 1);
            if (result != nullptr && result->entries.size() == 1) {
                PORTEMON_CHECK(result->entries[0].id == 0U && result->entries[0].text == "A");
                PORTEMON_CHECK(result->entries[0].tokens ==
                               (std::vector<std::uint16_t>{0x0041U, 0xffffU, 1U}));
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.message_ids = {5U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.messages"));
        // Committed G4MSG through an explicit AssetRef dependency.
        auto compiled = producer::messages::compile_bank(member, 3U, {{0x0041U, "A"}});
        PORTEMON_CHECK(compiled);
        if (compiled) {
            const producer::JobRef leaf{"fixture.bank", ""};
            auto blob = storage::StoredBlob::pack(bytes(std::string_view(
                static_cast<const char*>(static_cast<const void*>(compiled.value().data())),
                compiled.value().size())));
            PORTEMON_CHECK(blob);
            std::vector<producer::DependencyArtifact> dependencies;
            if (blob)
                dependencies.push_back(producer::DependencyArtifact{
                    leaf,
                    std::make_shared<const producer::OperationResult>(producer::OperationResult{}),
                    {{"assets/generated/fixture/bank.g4msg", std::move(blob).value()}}});
            producer::MessageEntriesOperation from_asset;
            from_asset.asset_ref =
                producer::RasterAssetRef{"fixture.bank", "", "assets/generated/fixture/bank.g4msg"};
            from_asset.message_ids = {0U};
            from_asset.charmap_version = "fixture-v1";
            from_asset.glyphs = operation.glyphs;
            from_asset.control_names = operation.control_names;
            auto via_asset = execute(producer::Operation{from_asset}, "fixture.messages", {leaf},
                                     std::move(dependencies));
            PORTEMON_CHECK(via_asset);
            if (via_asset) {
                const auto* result =
                    std::get_if<producer::MessageEntriesResult>(&via_asset.value().result);
                PORTEMON_CHECK(result != nullptr && result->entries.size() == 1 &&
                               result->entries[0].text == "A");
            }
            PORTEMON_CHECK(!execute(producer::Operation{from_asset}, "fixture.messages", {}, {}));
        }
    }
    // nitro.g2d.tiles entry remap: listed values draw through the mapped
    // palette index; unlisted values stay transparent.
    {
        producer::G2dTilesOperation operation;
        operation.character = source(character);
        operation.palette = source(palette);
        operation.width_tiles = 1;
        operation.height_tiles = 1;
        producer::G2dTileEntry entry;
        entry.source_index = 2;
        entry.remap = {{1U, 2U}, {2U, 1U}};
        operation.entries = {entry};
        operation.output = {"assets/generated/g2d/remap.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 2U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        entry.remap = {{1U, 2U}};
        operation.entries = {entry};
        auto partial = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(partial);
        if (partial) {
            const auto pixels = read_rgba(partial.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
        // A listed remap for value 0 draws through the mapped index
        // (the count-digit background class); unlisted zero stays
        // transparent.
        entry.remap = {{0U, 17U}, {1U, 2U}};
        operation.entries = {entry};
        auto zero_mapped = execute(producer::Operation{operation}, "fixture.remap");
        PORTEMON_CHECK(zero_mapped);
        if (zero_mapped) {
            const auto pixels = read_rgba(zero_mapped.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 2U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 1U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
        }
    }
    // raster.compose solid layers: palette-entry fills at explicit offsets.
    {
        producer::RasterComposeOperation operation;
        operation.width = 8;
        operation.height = 4;
        producer::RasterLayer edge;
        edge.solid = producer::RasterSolidLayer{source(palette), 8U, 1U, 0U, 2U};
        edge.offset = producer::RasterOffset{0, 0};
        producer::RasterLayer body;
        body.solid = producer::RasterSolidLayer{source(palette), 8U, 2U, 0U, 1U};
        body.offset = producer::RasterOffset{0, 1};
        operation.layers = {edge, body};
        operation.output = {"assets/generated/g2d/solid.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.solid");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 7U, 1U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 8U, 0U, 3U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    }
    // nitro.g2d.animation_metadata: sequence/frame timing projection.
    {
        producer::G2dAnimationMetadataOperation operation;
        operation.animation = source(animation);
        auto artifact = execute(producer::Operation{operation}, "fixture.animation-metadata");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            PORTEMON_CHECK(artifact.value().outputs.empty());
            const auto* result =
                std::get_if<producer::G2dAnimationMetadataResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->sequences.size() == 1);
                if (result->sequences.size() == 1) {
                    const auto& sequence = result->sequences.front();
                    PORTEMON_CHECK(
                        sequence.sequence_id == 0U && sequence.play_mode == "forward_loop" &&
                        sequence.loop_start_frame_idx == 1U && sequence.frames.size() == 2);
                    if (sequence.frames.size() == 2)
                        PORTEMON_CHECK(
                            sequence.frames[0].frame_id == 0U && sequence.frames[0].cell == 0U &&
                            sequence.frames[0].duration == 3U &&
                            sequence.frames[0].element == "none" &&
                            sequence.frames[0].scale_x == 1.0 &&
                            sequence.frames[0].rotation == 0.0 &&
                            sequence.frames[1].frame_id == 1U && sequence.frames[1].duration == 5U);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(artifact.value().result, {}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.sequence_ids = {7U};
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.animation-metadata"));
    }
    // raster.pack: ordered images packed left to right, wrapping at the
    // canvas width, with per-frame rects in input order.
    {
        const auto solid_layer = [&](std::uint32_t index) {
            producer::RasterLayer layer;
            layer.solid = producer::RasterSolidLayer{source(palette), 2U, 2U, 0U, index};
            return layer;
        };
        producer::RasterPackOperation operation;
        operation.width = 3;
        operation.output = {"assets/generated/raster/packed.g4im"};
        operation.images = {solid_layer(1U), solid_layer(2U)};
        auto artifact = execute(producer::Operation{operation}, "fixture.pack");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::RasterPackResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->path == "assets/generated/raster/packed.g4im" &&
                               result->width == 3U && result->height == 4U &&
                               result->frames.size() == 2);
                if (result->frames.size() == 2) {
                    PORTEMON_CHECK(result->frames[0].x == 0U && result->frames[0].y == 0U &&
                                   result->frames[0].width == 2U && result->frames[0].height == 2U);
                    PORTEMON_CHECK(result->frames[1].x == 0U && result->frames[1].y == 2U &&
                                   result->frames[1].width == 2U && result->frames[1].height == 2U);
                }
            }
            const auto pixels = read_rgba(artifact.value().outputs.front().blob);
            PORTEMON_CHECK(pixel(pixels, 3U, 0U, 0U) ==
                           (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
            PORTEMON_CHECK(pixel(pixels, 3U, 2U, 0U) == (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
            PORTEMON_CHECK(pixel(pixels, 3U, 0U, 2U) ==
                           (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            PORTEMON_CHECK(producer::validate_operation_result_paths(
                artifact.value().result, {"assets/generated/raster/packed.g4im"}));
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation},
                producer::OperationResult{producer::RasterPackResult{
                    "assets/generated/raster/packed.g4im",
                    3U,
                    4U,
                    {producer::RasterPackFrameResult{2U, 0U, 2U, 2U},
                     producer::RasterPackFrameResult{0U, 2U, 2U, 2U}}}}));
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        operation.width = 1;
        PORTEMON_CHECK(!execute(producer::Operation{operation}, "fixture.pack"));
    }
    // Decode: closed fields on the new operations, plus a valid cell.
    {
        const auto number = [](double value) {
            auto parsed = InputValue::number(value);
            PORTEMON_CHECK(parsed);
            return std::move(parsed).value();
        };
        const auto byte_source_value = [](const storage::ImmutableBuffer& body) {
            auto data = InputValue::bytes(body);
            PORTEMON_CHECK(data);
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("bytes"));
            fields.push_back(data ? std::move(data).value() : InputValue::string(""));
            return table({std::string("kind"), std::string("data")}, std::move(fields));
        };
        const auto empty = table({}, {});
        std::vector<InputValue> source_fields;
        source_fields.push_back(byte_source_value(character));
        source_fields.push_back(byte_source_value(palette));
        source_fields.push_back(byte_source_value(cells));
        auto cell_sources =
            table({std::string("character"), std::string("palette"), std::string("cells")},
                  std::move(source_fields));
        std::vector<InputValue> param_fields;
        param_fields.push_back(number(0));
        param_fields.push_back(InputValue::string("transparent_pixel"));
        auto cell_params =
            table({std::string("cellId"), std::string("emptyCell")}, std::move(param_fields));
        std::vector<InputValue> output_fields;
        output_fields.push_back(InputValue::string("file"));
        output_fields.push_back(InputValue::string("assets/generated/g2d/cell.g4im"));
        auto image_output =
            table({std::string("kind"), std::string("path")}, std::move(output_fields));
        std::vector<InputValue> outputs_fields;
        outputs_fields.push_back(std::move(image_output));
        auto cell_outputs = table({std::string("image")}, std::move(outputs_fields));
        auto decoded_cell =
            producer::decode_operation("nitro.g2d.cell", cell_sources, cell_params, cell_outputs);
        PORTEMON_CHECK(decoded_cell);
        if (decoded_cell) {
            const auto* operation = std::get_if<producer::G2dCellOperation>(&decoded_cell.value());
            PORTEMON_CHECK(operation != nullptr && operation->cell_id == 0U &&
                           operation->empty_cell ==
                               producer::G2dEmptyCellPolicy::transparent_pixel);
            PORTEMON_CHECK(producer::validate_selector(decoded_cell.value(), empty));
        }
        // Unknown empty-cell policy and unknown parameter reject.
        std::vector<InputValue> bad_fields;
        bad_fields.push_back(number(0));
        bad_fields.push_back(InputValue::string("hide"));
        auto bad_params =
            table({std::string("cellId"), std::string("emptyCell")}, std::move(bad_fields));
        PORTEMON_CHECK(
            !producer::decode_operation("nitro.g2d.cell", cell_sources, bad_params, cell_outputs));
        std::vector<InputValue> extra_fields;
        extra_fields.push_back(number(0));
        extra_fields.push_back(number(1));
        auto extra_params =
            table({std::string("cellId"), std::string("role")}, std::move(extra_fields));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.cell", cell_sources, extra_params,
                                                   cell_outputs));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.unknown", cell_sources, cell_params,
                                                   cell_outputs));
    }
}

// S1 model-extension fixtures (independent synthetic BMD0/TEX0/NSBCA builders).
void s1_put_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
}
void s1_put_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}
void s1_put_magic(std::vector<std::byte>& bytes, std::size_t offset, std::string_view magic) {
    for (std::size_t index = 0; index < magic.size(); ++index)
        bytes[offset + index] = static_cast<std::byte>(magic[index]);
}

std::vector<std::byte> s1_lz11_literals(std::span<const std::byte> source) {
    std::vector<std::byte> bytes(4);
    bytes[0] = std::byte{0x11};
    const auto size = static_cast<std::uint32_t>(source.size());
    bytes[1] = static_cast<std::byte>(size & 0xffU);
    bytes[2] = static_cast<std::byte>((size >> 8U) & 0xffU);
    bytes[3] = static_cast<std::byte>((size >> 16U) & 0xffU);
    for (std::size_t offset = 0; offset < source.size();) {
        bytes.push_back(std::byte{0});
        const std::size_t count = std::min<std::size_t>(8, source.size() - offset);
        bytes.insert(bytes.end(), source.begin() + static_cast<std::ptrdiff_t>(offset),
                     source.begin() + static_cast<std::ptrdiff_t>(offset + count));
        offset += count;
    }
    return bytes;
}
std::vector<std::byte> s1_nsbca_identity_fixture() {
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 76;
    constexpr std::size_t record_offset = section_offset + 48;
    std::vector<std::byte> bytes(section_offset + section_size);
    s1_put_magic(bytes, 0, "BCA0");
    s1_put_u16(bytes, 4, 0xfeffU);
    s1_put_u16(bytes, 6, 1);
    s1_put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    s1_put_u16(bytes, 12, 0x10);
    s1_put_u16(bytes, 14, 1);
    s1_put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    s1_put_magic(bytes, section_offset, "JNT0");
    s1_put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));
    const std::size_t dictionary = section_offset + 8;
    bytes[dictionary + 1] = std::byte{1};
    s1_put_u16(bytes, dictionary + 2, 40);
    s1_put_u16(bytes, dictionary + 6, 16);
    const std::size_t entry = dictionary + 16;
    s1_put_u16(bytes, entry, 4);
    s1_put_u16(bytes, entry + 2, 8);
    s1_put_u32(bytes, entry + 4, 48);
    s1_put_magic(bytes, entry + 8, "field_clip");
    s1_put_magic(bytes, record_offset, std::string_view("J\0AC", 4));
    s1_put_u16(bytes, record_offset + 4, 7);
    s1_put_u16(bytes, record_offset + 6, 1);
    s1_put_u32(bytes, record_offset + 8, 3);
    s1_put_u32(bytes, record_offset + 12, 0x18);
    s1_put_u32(bytes, record_offset + 16, 0x18);
    s1_put_u16(bytes, record_offset + 20, 0x18);
    s1_put_u32(bytes, record_offset + 0x18, 0x01000001U);
    return bytes;
}
std::vector<std::byte> s1_mdl0_fixture(std::uint32_t model_offset = 48, bool include_mdl0 = true) {
    constexpr std::size_t file_header_size = 16;
    constexpr std::size_t section_offset = 20;
    constexpr std::size_t section_size = 478;
    constexpr std::size_t file_size = section_offset + section_size;
    std::vector<std::byte> bytes(file_size);
    s1_put_magic(bytes, 0, "BMD0");
    s1_put_u16(bytes, 4, 0xfeffU);
    s1_put_u16(bytes, 6, 1);
    s1_put_u32(bytes, 8, static_cast<std::uint32_t>(file_size));
    s1_put_u16(bytes, 12, 0x10);
    s1_put_u16(bytes, 14, 1);
    s1_put_u32(bytes, file_header_size, section_offset);
    s1_put_magic(bytes, section_offset, include_mdl0 ? "MDL0" : "ZZZ0");
    s1_put_u32(bytes, section_offset + 4, static_cast<std::uint32_t>(section_size));

    const std::size_t section = section_offset;
    const std::size_t dict = section + 8;
    bytes[dict + 1] = std::byte{1};
    s1_put_u16(bytes, dict + 2, 36);
    s1_put_u16(bytes, dict + 6, 16);
    const std::size_t entry = dict + 16;
    s1_put_u16(bytes, entry, 4);
    s1_put_u16(bytes, entry + 2, 8);
    s1_put_u32(bytes, entry + 4, model_offset);
    s1_put_magic(bytes, entry + 8, "model0");
    s1_put_u32(bytes, section + 48, 430);
    s1_put_u32(bytes, section + 48 + 4, 108);
    s1_put_u32(bytes, section + 48 + 8, 168);
    s1_put_u32(bytes, section + 48 + 12, 338);
    bytes[section + 48 + 0x14] = std::byte{0};
    bytes[section + 48 + 0x15] = std::byte{0};
    bytes[section + 48 + 0x16] = std::byte{1};
    bytes[section + 48 + 0x17] = std::byte{1};
    bytes[section + 48 + 0x18] = std::byte{1};
    bytes[section + 48 + 0x19] = std::byte{1};
    s1_put_u32(bytes, section + 48 + 0x1c, 0x2000);
    s1_put_u32(bytes, section + 48 + 0x20, 0x1000);
    s1_put_u16(bytes, section + 48 + 0x24, 3);
    s1_put_u16(bytes, section + 48 + 0x26, 1);
    s1_put_u16(bytes, section + 48 + 0x28, 1);
    s1_put_u16(bytes, section + 48 + 0x2a, 0);
    s1_put_u16(bytes, section + 48 + 0x2c, 0x1000);
    s1_put_u16(bytes, section + 48 + 0x2e, 0x2000);
    s1_put_u16(bytes, section + 48 + 0x30, 0x3000);
    s1_put_u16(bytes, section + 48 + 0x32, 0x4000);
    s1_put_u16(bytes, section + 48 + 0x34, 0x5000);
    s1_put_u16(bytes, section + 48 + 0x36, 0x6000);
    s1_put_u32(bytes, section + 48 + 0x38, 0x800);
    s1_put_u32(bytes, section + 48 + 0x3c, 0x400);
    const std::size_t node_dict = section + 48 + 0x40;
    bytes[node_dict + 1] = std::byte{1};
    s1_put_u16(bytes, node_dict + 2, 36);
    s1_put_u16(bytes, node_dict + 6, 16);
    s1_put_u16(bytes, node_dict + 16, 4);
    s1_put_u16(bytes, node_dict + 18, 8);
    s1_put_u32(bytes, node_dict + 20, 40);
    s1_put_magic(bytes, node_dict + 24, "root");
    s1_put_u16(bytes, node_dict + 40, 0x0007);
    const std::array<std::byte, 18> sbc_bytes{
        std::byte{0x06}, std::byte{0}, std::byte{0},    std::byte{0},    std::byte{0x02},
        std::byte{0},    std::byte{1}, std::byte{0x0b}, std::byte{0x04}, std::byte{0},
        std::byte{0x05}, std::byte{0}, std::byte{0x2b}, std::byte{0x04}, std::byte{0},
        std::byte{0x05}, std::byte{0}, std::byte{0x01},
    };
    std::copy(sbc_bytes.begin(), sbc_bytes.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(section + 48 + 108));
    const std::size_t shape_dict = section + 48 + 338;
    bytes[shape_dict + 1] = std::byte{1};
    s1_put_u16(bytes, shape_dict + 2, 36);
    s1_put_u16(bytes, shape_dict + 6, 16);
    s1_put_u16(bytes, shape_dict + 16, 4);
    s1_put_u16(bytes, shape_dict + 18, 8);
    s1_put_u32(bytes, shape_dict + 20, 40);
    s1_put_magic(bytes, shape_dict + 24, "shp0");
    const std::size_t shape_data = shape_dict + 40;
    s1_put_u32(bytes, shape_data + 8, 16);
    s1_put_u32(bytes, shape_data + 12, 36);
    bytes[shape_data + 16] = std::byte{0x40};
    bytes[shape_data + 17] = std::byte{0x23};
    bytes[shape_data + 18] = std::byte{0x23};
    bytes[shape_data + 19] = std::byte{0x23};
    s1_put_u32(bytes, shape_data + 20, 0);
    s1_put_u32(bytes, shape_data + 24, 0);
    s1_put_u32(bytes, shape_data + 28, 0);
    s1_put_u32(bytes, shape_data + 32, 0x2000);
    s1_put_u32(bytes, shape_data + 36, 0);
    s1_put_u32(bytes, shape_data + 40, 0x30000000);
    s1_put_u32(bytes, shape_data + 44, 0);
    s1_put_u32(bytes, shape_data + 48, 0);
    bytes[shape_data + 48] = std::byte{0x41};
    bytes[shape_data + 49] = std::byte{0};
    bytes[shape_data + 50] = std::byte{0};
    bytes[shape_data + 51] = std::byte{0};
    const std::size_t material_base = section + 48 + 168;
    s1_put_u16(bytes, material_base, 44);
    s1_put_u16(bytes, material_base + 2, 84);
    const std::size_t material_dict = material_base + 4;
    bytes[material_dict + 1] = std::byte{1};
    s1_put_u16(bytes, material_dict + 2, 40);
    s1_put_u16(bytes, material_dict + 6, 16);
    s1_put_u16(bytes, material_dict + 16, 4);
    s1_put_u16(bytes, material_dict + 18, 8);
    s1_put_u16(bytes, material_dict + 20, 126);
    s1_put_magic(bytes, material_dict + 24, "mat0");
    for (const auto [dict_offset, name] :
         {std::pair<std::size_t, std::string_view>{44, "tex0"}, {84, "pal0"}}) {
        const std::size_t binding_dict = material_base + dict_offset;
        bytes[binding_dict + 1] = std::byte{1};
        s1_put_u16(bytes, binding_dict + 2, 40);
        s1_put_u16(bytes, binding_dict + 6, 16);
        s1_put_u16(bytes, binding_dict + 16, 4);
        s1_put_u16(bytes, binding_dict + 18, 8);
        s1_put_u16(bytes, binding_dict + 20, 126);
        bytes[binding_dict + 22] = std::byte{1};
        s1_put_magic(bytes, binding_dict + 24, name);
    }
    const std::size_t material = material_base + 126;
    s1_put_u16(bytes, material + 2, 0x2c);
    s1_put_u32(bytes, material + 4, 0x03e0801f);
    s1_put_u32(bytes, material + 8, 0x3def7c00);
    s1_put_u32(bytes, material + 12, 0x001f00c1);
    s1_put_u32(bytes, material + 16, 0xffffffff);
    s1_put_u32(bytes, material + 20, 0x30000);
    s1_put_u32(bytes, material + 24, 0xffffffff);
    s1_put_u16(bytes, material + 30, 0x140);
    s1_put_u16(bytes, material + 32, 8);
    s1_put_u16(bytes, material + 34, 8);
    s1_put_u32(bytes, material + 36, 0x1000);
    s1_put_u32(bytes, material + 40, 0x1000);
    return bytes;
}

std::vector<std::byte> s1_tex0_fixture() {
    std::vector<std::byte> bytes(184);
    s1_put_magic(bytes, 0, "TEX0");
    s1_put_u32(bytes, 4, static_cast<std::uint32_t>(bytes.size()));
    s1_put_u16(bytes, 12, 4);
    s1_put_u16(bytes, 14, 60);
    s1_put_u32(bytes, 20, 144);
    s1_put_u32(bytes, 36, 176);
    s1_put_u32(bytes, 40, 176);
    s1_put_u16(bytes, 48, 1);
    s1_put_u16(bytes, 52, 104);
    s1_put_u32(bytes, 56, 176);
    bytes[61] = std::byte{1};
    s1_put_u16(bytes, 62, 44);
    s1_put_u16(bytes, 66, 16);
    s1_put_u16(bytes, 76, 8);
    s1_put_u16(bytes, 78, 12);
    s1_put_u32(bytes, 80, (3U << 26U) | (1U << 16U) | (1U << 19U) | (1U << 29U));
    s1_put_magic(bytes, 88, "tex0");
    bytes[105] = std::byte{1};
    s1_put_u16(bytes, 106, 40);
    s1_put_u16(bytes, 110, 16);
    s1_put_u16(bytes, 120, 4);
    s1_put_u16(bytes, 122, 8);
    s1_put_u16(bytes, 124, 0);
    s1_put_u16(bytes, 126, 7);
    s1_put_magic(bytes, 128, "pal0");
    return bytes;
}
std::vector<std::byte> s1_nsbmd_with_embedded_texture_fixture() {
    const auto model = s1_mdl0_fixture();
    const auto textures = s1_tex0_fixture();
    constexpr std::size_t model_section_offset = 24;
    constexpr std::size_t model_section_size = 478;
    const std::size_t texture_section_offset = model_section_offset + model_section_size;
    std::vector<std::byte> bytes(texture_section_offset + textures.size());
    std::copy_n(model.begin(), 16, bytes.begin());
    s1_put_u16(bytes, 14, 2);
    s1_put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    s1_put_u32(bytes, 16, static_cast<std::uint32_t>(model_section_offset));
    s1_put_u32(bytes, 20, static_cast<std::uint32_t>(texture_section_offset));
    std::copy_n(model.begin() + 20, model_section_size,
                bytes.begin() + static_cast<std::ptrdiff_t>(model_section_offset));
    std::copy(textures.begin(), textures.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(texture_section_offset));
    bytes[model_section_offset + 48U + 0x16U] = std::byte{0};
    return bytes;
}

void s1_model_extension_operation_tests() {
    // codec LZ11 strict decode: literal round-trip, header/truncation rejects.
    {
        const std::vector<std::byte> plain{std::byte{1}, std::byte{2}, std::byte{3}, std::byte{4},
                                           std::byte{5}};
        const auto encoded = s1_lz11_literals(plain);
        const auto decoded = codec::decode_lz11(encoded);
        PORTEMON_CHECK(decoded && decoded.value() == plain);
        PORTEMON_CHECK(!codec::decode_lz11(plain));
        std::vector<std::byte> truncated = encoded;
        truncated.pop_back();
        PORTEMON_CHECK(!codec::decode_lz11(truncated));
    }
    // Untextured dynamic materials keep clamp/no-flip defaults even
    // when their stored texture parameter word carries repeat/flip
    // bits (MaterialCompiler rule); textured materials honor the bits.
    {
        auto untextured = s1_mdl0_fixture();
        const std::size_t material_base = 20 + 48 + 168;
        untextured[material_base + 44 + 1] = std::byte{0};          // tex0 binding count
        s1_put_u32(untextured, material_base + 126 + 20, 0xF0000U); // repeat+flip bits set
        const auto materials = producer::model::compile_dynamic_materials(untextured);
        PORTEMON_CHECK(materials && materials.value().size() == 1);
        if (materials && !materials.value().empty()) {
            PORTEMON_CHECK(!materials.value()[0].texture_name.has_value());
            PORTEMON_CHECK(materials.value()[0].wrap ==
                           (std::array<std::string, 2>{"clamp", "clamp"}));
            PORTEMON_CHECK(materials.value()[0].flip == (std::array<bool, 2>{false, false}));
        }
        const auto textured = producer::model::compile_dynamic_materials(s1_mdl0_fixture());
        PORTEMON_CHECK(textured && textured.value().size() == 1);
        if (textured && !textured.value().empty()) {
            PORTEMON_CHECK(textured.value()[0].texture_name.has_value());
            PORTEMON_CHECK(textured.value()[0].wrap ==
                           (std::array<std::string, 2>{"repeat", "repeat"}));
        }
    }
    const auto byte_buffer = [](const std::vector<std::byte>& body) {
        return bytes(std::string_view(
            static_cast<const char*>(static_cast<const void*>(body.data())), body.size()));
    };
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    const auto clip_bytes = s1_nsbca_identity_fixture();
    auto empty_clip_bytes = clip_bytes;
    s1_put_u16(empty_clip_bytes, 20U + 48U + 6U, 0U);
    const auto execute_model = [](const producer::G3dModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.model", ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto base_operation = [&]() {
        producer::G3dModelOperation operation;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        operation.key = "field-effect:test";
        operation.archive_alias = "fixture";
        operation.member_id = 0U;
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    const auto clip_field = [](const producer::LiteralValue& clip,
                               std::string_view name) -> const producer::LiteralValue* {
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&clip.value);
        if (table == nullptr || !*table)
            return nullptr;
        for (const auto& entry : (*table)->entries) {
            const auto* key = std::get_if<std::string>(&entry.key.value);
            if (key != nullptr && *key == name)
                return &entry.value;
        }
        return nullptr;
    };
    const auto descriptor_clips =
        [](const producer::LiteralValue& descriptor) -> const producer::LiteralValue::Table* {
        const auto* animations = literal_field(descriptor, "animations");
        if (animations == nullptr)
            return nullptr;
        const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&animations->value);
        return table != nullptr && *table ? table->get() : nullptr;
    };
    // Clip name override + source strip: compiled clip carries the
    // decoded name and no source record (oracle legend shape); the
    // default form stamps name=id and a nitro source record.
    {
        auto operation = base_operation();
        producer::G3dModelClip clip;
        clip.id = "test.clip";
        clip.semantic_name = "test.clip";
        clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        clip.member_id = 1U;
        clip.name = "decoded_name";
        clip.strip_source = true;
        operation.clips = {clip};
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G3dModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.empty());
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            if (clips != nullptr && clips->entries.size() == 1U) {
                const auto& compiled = clips->entries.front().value;
                const auto* name = clip_field(compiled, "name");
                PORTEMON_CHECK(name != nullptr &&
                               std::get<std::string>(name->value) == "decoded_name");
                PORTEMON_CHECK(clip_field(compiled, "source") == nullptr);
                const auto* semantic = clip_field(compiled, "semanticNames");
                PORTEMON_CHECK(semantic != nullptr &&
                               std::get_if<producer::LiteralValue::TableOwner>(&semantic->value) !=
                                   nullptr);
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        producer::G3dModelClip plain_clip = clip;
        plain_clip.name.reset();
        plain_clip.strip_source = false;
        operation.clips = {plain_clip};
        auto plain = execute_model(operation);
        PORTEMON_CHECK(plain);
        if (plain) {
            const auto* result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            if (clips != nullptr && clips->entries.size() == 1U) {
                const auto& compiled = clips->entries.front().value;
                const auto* name = clip_field(compiled, "name");
                const auto* source = clip_field(compiled, "source");
                PORTEMON_CHECK(name != nullptr &&
                               std::get<std::string>(name->value) == "test.clip" &&
                               source != nullptr);
            }
        }
    }
    // Compressed whole-member sources decode to the identical
    // descriptor; raw bytes under the compressed flag fail cleanly.
    {
        auto operation = base_operation();
        producer::G3dModelClip clip;
        clip.id = "test.clip";
        clip.semantic_name = "test.clip";
        clip.source =
            producer::RasterSourceInput{byte_buffer(s1_lz11_literals(clip_bytes)), std::nullopt};
        clip.member_id = 1U;
        operation.clips = {clip};
        operation.model =
            producer::RasterSourceInput{byte_buffer(s1_lz11_literals(model_bytes)), std::nullopt};
        operation.compressed = true;
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        operation.compressed = false;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        operation.clips = {clip};
        auto plain = execute_model(operation);
        PORTEMON_CHECK(artifact && plain);
        if (artifact && plain) {
            const auto* compressed_result =
                std::get_if<producer::G3dModelResult>(&artifact.value().result);
            const auto* plain_result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            PORTEMON_CHECK(compressed_result != nullptr && plain_result != nullptr);
            if (compressed_result != nullptr && plain_result != nullptr) {
                const auto encoded_compressed =
                    codec::encode_lua_data(compressed_result->descriptor);
                const auto encoded_plain = codec::encode_lua_data(plain_result->descriptor);
                PORTEMON_CHECK(encoded_compressed && encoded_plain &&
                               encoded_compressed.value() == encoded_plain.value());
                PORTEMON_CHECK(compressed_result->geometry_paths == plain_result->geometry_paths &&
                               compressed_result->texture_paths == plain_result->texture_paths);
            }
        }
        operation.compressed = true;
        PORTEMON_CHECK(!execute_model(operation));
    }
    // dropEmpty: targetless clips are skipped and projected; the
    // default form compiles them with an empty dropped list.
    {
        auto operation = base_operation();
        producer::G3dModelClip empty_clip;
        empty_clip.id = "test.empty";
        empty_clip.semantic_name = "test.empty";
        empty_clip.source =
            producer::RasterSourceInput{byte_buffer(empty_clip_bytes), std::nullopt};
        empty_clip.member_id = 2U;
        empty_clip.name = "empty_name";
        empty_clip.drop_empty = true;
        producer::G3dModelClip bound_clip;
        bound_clip.id = "test.clip";
        bound_clip.semantic_name = "test.clip";
        bound_clip.source = producer::RasterSourceInput{byte_buffer(clip_bytes), std::nullopt};
        bound_clip.member_id = 1U;
        bound_clip.drop_empty = true;
        operation.clips = {empty_clip, bound_clip};
        auto artifact = execute_model(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G3dModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.size() == 1U &&
                           result->dropped_clips.front().id == "test.empty" &&
                           result->dropped_clips.front().name == "empty_name");
            const auto* clips = result != nullptr ? descriptor_clips(result->descriptor) : nullptr;
            PORTEMON_CHECK(clips != nullptr && clips->entries.size() == 1U);
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            producer::G3dModelResult tampered = *result;
            tampered.dropped_clips.front().name = "wrong";
            PORTEMON_CHECK(!producer::validate_operation_result(
                producer::Operation{operation}, producer::OperationResult{std::move(tampered)}));
        }
        operation.clips = {empty_clip};
        empty_clip.drop_empty = false;
        operation.clips.front() = empty_clip;
        auto plain = execute_model(operation);
        PORTEMON_CHECK(plain);
        if (plain) {
            const auto* result = std::get_if<producer::G3dModelResult>(&plain.value().result);
            PORTEMON_CHECK(result != nullptr && result->dropped_clips.empty());
        }
    }
}

std::vector<std::byte> s1_btx0_fixture() {
    const auto tex0 = s1_tex0_fixture();
    const std::size_t section_offset = 20;
    std::vector<std::byte> bytes(section_offset + tex0.size());
    s1_put_magic(bytes, 0, "BTX0");
    s1_put_u16(bytes, 4, 0xfeffU);
    s1_put_u16(bytes, 6, 1);
    s1_put_u32(bytes, 8, static_cast<std::uint32_t>(bytes.size()));
    s1_put_u16(bytes, 12, 0x10);
    s1_put_u16(bytes, 14, 1);
    s1_put_u32(bytes, 16, static_cast<std::uint32_t>(section_offset));
    std::copy(tex0.begin(), tex0.end(),
              bytes.begin() + static_cast<std::ptrdiff_t>(section_offset));
    return bytes;
}

void s2_pattern_model_operation_tests() {
    const auto byte_buffer = [](const std::vector<std::byte>& body) {
        return bytes(std::string_view(
            static_cast<const char*>(static_cast<const void*>(body.data())), body.size()));
    };
    const auto pattern_bytes = [](const std::vector<std::uint16_t>& frames,
                                  const std::vector<std::uint8_t>& tex,
                                  const std::vector<std::uint8_t>& pal) {
        std::vector<std::byte> body(4U + frames.size() * 2U + tex.size() + pal.size());
        const auto put16 = [&body](std::size_t offset, std::uint16_t value) {
            body[offset] = static_cast<std::byte>(value & 0xffU);
            body[offset + 1U] = static_cast<std::byte>(value >> 8U);
        };
        const auto put32 = [&body](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4; ++index)
                body[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
        };
        put32(0, static_cast<std::uint32_t>(frames.size()));
        for (std::size_t index = 0; index < frames.size(); ++index)
            put16(4U + index * 2U, frames[index]);
        for (std::size_t index = 0; index < tex.size(); ++index) {
            body[4U + frames.size() * 2U + index] = static_cast<std::byte>(tex[index]);
            body[4U + frames.size() * 2U + tex.size() + index] = static_cast<std::byte>(pal[index]);
        }
        return body;
    };
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    const auto pack_bytes = s1_btx0_fixture();
    const auto tall_pattern = pattern_bytes({0U, 3U}, {0U, 0U}, {0U, 0U});
    const std::string tall_sha1 = codec::sha1_hex(
        std::as_bytes(std::span<const std::byte>(tall_pattern.data(), tall_pattern.size())));
    const auto execute_pattern = [](const producer::PatternModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.pattern", ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto base_pattern_operation = [&]() {
        producer::PatternModelOperation operation;
        operation.model = producer::RasterSourceInput{byte_buffer(model_bytes), std::nullopt};
        operation.pattern = producer::RasterSourceInput{byte_buffer(tall_pattern), std::nullopt};
        operation.key = "field-effect:tall-grass";
        operation.archive_alias = "fixture";
        operation.member_id = 0U;
        operation.num_frame_mode = "fixed";
        operation.num_frame = 4U;
        operation.material_index = 0U;
        operation.clip_id = "tall-grass:animation";
        operation.clip_name = "field-effect-pattern";
        operation.clip_source_type = "field-effect";
        operation.clip_source_format = "FIELD_EFFECT_PATTERN";
        operation.clip_source_archive = "fixture";
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    // Embedded form: decoded rows, numFrame and clip identity land in the
    // compiled pattern clip (oracle compileDynamicEffect shape); the clip
    // source sha1 is computed natively from the pattern member bytes.
    {
        auto operation = base_pattern_operation();
        auto artifact = execute_pattern(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::PatternModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->clip_frame_count == 4U &&
                               result->model_sha1 == codec::sha1_hex(model_bytes) &&
                               result->texture_pack_sha1.empty() &&
                               result->selector_pack_sha1.empty());
                const auto* animations = literal_field(result->descriptor, "animations");
                const auto* rows =
                    animations == nullptr
                        ? nullptr
                        : std::get_if<producer::LiteralValue::TableOwner>(&animations->value);
                PORTEMON_CHECK(rows != nullptr && *rows && (*rows)->entries.size() == 1U);
                if (rows != nullptr && *rows && (*rows)->entries.size() == 1U) {
                    const auto& clip = (*rows)->entries.front().value;
                    const auto* name = literal_field(clip, "name");
                    const auto* frames = literal_field(clip, "frameCount");
                    const auto* source = literal_field(clip, "source");
                    PORTEMON_CHECK(name != nullptr &&
                                   std::get<std::string>(name->value) == "field-effect-pattern" &&
                                   frames != nullptr && std::get<double>(frames->value) == 4.0 &&
                                   source != nullptr);
                    if (source != nullptr) {
                        const auto* sha1 = literal_field(*source, "sha1");
                        const auto* member = literal_field(*source, "memberId");
                        PORTEMON_CHECK(sha1 != nullptr &&
                                       std::get<std::string>(sha1->value) == tall_sha1 &&
                                       member != nullptr && std::get<double>(member->value) == 0.0);
                    }
                    const auto* compiled = literal_field(clip, "compiled");
                    const auto* targets =
                        compiled == nullptr ? nullptr : literal_field(*compiled, "targets");
                    const auto* target_rows =
                        targets == nullptr
                            ? nullptr
                            : std::get_if<producer::LiteralValue::TableOwner>(&targets->value);
                    PORTEMON_CHECK(target_rows != nullptr && *target_rows &&
                                   (*target_rows)->entries.size() == 1U);
                    if (target_rows != nullptr && *target_rows &&
                        (*target_rows)->entries.size() == 1U) {
                        const auto* keys =
                            literal_field((*target_rows)->entries.front().value, "keys");
                        const auto* key_rows =
                            keys == nullptr
                                ? nullptr
                                : std::get_if<producer::LiteralValue::TableOwner>(&keys->value);
                        PORTEMON_CHECK(key_rows != nullptr && *key_rows &&
                                       (*key_rows)->entries.size() == 2U);
                        if (key_rows != nullptr && *key_rows && (*key_rows)->entries.size() == 2U) {
                            const auto* frame =
                                literal_field((*key_rows)->entries[1].value, "frame");
                            const auto* tex =
                                literal_field((*key_rows)->entries[1].value, "texIdx");
                            PORTEMON_CHECK(frame != nullptr &&
                                           std::get<double>(frame->value) == 3.0 &&
                                           tex != nullptr && std::get<double>(tex->value) == 0.0);
                        }
                    }
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
        // Hold mode derives numFrame from the decoded last frame.
        operation.num_frame_mode = "hold";
        operation.hold_frame = 12U;
        operation.num_frame = 0U;
        auto held = execute_pattern(operation);
        PORTEMON_CHECK(held);
        if (held) {
            const auto* result = std::get_if<producer::PatternModelResult>(&held.value().result);
            PORTEMON_CHECK(result != nullptr && result->clip_frame_count == 13U);
        }
        operation.num_frame_mode = "fixed";
        operation.num_frame = 9U;
        PORTEMON_CHECK(!execute_pattern(operation));
        operation.num_frame = 4U;
        operation.pattern = producer::RasterSourceInput{
            byte_buffer(pattern_bytes({0U, 3U}, {5U, 0U}, {0U, 0U})), std::nullopt};
        PORTEMON_CHECK(!execute_pattern(operation));
        operation.pattern = producer::RasterSourceInput{byte_buffer(tall_pattern), std::nullopt};
        operation.material_index = 9U;
        PORTEMON_CHECK(!execute_pattern(operation));
    }
    // Reaction form: base+descriptor pattern members synthesize the
    // cumulative clip; frame count derives natively (1 + 2 = 3).
    {
        auto operation = base_pattern_operation();
        operation.key = "field-effect:follower-reaction-1";
        operation.clip_id = "follower_reaction_1:animation";
        operation.clip_name = "follower-reaction-pattern";
        operation.texture_pack = producer::RasterSourceInput{byte_buffer(pack_bytes), std::nullopt};
        operation.selector_pack =
            producer::RasterSourceInput{byte_buffer(pack_bytes), std::nullopt};
        operation.pattern = producer::RasterSourceInput{
            byte_buffer(pattern_bytes({0U, 2U}, {0U, 0U}, {0U, 0U})), std::nullopt};
        operation.base_pattern =
            producer::RasterSourceInput{byte_buffer(pattern_bytes({0U}, {0U}, {0U})), std::nullopt};
        operation.num_frame = 0U;
        auto artifact = execute_pattern(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::PatternModelResult>(&artifact.value().result);
            const std::string pack_sha1 = codec::sha1_hex(
                std::as_bytes(std::span<const std::byte>(pack_bytes.data(), pack_bytes.size())));
            PORTEMON_CHECK(result != nullptr && result->texture_pack_sha1 == pack_sha1 &&
                           result->selector_pack_sha1 == pack_sha1 &&
                           result->clip_frame_count == 3U);
            if (result != nullptr) {
                const auto* materials = literal_field(result->descriptor, "materials");
                const auto* material_rows =
                    materials == nullptr
                        ? nullptr
                        : std::get_if<producer::LiteralValue::TableOwner>(&materials->value);
                PORTEMON_CHECK(material_rows != nullptr && *material_rows &&
                               (*material_rows)->entries.size() == 1U);
                if (material_rows != nullptr && *material_rows &&
                    (*material_rows)->entries.size() == 1U) {
                    const auto* variants =
                        literal_field((*material_rows)->entries.front().value, "variants");
                    const auto* variant_rows =
                        variants == nullptr
                            ? nullptr
                            : std::get_if<producer::LiteralValue::TableOwner>(&variants->value);
                    PORTEMON_CHECK(variant_rows != nullptr && *variant_rows &&
                                   (*variant_rows)->entries.size() == 1U);
                }
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
        }
    }
    // Decode: rom member sources required; frame-mode scalars strict.
    {
        const auto checked_number = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto narc_member = [&](const char* path, std::uint32_t member_id) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("narc_member"));
            fields.push_back(InputValue::string(path));
            fields.push_back(checked_number(static_cast<double>(member_id)));
            return table({std::string("kind"), std::string("path"), std::string("memberId")},
                         std::move(fields));
        };
        std::vector<InputValue> source_fields;
        source_fields.push_back(narc_member("fixture.narc", 0U));
        source_fields.push_back(narc_member("fixture.narc", 7U));
        auto sources =
            table({std::string("model"), std::string("pattern")}, std::move(source_fields));
        const auto make_parameters = [&](bool hold_mode) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("field-effect:tall-grass"));
            fields.push_back(InputValue::string("fixture"));
            fields.push_back(checked_number(0.0));
            fields.push_back(InputValue::string(hold_mode ? "hold" : "fixed"));
            if (hold_mode) {
                fields.push_back(checked_number(12.0));
            } else {
                fields.push_back(checked_number(4.0));
            }
            fields.push_back(InputValue::string("tall-grass:animation"));
            fields.push_back(InputValue::string("field-effect-pattern"));
            fields.push_back(InputValue::string("field-effect"));
            fields.push_back(InputValue::string("FIELD_EFFECT_PATTERN"));
            fields.push_back(InputValue::string("fixture"));
            return table({std::string("key"), std::string("archiveAlias"), std::string("memberId"),
                          std::string("numFrameMode"),
                          std::string(hold_mode ? "holdFrame" : "numFrame"), std::string("clipId"),
                          std::string("clipName"), std::string("clipSourceType"),
                          std::string("clipSourceFormat"), std::string("clipSourceArchive")},
                         std::move(fields));
        };
        const auto bank_output = [](const char* directory, const char* suffix) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("key"));
            fields.push_back(InputValue::string(directory));
            fields.push_back(InputValue::string(suffix));
            return table({std::string("kind"), std::string("directory"), std::string("suffix")},
                         std::move(fields));
        };
        std::vector<InputValue> output_fields;
        output_fields.push_back(bank_output("assets/generated/field/effects/geometry/", ".g4gx"));
        output_fields.push_back(bank_output("assets/generated/field/effects/textures/", ".g4tx"));
        auto outputs = table({std::string("geometryBanks"), std::string("textureBanks")},
                             std::move(output_fields));
        auto decoded = producer::decode_operation("nitro.g3d.pattern_model", sources,
                                                  make_parameters(false), outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::PatternModelOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->num_frame == 4U &&
                           operation->num_frame_mode == "fixed" && !operation->base_pattern &&
                           !operation->texture_pack && !operation->selector_pack);
        }
        auto held = producer::decode_operation("nitro.g3d.pattern_model", sources,
                                               make_parameters(true), outputs);
        PORTEMON_CHECK(held);
        if (held) {
            const auto* operation = std::get_if<producer::PatternModelOperation>(&held.value());
            PORTEMON_CHECK(operation != nullptr && operation->hold_frame == 12U &&
                           operation->num_frame_mode == "hold");
        }
        // Fixed mode without numFrame rejects at decode.
        {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("field-effect:tall-grass"));
            fields.push_back(InputValue::string("fixture"));
            fields.push_back(checked_number(0.0));
            fields.push_back(InputValue::string("tall-grass:animation"));
            fields.push_back(InputValue::string("field-effect-pattern"));
            fields.push_back(InputValue::string("field-effect"));
            fields.push_back(InputValue::string("FIELD_EFFECT_PATTERN"));
            fields.push_back(InputValue::string("fixture"));
            auto parameters = table(
                {std::string("key"), std::string("archiveAlias"), std::string("memberId"),
                 std::string("clipId"), std::string("clipName"), std::string("clipSourceType"),
                 std::string("clipSourceFormat"), std::string("clipSourceArchive")},
                std::move(fields));
            PORTEMON_CHECK(!producer::decode_operation("nitro.g3d.pattern_model", sources,
                                                       parameters, outputs));
        }
    }
}

void s2_building_model_operation_tests() {
    const auto put16 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
        bytes[offset] = static_cast<std::byte>(value & 0xffU);
        bytes[offset + 1U] = static_cast<std::byte>(value >> 8U);
    };
    const auto put32 = [](std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    const auto make_narc = [&](const std::vector<std::vector<std::byte>>& members) {
        std::size_t data_size = 0;
        for (const auto& member : members)
            data_size += member.size();
        const std::size_t btaf_size = 12U + members.size() * 8U;
        const std::size_t gmif_offset = 16U + btaf_size;
        std::vector<std::byte> narc(gmif_offset + 8U + data_size);
        const auto put_magic = [&](std::size_t offset, std::string_view value) {
            for (std::size_t index = 0; index < value.size(); ++index)
                narc[offset + index] = static_cast<std::byte>(value[index]);
        };
        put_magic(0, "NARC");
        put16(narc, 4, 0xfffeU);
        put16(narc, 6, 0x0100U);
        put32(narc, 8, static_cast<std::uint32_t>(narc.size()));
        put16(narc, 12, 16);
        put16(narc, 14, 2);
        put_magic(16, "BTAF");
        put32(narc, 20, static_cast<std::uint32_t>(btaf_size));
        put16(narc, 24, static_cast<std::uint16_t>(members.size()));
        std::uint32_t member_offset = 0;
        for (std::size_t index = 0; index < members.size(); ++index) {
            put32(narc, 28 + index * 8, member_offset);
            member_offset += static_cast<std::uint32_t>(members[index].size());
            put32(narc, 32 + index * 8, member_offset);
        }
        put_magic(gmif_offset, "GMIF");
        put32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + member_offset));
        std::size_t data_offset = gmif_offset + 8U;
        for (const auto& member : members) {
            std::copy(member.begin(), member.end(),
                      narc.begin() + static_cast<std::ptrdiff_t>(data_offset));
            data_offset += member.size();
        }
        return narc;
    };
    const auto filler =
        std::vector<std::byte>{std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}};
    const auto model_bytes = s1_nsbmd_with_embedded_texture_fixture();
    std::vector<std::vector<std::byte>> models(20, filler);
    models[17] = model_bytes;
    models[18] = model_bytes;
    models[19] = model_bytes;
    std::vector<std::byte> static_list(0x18U);
    put16(static_list, 0, 0xffffU);
    std::vector<std::byte> dynamic_list(0x18U);
    put16(dynamic_list, 0, 1U);
    put32(dynamic_list, 8, 0U);
    put32(dynamic_list, 12, 0xffffffffU);
    std::vector<std::vector<std::byte>> anim_lists(20, filler);
    anim_lists[17] = static_list;
    anim_lists[18] = dynamic_list;
    anim_lists[19] = static_list;
    std::vector<std::byte> land(16U + 4U + 3U + 0x800U + 0x30U + 16U + 4U);
    put32(land, 0, 0x800U);
    put32(land, 4, 0x30U);
    put32(land, 8, 16U);
    put32(land, 12, 4U);
    put16(land, 16, 0x1234U);
    put16(land, 18, 3U);
    land[23] = std::byte{6};
    land[24] = std::byte{0x84};
    const std::size_t building_offset = 23U + 0x800U;
    put32(land, building_offset, 17U);
    put16(land, building_offset + 4U, 0x8000U);
    put16(land, building_offset + 6U, 0xfffeU);
    put16(land, building_offset + 8U, 0x4000U);
    put16(land, building_offset + 10U, 3U);
    put16(land, building_offset + 12U, 0xc000U);
    put16(land, building_offset + 14U, 0U);
    put32(land, building_offset + 16U, 0x00004000U);
    put32(land, building_offset + 20U, 0x00008000U);
    put32(land, building_offset + 24U, 0x0000c000U);
    put32(land, building_offset + 28U, 0x00001000U);
    put32(land, building_offset + 32U, 0xfffff800U);
    put32(land, building_offset + 36U, 0x00000800U);
    const std::size_t land_model_offset = building_offset + 0x30U;
    land[land_model_offset] = std::byte{'B'};
    land[land_model_offset + 1U] = std::byte{'M'};
    land[land_model_offset + 2U] = std::byte{'D'};
    land[land_model_offset + 3U] = std::byte{'0'};
    const std::size_t land_bdhc_offset = land_model_offset + 16U;
    land[land_bdhc_offset] = std::byte{'B'};
    land[land_bdhc_offset + 1U] = std::byte{'D'};
    land[land_bdhc_offset + 2U] = std::byte{'H'};
    land[land_bdhc_offset + 3U] = std::byte{'C'};
    const std::vector<std::pair<std::string, std::vector<std::byte>>> files{
        {"mat.bin",
         make_narc({{std::byte{1}, std::byte{1}, std::byte{1}, std::byte{0}, std::byte{0},
                     std::byte{7}, std::byte{0}, std::byte{0}, std::byte{0}}})},
        {"area.bin", make_narc({{std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0},
                                 std::byte{0}, std::byte{0}, std::byte{0}, std::byte{0}}})},
        {"land.bin", make_narc({land})},
        {"cfg.bin", make_narc({{std::byte{2}, std::byte{0}, std::byte{17}, std::byte{0},
                                std::byte{18}, std::byte{0}}})},
        {"tex.bin", make_narc({s1_btx0_fixture()})},
        {"imod.bin", make_narc(models)},
        {"ianim.bin", make_narc(anim_lists)},
        {"emod.bin", make_narc({filler})},
        {"eanim.bin", make_narc({filler})},
        {"banim.bin", make_narc({s1_nsbca_identity_fixture()})},
    };
    constexpr std::size_t fnt_offset = 0x200;
    constexpr std::size_t fat_offset = 0x300;
    std::size_t data_offset = 0x400;
    std::size_t fnt_size = 8;
    for (const auto& [name, content] : files)
        fnt_size += 1U + name.size();
    fnt_size += 1U;
    std::size_t rom_size = data_offset;
    for (const auto& [name, content] : files)
        rom_size += content.size();
    std::vector<std::byte> rom(rom_size);
    for (std::size_t index = 0; index < 4; ++index)
        rom[0x0c + index] = static_cast<std::byte>("HNIJ"[index]);
    put32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
    put32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
    put32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
    put32(rom, 0x4c, static_cast<std::uint32_t>(files.size() * 8U));
    put32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
    put32(rom, fnt_offset, 8U);
    put16(rom, fnt_offset + 4U, 0U);
    put16(rom, fnt_offset + 6U, 1U);
    std::size_t cursor = fnt_offset + 8U;
    std::size_t data_cursor = data_offset;
    for (std::size_t index = 0; index < files.size(); ++index) {
        const auto& [name, content] = files[index];
        rom[cursor++] = static_cast<std::byte>(name.size());
        for (const char character : name)
            rom[cursor++] = static_cast<std::byte>(character);
        put32(rom, fat_offset + index * 8U, static_cast<std::uint32_t>(data_cursor));
        data_cursor += content.size();
        put32(rom, fat_offset + index * 8U + 4U, static_cast<std::uint32_t>(data_cursor));
        std::copy(content.begin(), content.end(),
                  rom.begin() + static_cast<std::ptrdiff_t>(data_offset));
        data_offset += content.size();
    }
    rom[cursor] = std::byte{0};
    auto source_buffer = storage::BufferBuilder::create(rom.size());
    PORTEMON_CHECK(source_buffer);
    if (!source_buffer)
        return;
    PORTEMON_CHECK(source_buffer.value().append(std::as_bytes(std::span(rom))));
    auto sealed_source = std::move(source_buffer).value().seal();
    PORTEMON_CHECK(sealed_source);
    if (!sealed_source)
        return;
    const std::string rom_sha1 = codec::sha1_hex(sealed_source.value()->bytes());
    const rom::CartridgeVersion version{"building-fixture", rom_sha1,  "HNIJ",
                                        rom.size(),         "Fixture", "Building fixture"};
    auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version}, version.id,
                                          "building-fixture.nds");
    PORTEMON_CHECK(verified);
    if (!verified)
        return;
    const auto execute_building = [&](const producer::BuildingModelOperation& operation) {
        return producer::execute_operation(producer::Operation{operation},
                                           producer::JobRef{"fixture.building", ""}, {},
                                           verified.value().source, {}, nullptr, {}, {}, "");
    };
    const auto base_building_operation = [&]() {
        producer::BuildingModelOperation operation;
        operation.source_paths = {"mat.bin",  "area.bin",  "land.bin", "cfg.bin",   "tex.bin",
                                  "imod.bin", "ianim.bin", "emod.bin", "eanim.bin", "banim.bin"};
        operation.map_record =
            producer::SourceMapRecord{7U, "MAP_FIXTURE", "m7", 0U, 0U, "fixture", 0U, "none"};
        operation.geometry_banks = {"assets/generated/field/effects/geometry/", ".g4gx"};
        operation.texture_banks = {"assets/generated/field/effects/textures/", ".g4tx"};
        return operation;
    };
    {
        auto operation = base_building_operation();
        operation.selections = {producer::BuildingModelSelection{
                                    17U, true, std::string{"field-effect:test_prop"}, false},
                                producer::BuildingModelSelection{18U, false, std::nullopt, false}};
        auto artifact = execute_building(operation);
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::BuildingModelResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->selections.size() == 2U);
            if (result != nullptr && result->selections.size() == 2U) {
                const auto& prop = result->selections[0];
                const auto* prop_key = literal_field(prop.descriptor, "key");
                PORTEMON_CHECK(prop.identity_key.starts_with("indoor:17:") && prop_key != nullptr &&
                               std::get<std::string>(prop_key->value) == "field-effect:test_prop" &&
                               prop.model_sha1 == codec::sha1_hex(model_bytes) &&
                               prop.anim_list_sha1 == codec::sha1_hex(static_list) &&
                               prop.placement_indices == std::vector<std::int64_t>{0} &&
                               prop.clip_frame_counts.empty());
                const auto& dynamic = result->selections[1];
                const auto* dynamic_key = literal_field(dynamic.descriptor, "key");
                PORTEMON_CHECK(dynamic_key != nullptr &&
                               std::get<std::string>(dynamic_key->value) == dynamic.identity_key &&
                               dynamic.identity_key.starts_with("indoor:18:") &&
                               dynamic.placement_indices.empty());
                PORTEMON_CHECK(dynamic.clip_frame_counts.size() == 1U &&
                               dynamic.clip_frame_counts.front().name == "field_clip" &&
                               dynamic.clip_frame_counts.front().frame_count == 7U);
                PORTEMON_CHECK(result->texture_pack_member_id == 0U &&
                               result->texture_pack_sha1 == codec::sha1_hex(s1_btx0_fixture()));
            }
            PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                               artifact.value().result));
            std::vector<std::string> paths;
            for (const auto& output : artifact.value().outputs)
                paths.push_back(output.path);
            PORTEMON_CHECK(
                producer::validate_operation_result_paths(artifact.value().result, paths));
        }
        operation.selections = {producer::BuildingModelSelection{19U, false, std::nullopt, true}};
        PORTEMON_CHECK(!execute_building(operation));
    }
    // Decode strictness: duplicate members and empty selections reject.
    {
        const auto checked_number = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto rom_source = [](const char* path) {
            std::vector<InputValue> values;
            values.push_back(InputValue::string("rom_file"));
            values.push_back(InputValue::string(path));
            return table({std::string("kind"), std::string("path")}, std::move(values));
        };
        std::vector<InputKey> source_keys;
        std::vector<InputValue> source_values;
        for (const char* role : {"mapMatrices", "areaData", "landData", "areaBuildConfig",
                                 "buildingTextures", "interiorBuildModels", "interiorBuildAnimList",
                                 "exteriorBuildModels", "exteriorBuildAnimList", "buildAnim"}) {
            source_keys.push_back(InputKey{std::string(role)});
            source_values.push_back(rom_source("fixture.bin"));
        }
        auto sources = table(std::move(source_keys), std::move(source_values));
        const auto selection_table = [&](std::uint32_t member_id) {
            std::vector<InputValue> fields;
            fields.push_back(checked_number(static_cast<double>(member_id)));
            fields.push_back(InputValue::boolean(false));
            return table({std::string("modelMemberId"), std::string("placed")}, std::move(fields));
        };
        const auto make_parameters = [&](std::vector<InputValue> selections) {
            std::vector<InputValue> record_fields;
            record_fields.push_back(checked_number(7.0));
            record_fields.push_back(InputValue::string("MAP_FIXTURE"));
            record_fields.push_back(InputValue::string("m7"));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(InputValue::string("fixture"));
            record_fields.push_back(checked_number(0.0));
            record_fields.push_back(InputValue::string("none"));
            auto record = table({std::string("id"), std::string("symbol"), std::string("mapCode"),
                                 std::string("matrixMemberId"), std::string("areaDataMemberId"),
                                 std::string("mapSection"), std::string("mapSectionNativeId"),
                                 std::string("followMode")},
                                std::move(record_fields));
            std::vector<InputKey> selection_keys;
            selection_keys.reserve(selections.size());
            for (std::size_t index = 0; index < selections.size(); ++index)
                selection_keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            auto selections_value = table(std::move(selection_keys), std::move(selections));
            std::vector<InputValue> fields;
            fields.push_back(std::move(record));
            fields.push_back(std::move(selections_value));
            return table({std::string("mapRecord"), std::string("selections")}, std::move(fields));
        };
        const auto bank_output = [](const char* directory, const char* suffix) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("key"));
            fields.push_back(InputValue::string(directory));
            fields.push_back(InputValue::string(suffix));
            return table({std::string("kind"), std::string("directory"), std::string("suffix")},
                         std::move(fields));
        };
        std::vector<InputValue> output_fields;
        output_fields.push_back(bank_output("assets/generated/field/effects/geometry/", ".g4gx"));
        output_fields.push_back(bank_output("assets/generated/field/effects/textures/", ".g4tx"));
        auto outputs = table({std::string("geometryBanks"), std::string("textureBanks")},
                             std::move(output_fields));
        std::vector<InputValue> good;
        good.push_back(selection_table(17U));
        auto decoded = producer::decode_operation("hgss.building_model", sources,
                                                  make_parameters(std::move(good)), outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::BuildingModelOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 1U &&
                           operation->map_record.id == 7U);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{*operation})));
        }
        std::vector<InputValue> duplicate;
        duplicate.push_back(selection_table(17U));
        duplicate.push_back(selection_table(17U));
        PORTEMON_CHECK(!producer::decode_operation("hgss.building_model", sources,
                                                   make_parameters(std::move(duplicate)), outputs));
        PORTEMON_CHECK(!producer::decode_operation("hgss.building_model", sources,
                                                   make_parameters({}), outputs));
    }
}

void easy_chat_data_operation_tests() {
    const auto mat_member = [](const std::vector<std::vector<std::uint16_t>>& messages) {
        const std::size_t count = messages.size();
        const std::size_t table_end = 4U + count * 8U;
        std::size_t total = table_end;
        for (const auto& message : messages)
            total += message.size() * 2U;
        std::vector<std::byte> body(total, std::byte{0});
        const auto put_u16 = [&body](std::size_t offset, std::uint16_t value) {
            body[offset] = static_cast<std::byte>(value & 0xffU);
            body[offset + 1U] = static_cast<std::byte>(value >> 8U);
        };
        const auto put_u32 = [&body](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4U; ++index)
                body[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
        };
        put_u16(0U, static_cast<std::uint16_t>(count));
        put_u16(2U, 0U);
        std::size_t offset = table_end;
        for (std::size_t index = 0; index < count; ++index) {
            put_u32(4U + index * 8U, static_cast<std::uint32_t>(offset));
            put_u32(8U + index * 8U, static_cast<std::uint32_t>(messages[index].size()));
            std::uint32_t seed = (596947U * static_cast<std::uint32_t>(index + 1U)) & 0xffffU;
            for (const std::uint16_t unit : messages[index]) {
                put_u16(offset, static_cast<std::uint16_t>(unit ^ seed));
                seed = (seed + 18749U) & 0xffffU;
                offset += 2U;
            }
        }
        return body;
    };
    const auto sub = [](std::uint16_t control, std::vector<std::uint16_t> args) {
        std::vector<std::uint16_t> units{0xfffeU, control, static_cast<std::uint16_t>(args.size())};
        units.insert(units.end(), args.begin(), args.end());
        return units;
    };
    const auto join_units = [](std::vector<std::uint16_t> units,
                               const std::vector<std::uint16_t>& tail) {
        units.insert(units.end(), tail.begin(), tail.end());
        return units;
    };
    producer::EasyChatDataOperation operation;
    operation.version_id = "heartgold";
    operation.messages_path = "a/0/2/7";
    operation.cache_format = "hgss-easy-chat-v1";
    operation.catalog_schema = "hgss-easy-chat-catalog-v1";
    operation.provenance_source =
        literal_table({{producer::LiteralKey{std::string("romAudit")},
                        producer::LiteralValue{std::string("retail ROM")}}});
    operation.glyphs = {{0x0041U, "A"}, {0x0042U, "B"}};
    operation.control_names = {{0x0100U, "STRVAR_1"}, {0x0201U, "PAUSE"}};
    operation.word_banks = {{5U, 0U, 3U}};
    operation.template_banks = {6U};
    operation.template_messages = 1U;
    operation.interface_banks = {7U};
    operation.group_label_bank = 7U;
    operation.category_empty = {7U, 0U};
    operation.tabs = {{7U, 0U}, {7U, 0U}};
    operation.buttons = {{7U, 0U}, {7U, 0U}, {7U, 0U}};
    operation.prompt_answer = {7U, 0U};
    operation.prompt_incomplete = {7U, 0U};
    operation.prompt_quit = {7U, 0U};
    operation.ordinary = {7U, 0U};
    operation.greeting_base = 2U;
    operation.greeting_count = 1U;
    operation.trendy_base = 20U;
    operation.trendy_count = 1U;
    operation.seen_max_word_id = 1U;
    operation.game_clear_max_word_id = 1U;
    operation.groups = {{"g0", {2U}}};
    operation.initials = {{"i0", {producer::EasyChatCandidateSelection{1U, {}}}}};
    operation.grid_cells = {{0x0041U, 0U, 0U, 0U, 0U, 0U, 0U, 0U, 0U}};
    operation.primo_words = {2U, 0U, 1U};
    operation.avatar_choices = {{1U, 2U, 3U, 4U}};
    operation.avatar_rows = {{9U, 8U}};
    operation.catalog_output = producer::FileOutput{"data/generated/easy-chat/catalog.lua"};
    operation.provenance_output =
        producer::FileOutput{"data/generated/easy-chat/data.provenance.lua"};
    operation.marker_output = producer::FileOutput{"data/generated/easy-chat/data.complete"};
    std::vector<std::vector<std::byte>> members(8U);
    members[5] = mat_member({
        join_units({0x0041U}, {0xfffeU, 0x0201U, 1U, 7U, 0xffffU}),
        join_units(sub(0x0105U, {2U}), {0xffffU}),
        {0xe100U, 0x0042U, 0xffffU},
    });
    members[6] = mat_member({join_units(join_units({0x0041U}, sub(0x0100U, {0U})),
                                        join_units(sub(0x0100U, {1U}), {0xffffU}))});
    members[7] = mat_member({{0x0042U, 0xffffU}});
    const std::map<std::uint32_t, std::string> species{{0U, "ZERO"}, {1U, "ONE"}};
    const std::string archive_sha1(40U, 'c');
    const std::string rom_sha1(40U, 'd');
    const auto assemble = [&]() {
        return producer::easy_chat_data::assemble_catalog(operation, members, archive_sha1, species,
                                                          rom_sha1);
    };
    const auto string_field = [](const producer::LiteralValue& record, std::string_view key) {
        const producer::LiteralValue* value = literal_field(record, key);
        return value != nullptr ? std::get_if<std::string>(&value->value) : nullptr;
    };
    const auto array_entries =
        [](const producer::LiteralValue* value) -> const std::vector<producer::LiteralEntry>* {
        if (value == nullptr)
            return nullptr;
        const auto* owner = std::get_if<producer::LiteralValue::TableOwner>(&value->value);
        return owner != nullptr && *owner ? &(*owner)->entries : nullptr;
    };
    const auto artifacts = assemble();
    PORTEMON_CHECK(artifacts);
    PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    if (artifacts) {
        const auto* words = array_entries(literal_field(artifacts.value().catalog, "words"));
        PORTEMON_CHECK(words != nullptr && words->size() == 3U);
        if (words != nullptr && words->size() == 3U) {
            const auto* eligibility0 = literal_field(words->at(0).value, "eligibility");
            PORTEMON_CHECK(eligibility0 != nullptr &&
                           string_field(*eligibility0, "kind") != nullptr &&
                           *string_field(*eligibility0, "kind") == "seen" &&
                           *string_field(*eligibility0, "speciesKey") == "ZERO");
            const auto* tokens0 = array_entries(literal_field(words->at(0).value, "tokens"));
            PORTEMON_CHECK(tokens0 != nullptr && tokens0->size() == 3U);
            if (tokens0 != nullptr && tokens0->size() == 3U) {
                const auto& pause = tokens0->at(1).value;
                PORTEMON_CHECK(*string_field(pause, "kind") == "pause" &&
                               *string_field(pause, "name") == "PAUSE");
                const auto* raw = array_entries(literal_field(pause, "raw"));
                PORTEMON_CHECK(raw != nullptr && raw->size() == 4U &&
                               std::get<double>(raw->at(0).value.value) == 0xfffe &&
                               std::get<double>(raw->at(3).value.value) == 7);
            }
            const auto* tokens2 = array_entries(literal_field(words->at(2).value, "tokens"));
            PORTEMON_CHECK(tokens2 != nullptr && !tokens2->empty() &&
                           *string_field(tokens2->at(0).value, "kind") == "unsupported_control");
            const auto* eligibility2 = literal_field(words->at(2).value, "eligibility");
            PORTEMON_CHECK(eligibility2 != nullptr &&
                           *string_field(*eligibility2, "kind") == "greeting");
        }
        const auto* templates =
            array_entries(literal_field(artifacts.value().catalog, "templates"));
        PORTEMON_CHECK(
            templates != nullptr && templates->size() == 1U &&
            std::get<double>(literal_field(templates->at(0).value, "wordCount")->value) == 2);
        const auto* dependencies =
            array_entries(literal_field(artifacts.value().provenance, "dependencies"));
        PORTEMON_CHECK(dependencies != nullptr && dependencies->size() == 5U &&
                       *string_field(dependencies->at(2).value, "role") == "message-bank-5" &&
                       *string_field(dependencies->at(4).value, "role") == "message-bank-7");
        const auto* hash = string_field(artifacts.value().provenance, "dependencyHash");
        PORTEMON_CHECK(hash != nullptr &&
                       artifacts.value().marker == "hgss-easy-chat-v1:" + rom_sha1 + ":" + *hash);
    }
    // Template slot overflow rejects the whole catalog.
    {
        auto overflow_members = members;
        overflow_members[6] = mat_member(
            {join_units(join_units(join_units({0x0041U}, sub(0x0100U, {0U})), sub(0x0100U, {1U})),
                        join_units(sub(0x0100U, {2U}), {0xffffU}))});
        PORTEMON_CHECK(!producer::easy_chat_data::assemble_catalog(
            operation, overflow_members, archive_sha1, species, rom_sha1));
    }
    // A species identity absent from the catalog join rejects.
    {
        const std::map<std::uint32_t, std::string> short_species{{0U, "ZERO"}};
        PORTEMON_CHECK(!producer::easy_chat_data::assemble_catalog(operation, members, archive_sha1,
                                                                   short_species, rom_sha1));
    }
    // A word-bank count mismatch rejects.
    {
        auto short_operation = operation;
        short_operation.word_banks = {{5U, 0U, 4U}};
        PORTEMON_CHECK(!producer::easy_chat_data::assemble_catalog(
            short_operation, members, archive_sha1, species, rom_sha1));
    }
    // A truncated extended control rejects at bank decode.
    {
        auto broken_members = members;
        broken_members[5] = mat_member({{0xfffeU, 0x0201U, 0xffffU}});
        auto broken_operation = operation;
        broken_operation.word_banks = {{5U, 0U, 1U}};
        PORTEMON_CHECK(!producer::easy_chat_data::assemble_catalog(
            broken_operation, broken_members, archive_sha1, species, rom_sha1));
    }
    // Profile validation rejects a tampered interface shape.
    {
        auto tampered = operation;
        tampered.tabs = {{7U, 0U}};
        PORTEMON_CHECK(
            !producer::validate_profile(profile_with(producer::Operation{std::move(tampered)})));
    }
}

void picture_tracks_operation_tests() {
    using namespace producer::picture_tracks;
    const auto put_u32 = [](std::vector<std::byte>& body, std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4U; ++index)
            body[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    struct StepSpec final {
        std::int32_t next = -1;
        std::uint32_t duration = 0;
        std::int32_t x_offset = 0;
    };
    const auto metadata_member =
        [](std::uint32_t species, std::uint8_t cry, std::uint8_t program, std::uint8_t motion_delay,
           const std::array<StepSpec, 10>& steps, std::int32_t place_x, std::int32_t place_y) {
            std::vector<std::byte> body(494U * 89U, std::byte{0});
            const std::size_t base = static_cast<std::size_t>(species) * 89U;
            body[base] = static_cast<std::byte>(cry);
            body[base + 1U] = static_cast<std::byte>(program);
            body[base + 2U] = static_cast<std::byte>(motion_delay);
            for (std::size_t index = 0; index < steps.size(); ++index) {
                const std::size_t offset = base + 3U + index * 4U;
                body[offset] = static_cast<std::byte>(static_cast<std::uint8_t>(steps[index].next));
                body[offset + 1U] = static_cast<std::byte>(steps[index].duration);
                body[offset + 2U] =
                    static_cast<std::byte>(static_cast<std::uint8_t>(steps[index].x_offset));
            }
            body[base + 86U] = static_cast<std::byte>(static_cast<std::uint8_t>(place_x));
            body[base + 87U] = static_cast<std::byte>(static_cast<std::uint8_t>(place_y));
            return body;
        };
    const auto program_member = [&put_u32](const std::vector<std::int32_t>& words) {
        std::vector<std::byte> body(words.size() * 4U, std::byte{0});
        for (std::size_t index = 0; index < words.size(); ++index)
            put_u32(body, index * 4U, static_cast<std::uint32_t>(words[index]));
        return body;
    };
    const auto compile_with = [](const std::vector<std::byte>& metadata,
                                 const std::map<std::uint32_t, std::vector<std::byte>>& programs,
                                 const std::vector<Selection>& selections,
                                 bool project_headers = false) {
        return compile(
            metadata, static_cast<std::uint32_t>(programs.size()),
            [&programs](std::uint32_t program_id) -> Result<std::vector<std::byte>> {
                const auto found = programs.find(program_id);
                if (found == programs.end())
                    return Result<std::vector<std::byte>>::failure(
                        Error{ErrorCode::invalid_input, "missing program"});
                return Result<std::vector<std::byte>>::success(found->second);
            },
            selections, project_headers);
    };
    const std::array<StepSpec, 10> inactive_steps{};
    // Terminal track: finish opcode, inactive frame lane, one sample.
    {
        const auto metadata = metadata_member(7U, 3U, 0U, 0U, inactive_steps, -2, 5);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{{0U, program_member({0})}};
        const auto result = compile_with(metadata, programs, {Selection{"SEVEN", 7U}});
        PORTEMON_CHECK(result);
        if (result) {
            const CompileResult& compiled = result.value();
            PORTEMON_CHECK(compiled.tracks.size() == 1U && compiled.programs_used.size() == 1U &&
                           compiled.programs_used[0] == 0U && compiled.program_sha1s.size() == 1U &&
                           compiled.program_sha1s[0].second == codec::sha1_hex(programs.at(0U)));
            if (compiled.tracks.size() == 1U) {
                const Track& track = compiled.tracks[0];
                PORTEMON_CHECK(track.key == "SEVEN" && track.program_id == 0U &&
                               track.cry_delay_ticks == 3 && track.placement_x == -2 &&
                               track.placement_y == 5 && track.terminal && track.loop_from == 0 &&
                               track.samples.size() == 1U);
                if (track.samples.size() == 1U) {
                    const Sample& sample = track.samples[0];
                    PORTEMON_CHECK(sample.duration_ticks == 1 && sample.frame_index == 0 &&
                                   sample.offset_x == 0 && sample.offset_y == 0 &&
                                   sample.scale_x == 1.0 && sample.scale_y == 1.0 &&
                                   sample.rotation_turns == 0.0 && sample.visible &&
                                   !sample.has_blend);
                }
            }
        }
    }
    // Frame lane advance + compression across the finish tick.
    {
        std::array<StepSpec, 10> steps = inactive_steps;
        steps[0] = StepSpec{1, 0U, 2};
        steps[1] = StepSpec{2, 1U, 3};
        const auto metadata = metadata_member(8U, 0U, 0U, 0U, steps, 0, 0);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{{0U, program_member({0})}};
        const auto result = compile_with(metadata, programs, {Selection{"EIGHT", 8U}});
        PORTEMON_CHECK(result);
        if (result && result.value().tracks.size() == 1U) {
            const Track& track = result.value().tracks[0];
            PORTEMON_CHECK(track.terminal && track.samples.size() == 2U);
            if (track.samples.size() == 2U) {
                PORTEMON_CHECK(track.samples[0].duration_ticks == 2 &&
                               track.samples[0].frame_index == 2 && track.samples[0].offset_x == 3);
                PORTEMON_CHECK(track.samples[1].duration_ticks == 1 &&
                               track.samples[1].frame_index == 0 && track.samples[1].offset_x == 0);
            }
        }
    }
    // Sine channel worker drives the restored X offset until finish.
    {
        const auto metadata = metadata_member(9U, 0U, 1U, 0U, inactive_steps, 0, 0);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{
            {0U, program_member({0})},
            {1U, program_member({26, 0x18, 0, 0x1E, 0x23, 4096, 16, 0, 2, 24, 0})}};
        const auto result = compile_with(metadata, programs, {Selection{"NINE", 9U}});
        PORTEMON_CHECK(result);
        if (result && result.value().tracks.size() == 1U) {
            const Track& track = result.value().tracks[0];
            PORTEMON_CHECK(track.terminal && track.samples.size() == 3U &&
                           result.value().programs_used.size() == 1U &&
                           result.value().programs_used[0] == 1U);
            if (track.samples.size() == 3U) {
                PORTEMON_CHECK(track.samples[0].offset_x == 6 &&
                               track.samples[0].duration_ticks == 1);
                PORTEMON_CHECK(track.samples[1].offset_x == 13 &&
                               track.samples[1].duration_ticks == 1);
                PORTEMON_CHECK(track.samples[2].offset_x == 0 &&
                               track.samples[2].duration_ticks == 1);
            }
        }
    }
    // Program ids at or above the fallback limit bake program 0.
    {
        const auto metadata = metadata_member(10U, 0U, 200U, 0U, inactive_steps, 0, 0);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{{0U, program_member({0})}};
        const auto result = compile_with(metadata, programs, {Selection{"TEN", 10U}});
        PORTEMON_CHECK(result && result.value().programs_used.size() == 1U &&
                       result.value().programs_used[0] == 0U);
    }
    // Malformed programs and records reject instead of publishing.
    {
        const auto metadata = metadata_member(11U, 0U, 0U, 0U, inactive_steps, 0, 0);
        const std::map<std::uint32_t, std::vector<std::byte>> bad_opcode{
            {0U, program_member({99})}};
        PORTEMON_CHECK(!compile_with(metadata, bad_opcode, {Selection{"ELEVEN", 11U}}));
        const std::map<std::uint32_t, std::vector<std::byte>> truncated{{0U, program_member({31})}};
        PORTEMON_CHECK(!compile_with(metadata, truncated, {Selection{"ELEVEN", 11U}}));
        const std::map<std::uint32_t, std::vector<std::byte>> looping{
            {0U, program_member({11, 2000000000, 31, 0, 12, 0})}};
        PORTEMON_CHECK(!compile_with(metadata, looping, {Selection{"ELEVEN", 11U}}));
        PORTEMON_CHECK(!compile_with(metadata_member(11U, 0U, 0U, 0U, inactive_steps, 0, 0),
                                     {{0U, program_member({0})}}, {Selection{"ELEVEN", 494U}}));
        const std::vector<std::byte> short_metadata(100U, std::byte{0});
        PORTEMON_CHECK(
            !compile_with(short_metadata, {{0U, program_member({0})}}, {Selection{"ELEVEN", 11U}}));
    }
    // Header projection: front/back headers with fallback programs,
    // motion-only program samples, shadow size, script auxiliary bytes.
    {
        std::array<StepSpec, 10> steps = inactive_steps;
        steps[0] = StepSpec{1, 0U, 2};
        steps[1] = StepSpec{-1, 0U, 0};
        auto metadata = metadata_member(12U, 4U, 200U, 3U, steps, -3, 6);
        // Shadow size byte at species+88; auxiliary byte of step 0 at +6.
        metadata[12U * 89U + 88U] = static_cast<std::byte>(9U);
        metadata[12U * 89U + 6U] = static_cast<std::byte>(static_cast<std::uint8_t>(-5));
        // Back entry (offset +43): program 0, cry 2, delay 1, inactive.
        const std::size_t back_base = 12U * 89U + 43U;
        metadata[back_base] = static_cast<std::byte>(2U);
        metadata[back_base + 1U] = static_cast<std::byte>(0U);
        metadata[back_base + 2U] = static_cast<std::byte>(1U);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{{0U, program_member({0})}};
        const auto result = compile_with(metadata, programs, {Selection{"TWELVE", 12U}}, true);
        PORTEMON_CHECK(result);
        if (result) {
            const CompileResult& compiled = result.value();
            PORTEMON_CHECK(compiled.tracks.size() == 1U && compiled.header_programs.size() == 1U &&
                           compiled.header_programs[0].program_id == 0U &&
                           compiled.header_programs[0].samples.size() == 1U);
            if (compiled.tracks.size() == 1U) {
                const Track& track = compiled.tracks[0];
                PORTEMON_CHECK(track.shadow_size == 9U && track.front_header && track.back_header);
                if (track.front_header && track.back_header) {
                    // Front program 200 falls back to 0; delay rides the record.
                    PORTEMON_CHECK(
                        track.front_header->program_id == 0U && track.front_header->delay == 3 &&
                        track.front_header->cry_delay == 4 && track.front_header->total_ticks >= 3);
                    PORTEMON_CHECK(track.back_header->program_id == 0U &&
                                   track.back_header->delay == 1 &&
                                   track.back_header->cry_delay == 2);
                }
                PORTEMON_CHECK(track.front_script && track.front_script->steps[0].auxiliary == -5);
            }
        }
        // Without the projection no headers or programs are produced.
        const auto plain = compile_with(metadata, programs, {Selection{"TWELVE", 12U}});
        PORTEMON_CHECK(plain && plain.value().tracks.size() == 1U &&
                       !plain.value().tracks[0].front_header &&
                       plain.value().header_programs.empty());
    }
    // Closed decode: selections freeze keys/species; shapes reject.
    {
        const auto number_value = [](double value) {
            auto result = InputValue::number(value);
            PORTEMON_CHECK(result);
            return std::move(result).value();
        };
        const auto rom_file = [](const char* path) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("rom_file"));
            fields.push_back(InputValue::string(path));
            return table({std::string("kind"), std::string("path")}, std::move(fields));
        };
        std::vector<InputValue> source_fields;
        source_fields.push_back(rom_file("data/picture/metadata.narc"));
        source_fields.push_back(rom_file("data/picture/motion.narc"));
        const auto sources =
            table({std::string("metadata"), std::string("motion")}, std::move(source_fields));
        const auto parameters_with = [](std::vector<InputValue> selections) {
            std::vector<InputKey> keys;
            keys.reserve(selections.size());
            for (std::size_t index = 0; index < selections.size(); ++index)
                keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            std::vector<InputValue> outer;
            outer.push_back(table(std::move(keys), std::move(selections)));
            return table({std::string("selections")}, std::move(outer));
        };
        const auto selection = [&number_value](const char* key, double species) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string(key));
            fields.push_back(number_value(species));
            return table({std::string("key"), std::string("species")}, std::move(fields));
        };
        const auto outputs = table({}, {});
        std::vector<InputValue> one_selection;
        one_selection.push_back(selection("SEVEN", 7.0));
        const auto decoded =
            producer::decode_operation("nitro.g2d.picture_tracks", sources,
                                       parameters_with(std::move(one_selection)), outputs);
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::PictureTracksOperation>(&decoded.value());
            PORTEMON_CHECK(
                operation != nullptr && operation->metadata_path == "data/picture/metadata.narc" &&
                operation->motion_path == "data/picture/motion.narc" &&
                operation->selections.size() == 1U && operation->selections[0].key == "SEVEN" &&
                operation->selections[0].species == 7U);
        }
        std::vector<InputValue> bad_species;
        bad_species.push_back(selection("X", 494.0));
        PORTEMON_CHECK(!producer::decode_operation(
            "nitro.g2d.picture_tracks", sources, parameters_with(std::move(bad_species)), outputs));
        std::vector<InputValue> duplicate_keys;
        duplicate_keys.push_back(selection("X", 1.0));
        duplicate_keys.push_back(selection("X", 2.0));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.picture_tracks", sources,
                                                   parameters_with(std::move(duplicate_keys)),
                                                   outputs));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.picture_tracks", sources,
                                                   parameters_with({}), outputs));
        // projectHeaders must be literally true when present.
        {
            std::vector<InputValue> headers_fields;
            headers_fields.push_back(selection("SEVEN", 7.0));
            std::vector<InputKey> selection_keys;
            selection_keys.emplace_back(std::int64_t{1});
            auto selections_table = table(std::move(selection_keys), std::move(headers_fields));
            std::vector<InputValue> param_fields;
            param_fields.push_back(std::move(selections_table));
            param_fields.push_back(InputValue::boolean(false));
            auto params = table({std::string("selections"), std::string("projectHeaders")},
                                std::move(param_fields));
            PORTEMON_CHECK(
                !producer::decode_operation("nitro.g2d.picture_tracks", sources, params, outputs));
        }
    }
}

void lz10_auto_operation_tests() {
    const auto as_string = [](const storage::ImmutableBuffer& buffer) {
        const auto raw = buffer->bytes();
        return std::string(static_cast<const char*>(static_cast<const void*>(raw.data())),
                           raw.size());
    };
    // Auto mode mirrors the oracle unwrap rule: a 0x10 lead byte always
    // attempts an LZ10 decode; any other lead byte stays raw.
    const std::string plain = "RGCN-fixture-bytes";
    const auto raw_result =
        producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::auto_detect);
    PORTEMON_CHECK(raw_result && as_string(raw_result.value()) == plain);
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::strict));
    const auto none_result =
        producer::decompress_g2d_source(bytes(plain), producer::Lz10Mode::none);
    PORTEMON_CHECK(none_result && as_string(none_result.value()) == plain);
    std::string compressed;
    compressed.push_back('\x10');
    compressed.push_back(static_cast<char>(plain.size()));
    compressed.push_back('\0');
    compressed.push_back('\0');
    std::size_t offset = 0;
    while (offset < plain.size()) {
        compressed.push_back('\0');
        compressed += plain.substr(offset, 8);
        offset += 8;
    }
    const auto auto_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::auto_detect);
    PORTEMON_CHECK(auto_result && as_string(auto_result.value()) == plain);
    const auto strict_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::strict);
    PORTEMON_CHECK(strict_result && as_string(strict_result.value()) == plain);
    const auto identity_result =
        producer::decompress_g2d_source(bytes(compressed), producer::Lz10Mode::none);
    PORTEMON_CHECK(identity_result && as_string(identity_result.value()) == compressed);
    // A raw member that merely starts with 0x10 but is not a valid LZ10
    // stream fails under auto exactly as the oracle unwrap fails.
    std::string bogus = "\x10";
    bogus += "not-a-valid-lz10-stream-at-all";
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::auto_detect));
    PORTEMON_CHECK(!producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::strict));
    const auto bogus_raw = producer::decompress_g2d_source(bytes(bogus), producer::Lz10Mode::none);
    PORTEMON_CHECK(bogus_raw && as_string(bogus_raw.value()) == bogus);
}

void pokedex_data_operation_tests() {
    const auto member_bytes = [](std::string_view text) {
        std::vector<std::byte> bytes(text.size());
        for (std::size_t index = 0; index < text.size(); ++index)
            bytes[index] = static_cast<std::byte>(text[index]);
        return bytes;
    };
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU),
                           static_cast<char>((value >> 8U) & 0xffU)};
    };
    const auto u32le = [](std::uint32_t value) {
        return std::string{
            static_cast<char>(value & 0xffU), static_cast<char>((value >> 8U) & 0xffU),
            static_cast<char>((value >> 16U) & 0xffU), static_cast<char>((value >> 24U) & 0xffU)};
    };
    const auto u16_list = [&u16le, &member_bytes](const std::vector<std::uint16_t>& values) {
        std::string bytes;
        for (const std::uint16_t value : values)
            bytes += u16le(value);
        return member_bytes(bytes);
    };
    const auto u32_list = [&u32le, &member_bytes](const std::vector<std::uint32_t>& values) {
        std::string bytes;
        for (const std::uint32_t value : values)
            bytes += u32le(value);
        return member_bytes(bytes);
    };
    producer::PokedexDataOperation operation;
    operation.version_id = "heartgold";
    operation.language = "english";
    operation.cache_format = "g4-pokedex-v1";
    operation.catalog_schema = "hgss-pokedex-catalog-v1";
    operation.provenance_source =
        literal_table({{producer::LiteralKey{std::string("romAudit")},
                        producer::LiteralValue{std::string("retail ROM")}}});
    operation.measures_base_path = "a/2/1/4";
    operation.measures_origin_path = "a/0/7/4";
    operation.slider_path = "a/0/7/5";
    operation.habitat_path = "a/1/3/3";
    operation.johto_inverse_path = "a/1/3/8";
    operation.portrait_y_path = "a/0/0/5";
    operation.portrait_y_alt_path = "a/1/1/7";
    operation.measures_member_count = 96;
    operation.slider_member_count = 2;
    operation.habitat_member_count = 64;
    operation.inverse_member_count = 1;
    operation.portrait_y_member_count = 16;
    operation.portrait_y_alt_member_count = 4;
    operation.species_keys = {"", "AA", "BB", "CC"};
    operation.species_slots = 4;
    operation.slider_rows = 2;
    operation.johto_count = 2;
    operation.letter_order = {"a"};
    operation.type_order = {"normal"};
    operation.shape_order = {"quadruped", "bipedal without tail"};
    operation.habitat_bases = {2, 10, 18, 26, 34, 42, 50, 58};
    operation.mask_unknown = 1;
    operation.mask_johto = 2;
    operation.mask_kanto = 4;
    operation.completion_exclusions_national = {"CC"};
    operation.completion_exclusions_johto = {};
    operation.ordered_policies = {{"BB", 1, true, false}};
    operation.automatic_families = {{"CC", 1}};
    operation.personality_families = {"AA"};
    operation.pichu_variants = {};
    operation.alt_height_families = {{"BB", 0, 2, true, false, 1}};
    operation.area_fallback_x = 0;
    operation.area_fallback_y = 0;
    operation.area_fallback_width = 256;
    operation.area_fallback_height = 192;
    for (std::uint32_t id = 0; id < 68U; ++id)
        operation.area_outdoor.push_back(
            {id, 100U + id, 0, 0, 0, std::nullopt, std::nullopt, std::nullopt, std::nullopt});
    for (std::uint32_t id = 0; id < 25U; ++id)
        operation.area_dungeon.push_back(
            {1, 200U + id, id % 7U, 1, 2, std::nullopt, std::nullopt, std::nullopt, std::nullopt});
    operation.evaluation = literal_table({
        {producer::LiteralKey{std::string("johto")}, literal_table({})},
        {producer::LiteralKey{std::string("national")}, literal_table({})},
    });
    operation.shape_option_order = {"quadruped", "bipedal without tail"};
    for (std::uint32_t id = 1; id <= 25U; ++id)
        operation.area_order.push_back("dex-dungeon-" + std::to_string(id));
    for (std::uint32_t id = 1; id <= 68U; ++id)
        operation.area_order.push_back("dex-outdoor-" + std::to_string(id));
    operation.text_bindings = literal_table({
        {producer::LiteralKey{std::string("ui")},
         literal_table({
             {producer::LiteralKey{std::string("bankId")}, producer::LiteralValue{802.0}},
         })},
    });
    operation.search_text = literal_table({});
    operation.entry_text = literal_table({});
    operation.form_names = literal_table({});
    operation.catalog_output = producer::FileOutput{"data/generated/pokedex/catalog.lua"};
    operation.provenance_output =
        producer::FileOutput{"data/generated/pokedex/data.provenance.lua"};
    operation.marker_output = producer::FileOutput{"data/generated/pokedex/data.complete"};

    const auto measures = [&]() {
        std::vector<std::vector<std::byte>> members(96);
        members[0] = u32_list({0, 10, 20, 30});
        members[1] = u32_list({0, 100, 200, 300});
        members[2] = member_bytes(std::string(4, '\0'));
        for (std::uint32_t member_id = 3; member_id <= 10U; ++member_id) {
            std::string scales;
            for (std::uint32_t index = 0; index < 4U; ++index)
                scales += u16le(static_cast<std::uint16_t>(member_id * 10U + index));
            members[member_id] = member_bytes(scales);
        }
        members[11] = u16_list({2, 1, 3});
        members[12] = u16_list({1, 2});
        members[13] = u16_list({1, 2, 3});
        for (std::uint32_t member_id = 14; member_id <= 17U; ++member_id)
            members[member_id] = u16_list({1, 2, 3});
        members[18] = u16_list({1});
        members[62] = u16_list({1});
        members[79] = u16_list({2});
        return members;
    };
    const auto slider = [&]() {
        std::vector<std::vector<std::byte>> members(2);
        members[0] = member_bytes(u16le(1) + u16le(10) + u16le(2) + u16le(20));
        members[1] = member_bytes(std::string{'\0', '\x02', '\x04', '\x03'});
        return members;
    };
    const auto habitat = [&]() {
        std::vector<std::vector<std::byte>> members(64);
        std::string dungeon;
        for (std::uint32_t index = 0; index < 26U; ++index)
            dungeon +=
                std::string{static_cast<char>(index), static_cast<char>(index + 1U), '\0', '\0'};
        members[0] = member_bytes(dungeon);
        std::string outdoor;
        for (std::uint32_t index = 0; index < 70U; ++index) {
            outdoor += std::string{static_cast<char>(index % 40U), '\x01', '\x03', '\x04'};
            outdoor += std::string(32, static_cast<char>(index % 250U));
        }
        members[1] = member_bytes(outdoor);
        for (const std::uint32_t base : operation.habitat_bases) {
            for (std::uint32_t slot = 0; slot <= 4U; ++slot) {
                members[base + slot] = slot == 4U ? u32_list({0}) : u32_list({1, 0});
            }
        }
        return members;
    };
    const auto inverse = [&]() {
        return std::vector<std::vector<std::byte>>{u16_list({0, 1, 2, 0})};
    };
    const auto portrait_y = [&]() {
        std::vector<std::vector<std::byte>> members(16);
        members[5] = member_bytes(std::string("\x0b", 1));
        members[8] = member_bytes(std::string("\x0c", 1));
        members[12] = member_bytes(std::string("\x15", 1));
        members[13] = member_bytes(std::string("\x14", 1));
        return members;
    };
    const auto portrait_y_alt = [&]() {
        std::vector<std::vector<std::byte>> members(4);
        members[0] = member_bytes(std::string("\x07", 1));
        members[1] = member_bytes(std::string("\x09", 1));
        return members;
    };
    const std::map<std::string, producer::pokedex_data::SpeciesFacts> species{
        {"AA", {1, 0, {0}}},
        {"BB", {2, 254, {0, 1}}},
        {"CC", {3, 127, {0}}},
    };
    const std::string rom_sha1(40U, 'd');
    const auto assemble = [&](const std::vector<std::vector<std::byte>>& base_members) {
        const auto origin_members = measures();
        const auto slider_members = slider();
        const auto habitat_members = habitat();
        const auto inverse_members = inverse();
        const auto portrait_members = portrait_y();
        const auto portrait_alt_members = portrait_y_alt();
        producer::pokedex_data::Archives archives{
            base_members,    origin_members,   slider_members,      habitat_members,
            inverse_members, portrait_members, portrait_alt_members};
        const std::vector<producer::pokedex_data::ArchiveInput> inputs{
            {operation.measures_base_path, std::string(40U, 'a'), operation.measures_member_count},
            {operation.measures_origin_path, std::string(40U, 'b'),
             operation.measures_member_count},
            {operation.slider_path, std::string(40U, 'c'), operation.slider_member_count},
            {operation.habitat_path, std::string(40U, 'e'), operation.habitat_member_count},
            {operation.johto_inverse_path, std::string(40U, 'f'), operation.inverse_member_count},
            {operation.portrait_y_path, std::string(40U, '1'), operation.portrait_y_member_count},
            {operation.portrait_y_alt_path, std::string(40U, '2'),
             operation.portrait_y_alt_member_count},
        };
        return producer::pokedex_data::assemble_catalog(operation, archives, inputs, species,
                                                        rom_sha1);
    };
    const auto artifacts = assemble(measures());
    PORTEMON_CHECK(artifacts);
    PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    if (artifacts) {
        const auto& catalog = artifacts.value().catalog;
        const auto string_field = [](const producer::LiteralValue& record, std::string_view key) {
            const producer::LiteralValue* value = literal_field(record, key);
            return value != nullptr ? std::get_if<std::string>(&value->value) : nullptr;
        };
        const auto number_field = [](const producer::LiteralValue& record, std::string_view key) {
            const producer::LiteralValue* value = literal_field(record, key);
            return value != nullptr ? std::get_if<double>(&value->value) : nullptr;
        };
        const auto table_field = [](const producer::LiteralValue& record, std::string_view key) {
            const producer::LiteralValue* value = literal_field(record, key);
            return value != nullptr ? std::get_if<producer::LiteralValue::TableOwner>(&value->value)
                                    : nullptr;
        };
        PORTEMON_CHECK(string_field(catalog, "nativeLanguage") != nullptr &&
                       *string_field(catalog, "nativeLanguage") == "english");
        const auto* species_table = table_field(catalog, "species");
        PORTEMON_CHECK(species_table != nullptr && *species_table != nullptr &&
                       (*species_table)->entries.size() == 3U);
        if (species_table != nullptr && *species_table != nullptr) {
            const producer::LiteralValue* aa = literal_field(catalog, "species");
            PORTEMON_CHECK(aa != nullptr);
            const auto* aa_table = std::get_if<producer::LiteralValue::TableOwner>(&aa->value);
            const producer::LiteralValue* aa_record =
                aa_table != nullptr && *aa_table != nullptr && (*aa_table)->entries.size() == 3U
                    ? &(*aa_table)->entries[0].value
                    : nullptr;
            PORTEMON_CHECK(aa_record != nullptr);
            if (aa_record != nullptr) {
                const producer::LiteralValue* policy = literal_field(*aa_record, "formPolicy");
                PORTEMON_CHECK(policy != nullptr);
                if (policy != nullptr) {
                    const auto personality = literal_field(*policy, "rememberFirstPersonality");
                    PORTEMON_CHECK(personality != nullptr &&
                                   std::holds_alternative<bool>(personality->value) &&
                                   std::get<bool>(personality->value));
                    PORTEMON_CHECK(string_field(*policy, "kind") != nullptr &&
                                   *string_field(*policy, "kind") == "ordinary");
                }
                PORTEMON_CHECK(number_field(*aa_record, "nationalNumber") != nullptr &&
                               *number_field(*aa_record, "nationalNumber") == 2);
                PORTEMON_CHECK(number_field(*aa_record, "johtoNumber") != nullptr &&
                               *number_field(*aa_record, "johtoNumber") == 1);
            }
        }
        const producer::LiteralValue* pictures = literal_field(catalog, "pictures");
        PORTEMON_CHECK(pictures != nullptr);
        if (pictures != nullptr) {
            const producer::LiteralValue* offsets = literal_field(*pictures, "backYOffset");
            PORTEMON_CHECK(offsets != nullptr);
            if (offsets != nullptr) {
                const producer::LiteralValue* aa_back =
                    literal_field(*offsets, "AA/f0/male/plain/back");
                const producer::LiteralValue* bb_back =
                    literal_field(*offsets, "BB/f1/female/plain/back");
                const producer::LiteralValue* cc_female =
                    literal_field(*offsets, "CC/f0/female/plain/back");
                PORTEMON_CHECK(aa_back != nullptr && std::get<double>(aa_back->value) == 11);
                PORTEMON_CHECK(bb_back != nullptr && std::get<double>(bb_back->value) == 9);
                PORTEMON_CHECK(cc_female != nullptr && std::get<double>(cc_female->value) == 21);
            }
        }
        const auto& projection = artifacts.value().projection;
        PORTEMON_CHECK(
            projection.native_language == "english" && projection.species_order.size() == 3U &&
            projection.species_order[0] == "BB" && projection.region_bounds.size() == 2U &&
            projection.back_y_offset.size() == 5U && projection.text_bindings.value.index() == 4U);
        PORTEMON_CHECK(artifacts.value().marker.rfind("g4-pokedex-v1:" + rom_sha1 + ":", 0) == 0);
        PORTEMON_CHECK(producer::validate_operation_result(producer::Operation{operation},
                                                           producer::OperationResult{projection}));
        PORTEMON_CHECK(producer::validate_operation_result_paths(
            producer::OperationResult{projection},
            {"data/generated/pokedex/catalog.lua", "data/generated/pokedex/data.provenance.lua",
             "data/generated/pokedex/data.complete"}));
    }
    // Rejects: truncated measures, inverse mismatch, used slot 494.
    {
        auto broken = measures();
        broken[0] = u32_list({0, 10});
        PORTEMON_CHECK(!assemble(broken));
    }
    {
        auto broken = measures();
        broken[12] = u16_list({2, 1});
        PORTEMON_CHECK(!assemble(broken));
    }
}

void mon_indexed_portrait_operation_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU),
                           static_cast<char>((value >> 8U) & 0xffU)};
    };
    const auto u32le = [](std::uint32_t value) {
        return std::string{
            static_cast<char>(value & 0xffU), static_cast<char>((value >> 8U) & 0xffU),
            static_cast<char>((value >> 16U) & 0xffU), static_cast<char>((value >> 24U) & 0xffU)};
    };
    const auto container = [&u16le, &u32le](const std::string& magic, std::string block,
                                            const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto to_bytes = [](std::string_view text) {
        std::vector<std::byte> bytes(text.size());
        for (std::size_t index = 0; index < text.size(); ++index)
            bytes[index] = static_cast<std::byte>(text[index]);
        return bytes;
    };
    // Desired unscanned plane bytes; word 0 is forced zero by the seed
    // definition (seed starts at the first scanned word itself).
    std::string unscanned(6400U, '\0');
    unscanned[2] = '\x21';
    unscanned[40] = '\x12';
    unscanned[80] = '\x03';
    std::string scanned;
    scanned.resize(6400U);
    std::uint32_t seed = 0x1357U;
    for (std::size_t word_index = 0; word_index < 3200U; ++word_index) {
        const std::uint32_t plain =
            static_cast<std::uint8_t>(unscanned[word_index * 2U]) |
            (static_cast<std::uint32_t>(static_cast<std::uint8_t>(unscanned[word_index * 2U + 1U]))
             << 8U);
        const std::uint32_t word = plain ^ (seed & 0xffffU);
        scanned[word_index * 2U] = static_cast<char>(word & 0xffU);
        scanned[word_index * 2U + 1U] = static_cast<char>((word >> 8U) & 0xffU);
        seed = seed * 1103515245U + 24691U;
    }
    // The second seed step above must follow the native recurrence:
    // seed_0 is the first scanned word, then seed multiplies per word.
    {
        std::uint32_t running =
            static_cast<std::uint8_t>(scanned[0]) |
            (static_cast<std::uint32_t>(static_cast<std::uint8_t>(scanned[1])) << 8U);
        std::string rebuilt(6400U, '\0');
        for (std::size_t word_index = 0; word_index < 3200U; ++word_index) {
            const std::uint32_t word = static_cast<std::uint8_t>(scanned[word_index * 2U]) |
                                       (static_cast<std::uint32_t>(static_cast<std::uint8_t>(
                                            scanned[word_index * 2U + 1U]))
                                        << 8U);
            const std::uint32_t plain = word ^ running;
            rebuilt[word_index * 2U] = static_cast<char>(plain & 0xffU);
            rebuilt[word_index * 2U + 1U] = static_cast<char>((plain >> 8U) & 0xffU);
            running = running * 1103515245U + 24691U;
        }
        PORTEMON_CHECK(rebuilt == unscanned);
    }
    const std::string char_payload = u16le(8U) + u16le(0x20U) + u32le(3U) + u16le(0U) + u16le(0U) +
                                     u32le(0U) + u32le(6400U) + u32le(0x18U) + scanned;
    std::string palette_words;
    palette_words += u16le(0U);
    palette_words += u16le(0x7fffU);
    for (std::uint32_t index = 2; index < 16U; ++index)
        palette_words += u16le(0U);
    const std::string palette_payload =
        std::string("\x03\0", 2) + u16le(16U) + u32le(0U) + u32le(12U) + palette_words;
    const auto decoded = producer::mon_indexed_portrait::decode_indexed_portrait(
        to_bytes(container("RGCN", "CHAR", char_payload)),
        to_bytes(container("NCLR", "PLTT", palette_payload)));
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().frames.size() == 2U &&
                       decoded.value().palette.size() == 16U);
        if (decoded.value().frames.size() == 2U) {
            const std::string& frame0 = decoded.value().frames[0];
            const std::string& frame1 = decoded.value().frames[1];
            PORTEMON_CHECK(frame0.size() == 6400U && frame1.size() == 6400U);
            PORTEMON_CHECK(static_cast<std::uint8_t>(frame0[4]) == 1U &&
                           static_cast<std::uint8_t>(frame0[5]) == 2U &&
                           static_cast<std::uint8_t>(frame0[80]) == 3U &&
                           static_cast<std::uint8_t>(frame1[0]) == 2U &&
                           static_cast<std::uint8_t>(frame1[1]) == 1U);
        }
        if (decoded.value().palette.size() == 16U) {
            PORTEMON_CHECK(
                decoded.value().palette[0].a == 0U && decoded.value().palette[1].a == 255U &&
                decoded.value().palette[1].r == 255U && decoded.value().palette[1].g == 255U &&
                decoded.value().palette[1].b == 255U);
        }
    }
    PORTEMON_CHECK(!producer::mon_indexed_portrait::decode_indexed_portrait(
        to_bytes(container("RGCN", "CHAR", char_payload.substr(0, 100))),
        to_bytes(container("NCLR", "PLTT", palette_payload))));
}

void footprint_atlas_operation_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU),
                           static_cast<char>((value >> 8U) & 0xffU)};
    };
    const auto u32le = [](std::uint32_t value) {
        return std::string{
            static_cast<char>(value & 0xffU), static_cast<char>((value >> 8U) & 0xffU),
            static_cast<char>((value >> 16U) & 0xffU), static_cast<char>((value >> 24U) & 0xffU)};
    };
    const auto container = [&u16le, &u32le](const std::string& magic, std::string block,
                                            const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto to_bytes = [](std::string_view text) {
        std::vector<std::byte> bytes(text.size());
        for (std::size_t index = 0; index < text.size(); ++index)
            bytes[index] = static_cast<std::byte>(text[index]);
        return bytes;
    };
    const auto solid_tiles = [](const std::array<std::uint8_t, 8>& nibbles) {
        std::string tiles;
        for (const std::uint8_t nibble : nibbles)
            tiles += std::string(32U, static_cast<char>((nibble << 4U) | nibble));
        return tiles;
    };
    const auto char_member = [&container, &u16le, &u32le, &to_bytes](const std::string& tiles) {
        const std::string payload = u16le(8U) + u16le(0x20U) + u32le(3U) + u16le(0U) + u16le(0U) +
                                    u32le(0U) + u32le(static_cast<std::uint32_t>(tiles.size())) +
                                    u32le(0x18U) + tiles;
        return to_bytes(container("RGCN", "CHAR", payload));
    };
    std::string palette_words;
    palette_words += u16le(0U);
    palette_words += u16le(0x001fU);
    palette_words += u16le(0x03e0U);
    palette_words += u16le(0x7c00U);
    for (std::uint32_t index = 4; index < 16U; ++index)
        palette_words += u16le(0U);
    const std::string palette_payload =
        std::string("\x03\0", 2) + u16le(16U) + u32le(0U) + u32le(12U) + palette_words;
    std::vector<std::vector<std::byte>> members(6);
    members[0] = to_bytes(container("NCLR", "PLTT", palette_payload));
    members[4] = char_member(solid_tiles({1, 3, 0, 0, 1, 2, 0, 0}));
    members[5] = char_member(solid_tiles({1, 1, 1, 1, 1, 1, 1, 1}));
    const producer::footprint_atlas::MemberView member_at =
        [&members](std::uint32_t member_id) -> Result<std::span<const std::byte>> {
        return member_id < members.size()
                   ? Result<std::span<const std::byte>>::success(members[member_id])
                   : Result<std::span<const std::byte>>::failure(
                         Error{ErrorCode::out_of_range, "test member out of range"});
    };
    const auto image = producer::footprint_atlas::render_atlas(
        member_at, static_cast<std::uint32_t>(members.size()), {1U, 2U}, 2, 3);
    PORTEMON_CHECK(image);
    if (image) {
        PORTEMON_CHECK(image.value().width == 32U && image.value().height == 16U);
        const auto pixel = [&image](std::uint32_t x, std::uint32_t y) {
            const std::size_t at = (static_cast<std::size_t>(y) * 32U + x) * 4U;
            return std::array<std::uint8_t, 4>{
                image.value().pixels[at], image.value().pixels[at + 1U],
                image.value().pixels[at + 2U], image.value().pixels[at + 3U]};
        };
        // Species 1 quadrants: TL tile4=1 red, TR tile5=2 green,
        // BL tile0=1 red, BR tile1=3 blue. Species 2 starts at x=16.
        PORTEMON_CHECK(pixel(0, 0) == (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
        PORTEMON_CHECK(pixel(8, 0) == (std::array<std::uint8_t, 4>{0, 255, 0, 255}));
        PORTEMON_CHECK(pixel(0, 8) == (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
        PORTEMON_CHECK(pixel(8, 8) == (std::array<std::uint8_t, 4>{0, 0, 255, 255}));
        PORTEMON_CHECK(pixel(16, 0) == (std::array<std::uint8_t, 4>{255, 0, 0, 255}));
    }
    PORTEMON_CHECK(!producer::footprint_atlas::render_atlas(
        member_at, static_cast<std::uint32_t>(members.size()), {99U}, 2, 3));
    members[4] = char_member(solid_tiles({1, 1, 0, 0, 0, 0, 0, 0}).substr(0, 64));
    PORTEMON_CHECK(!producer::footprint_atlas::render_atlas(
        member_at, static_cast<std::uint32_t>(members.size()), {1U}, 2, 3));
}

void battle_scene_effect_decode_and_selector_tests() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto arr = [](std::vector<InputValue> values) {
        std::vector<InputKey> keys;
        keys.reserve(values.size());
        for (std::size_t index = 0; index < values.size(); ++index)
            keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
        return table(std::move(keys), std::move(values));
    };
    const auto byte_source = [] {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string("x"));
    };
    const auto times_values = [] {
        std::vector<InputValue> values;
        values.push_back(InputValue::string("day"));
        values.push_back(InputValue::string("evening"));
        values.push_back(InputValue::string("night"));
        return values;
    };
    const auto start_ticks = [&num] {
        std::vector<InputValue> values;
        values.push_back(num(0));
        return values;
    };
    const auto key_binding = [](const std::string& directory, const std::string& suffix) {
        return record({std::string("kind"), std::string("directory"), std::string("suffix")},
                      InputValue::string("key"), InputValue::string(directory),
                      InputValue::string(suffix));
    };
    // --- hgss.battle_effect ---
    const auto effect_archive_paths =
        [&arr](std::vector<std::pair<std::string, std::string>> rows) {
            std::vector<InputValue> values;
            values.reserve(rows.size());
            for (auto& [symbol, path] : rows)
                values.push_back(record({std::string("symbol"), std::string("path")},
                                        InputValue::string(symbol), InputValue::string(path)));
            return arr(std::move(values));
        };
    const auto effect_sources = [&num] {
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        for (const char* name : {"BAS.ANIMATION_NARCS",
                                 "BAS.BACKGROUND_MEMBER_ROWS",
                                 "BAS.BATTLER_PICTURE_TARGETS",
                                 "BAS.CONFIGURED_SPRITE_TASK_COUNT",
                                 "BAS.DISPATCH_ENTRIES",
                                 "BAS.DISPATCH_EXTENT_BYTES",
                                 "BAS.EFFECT_SOUND_BANKS",
                                 "BAS.EMITTER_AXIS_BASE",
                                 "BAS.EMITTER_AXIS_MODE1",
                                 "BAS.EMITTER_AXIS_MODE10",
                                 "BAS.EMITTER_AXIS_MODE12",
                                 "BAS.EMITTER_AXIS_MODE14",
                                 "BAS.EMITTER_AXIS_MODE16",
                                 "BAS.EMITTER_AXIS_MODE18",
                                 "BAS.EMITTER_AXIS_MODE20",
                                 "BAS.EMITTER_AXIS_MODE8",
                                 "BAS.EMITTER_AXIS_POSITIONS",
                                 "BAS.EMITTER_AXIS_ROWS",
                                 "BAS.EMITTER_CAMERA_ANGLES",
                                 "BAS.EMITTER_OFFSET_X",
                                 "BAS.EMITTER_OFFSET_Y",
                                 "BAS.EMITTER_PLACEMENTS",
                                 "BAS.EMITTER_POSITIONS_MODE30",
                                 "BAS.EMITTER_POSITIONS_MODE31",
                                 "BAS.EMITTER_POSITIONS_MODE32",
                                 "BAS.HANDLER_LABELS",
                                 "BAS.LOWER_NARC",
                                 "BAS.MOVE_NARC",
                                 "BAS.OBJECT_WINDOW_BG_ROWS",
                                 "BAS.PARTICLE_RESOURCES",
                                 "BAS.PARTICLE_SOURCE_INPUTS",
                                 "BAS.SCENE_NARC",
                                 "BAS.SIDE_MASK_BRANCHES",
                                 "BAS.SOURCE_INPUTS",
                                 "BAS.SPRITE_EFFECT_MODES",
                                 "BAS.SUPPORTING_OVERLAYS",
                                 "BAS.TRANSITION_NARC",
                                 "BAS.VISUAL_TASK_KINDS",
                                 "BAS.VISUAL_UPDATE_KINDS",
                                 "BAS.provenance",
                                 "BPS.FEEDBACK_DISPLAY_POLICY",
                                 "BPS.MAIN_OBJ_PALETTE_BASE",
                                 "BPS.MANAGED_SPRITE_SLOT_BY_ROLE",
                                 "BPS.MANAGED_SPRITE_TEMPLATE_SLOTS",
                                 "MON.moveKeys",
                                 "SNDSEQ.byId",
                                 "UP.BATTLER_PARTICLE_CANDIDATES",
                                 "UP.BATTLER_POSITION_BY_INDEX",
                                 "UP.BATTLER_POSITION_INDEX",
                                 "UP.CONFIGURED_SPRITE_PARAMETERS",
                                 "UP.CONFIGURED_SPRITE_TASKS",
                                 "UP.NON_MOVE_ANIMATION_ROOTS",
                                 "UP.PARTICLE_ACTION_PROFILES"}) {
            keys.emplace_back(std::string(name));
            if (std::string_view(name).ends_with("_NARC"))
                values.push_back(InputValue::string("NARC_x"));
            else if (std::string_view(name).find("COUNT") != std::string_view::npos ||
                     std::string_view(name).find("ENTRIES") != std::string_view::npos ||
                     std::string_view(name).find("EXTENT") != std::string_view::npos)
                values.push_back(num(0));
            else
                values.push_back(table({}, {}));
        }
        return table(std::move(keys), std::move(values));
    };
    const auto effect_parameters = [&](InputValue archive_paths, const std::string& version_id) {
        return record({std::string("archivePaths"), std::string("versionId"),
                       std::string("effectSchema"), std::string("effectSources")},
                      std::move(archive_paths), InputValue::string(version_id),
                      InputValue::string("test-effect-schema"), effect_sources());
    };
    const auto effect_outputs = [&key_binding](const std::string& directory) {
        return field("resources", key_binding(directory, ".lua"));
    };
    const auto valid_paths = [&] {
        return effect_archive_paths({{"NARC_a_0_0_7", "a/0/0/7"}, {"NARC_a_0_1_0", "a/0/1/0"}});
    };
    auto effect_decoded = producer::decode_operation(
        "hgss.battle_effect", table({}, {}), effect_parameters(valid_paths(), "heartgold"),
        effect_outputs("data/generated/battle/resources/"));
    PORTEMON_CHECK(effect_decoded);
    if (effect_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::BattleEffectOperation>(effect_decoded.value()));
    // Unsorted archive paths reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        effect_parameters(
            effect_archive_paths({{"NARC_a_0_1_0", "a/0/1/0"}, {"NARC_a_0_0_7", "a/0/0/7"}}),
            "heartgold"),
        effect_outputs("data/generated/battle/resources/")));
    // Duplicate archive symbols reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        effect_parameters(
            effect_archive_paths({{"NARC_a_0_0_7", "a/0/0/7"}, {"NARC_a_0_0_7", "a/0/0/7"}}),
            "heartgold"),
        effect_outputs("data/generated/battle/resources/")));
    // Empty archive paths, unknown version, wrong output directory, and a
    // nonempty source set all reject.
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_effect", table({}, {}),
                                               effect_parameters(arr({}), "heartgold"),
                                               effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_effect", table({}, {}),
                                               effect_parameters(valid_paths(), "soulsilver2"),
                                               effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_effect", table({}, {}),
                                               effect_parameters(valid_paths(), "heartgold"),
                                               effect_outputs("data/generated/battle/elsewhere/")));
    // Missing effect source tables reject.
    PORTEMON_CHECK(!producer::decode_operation(
        "hgss.battle_effect", table({}, {}),
        record({std::string("archivePaths"), std::string("versionId"), std::string("effectSchema"),
                std::string("effectSources")},
               valid_paths(), InputValue::string("heartgold"),
               InputValue::string("test-effect-schema"), table({}, {})),
        effect_outputs("data/generated/battle/resources/")));
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_effect", field("lower", byte_source()),
                                               effect_parameters(valid_paths(), "heartgold"),
                                               effect_outputs("data/generated/battle/resources/")));
    // Selector validation: flat keys only.
    if (effect_decoded) {
        const producer::Operation& effect_op = effect_decoded.value();
        PORTEMON_CHECK(producer::validate_selector(
            effect_op, field("effectKey", InputValue::string("POUND"))));
        PORTEMON_CHECK(
            !producer::validate_selector(effect_op, field("effectKey", InputValue::string("a/b"))));
        PORTEMON_CHECK(
            !producer::validate_selector(effect_op, field("effectKey", InputValue::string(""))));
        PORTEMON_CHECK(!producer::validate_selector(
            effect_op, field("sceneKey", InputValue::string("POUND"))));
    }
    // --- hgss.battle_scene ---
    const auto scene_sources = [&byte_source] {
        return record({std::string("lower"), std::string("scene"), std::string("particles")},
                      byte_source(), byte_source(), byte_source());
    };
    const auto scene_outputs = [&key_binding](const std::string& images_suffix) {
        return record({std::string("images"), std::string("sourceIndices"),
                       std::string("characters"), std::string("maps"), std::string("palettes"),
                       std::string("nativePalettes"), std::string("provenance")},
                      key_binding("assets/generated/battle/scenes/", images_suffix),
                      key_binding("assets/generated/battle/scenes/", "-source-index.rgba8"),
                      key_binding("data/generated/battle/scenes/", ".bg3.chars"),
                      key_binding("data/generated/battle/scenes/", ".bg3.map.lua"),
                      key_binding("data/generated/battle/scenes/", ".bg3.palette.lua"),
                      key_binding("data/generated/battle/scenes/", ".native-palettes.lua"),
                      key_binding("data/generated/battle/provenance/scenes/", ".lua"));
    };
    const auto scene_parameters = [&](bool valid_rows) {
        std::vector<InputValue> palette_members;
        palette_members.push_back(num(176));
        palette_members.push_back(num(177));
        if (valid_rows)
            palette_members.push_back(num(178));
        std::vector<InputValue> backgrounds;
        backgrounds.push_back(
            record({std::string("key"), std::string("id"), std::string("baseCharMember"),
                    std::string("basePaletteMembers"), std::string("lowerBasePaletteMember")},
                   InputValue::string("general"), num(0), num(3), arr(std::move(palette_members)),
                   num(247)));
        std::vector<InputValue> terrains;
        terrains.push_back(record({std::string("key"), std::string("type0"), std::string("type1"),
                                   std::string("day"), std::string("evening"), std::string("night"),
                                   std::string("playerChar"), std::string("foeChar")},
                                  InputValue::string("grass"), num(127), num(130), num(1), num(2),
                                  num(3), num(127), num(130)));
        std::vector<InputValue> encounter_sets;
        encounter_sets.push_back(
            record({std::string("member"), std::string("emitterCount")}, num(5), num(5)));
        std::vector<InputValue> encounter;
        encounter.push_back(record({std::string("terrain"), std::string("sets")},
                                   InputValue::string("grass"), arr(std::move(encounter_sets))));
        return record(
            {std::string("lowerArchive"), std::string("sceneArchive"),
             std::string("particleArchive"), std::string("sceneSchema"), std::string("backgrounds"),
             std::string("outdoorBackgrounds"), std::string("times"), std::string("terrains"),
             std::string("roles"), std::string("terrainPaletteBase"), std::string("hudPaletteBase"),
             std::string("hudAuxiliaryPaletteBase"), std::string("safariHudPaletteBase"),
             std::string("encounterParticles"), std::string("encounterStartTicks")},
            InputValue::string("NARC_a_0_0_7"), InputValue::string("NARC_a_0_0_8"),
            InputValue::string("NARC_a_0_2_9"), InputValue::string("test-scene-schema"),
            arr(std::move(backgrounds)), num(6), arr(times_values()), arr(std::move(terrains)),
            record({std::string("lowerPalette"), std::string("lowerObjPalette"),
                    std::string("cursorPalette"), std::string("hudPalette"),
                    std::string("safariHudPalette"), std::string("backdropScreen"),
                    std::string("terrainCells0"), std::string("terrainAnim0"),
                    std::string("terrainCells1"), std::string("terrainAnim1")},
                   num(246), num(72), num(80), num(71), num(81), num(2), num(128), num(129),
                   num(131), num(132)),
            num(32), num(0), num(16), num(48), arr(std::move(encounter)), arr(start_ticks()));
    };
    auto scene_decoded = producer::decode_operation("hgss.battle_scene", scene_sources(),
                                                    scene_parameters(true), scene_outputs(".g4im"));
    PORTEMON_CHECK(scene_decoded);
    if (scene_decoded)
        PORTEMON_CHECK(
            std::holds_alternative<producer::BattleSceneOperation>(scene_decoded.value()));
    // A two-member palette variant list rejects.
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_scene", scene_sources(),
                                               scene_parameters(false), scene_outputs(".g4im")));
    // A wrong image suffix rejects.
    PORTEMON_CHECK(!producer::decode_operation("hgss.battle_scene", scene_sources(),
                                               scene_parameters(true), scene_outputs(".png")));
    if (scene_decoded) {
        const producer::Operation& scene_op = scene_decoded.value();
        PORTEMON_CHECK(producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass/day"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("general/grass/day/extra"))));
        PORTEMON_CHECK(!producer::validate_selector(
            scene_op, field("sceneKey", InputValue::string("/grass/day"))));
    }
}

// Synthetic lowering marker tests: opcodes retail streams may not use
// still lower to the semantic shapes the asset schema accepts.
void battle_lowering_synthetic_tests() {
    namespace fx = producer::operation_detail::effect_detail;
    using producer::operation_detail::literal_array;
    using producer::operation_detail::literal_number;
    using producer::operation_detail::literal_record;
    using producer::operation_detail::literal_string;
    using Lit = fx::Literal;
    const auto rec = [](std::vector<std::pair<std::string, Lit>> fields) {
        return literal_record(std::move(fields));
    };
    const auto str = [](const std::string& value) { return literal_string(value); };
    std::vector<Lit> labels;
    for (std::uint32_t opcode = 0; opcode < 88U; ++opcode)
        labels.push_back(str("handler-" + std::to_string(opcode)));
    const Lit sources = rec({{"BAS.HANDLER_LABELS", literal_array(std::move(labels))},
                             {"BAS.SOURCE_INPUTS", literal_record({})},
                             {"BAS.VISUAL_TASK_KINDS", literal_array({str("visual-task")})},
                             {"SNDSEQ.byId", literal_record({})}});
    const auto stream_of = [](std::vector<std::uint32_t> words) {
        std::vector<std::byte> bytes;
        for (const std::uint32_t word : words)
            for (std::uint32_t shift = 0; shift < 32U; shift += 8U)
                bytes.push_back(static_cast<std::byte>((word >> shift) & 0xffU));
        return bytes;
    };
    const fx::SourceResolver resolver =
        [&rec, &str](const std::string& role,
                     const std::vector<std::uint32_t>& operands) -> fx::Resolution {
        fx::Resolution resolved;
        resolved.resolved = true;
        if (role == "battler-particle-resource-ex") {
            PORTEMON_CHECK(operands.size() == 3U);
            resolved.value =
                rec({{"resourceKeys", rec({{"particle", str("battle/particle/ex-resource")}})}});
        } else if (role == "battle-background") {
            resolved.value =
                rec({{"runtimeSelection", str("battle-background-screen-selection")},
                     {"resourceKeys", rec({{"character", str("character")},
                                           {"palette", str("palette")},
                                           {"screenDefault", str("screen-default")},
                                           {"screenAlternate", str("screen-alternate")}})}});
        } else {
            resolved.resolved = false;
            resolved.reason = "unexpected role in synthetic test";
        }
        return resolved;
    };
    const auto field_of = [](const Lit& instruction, const char* name) {
        return fx::lit_string(fx::lit_get(instruction, name));
    };
    // Opcode 23 lowers to set-effect-pan carrying one signed pan value.
    {
        auto program = fx::lower_stream(sources, "synthetic", stream_of({23U, 0x80U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("set-effect-pan"));
            const Lit* values = fx::lit_get(instruction, "values");
            PORTEMON_CHECK(values != nullptr && fx::lit_int(fx::lit_idx(*values, 1)) ==
                                                    std::optional<std::int64_t>(-128));
        }
    }
    // Opcode 52 loads a particle system like opcode 51: system index,
    // one skipped word, then the member word resolved through the ex role.
    {
        auto program =
            fx::lower_stream(sources, "synthetic", stream_of({52U, 3U, 999U, 17U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("create-battler-effect"));
            PORTEMON_CHECK(fx::lit_int(fx::lit_get(instruction, "systemIndex")) ==
                           std::optional<std::int64_t>(3));
            PORTEMON_CHECK(field_of(instruction, "resource") ==
                           std::optional<std::string>("battle/particle/ex-resource"));
        }
    }
    // Opcode 34 starts a visual task with three staged background sets.
    {
        auto program =
            fx::lower_stream(sources, "synthetic", stream_of({34U, 1U, 2U, 3U}), resolver);
        PORTEMON_CHECK(program);
        if (program && program.value().instructions.size() == 1U) {
            const Lit& instruction = program.value().instructions.front();
            PORTEMON_CHECK(field_of(instruction, "op") ==
                           std::optional<std::string>("start-visual-task"));
            PORTEMON_CHECK(field_of(instruction, "taskKind") ==
                           std::optional<std::string>("battle-background-resource-load"));
            const Lit* sets = fx::lit_get(instruction, "backgroundResourceSets");
            PORTEMON_CHECK(sets != nullptr);
            if (sets != nullptr) {
                for (const char* side : {"player", "enemy", "contest"}) {
                    const Lit* set = fx::lit_get(*sets, side);
                    PORTEMON_CHECK(set != nullptr);
                    if (set != nullptr)
                        PORTEMON_CHECK(field_of(*set, "character") ==
                                       std::optional<std::string>("character"));
                }
            }
        }
    }
    // Callback selector 65 without its offset/duration operands fails
    // instead of building a path from zero-filled words.
    {
        auto plan = fx::resolve_callback_plan(sources, {65U, 2U, 0U, 0U});
        PORTEMON_CHECK(!plan.resolved);
        auto complete =
            fx::resolve_callback_plan(sources, {65U, 9U, 0U, 0U, 0U, 0U, 0U, 0U, 0U, 0U, 0U});
        PORTEMON_CHECK(complete.resolved);
    }
}

void battle_catalog_resources_multi_tests() {
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto archive_source = []() {
        return record({std::string("kind"), std::string("path")}, InputValue::string("rom_file"),
                      InputValue::string("data/a/1/0/9.narc"));
    };
    const auto selection = [&](const std::string& key, const std::string& kind, double member,
                               std::optional<double> depth = std::nullopt) {
        if (depth)
            return record({std::string("key"), std::string("kind"), std::string("memberId"),
                           std::string("normalizeDepth")},
                          InputValue::string(key), InputValue::string(kind), num(member),
                          num(*depth));
        return record({std::string("key"), std::string("kind"), std::string("memberId")},
                      InputValue::string(key), InputValue::string(kind), num(member));
    };
    const auto selections_value = [&](std::vector<InputValue> selections) {
        std::vector<InputKey> keys;
        keys.reserve(selections.size());
        for (std::size_t index = 0; index < selections.size(); ++index)
            keys.emplace_back(static_cast<std::int64_t>(index + 1U));
        return table(std::move(keys), std::move(selections));
    };
    const auto decode_multi = [&](std::vector<InputValue> selections) {
        return producer::decode_operation(
            "nitro.g2d.catalog_resource", field("archive", archive_source()),
            field("selections", selections_value(std::move(selections))), table({}, {}));
    };
    const auto selections_of = [&](auto&&... items) {
        std::vector<InputValue> selections;
        (selections.push_back(std::move(items)), ...);
        return selections;
    };
    // Valid multi-selection: two members, one normalized cell.
    {
        auto decoded = decode_multi(selections_of(selection("a/palette", "palette", 3),
                                                  selection("a/cell", "cell", 7, 3.0)));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation =
                std::get_if<producer::G2dCatalogResourceOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 2U &&
                           operation->selections[1].key == "a/cell" &&
                           operation->selections[1].normalize_depth == 3U);
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
            // Without a ROM source owner the archive read must fail closed.
            auto artifact = producer::execute_operation(decoded.value(),
                                                        producer::JobRef{"fixture.catalog", ""}, {},
                                                        nullptr, {}, nullptr, {}, {}, "");
            PORTEMON_CHECK(!artifact);
        }
    }
    // Rejects: duplicate keys, unknown kind, bad depth, depth on palette,
    // empty selections, single-mode source under multi params.
    PORTEMON_CHECK(
        !decode_multi(selections_of(selection("dup", "palette", 1), selection("dup", "map", 2))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "sprite", 1))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "cell", 1, 5.0))));
    PORTEMON_CHECK(!decode_multi(selections_of(selection("x", "palette", 1, 3.0))));
    PORTEMON_CHECK(!decode_multi({}));
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.catalog_resource", field("resource", archive_source()),
        field("selections", selections_value(selections_of(selection("x", "palette", 1)))),
        table({}, {})));
    // The single-resource form (resource source + kind parameter) is gone.
    PORTEMON_CHECK(!producer::decode_operation(
        "nitro.g2d.catalog_resource", field("resource", archive_source()),
        field("kind", InputValue::string("palette")), table({}, {})));
}

void battle_spl_embed_decode_tests() {
    const auto byte_source = []() {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string("x"));
    };
    const auto numv = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    auto textures_output = field(
        "textures", record({std::string("kind"), std::string("directory"), std::string("suffix"),
                            std::string("minDigits")},
                           InputValue::string("id"), InputValue::string("assets/generated/x-"),
                           InputValue::string(".g4im"), numv(0)));
    const auto decode_spl = [&](InputValue parameters, InputValue outputs) {
        return producer::decode_operation("nitro.spl.particles", field("source", byte_source()),
                                          parameters, outputs);
    };
    // Embedded form: empty outputs, no shape, profile validates.
    {
        auto decoded = decode_spl(field("embedPixels", InputValue::boolean(true)), table({}, {}));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            const auto* operation = std::get_if<producer::SplParticlesOperation>(&decoded.value());
            PORTEMON_CHECK(operation != nullptr && operation->embed_pixels);
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        }
    }
    // Rejects: embed with shape, embed with texture outputs, plain form
    // without texture outputs, non-boolean embedPixels.
    PORTEMON_CHECK(!decode_spl(record({std::string("embedPixels"), std::string("shape")},
                                      InputValue::boolean(true), InputValue::string("plain")),
                               table({}, {})));
    PORTEMON_CHECK(
        !decode_spl(field("embedPixels", InputValue::boolean(true)), std::move(textures_output)));
    PORTEMON_CHECK(!decode_spl(table({}, {}), table({}, {})));
    PORTEMON_CHECK(!decode_spl(field("embedPixels", InputValue::string("yes")), table({}, {})));
}

void battle_screen_renders_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    std::string words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        words += u16le(word);
    }
    const auto palette = bytes(container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto screen = bytes(container("RCSN", "SCRN",
                                        u16le(16U) + u16le(16U) + u32le(0U) + u32le(8U) +
                                            u16le(0U) + u16le(1U) + u16le(0U) + u16le(0U)));
    const auto execute = [](const producer::Operation& operation) {
        return producer::execute_operation(operation, producer::JobRef{"fixture.renders", ""}, {},
                                           nullptr, {}, nullptr, {}, {}, "");
    };
    // Direct multi-render exec: plain, edited, deduped duplicate, and a
    // source-index render publish through the key bindings.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = true;
        operation.renders_output = producer::SelectorIdOutput{"assets/generated/battle/", ".g4im"};
        operation.source_indices_output =
            producer::SelectorIdOutput{"assets/generated/battle/", ".source-index.rgba8"};
        operation.dedupe_renders = true;
        producer::G2dScreenRender plain;
        plain.key = "plain";
        producer::G2dScreenRender edited;
        edited.key = "edited";
        edited.edits.push_back(producer::G2dScreenEdit{1U, 2U, std::nullopt, std::nullopt,
                                                       std::nullopt, std::nullopt});
        producer::G2dScreenRender duplicate;
        duplicate.key = "duplicate";
        producer::G2dScreenRender indexed;
        indexed.key = "indexed";
        indexed.source_index_palette_base = 0U;
        operation.renders = {plain, edited, duplicate, indexed};
        auto artifact = execute(producer::Operation{operation});
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::G2dScreenRendersResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->renders.size() == 4U);
            if (result != nullptr && result->renders.size() == 4U) {
                PORTEMON_CHECK(result->renders[0].path == "assets/generated/battle/plain.g4im" &&
                               result->renders[1].path == "assets/generated/battle/edited.g4im" &&
                               result->renders[2].path == "assets/generated/battle/plain.g4im" &&
                               result->renders[3].source_index_path ==
                                   "assets/generated/battle/indexed.source-index.rgba8" &&
                               result->renders[3].source_index_sha1.size() == 40U &&
                               result->renders[0].width == 16U && result->renders[0].height == 16U);
                // plain + edited images + the indexed sidecar; the
                // deduped duplicate and the pixel-identical indexed
                // render (sharing the plain path) publish no image.
                PORTEMON_CHECK(result->renders[3].path == "assets/generated/battle/plain.g4im" &&
                               artifact.value().outputs.size() == 3U);
            }
        }
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
    }
    // Overlay-scan bank palette without a ROM source fails closed.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = true;
        operation.renders_output = producer::SelectorIdOutput{"assets/generated/battle/", ".g4im"};
        operation.overlay_palette_scan = producer::G2dOverlayPaletteScan{"arm9", 6U, 18U};
        producer::G2dScreenRender banked;
        banked.key = "banked";
        banked.bank_palette = producer::G2dScreenBankPalette{3U, 0U};
        operation.renders = {banked};
        PORTEMON_CHECK(!execute(producer::Operation{operation}));
    }
    // Decode rejects: renders without the key output, duplicate keys,
    // bank palette without a scan, source index without its output.
    {
        const auto byte_source = [](const storage::ImmutableBuffer& content) {
            return record(
                {std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                InputValue::string(std::string(
                    static_cast<const char*>(static_cast<const void*>(content->bytes().data())),
                    content->bytes().size())));
        };
        const auto sources =
            record({std::string("character"), std::string("palette"), std::string("screen")},
                   byte_source(character), byte_source(palette), byte_source(screen));
        const auto render_record = [&](const char* key) {
            return record({std::string("key")}, InputValue::string(key));
        };
        const auto renders_params = [&](std::vector<InputValue> values) {
            std::vector<InputKey> keys;
            keys.reserve(values.size());
            for (std::size_t index = 0; index < values.size(); ++index)
                keys.emplace_back(static_cast<std::int64_t>(index + 1U));
            auto renders_table = table(std::move(keys), std::move(values));
            return record(
                {std::string("transparentZero"), std::string("backdrop"), std::string("renders")},
                InputValue::boolean(true), InputValue::boolean(true), std::move(renders_table));
        };
        const auto renders_output =
            field("renders",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"), InputValue::string("assets/generated/battle/"),
                         InputValue::string(".g4im")));
        std::vector<InputValue> one;
        one.push_back(render_record("one"));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", sources,
                                                   renders_params(std::move(one)), table({}, {})));
        std::vector<InputValue> dup;
        dup.push_back(render_record("same"));
        dup.push_back(render_record("same"));
        PORTEMON_CHECK(!producer::decode_operation("nitro.g2d.screen", sources,
                                                   renders_params(std::move(dup)), renders_output));
        // Valid shape decodes and profiles.
        std::vector<InputValue> good;
        good.push_back(render_record("one"));
        auto decoded = producer::decode_operation("nitro.g2d.screen", sources,
                                                  renders_params(std::move(good)), renders_output);
        PORTEMON_CHECK(decoded);
        if (decoded)
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
    }
}

void battle_screen_tiles_sidecar_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto make_palette = [&](std::uint16_t index2_red) {
        std::string words;
        for (std::uint32_t index = 0; index < 32U; ++index) {
            std::uint16_t word = 0;
            if (index == 1U)
                word = 0x001fU;
            else if (index == 2U)
                word = static_cast<std::uint16_t>(index2_red ? 0x001fU : 0x03e0U);
            else if (index == 17U)
                word = 0x7c00U;
            words += u16le(word);
        }
        return bytes(
            container("NCLR", "PLTT",
                      std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    };
    const auto palette = make_palette(false);
    const auto palette_unused_changed = [&]() {
        std::string words;
        for (std::uint32_t index = 0; index < 32U; ++index) {
            std::uint16_t word = 0;
            if (index == 1U)
                word = 0x001fU;
            else if (index == 2U)
                word = 0x03e0U;
            else if (index == 17U)
                word = 0x03ffU;
            words += u16le(word);
        }
        return bytes(
            container("NCLR", "PLTT",
                      std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    }();
    std::string tile2;
    for (int row = 0; row < 8; ++row)
        tile2 += std::string("\x21\0\0\0", 4);
    const auto character = bytes(container(
        "RGCN", "CHAR",
        u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) + u32le(96U) +
            u32le(0x18U) + std::string(32U, '\x11') + std::string(32U, '\x22') + tile2));
    const auto screen = bytes(container("RCSN", "SCRN",
                                        u16le(16U) + u16le(16U) + u32le(0U) + u32le(8U) +
                                            u16le(0U) + u16le(1U) + u16le(0U) + u16le(0U)));
    const auto execute = [](const producer::Operation& operation, const std::string& family) {
        return producer::execute_operation(operation, producer::JobRef{family, ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto raw_output = [](const producer::PreparedArtifact& artifact, std::size_t index) {
        auto body = artifact.outputs[index].blob.materialize();
        PORTEMON_CHECK(body);
        return body ? std::string(static_cast<const char*>(
                                      static_cast<const void*>(body.value()->bytes().data())),
                                  body.value()->bytes().size())
                    : std::string{};
    };
    const auto read_rgba = [](const storage::StoredBlob& blob, std::uint32_t width_pixels,
                              std::uint32_t height_pixels) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const std::size_t mode = byte_at(6U);
        const std::size_t colors =
            byte_at(16U) | (byte_at(17U) << 8U) | (byte_at(18U) << 16U) | (byte_at(19U) << 24U);
        pixels.assign(width_pixels * height_pixels * 4U, 0U);
        for (std::size_t pixel = 0; pixel < width_pixels * height_pixels; ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto pixel_at = [](const std::vector<std::uint8_t>& pixels, std::size_t width,
                             std::size_t x, std::size_t y) {
        const std::size_t at = (y * width + x) * 4U;
        return std::array<std::uint8_t, 4>{pixels[at], pixels[at + 1U], pixels[at + 2U],
                                           pixels[at + 3U]};
    };
    // Screen source-index sidecar: absolute entry in red, coverage kept.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/battle/screen.g4im"};
        operation.source_index_palette_base = 0U;
        operation.source_index_output =
            producer::FileOutput{"assets/generated/battle/screen.source-index.rgba8"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-index");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            PORTEMON_CHECK(artifact.value().outputs.size() == 2U);
            if (result != nullptr)
                PORTEMON_CHECK(result->source_index_path ==
                                   "assets/generated/battle/screen.source-index.rgba8" &&
                               result->source_index_sha1.size() == 40U &&
                               result->mask_path.empty());
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            if (artifact.value().outputs.size() == 2U) {
                const std::string raw = raw_output(artifact.value(), 1U);
                PORTEMON_CHECK(raw.size() == 16U * 16U * 4U);
                if (raw.size() == 16U * 16U * 4U) {
                    const auto byte = [&raw](std::size_t offset) {
                        return static_cast<unsigned char>(raw[offset]);
                    };
                    // Tile 0 (value 1) at pixel (0,0); tile 1 (value 2) at (8,0); bank 0.
                    PORTEMON_CHECK(byte(0U) == 1U && byte(1U) == 0U && byte(3U) == 255U);
                    PORTEMON_CHECK(byte(8U * 4U) == 2U && byte(8U * 4U + 3U) == 255U);
                    PORTEMON_CHECK(result != nullptr &&
                                   result->source_index_sha1 ==
                                       codec::sha1_hex(std::as_bytes(std::span(raw))));
                }
            }
        }
        // Without the sidecar params the image bytes are unchanged.
        producer::G2dScreen plain = operation;
        plain.source_index_palette_base.reset();
        plain.source_index_output.reset();
        auto plain_artifact = execute(producer::Operation{plain}, "fixture.screen-index");
        PORTEMON_CHECK(plain_artifact && plain_artifact.value().outputs.size() == 1U);
        if (artifact && plain_artifact)
            PORTEMON_CHECK(raw_output(artifact.value(), 0U) ==
                           raw_output(plain_artifact.value(), 0U));
    }
    // Screen mask sidecar (pulse): entry 2 white, everything else clear.
    {
        producer::G2dScreen operation;
        operation.character = character;
        operation.palette = palette;
        operation.screen = screen;
        operation.transparent_zero = true;
        operation.backdrop = false;
        operation.output = {"assets/generated/battle/mask.g4im"};
        operation.mask_entry = 2U;
        operation.mask_output = producer::FileOutput{"assets/generated/battle/mask-mask.g4im"};
        auto artifact = execute(producer::Operation{operation}, "fixture.screen-mask");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dScreenResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr &&
                           result->mask_path == "assets/generated/battle/mask-mask.g4im" &&
                           artifact.value().outputs.size() == 2U);
            if (artifact.value().outputs.size() == 2U) {
                const auto pixels = read_rgba(artifact.value().outputs[1].blob, 16U, 16U);
                PORTEMON_CHECK(pixels.size() == 16U * 16U * 4U);
                if (pixels.size() == 16U * 16U * 4U) {
                    PORTEMON_CHECK(pixel_at(pixels, 16U, 8U, 0U) ==
                                   (std::array<std::uint8_t, 4>{255, 255, 255, 255}));
                    PORTEMON_CHECK(pixel_at(pixels, 16U, 0U, 0U) ==
                                   (std::array<std::uint8_t, 4>{0, 0, 0, 0}));
                }
            }
        }
    }
    // Tiles source-index + pixelsSha1 dedupe enabler.
    {
        producer::G2dTilesOperation operation;
        operation.character = producer::RasterSourceInput{character, std::nullopt};
        operation.palette = producer::RasterSourceInput{palette, std::nullopt};
        operation.width_tiles = 2U;
        operation.height_tiles = 1U;
        operation.entries = {producer::G2dTileEntry{1U, 0U, 0U, 0U, false, false, {}},
                             producer::G2dTileEntry{0U, 1U, 0U, 0U, false, false, {}}};
        operation.output = {"assets/generated/battle/tiles.g4im"};
        operation.source_index_palette_base = 0U;
        operation.source_index_output =
            producer::FileOutput{"assets/generated/battle/tiles.source-index.rgba8"};
        operation.project_pixels_sha1 = true;
        auto artifact = execute(producer::Operation{operation}, "fixture.tiles-index");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && !result->pixels_sha1.empty() &&
                           result->source_index_path ==
                               "assets/generated/battle/tiles.source-index.rgba8" &&
                           artifact.value().outputs.size() == 2U);
            PORTEMON_CHECK(
                producer::validate_profile(profile_with(producer::Operation{operation})));
            if (artifact.value().outputs.size() == 2U) {
                const std::string raw = raw_output(artifact.value(), 1U);
                PORTEMON_CHECK(raw.size() == 16U * 8U * 4U);
                if (raw.size() == 16U * 8U * 4U) {
                    const auto byte = [&raw](std::size_t offset) {
                        return static_cast<unsigned char>(raw[offset]);
                    };
                    PORTEMON_CHECK(byte(0U) == 2U && byte(3U) == 255U);
                    PORTEMON_CHECK(byte(8U * 4U) == 1U && byte(8U * 4U + 3U) == 255U);
                }
            }
            // Same pixels under an unused-color change keep the sha1;
            // a used-color change moves it.
            producer::G2dTilesOperation unused = operation;
            unused.palette = producer::RasterSourceInput{palette_unused_changed, std::nullopt};
            unused.source_index_output.reset();
            unused.source_index_palette_base.reset();
            auto unused_artifact = execute(producer::Operation{unused}, "fixture.tiles-index");
            PORTEMON_CHECK(unused_artifact);
            producer::G2dTilesOperation used = unused;
            used.palette = producer::RasterSourceInput{make_palette(true), std::nullopt};
            auto used_artifact = execute(producer::Operation{used}, "fixture.tiles-index");
            PORTEMON_CHECK(used_artifact);
            if (unused_artifact && used_artifact && result != nullptr) {
                const auto* unused_result =
                    std::get_if<producer::G2dTilesResult>(&unused_artifact.value().result);
                const auto* used_result =
                    std::get_if<producer::G2dTilesResult>(&used_artifact.value().result);
                PORTEMON_CHECK(unused_result != nullptr && used_result != nullptr &&
                               unused_result->pixels_sha1 == result->pixels_sha1 &&
                               used_result->pixels_sha1 != result->pixels_sha1 &&
                               unused_result->source_index_path.empty());
            }
        }
    }
    // Decode rejects: unpaired sidecars, bounds, combos, bad bool.
    {
        const auto num = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto byte_source = [](const storage::ImmutableBuffer& content) {
            return record(
                {std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                InputValue::string(std::string(
                    static_cast<const char*>(static_cast<const void*>(content->bytes().data())),
                    content->bytes().size())));
        };
        const auto file_binding = [](const std::string& path) {
            return record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                          InputValue::string(path));
        };
        const auto screen_sources = [&]() {
            return record({std::string("character"), std::string("palette"), std::string("screen")},
                          byte_source(character), byte_source(palette), byte_source(screen));
        };
        const auto screen_params = [](std::vector<std::pair<std::string, InputValue>> extras) {
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            keys.push_back(InputKey{std::string("transparentZero")});
            values.push_back(InputValue::boolean(true));
            keys.push_back(InputKey{std::string("backdrop")});
            values.push_back(InputValue::boolean(false));
            return table(std::move(keys), std::move(values));
        };
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(0)));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("maskEntry", num(256));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image"), std::string("mask")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x-mask.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(0)));
            extras.emplace_back("maskEntry", num(2));
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.screen", screen_sources(), screen_params(std::move(extras)),
                record({std::string("image"), std::string("sourceIndex"), std::string("mask")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x.source-index.rgba8"),
                       file_binding("assets/generated/battle/x-mask.g4im"))));
        }
        const auto tiles_sources = [&]() {
            return record({std::string("character"), std::string("palette")},
                          byte_source(character), byte_source(palette));
        };
        const auto tiles_entries = [&]() {
            std::vector<InputValue> entries;
            entries.push_back(
                record({std::string("sourceIndex"), std::string("destX"), std::string("destY")},
                       num(0), num(0), num(0)));
            return table({InputKey{1}}, std::move(entries));
        };
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("widthTiles", num(1));
            extras.emplace_back("heightTiles", num(1));
            extras.emplace_back("entries", tiles_entries());
            extras.emplace_back("pixelsSha1", InputValue::string("yes"));
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.tiles", tiles_sources(), table(std::move(keys), std::move(values)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im"))));
        }
        {
            std::vector<std::pair<std::string, InputValue>> extras;
            extras.emplace_back("widthTiles", num(1));
            extras.emplace_back("heightTiles", num(1));
            extras.emplace_back("entries", tiles_entries());
            extras.emplace_back("sourceIndex", record({std::string("paletteBase")}, num(256)));
            std::vector<InputKey> keys;
            std::vector<InputValue> values;
            for (auto& [key, value] : extras) {
                keys.push_back(InputKey{std::move(key)});
                values.push_back(std::move(value));
            }
            PORTEMON_CHECK(!producer::decode_operation(
                "nitro.g2d.tiles", tiles_sources(), table(std::move(keys), std::move(values)),
                record({std::string("image"), std::string("sourceIndex")},
                       file_binding("assets/generated/battle/x.g4im"),
                       file_binding("assets/generated/battle/x.source-index.rgba8"))));
        }
    }
}

void battle_provenance_facts_decode_tests() {
    const auto decode_facts = [](std::size_t count) {
        std::vector<InputKey> keys;
        std::vector<InputValue> items;
        for (std::size_t index = 0; index < count; ++index) {
            keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            items.push_back(record({std::string("role"), std::string("source")},
                                   InputValue::string("fact-" + std::to_string(index)),
                                   record({std::string("kind"), std::string("data")},
                                          InputValue::string("bytes"), InputValue::string("x"))));
        }
        return producer::decode_operation(
            "hgss.source_facts", table({}, {}),
            record({std::string("facts")}, table(std::move(keys), std::move(items))),
            table({}, {}));
    };
    auto accepted = decode_facts(40U);
    PORTEMON_CHECK(accepted &&
                   std::holds_alternative<producer::SourceFactsOperation>(accepted.value()));
    if (accepted) {
        const auto* operation = std::get_if<producer::SourceFactsOperation>(&accepted.value());
        PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 40U);
    }
    PORTEMON_CHECK(!decode_facts(129U));
    // Scoped trainer-tables kind: cap bound rises to 65536 only under the
    // kind; the standard bound and unknown kinds still reject.
    const auto numv = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    const auto decode_kind = [&](std::optional<std::string> kind, double cap, bool with_cap) {
        const auto make_facts = []() {
            auto items = record({std::string("role"), std::string("source"), std::string("values")},
                                InputValue::string("pairs"),
                                record({std::string("kind"), std::string("data")},
                                       InputValue::string("bytes"), InputValue::string("x")),
                                InputValue::boolean(true));
            std::vector<InputKey> keys;
            keys.emplace_back(std::int64_t{1});
            std::vector<InputValue> values;
            values.push_back(std::move(items));
            return table(std::move(keys), std::move(values));
        };
        if (kind && with_cap)
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record(
                    {std::string("facts"), std::string("valueKind"), std::string("maxValueBytes")},
                    make_facts(), InputValue::string(*kind), numv(cap)),
                table({}, {}));
        if (kind)
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record({std::string("facts"), std::string("valueKind")}, make_facts(),
                       InputValue::string(*kind)),
                table({}, {}));
        return producer::decode_operation(
            "hgss.source_facts", table({}, {}),
            record({std::string("facts"), std::string("maxValueBytes")}, make_facts(), numv(cap)),
            table({}, {}));
    };
    {
        auto trainer = decode_kind(std::string("trainer-tables"), 65536.0, true);
        PORTEMON_CHECK(trainer);
        if (trainer) {
            const auto* operation = std::get_if<producer::SourceFactsOperation>(&trainer.value());
            PORTEMON_CHECK(operation != nullptr && operation->trainer_table_values &&
                           operation->max_value_bytes == 65536U);
            PORTEMON_CHECK(producer::validate_profile(profile_with(trainer.value())));
        }
    }
    // Optional values: accepted only alongside values=true.
    {
        const auto decode_optional = [&](bool with_values, bool optional) {
            std::vector<InputValue> fields;
            fields.push_back(InputValue::string("height"));
            fields.push_back(record({std::string("kind"), std::string("data")},
                                    InputValue::string("bytes"), InputValue::string("x")));
            if (with_values)
                fields.push_back(InputValue::boolean(true));
            if (optional)
                fields.push_back(InputValue::boolean(true));
            std::vector<InputKey> item_keys;
            item_keys.emplace_back(std::string("role"));
            item_keys.emplace_back(std::string("source"));
            if (with_values)
                item_keys.emplace_back(std::string("values"));
            if (optional)
                item_keys.emplace_back(std::string("optionalValues"));
            auto item = table(std::move(item_keys), std::move(fields));
            std::vector<InputKey> keys;
            keys.emplace_back(std::int64_t{1});
            std::vector<InputValue> values;
            values.push_back(std::move(item));
            auto facts = table(std::move(keys), std::move(values));
            return producer::decode_operation(
                "hgss.source_facts", table({}, {}),
                record({std::string("facts"), std::string("maxValueBytes")}, std::move(facts),
                       numv(4096)),
                table({}, {}));
        };
        auto optional_accepted = decode_optional(true, true);
        PORTEMON_CHECK(optional_accepted);
        if (optional_accepted) {
            const auto* operation =
                std::get_if<producer::SourceFactsOperation>(&optional_accepted.value());
            PORTEMON_CHECK(operation != nullptr && operation->selections.size() == 1U &&
                           operation->selections[0].optional_values);
            PORTEMON_CHECK(producer::validate_profile(profile_with(optional_accepted.value())));
        }
        PORTEMON_CHECK(!decode_optional(false, true));
        PORTEMON_CHECK(decode_optional(true, false));
    }
    PORTEMON_CHECK(!decode_kind(std::string("trainer-tables"), 65537.0, true));
    PORTEMON_CHECK(!decode_kind(std::string("trainer-tables"), 0.0, false));
    PORTEMON_CHECK(!decode_kind(std::string("other"), 4096.0, true));
    PORTEMON_CHECK(!decode_kind(std::nullopt, 4097.0, true));
    PORTEMON_CHECK(decode_kind(std::nullopt, 4096.0, true));
}

void battle_tiles_shadow_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto num = [](double value) {
        auto result = InputValue::number(value);
        PORTEMON_CHECK(result);
        return std::move(result).value();
    };
    // Plain (unscanned) surface: first word is zero by construction.
    std::string plain(32U, '\0');
    for (std::size_t index = 2U; index < plain.size(); ++index)
        plain[index] = static_cast<char>((index * 7U + 3U) & 0xffU);
    // Encode: choose the first encoded word as the LCG seed, then XOR
    // each following plain word with the running seed.
    std::string encoded(32U, '\0');
    std::uint32_t seed = 0x1234U;
    encoded[0] = static_cast<char>(seed & 0xffU);
    encoded[1] = static_cast<char>(seed >> 8U);
    for (std::size_t index = 2U; index < plain.size(); index += 2U) {
        seed = seed * 1103515245U + 24691U;
        const std::uint32_t plain_word =
            static_cast<std::uint8_t>(plain[index]) |
            (static_cast<std::uint32_t>(static_cast<std::uint8_t>(plain[index + 1U])) << 8U);
        const std::uint32_t cipher = plain_word ^ (seed & 0xffffU);
        encoded[index] = static_cast<char>(cipher & 0xffU);
        encoded[index + 1U] = static_cast<char>(cipher >> 8U);
    }
    const std::string character =
        container("RGCN", "CHAR",
                  u16le(8U) + u16le(96U) + u32le(3U) + u16le(0U) + u16le(0U) + u32le(0U) +
                      u32le(32U) + u32le(0x18U) + encoded);
    std::string words;
    for (std::uint32_t index = 0; index < 16U; ++index) {
        const std::uint16_t word =
            index == 0U ? 0U : static_cast<std::uint16_t>((index * 0x421U) & 0x7fffU);
        words += u16le(word);
    }
    const std::string palette = container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(16U) + u32le(0U) + u32le(12U) + words);
    const auto byte_source = [](const std::string& content) {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string(content));
    };
    const auto region = [&](double x, double y, double w, double h) {
        return record(
            {std::string("x"), std::string("y"), std::string("width"), std::string("height")},
            num(x), num(y), num(w), num(h));
    };
    const auto decode_shadow = [&](std::vector<InputValue> regions) {
        std::vector<InputKey> region_keys;
        region_keys.reserve(regions.size());
        for (std::size_t index = 0; index < regions.size(); ++index)
            region_keys.emplace_back(static_cast<std::int64_t>(index + 1U));
        auto regions_table = table(std::move(region_keys), std::move(regions));
        auto shadow = record({std::string("textureWidth"), std::string("textureHeight"),
                              std::string("textureRowBytes"), std::string("sourceRowBytes"),
                              std::string("sourceRows"), std::string("copiedRowBytes"),
                              std::string("textureOriginByteOffset"), std::string("regions")},
                             num(16), num(4), num(8), num(16), num(2), num(8), num(8),
                             std::move(regions_table));
        return producer::decode_operation(
            "nitro.g2d.tiles",
            record({std::string("character"), std::string("palette")}, byte_source(character),
                   byte_source(palette)),
            field("shadowUnscan", std::move(shadow)),
            field("image",
                  record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                         InputValue::string("assets/generated/shadow.g4im"))));
    };
    std::vector<InputValue> good_regions;
    good_regions.push_back(region(2, 1, 4, 1));
    good_regions.push_back(region(6, 1, 4, 1));
    auto decoded = decode_shadow(std::move(good_regions));
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        auto artifact =
            producer::execute_operation(decoded.value(), producer::JobRef{"fixture.shadow", ""}, {},
                                        nullptr, {}, nullptr, {}, {}, "");
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->width == 4U && result->height == 2U &&
                           artifact.value().outputs.size() == 1U);
            auto body = artifact.value().outputs[0].blob.materialize();
            PORTEMON_CHECK(body);
            if (body) {
                auto image = producer::raster::decode_g4im(body.value()->bytes());
                PORTEMON_CHECK(image && image.value().width == 4U && image.value().height == 2U);
                if (image) {
                    // Texture row 1 holds plain source row 0 bytes 0..7;
                    // regions read x=2..5 then x=6..9 of that row.
                    const auto expected_index = [&plain](std::uint32_t pixel_x) {
                        const std::uint8_t packed = static_cast<std::uint8_t>(plain[pixel_x / 2U]);
                        return pixel_x % 2U == 0U ? packed & 0x0fU : packed >> 4U;
                    };
                    bool pixels_ok = true;
                    for (std::uint32_t x = 0; x < 8U; ++x) {
                        const std::uint32_t index = expected_index(2U + x);
                        const std::size_t offset = static_cast<std::size_t>(x) * 4U;
                        pixels_ok = pixels_ok &&
                                    image.value().pixels[offset + 3U] == (index == 0U ? 0U : 255U);
                    }
                    PORTEMON_CHECK(pixels_ok);
                }
            }
        }
    }
    // Rejects: region escapes the texture, non-uniform region widths,
    // shadow combined with a canvas.
    {
        std::vector<InputValue> regions;
        regions.push_back(region(14, 1, 4, 1));
        PORTEMON_CHECK(!decode_shadow(std::move(regions)));
    }
    {
        std::vector<InputValue> regions;
        regions.push_back(region(2, 1, 4, 1));
        regions.push_back(region(6, 1, 2, 1));
        PORTEMON_CHECK(!decode_shadow(std::move(regions)));
    }
}

void battle_tiles_append_tests() {
    const auto u16le = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto u32le = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const auto container = [&](const std::string& magic, std::string block,
                               const std::string& payload) {
        const std::string chunk = std::string(block.rbegin(), block.rend()) +
                                  u32le(static_cast<std::uint32_t>(8U + payload.size())) + payload;
        return magic + std::string("\xff\xfe", 2) + u16le(0x0100U) +
               u32le(static_cast<std::uint32_t>(0x10U + chunk.size())) + u16le(0x10U) + u16le(1U) +
               chunk;
    };
    const auto make_character = [&](std::uint32_t depth, const std::string& tiles) {
        return bytes(container("RGCN", "CHAR",
                               u16le(8U) + u16le(96U) + u32le(depth) + u16le(0U) + u16le(0U) +
                                   u32le(0U) + u32le(static_cast<std::uint32_t>(tiles.size())) +
                                   u32le(0x18U) + tiles));
    };
    std::string words;
    for (std::uint32_t index = 0; index < 32U; ++index) {
        std::uint16_t word = 0;
        if (index == 1U)
            word = 0x001fU;
        else if (index == 2U)
            word = 0x03e0U;
        else if (index == 3U)
            word = 0x7c00U;
        words += u16le(word);
    }
    const auto palette = bytes(container(
        "NCLR", "PLTT", std::string("\x03\0", 2) + u16le(32U) + u32le(0U) + u32le(12U) + words));
    const auto main_character =
        make_character(3U, std::string(32U, '\x11') + std::string(32U, '\x22'));
    const auto appended_character =
        make_character(3U, std::string(32U, '\x11') + std::string(32U, '\x22'));
    const auto execute = [](const producer::Operation& operation, const std::string& family) {
        return producer::execute_operation(operation, producer::JobRef{family, ""}, {}, nullptr, {},
                                           nullptr, {}, {}, "");
    };
    const auto read_rgba = [](const storage::StoredBlob& blob, std::uint32_t width_pixels,
                              std::uint32_t height_pixels) {
        std::vector<std::uint8_t> pixels;
        auto body = blob.materialize();
        if (!body || body.value()->bytes().size() < 24U)
            return pixels;
        const auto raw = body.value()->bytes();
        const auto byte_at = [&raw](std::size_t offset) {
            return std::to_integer<unsigned>(raw[offset]);
        };
        const std::size_t mode = byte_at(6U);
        const std::size_t colors =
            byte_at(16U) | (byte_at(17U) << 8U) | (byte_at(18U) << 16U) | (byte_at(19U) << 24U);
        pixels.assign(width_pixels * height_pixels * 4U, 0U);
        for (std::size_t pixel = 0; pixel < width_pixels * height_pixels; ++pixel) {
            if (mode == 2U) {
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + pixel * 4U + channel));
            } else {
                const std::size_t slot = byte_at(24U + colors * 4U + pixel);
                for (std::size_t channel = 0; channel < 4U; ++channel)
                    pixels[pixel * 4U + channel] =
                        static_cast<std::uint8_t>(byte_at(24U + slot * 4U + channel));
            }
        }
        return pixels;
    };
    const auto dominant = [](const std::vector<std::uint8_t>& pixels, std::uint32_t x) {
        const std::size_t at = static_cast<std::size_t>(x) * 4U;
        if (pixels.size() <= at + 3U)
            return 3;
        if (pixels[at] > 200U && pixels[at + 1U] < 80U)
            return 0;
        if (pixels[at + 1U] > 200U && pixels[at] < 80U)
            return 1;
        if (pixels[at + 2U] > 200U && pixels[at] < 80U)
            return 2;
        return 3;
    };
    producer::G2dTilesOperation operation;
    operation.character = producer::RasterSourceInput{main_character, std::nullopt};
    operation.palette = producer::RasterSourceInput{palette, std::nullopt};
    operation.width_tiles = 5U;
    operation.height_tiles = 1U;
    operation.entries = {producer::G2dTileEntry{0U, 0U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{2U, 1U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{3U, 2U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{4U, 3U, 0U, 0U, false, false, {}},
                         producer::G2dTileEntry{1U, 4U, 0U, 0U, false, false, {}}};
    operation.output = {"assets/generated/battle/hud.g4im"};
    producer::G2dTilesAppend raw_append;
    raw_append.source = producer::RasterSourceInput{bytes(std::string(32U, '\x22')), std::nullopt};
    producer::G2dTilesAppend character_append;
    character_append.source = producer::RasterSourceInput{appended_character, std::nullopt};
    character_append.character_form = true;
    for (std::uint32_t value = 0; value < 16U; ++value)
        character_append.nibble_map.push_back(value == 1U ? 3U : value);
    character_append.byte_limit = 32U;
    operation.appends = {raw_append, character_append};
    operation.append_fill = producer::G2dTilesFill{0x22U, 32U};
    auto artifact = execute(producer::Operation{operation}, "fixture.tiles-append");
    PORTEMON_CHECK(artifact);
    if (artifact) {
        const auto* result = std::get_if<producer::G2dTilesResult>(&artifact.value().result);
        PORTEMON_CHECK(result != nullptr && result->width == 40U && result->height == 8U &&
                       result->pixels_sha1.empty() && result->source_index_path.empty());
        PORTEMON_CHECK(producer::validate_profile(profile_with(producer::Operation{operation})));
        const auto pixels = read_rgba(artifact.value().outputs[0].blob, 40U, 8U);
        PORTEMON_CHECK(pixels.size() == 40U * 8U * 4U);
        PORTEMON_CHECK(dominant(pixels, 0U) == 0);
        PORTEMON_CHECK(dominant(pixels, 8U) == 1);
        PORTEMON_CHECK(dominant(pixels, 16U) == 2);
        PORTEMON_CHECK(dominant(pixels, 24U) == 1);
        PORTEMON_CHECK(dominant(pixels, 32U) == 1);
    }
    {
        producer::G2dTilesOperation past_end = operation;
        past_end.entries[0].source_index = 99U;
        PORTEMON_CHECK(!execute(producer::Operation{past_end}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_limit = operation;
        misaligned_limit.appends[1].byte_limit = 33U;
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_limit}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation over_limit = operation;
        over_limit.appends[0].byte_limit = 64U;
        PORTEMON_CHECK(!execute(producer::Operation{over_limit}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation depth_mismatch = operation;
        depth_mismatch.appends[1].source =
            producer::RasterSourceInput{make_character(4U, std::string(64U, '\x11')), std::nullopt};
        PORTEMON_CHECK(!execute(producer::Operation{depth_mismatch}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_fill = operation;
        misaligned_fill.append_fill = producer::G2dTilesFill{0x22U, 16U};
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_fill}, "fixture.tiles-append"));
    }
    {
        producer::G2dTilesOperation misaligned_raw = operation;
        misaligned_raw.appends[0].source =
            producer::RasterSourceInput{bytes(std::string(16U, '\x22')), std::nullopt};
        PORTEMON_CHECK(!execute(producer::Operation{misaligned_raw}, "fixture.tiles-append"));
    }
    // Decode rejects for the append parameter shapes.
    {
        const auto num = [](double value) {
            auto decoded = InputValue::number(value);
            PORTEMON_CHECK(decoded);
            return std::move(decoded).value();
        };
        const auto byte_source = [](const std::string& content) {
            return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                          InputValue::string(content));
        };
        const auto file_binding = [](const std::string& path) {
            return record({std::string("kind"), std::string("path")}, InputValue::string("file"),
                          InputValue::string(path));
        };
        const auto number_array = [&](std::vector<double> values) {
            std::vector<InputKey> keys;
            std::vector<InputValue> items;
            for (std::size_t index = 0; index < values.size(); ++index) {
                keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
                items.push_back(num(values[index]));
            }
            return table(std::move(keys), std::move(items));
        };
        const auto decode_with_append = [&](InputValue appends, std::optional<InputValue> fill) {
            std::vector<InputValue> entries;
            entries.push_back(
                record({std::string("sourceIndex"), std::string("destX"), std::string("destY")},
                       num(0), num(0), num(0)));
            std::vector<InputKey> keys;
            keys.push_back(InputKey{std::string("widthTiles")});
            keys.push_back(InputKey{std::string("heightTiles")});
            keys.push_back(InputKey{std::string("entries")});
            keys.push_back(InputKey{std::string("appendTiles")});
            std::vector<InputValue> values;
            values.push_back(num(1));
            values.push_back(num(1));
            values.push_back(table({InputKey{std::int64_t{1}}}, std::move(entries)));
            values.push_back(std::move(appends));
            if (fill) {
                keys.push_back(InputKey{std::string("appendFillTile")});
                values.push_back(std::move(*fill));
            }
            const auto sources = record(
                {std::string("character"), std::string("palette")},
                byte_source(std::string(static_cast<const char*>(static_cast<const void*>(
                                            main_character->bytes().data())),
                                        main_character->bytes().size())),
                byte_source(std::string(
                    static_cast<const char*>(static_cast<const void*>(palette->bytes().data())),
                    palette->bytes().size())));
            return producer::decode_operation(
                "nitro.g2d.tiles", sources, table(std::move(keys), std::move(values)),
                record({std::string("image")}, file_binding("assets/generated/battle/x.g4im")));
        };
        const auto append_entry = [&](const std::string& form, std::optional<InputValue> nibble_map,
                                      std::optional<InputValue> byte_limit) {
            std::vector<InputKey> keys;
            keys.push_back(InputKey{std::string("source")});
            keys.push_back(InputKey{std::string("form")});
            std::vector<InputValue> values;
            values.push_back(byte_source(std::string(32U, '\x22')));
            values.push_back(InputValue::string(form));
            if (nibble_map) {
                keys.push_back(InputKey{std::string("nibbleMap")});
                values.push_back(std::move(*nibble_map));
            }
            if (byte_limit) {
                keys.push_back(InputKey{std::string("byteLimit")});
                values.push_back(std::move(*byte_limit));
            }
            return table(std::move(keys), std::move(values));
        };
        const auto one_append = [&](InputValue entry) {
            std::vector<InputValue> items;
            items.push_back(std::move(entry));
            return table({InputKey{std::int64_t{1}}}, std::move(items));
        };
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("bogus", std::nullopt, std::nullopt)), std::nullopt));
        std::vector<double> short_map(15U, 0.0);
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", number_array(short_map), std::nullopt)),
            std::nullopt));
        std::vector<double> wide_map(16U, 0.0);
        wide_map[3] = 16.0;
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", number_array(wide_map), std::nullopt)),
            std::nullopt));
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, num(0))), std::nullopt));
        PORTEMON_CHECK(!decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, std::nullopt)),
            record({std::string("byte"), std::string("bytes")}, num(0), num(0))));
        auto accepted = decode_with_append(
            one_append(append_entry("rawTiles", std::nullopt, num(32))),
            record({std::string("byte"), std::string("bytes")}, num(34), num(32)));
        PORTEMON_CHECK(accepted &&
                       std::holds_alternative<producer::G2dTilesOperation>(accepted.value()));
        if (accepted) {
            const auto* decoded_op = std::get_if<producer::G2dTilesOperation>(&accepted.value());
            PORTEMON_CHECK(decoded_op != nullptr && decoded_op->appends.size() == 1U &&
                           decoded_op->append_fill.has_value());
        }
    }
}

void battle_message_bank_mode_tests() {
    // Two-message MAT bank (key 0: table seeds are zero) in a one-member
    // NARC; message streams use the rolling decrypt seed arithmetic.
    std::vector<std::byte> bank(28U);
    const auto put_u16 = [&bank](std::size_t offset, std::uint16_t value) {
        bank[offset] = static_cast<std::byte>(value & 0xffU);
        bank[offset + 1] = static_cast<std::byte>(value >> 8U);
    };
    const auto put_u32 = [&bank](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4U; ++index)
            bank[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    put_u16(0U, 2U);
    put_u16(2U, 0U);
    put_u32(4U, 20U);
    put_u32(8U, 2U);
    put_u32(12U, 24U);
    put_u32(16U, 2U);
    const auto put_message = [&](std::size_t offset, std::uint32_t words_index,
                                 std::uint16_t first) {
        std::uint32_t seed = (596947U * (words_index + 1U)) & 0xffffU;
        put_u16(offset, static_cast<std::uint16_t>(first ^ static_cast<std::uint16_t>(seed)));
        seed = (seed + 18749U) & 0xffffU;
        put_u16(offset + 2U,
                static_cast<std::uint16_t>(0xffffU ^ static_cast<std::uint16_t>(seed)));
    };
    put_message(20U, 0U, 0x0041U);
    put_message(24U, 1U, 0x0042U);
    const std::string bank_text(static_cast<const char*>(static_cast<const void*>(bank.data())),
                                bank.size());
    std::string narc = "NARC";
    const auto n16 = [](std::uint16_t value) {
        return std::string{static_cast<char>(value & 0xffU), static_cast<char>(value >> 8U)};
    };
    const auto n32 = [](std::uint32_t value) {
        std::string result;
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            result.push_back(static_cast<char>((value >> shift) & 0xffU));
        return result;
    };
    const std::uint32_t btaf_size = 20U;
    const std::uint32_t gmif_offset = 16U + btaf_size;
    narc += n16(0xfffeU) + n16(0x0100U) +
            n32(gmif_offset + 8U + static_cast<std::uint32_t>(bank_text.size())) + n16(16U) +
            n16(2U) + "BTAF" + n32(btaf_size) + n16(1U) + n16(0U) + n32(0U) +
            n32(static_cast<std::uint32_t>(bank_text.size())) + "GMIF" +
            n32(8U + static_cast<std::uint32_t>(bank_text.size())) + bank_text;
    const auto num = [](double value) {
        auto decoded = InputValue::number(value);
        PORTEMON_CHECK(decoded);
        return std::move(decoded).value();
    };
    const auto byte_source = [](const std::string& content) {
        return record({std::string("kind"), std::string("data")}, InputValue::string("bytes"),
                      InputValue::string(content));
    };
    const auto charmap = [&]() {
        std::vector<InputValue> glyph_values;
        glyph_values.push_back(
            record({std::string("id"), std::string("value")}, num(65), InputValue::string("A")));
        glyph_values.push_back(
            record({std::string("id"), std::string("value")}, num(66), InputValue::string("B")));
        std::vector<InputValue> control_values;
        control_values.push_back(record({std::string("id"), std::string("value")}, num(256),
                                        InputValue::string("CTRL")));
        return record({std::string("schema"), std::string("glyphs"), std::string("controlNames")},
                      num(1), table({InputKey{1}, InputKey{2}}, std::move(glyph_values)),
                      table({InputKey{1}}, std::move(control_values)));
    };
    const auto decode_entries = [&](bool bank_mode, const std::vector<std::uint32_t>& ids) {
        std::vector<std::pair<std::string, InputValue>> fields;
        fields.emplace_back("bankId", num(0));
        if (bank_mode)
            fields.emplace_back("bankMode", InputValue::boolean(true));
        if (!ids.empty()) {
            std::vector<InputValue> id_values;
            id_values.reserve(ids.size());
            for (const std::uint32_t id : ids)
                id_values.push_back(num(id));
            std::vector<InputKey> id_keys;
            id_keys.reserve(id_values.size());
            for (std::size_t index = 0; index < id_values.size(); ++index)
                id_keys.push_back(InputKey{static_cast<std::int64_t>(index + 1U)});
            fields.emplace_back("messageIds", table(std::move(id_keys), std::move(id_values)));
        }
        fields.emplace_back("charmapVersion", InputValue::string("test-v1"));
        fields.emplace_back("charmap", charmap());
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        for (auto& [key, value] : fields) {
            keys.push_back(InputKey{std::move(key)});
            values.push_back(std::move(value));
        }
        return producer::decode_operation("hgss.message_entries",
                                          field("archive", byte_source(narc)),
                                          table(std::move(keys), std::move(values)), table({}, {}));
    };
    const auto execute_op = [](const producer::Operation& operation) {
        return producer::execute_operation(operation, producer::JobRef{"fixture.bank", ""}, {},
                                           nullptr, {}, nullptr, {}, {}, "");
    };
    // Bank mode: every entry plus bank facts over the member bytes.
    {
        auto decoded = decode_entries(true, {});
        PORTEMON_CHECK(decoded &&
                       std::holds_alternative<producer::MessageEntriesOperation>(decoded.value()));
        PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
        auto artifact = execute_op(std::move(decoded).value());
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr);
            if (result != nullptr) {
                PORTEMON_CHECK(result->entries.size() == 2U && result->entries[0].text == "A" &&
                               result->entries[1].text == "B" && result->bank_size == bank.size() &&
                               result->bank_entry_count == 2U &&
                               result->bank_sha1 ==
                                   codec::sha1_hex(std::as_bytes(std::span(bank))));
            }
        }
    }
    // Bank payload publishing: the tokenized bank payload writes at
    // the keyed resources path beside the words result.
    {
        auto decoded = producer::decode_operation(
            "hgss.message_entries", field("archive", byte_source(narc)),
            record({std::string("bankId"), std::string("bankMode"), std::string("resourceKey"),
                    std::string("charmapVersion"), std::string("charmap")},
                   num(0), InputValue::boolean(true), InputValue::string("bank/test"),
                   InputValue::string("test-v1"), charmap()),
            field("resources",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"),
                         InputValue::string("data/generated/battle/resources/"),
                         InputValue::string(".lua"))));
        PORTEMON_CHECK(decoded);
        if (decoded) {
            PORTEMON_CHECK(producer::validate_profile(profile_with(decoded.value())));
            auto artifact = execute_op(std::move(decoded).value());
            PORTEMON_CHECK(artifact);
            if (artifact) {
                PORTEMON_CHECK(artifact.value().outputs.size() == 1U &&
                               artifact.value().outputs[0].path ==
                                   "data/generated/battle/resources/bank/test.lua");
                auto body = artifact.value().outputs[0].blob.materialize();
                PORTEMON_CHECK(body);
                if (body) {
                    const std::string text(static_cast<const char*>(static_cast<const void*>(
                                               body.value()->bytes().data())),
                                           body.value()->bytes().size());
                    PORTEMON_CHECK(text.find("HGSS_MSG_BANK") != std::string::npos &&
                                   text.find("glyph") != std::string::npos);
                }
            }
        }
        // Publishing without a resource key (or key without publishing)
        // rejects at decode.
        PORTEMON_CHECK(!producer::decode_operation(
            "hgss.message_entries", field("archive", byte_source(narc)),
            record({std::string("bankId"), std::string("bankMode"), std::string("charmapVersion"),
                    std::string("charmap")},
                   num(0), InputValue::boolean(true), InputValue::string("test-v1"), charmap()),
            field("resources",
                  record({std::string("kind"), std::string("directory"), std::string("suffix")},
                         InputValue::string("key"),
                         InputValue::string("data/generated/battle/resources/"),
                         InputValue::string(".lua")))));
    }
    // Selected mode: bank facts stay empty (existing consumers unchanged).
    {
        auto decoded = decode_entries(false, {1U});
        PORTEMON_CHECK(decoded);
        auto artifact = execute_op(std::move(decoded).value());
        PORTEMON_CHECK(artifact);
        if (artifact) {
            const auto* result =
                std::get_if<producer::MessageEntriesResult>(&artifact.value().result);
            PORTEMON_CHECK(result != nullptr && result->entries.size() == 1U &&
                           result->entries[0].id == 1U && result->entries[0].text == "B" &&
                           result->bank_sha1.empty() && result->bank_size == 0U &&
                           result->bank_entry_count == 0U);
        }
    }
    // Rejects: bankMode with messageIds, bankMode false.
    PORTEMON_CHECK(!decode_entries(true, {0U}));
    {
        std::vector<std::pair<std::string, InputValue>> fields;
        fields.emplace_back("bankId", num(0));
        fields.emplace_back("bankMode", InputValue::boolean(false));
        fields.emplace_back("charmapVersion", InputValue::string("test-v1"));
        fields.emplace_back("charmap", charmap());
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        for (auto& [key, value] : fields) {
            keys.push_back(InputKey{std::move(key)});
            values.push_back(std::move(value));
        }
        PORTEMON_CHECK(
            !producer::decode_operation("hgss.message_entries", field("archive", byte_source(narc)),
                                        table(std::move(keys), std::move(values)), table({}, {})));
    }
}

void selector_canonical_identity_tests() {
    const auto scene = [](std::string key) {
        std::vector<InputValue> values;
        values.push_back(InputValue::string(std::move(key)));
        return table({InputKey{std::string("sceneKey")}}, std::move(values));
    };
    // Battle-scene keys are exactly three non-empty segments in both
    // directions; the encoder must not admit two-segment keys that
    // the decoder then rejects as non-canonical.
    PORTEMON_CHECK(!producer::encode_selector("battle-scene", scene("a/b")));
    PORTEMON_CHECK(!producer::encode_selector("battle-scene", scene("a//c")));
    PORTEMON_CHECK(!producer::encode_selector("battle-scene", scene("a/b/c/d")));
    auto encoded = producer::encode_selector("battle-scene", scene("a/b/c"));
    PORTEMON_CHECK(encoded);
    if (encoded)
        PORTEMON_CHECK(encoded.value() == "battle-scene:a/b/c");
    PORTEMON_CHECK(!producer::decode_selector("battle-scene:a/b"));
    PORTEMON_CHECK(producer::decode_selector("battle-scene:a/b/c"));
    // Decoding accepts only canonical text: re-encoding must reproduce
    // the input byte for byte (no leading zeros, no unsorted or
    // duplicate generic keys).
    PORTEMON_CHECK(!producer::decode_selector("map:007"));
    PORTEMON_CHECK(producer::decode_selector("map:7"));
    PORTEMON_CHECK(!producer::decode_selector("generic:t{s1:b=i1;s1:a=i2;}"));
    PORTEMON_CHECK(producer::decode_selector("generic:t{s1:a=i2;s1:b=i1;}"));
    PORTEMON_CHECK(!producer::decode_selector("generic:t{s1:a=i1;s1:a=i2;}"));
    auto empty = producer::encode_selector("anything", table({}, {}));
    PORTEMON_CHECK(empty && empty.value().empty());
    PORTEMON_CHECK(producer::decode_selector(""));
}

void producer_operation_tests() {
    {
        std::vector<std::byte> swar(0x54U);
        const auto put_u8 = [&swar](std::size_t offset, std::uint8_t value) {
            swar[offset] = static_cast<std::byte>(value);
        };
        const auto put_u16 = [&put_u8](std::size_t offset, std::uint16_t value) {
            put_u8(offset, static_cast<std::uint8_t>(value & 0xffU));
            put_u8(offset + 1U, static_cast<std::uint8_t>(value >> 8U));
        };
        const auto put_u32 = [&put_u8](std::size_t offset, std::uint32_t value) {
            for (std::size_t index = 0; index < 4U; ++index)
                put_u8(offset + index, static_cast<std::uint8_t>(value >> (index * 8U)));
        };
        const auto put_magic = [&put_u8](std::size_t offset, std::string_view value) {
            for (std::size_t index = 0; index < value.size(); ++index)
                put_u8(offset + index, static_cast<std::uint8_t>(value[index]));
        };
        put_magic(0U, "SWAR");
        put_u16(4U, 0xfeffU);
        put_u16(6U, 0x0100U);
        put_u32(8U, static_cast<std::uint32_t>(swar.size()));
        put_u16(12U, 0x10U);
        put_u16(14U, 1U);
        put_magic(16U, "DATA");
        put_u32(20U, 0x44U);
        put_u32(0x38U, 1U);
        put_u32(0x3cU, 0x40U);
        put_u8(0x40U, 1U);
        put_u8(0x41U, 1U);
        put_u16(0x42U, 22050U);
        put_u16(0x44U, 0x1234U);
        put_u16(0x46U, 1U);
        put_u32(0x48U, 1U);
        put_u16(0x4cU, 0x1234U);
        put_u16(0x4eU, 0xfffeU);
        put_u16(0x50U, 0x0555U);
        put_u16(0x52U, 0xfaabU);

        const auto decoded = producer::audio::decode_swar_sample(swar, 0U);
        PORTEMON_CHECK(decoded);
        PORTEMON_CHECK(decoded.value().base_timer == 0x1234U);
        PORTEMON_CHECK(decoded.value().frames == 4U);
        PORTEMON_CHECK(decoded.value().loop_enabled);
        PORTEMON_CHECK(decoded.value().loop_start_frame == 2U);
        PORTEMON_CHECK(decoded.value().loop_end_frame == 4U);
        const std::array<std::byte, 8> expected_pcm{
            std::byte{0x34}, std::byte{0x12}, std::byte{0xfe}, std::byte{0xff},
            std::byte{0x55}, std::byte{0x05}, std::byte{0xab}, std::byte{0xfa},
        };
        PORTEMON_CHECK(std::equal(decoded.value().pcm16le.begin(), decoded.value().pcm16le.end(),
                                  expected_pcm.begin(), expected_pcm.end()));

        auto malformed = swar;
        malformed[0x3cU] = std::byte{0x50};
        const auto rejected = producer::audio::decode_swar_sample(malformed, 0U);
        PORTEMON_CHECK(!rejected);
    }
    profile_identity_tests();
    operation_decode_tests();
    bundle_operation_tests();
    raster_operation_tests();
    g2d_extension_operation_tests();
    battle_scene_effect_decode_and_selector_tests();
    battle_lowering_synthetic_tests();
    battle_catalog_resources_multi_tests();
    battle_spl_embed_decode_tests();
    battle_screen_renders_tests();
    battle_screen_tiles_sidecar_tests();
    battle_message_bank_mode_tests();
    battle_tiles_append_tests();
    battle_tiles_shadow_tests();
    battle_provenance_facts_decode_tests();
    s1_model_extension_operation_tests();
    s2_pattern_model_operation_tests();
    s2_building_model_operation_tests();
    picture_tracks_operation_tests();
    easy_chat_data_operation_tests();
    lz10_auto_operation_tests();
    pokedex_data_operation_tests();
    mon_indexed_portrait_operation_tests();
    footprint_atlas_operation_tests();
    audio_catalog_requires_one_source_plan_result();
    mon_catalog_operation_uses_closed_source_and_output_bindings();
    mon_layout_operation_uses_closed_source_and_output_bindings();
    audio_summary_requires_catalog_and_complete_bank_closures();
    script_member_variant_movement_and_reachability_tests();
    script_member_branch_order_restart_and_unsupported_tests();
    script_operation_schemas_are_strict_and_keep_cache_paths();
    operation_behavior_tests();
    source_inventory_validation_tests();
    dependency_artifact_contract_tests();
    field_cell_result_contract_tests();
    field_cell_matrix_and_area_source_decoders_match_rom_layouts();
    canonical_map_scene_topology_uses_source_plan_and_centroid_cell();
    mechanism_map_center_uses_matching_region_centroid();
    building_transform_places_scale_on_the_diagonal();
    texture_swap_pack_uses_base_palette_range_shifted_by_replacement();
    pattern_animation_compiles_to_runtime_clip_shape();
    srt_animation_compiles_to_runtime_clip_shape();
    joint_animation_compiles_to_runtime_clip_shape();
    material_animation_compiles_to_runtime_clip_shape();
    field_effect_pattern_decoder_matches_source_layout();
    follower_interaction_decoders_match_source_layouts();
    field_actor_decoders_match_source_layouts();
    startup_loader_decode_rejects_invalid_subjects();
    intro_resdat_screen_animation_decode_rejects();
    ending_blank_and_picture_script_decode_rejects();
    queued_source_inspection_cancellation_releases_its_source_owner();
    executor_shutdown_settles_queued_source_inspection_owners();
    running_source_inspection_cancellation_discards_its_completion();
    follower_reaction_pattern_uses_cumulative_source_durations();
    building_model_key_matches_map_identity_for_static_descriptors();
    building_animation_list_preserves_header_and_resource_order();
    shared_g2d_screen_renderer_rejects_malformed_blocks();
    shared_g2d_renderer_uses_canonical_rgb555_expansion();
    message_bank_compiles_decrypted_glyphs_to_current_g4msg();
    field_font_glyph_member_preserves_tile_and_pixel_order();
    selector_canonical_identity_tests();
}

} // namespace portemon::runtime::tests
