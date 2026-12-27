// Field operation decoding.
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

#include "runtime/tests/fixtures.hpp"
#include "runtime/tests/test_suites.hpp"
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

namespace portemon::runtime::tests {

namespace {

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

namespace actors = portemon::runtime::producer::actors;
template <typename TimelineBytes>
void field_actor_timeline_tests(const TimelineBytes& timeline_bytes) {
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
}

void field_actor_zone_events_tests() {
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
}

void field_actor_follower_param_tests() {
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
}

void field_actor_polygon_tests() {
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
}

void field_actor_alternate_bob_tests() {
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
}

void field_actor_graphics_tables_tests() {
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
        const auto build_overlay = []() {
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

void field_actor_decoders_match_source_layouts() {
    namespace actors = portemon::runtime::producer::actors;
    const auto timeline_bytes = [](std::initializer_list<std::array<std::uint32_t, 3>> entries) {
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

    field_actor_timeline_tests(timeline_bytes);

    field_actor_zone_events_tests();

    field_actor_follower_param_tests();

    field_actor_polygon_tests();

    field_actor_alternate_bob_tests();

    field_actor_graphics_tables_tests();
}

void follower_interaction_decoders_match_source_layouts() {
    const auto bytes_of = [](std::initializer_list<std::uint16_t> values) {
        std::vector<std::byte> bytes;
        bytes.reserve(values.size());
        for (const std::uint16_t value : values)
            bytes.push_back(static_cast<std::byte>(value));
        return bytes;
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
            const auto& step_sound = decoded.steps[0].sound;
            PORTEMON_CHECK(step_sound.has_value() && !step_sound->cry &&
                           step_sound->value == 0x456U);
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
        const auto& sound_step_1 = steps[1].sound;
        const auto& sound_step_2 = steps[2].sound;
        const auto& sound_step_3 = steps[3].sound;
        const auto& sound_step_4 = steps[4].sound;
        PORTEMON_CHECK(sound_step_1.has_value() && !sound_step_1->cry && sound_step_1->value == 1U);
        PORTEMON_CHECK(sound_step_2.has_value() && !sound_step_2->cry &&
                       sound_step_2->value == 2378U);
        PORTEMON_CHECK(sound_step_3.has_value() && sound_step_3->cry && sound_step_3->value == 0U);
        PORTEMON_CHECK(sound_step_4.has_value() && sound_step_4->cry && sound_step_4->value == 11U);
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

void field_land_data_decoder_tests() {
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
}

void field_bdhc_decoder_tests() {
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

    field_land_data_decoder_tests();

    field_bdhc_decoder_tests();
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

void headerless_matrix_neighbors_carry_the_selected_map_header() {
    producer::MapOperation operation{};
    for (const std::uint32_t id : {61U, 62U}) {
        producer::MapCatalogRecord record{};
        record.id = id;
        record.matrix_member_id = 100;
        operation.map_catalog.push_back(record);
    }
    // The source plan decoded the shared matrix under the first map's id.
    const producer::SourceCellSelector first{100, 0};
    const producer::SourceCellSelector second{100, 1};
    const producer::SourceCellDescriptor north{first, 0, 0, 61, 0, 7, 3, true, std::nullopt};
    const producer::SourceCellDescriptor south{second, 0, 1, 61, 0, 8, 3, true, std::nullopt};
    producer::SourceInventory inventory{};
    inventory.map_ids = {61, 62};
    inventory.cells = {first, second};
    inventory.cell_index.push_back(producer::SourceCellMatrix{100, 1, 2, {north, south}, {}});
    inventory.map_cells.push_back(producer::SourceMapCells{61, {first}});
    inventory.map_cells.push_back(producer::SourceMapCells{62, {first}});

    auto topology = producer::map::select_scene_topology(inventory, operation, 62);
    PORTEMON_CHECK(topology);
    if (topology && topology.value().cells.size() == 2U) {
        PORTEMON_CHECK(topology.value().cells[1].descriptor.land_data_member_id == 8U);
        PORTEMON_CHECK(topology.value().cells[1].descriptor.map_header_id == 62U);
    }
    PORTEMON_CHECK(topology && topology.value().cells.size() == 2U);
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

void field_font_glyph_compile_tests(const std::vector<std::byte>& bytes,
                                    const std::vector<std::byte>& focus_member,
                                    const std::vector<std::byte>& palette) {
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
        const std::size_t background_pixel = std::size_t{3U} * 4U;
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

    field_font_glyph_compile_tests(bytes, focus_member, palette);
}

} // namespace

void producer_operation_field_tests() {
    field_effect_pattern_decoder_matches_source_layout();
    field_actor_decoders_match_source_layouts();
    follower_interaction_decoders_match_source_layouts();
    follower_reaction_pattern_uses_cumulative_source_durations();
    field_cell_result_contract_tests();
    field_cell_matrix_and_area_source_decoders_match_rom_layouts();
    canonical_map_scene_topology_uses_source_plan_and_centroid_cell();
    headerless_matrix_neighbors_carry_the_selected_map_header();
    mechanism_map_center_uses_matching_region_centroid();
    message_bank_compiles_decrypted_glyphs_to_current_g4msg();
    field_font_glyph_member_preserves_tile_and_pixel_order();
}

} // namespace portemon::runtime::tests
