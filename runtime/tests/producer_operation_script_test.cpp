// Script operation decoding.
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
        return record(
            {std::string("graphicsAddress"),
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
             std::string("subjects")},
            num(0x02200000), num(901), num(3608), num(0x02201000), num(24), num(0x02202000),
            num(0x02203000), num(0x02204000), num(10), num(63), num(0x02208E30), num(12), num(35),
            arr(std::move(directions)), arr(std::move(legend_keys)), num(0.5), num(1), num(0),
            num(0), num(6), num(-0.125), InputValue::string("cameraFacingFull"),
            InputValue::boolean(false), num(16), num(0), arr(std::move(idle_modes)),
            arr(std::move(gesture_groups)), shift_rows(), shift_rows(), arr(std::move(subjects)));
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

template <typename ListBytes, typename ResdatOutputs, typename ResdatParameters,
          typename ResdatSources>
void intro_resdat_decode_tests(const ListBytes& list_bytes, const ResdatOutputs& resdat_outputs,
                               const ResdatParameters& resdat_parameters,
                               const ResdatSources& resdat_sources) {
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
}

template <typename ListBytes, typename ResdatOutputs, typename ResdatParameters,
          typename ResdatSources>
void intro_resdat_exec_rejects_tests(const ListBytes& list_bytes,
                                     const ResdatOutputs& resdat_outputs,
                                     const ResdatParameters& resdat_parameters,
                                     const ResdatSources& resdat_sources) {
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
}

template <typename Arr, typename MemberRef, typename Num>
void intro_screen_decode_tests(const Arr& arr, const MemberRef& member_ref, const Num& num) {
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
}

template <typename MemberRef, typename Num>
void intro_animation_decode_tests(const MemberRef& member_ref, const Num& num) {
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
    intro_resdat_decode_tests(list_bytes, resdat_outputs, resdat_parameters, resdat_sources);

    intro_resdat_exec_rejects_tests(list_bytes, resdat_outputs, resdat_parameters, resdat_sources);

    intro_screen_decode_tests(arr, member_ref, num);

    intro_animation_decode_tests(member_ref, num);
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

std::vector<std::byte> script_member_variant_member() {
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
    return member;
}

std::optional<Result<rom::VerifiedCartridge>>
script_member_variant_verified(const std::vector<std::byte>& member) {
    const auto make_narc = [&](const std::vector<std::byte>& body) {
        const std::size_t btaf_size = 12U + 8U;
        const std::size_t gmif_offset = 16U + btaf_size;
        std::vector<std::byte> narc(gmif_offset + 8U + body.size());
        const auto put_magic = [&](std::size_t offset, std::string_view value) {
            for (std::size_t index = 0; index < value.size(); ++index)
                narc[offset + index] = static_cast<std::byte>(value[index]);
        };
        put_magic(0, "NARC");
        put_u16(narc, 4, 0xfffeU);
        put_u16(narc, 6, 0x0100U);
        put_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
        put_u16(narc, 12, 16);
        put_u16(narc, 14, 2);
        put_magic(16, "BTAF");
        put_u32(narc, 20, static_cast<std::uint32_t>(btaf_size));
        put_u16(narc, 24, 1);
        put_u32(narc, 28, 0);
        put_u32(narc, 32, static_cast<std::uint32_t>(body.size()));
        put_magic(gmif_offset, "GMIF");
        put_u32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + body.size()));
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
    put_u32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
    put_u32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
    put_u32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
    put_u32(rom, 0x4c, 8U);
    put_u32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
    put_u32(rom, fnt_offset, 8U);
    put_u16(rom, fnt_offset + 4U, 0U);
    put_u16(rom, fnt_offset + 6U, 1U);
    std::size_t cursor = fnt_offset + 8U;
    rom[cursor++] = static_cast<std::byte>(file_name.size());
    for (const char character : file_name)
        rom[cursor++] = static_cast<std::byte>(character);
    rom[cursor] = std::byte{0};
    put_u32(rom, fat_offset, static_cast<std::uint32_t>(data_offset));
    put_u32(rom, fat_offset + 4U, static_cast<std::uint32_t>(data_offset + narc.size()));
    std::copy(narc.begin(), narc.end(), rom.begin() + static_cast<std::ptrdiff_t>(data_offset));
    auto source_buffer = storage::BufferBuilder::create(rom.size());
    PORTEMON_CHECK(source_buffer);
    if (!source_buffer)
        return std::nullopt;
    PORTEMON_CHECK(source_buffer.value().append(std::as_bytes(std::span(rom))));
    auto sealed_source = std::move(source_buffer).value().seal();
    PORTEMON_CHECK(sealed_source);
    if (!sealed_source)
        return std::nullopt;
    const std::string rom_sha1 = codec::sha1_hex(sealed_source.value()->bytes());
    const rom::CartridgeVersion version{"script-fixture", rom_sha1,  "HNIJ",
                                        rom.size(),       "Fixture", "Script fixture"};
    auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version}, version.id,
                                          "script-fixture.nds");
    PORTEMON_CHECK(verified);
    if (!verified)
        return std::nullopt;
    return verified;
}

std::string bytes_as_text(std::span<const std::byte> bytes) {
    std::string text;
    text.resize(bytes.size());
    for (std::size_t index = 0; index < bytes.size(); ++index)
        text[index] = static_cast<char>(bytes[index]);
    return text;
}

template <typename Verified>
void script_member_variant_checks_tests(
    const producer::ScriptMemberOperation& operation,
    const std::vector<producer::DependencyArtifact>& dependencies, const Verified& verified) {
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
    const auto coverage_400 = coverage_of(400U);
    const auto coverage_4 = coverage_of(4U);
    const auto coverage_582 = coverage_of(582U);
    PORTEMON_CHECK(coverage_400 && coverage_400->occurrences == 3U &&
                   coverage_400->unsupported_occurrences == 3U);
    PORTEMON_CHECK(coverage_4 && coverage_4->occurrences == 1U &&
                   coverage_4->unsupported_occurrences == 1U);
    PORTEMON_CHECK(coverage_582 && coverage_582->occurrences == 1U &&
                   coverage_582->unsupported_occurrences == 0U);

    auto materialized = artifact.value().outputs.front().blob.materialize();
    PORTEMON_CHECK(materialized);
    if (!materialized)
        return;
    const auto bundle_bytes = materialized.value()->bytes();
    const std::string bundle = bytes_as_text(bundle_bytes);
    const auto contains = [&](std::string_view needle) {
        return bundle.find(needle) != std::string::npos;
    };
    PORTEMON_CHECK(contains("reason = \"deferred (test_deferred_reason): test deferred note\""));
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

void script_member_variant_movement_and_reachability_tests() {
    const auto member = script_member_variant_member();

    auto verified_fixture = script_member_variant_verified(member);
    if (!verified_fixture)
        return;
    auto& verified = *verified_fixture;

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
    script_member_variant_checks_tests(operation, dependencies, verified);
}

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

struct RunResult final {
    bool ok = false;
    std::string bundle;
    producer::ScriptMemberResult result{};
    bool has_result = false;
};

producer::ScriptCommandRecord script_command_record(std::uint32_t opcode, std::string name,
                                                    std::vector<std::uint8_t> widths) {
    return producer::ScriptCommandRecord{
        opcode,      std::move(name), std::move(widths), std::string("continue_same_tick"),
        {},          std::nullopt,    std::nullopt,      std::nullopt,
        std::nullopt};
}

RunResult script_member_run(const std::vector<std::byte>& body,
                            std::vector<producer::ScriptCommandRecord> catalog,
                            std::vector<producer::ScriptMovementRecord> movement_catalog) {
    RunResult run;
    std::vector<std::byte> member(8U);
    put_u32(member, 0, 4U);
    put_u16(member, 4, 0xfd13U);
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
        put_u16(narc, 4, 0xfffeU);
        put_u16(narc, 6, 0x0100U);
        put_u32(narc, 8, static_cast<std::uint32_t>(narc.size()));
        put_u16(narc, 12, 16);
        put_u16(narc, 14, 2);
        put_magic(16, "BTAF");
        put_u32(narc, 20, static_cast<std::uint32_t>(btaf_size));
        put_u16(narc, 24, 1);
        put_u32(narc, 28, 0);
        put_u32(narc, 32, static_cast<std::uint32_t>(member_bytes.size()));
        put_magic(gmif_offset, "GMIF");
        put_u32(narc, gmif_offset + 4U, static_cast<std::uint32_t>(8U + member_bytes.size()));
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
    put_u32(rom, 0x40, static_cast<std::uint32_t>(fnt_offset));
    put_u32(rom, 0x44, static_cast<std::uint32_t>(fnt_size));
    put_u32(rom, 0x48, static_cast<std::uint32_t>(fat_offset));
    put_u32(rom, 0x4c, 8U);
    put_u32(rom, 0x80, static_cast<std::uint32_t>(rom.size()));
    put_u32(rom, fnt_offset, 8U);
    put_u16(rom, fnt_offset + 4U, 0U);
    put_u16(rom, fnt_offset + 6U, 1U);
    std::size_t cursor = fnt_offset + 8U;
    rom[cursor++] = static_cast<std::byte>(file_name.size());
    for (const char character : file_name)
        rom[cursor++] = static_cast<std::byte>(character);
    rom[cursor] = std::byte{0};
    put_u32(rom, fat_offset, static_cast<std::uint32_t>(data_offset));
    put_u32(rom, fat_offset + 4U, static_cast<std::uint32_t>(data_offset + narc.size()));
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
    auto verified = rom::verify_cartridge(std::move(sealed_source).value(), {version}, version.id,
                                          "script-fixture.nds");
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
    run.bundle = bytes_as_text(bundle_bytes);
    run.ok = true;
    return run;
}

std::string script_hex_label(std::size_t offset) {
    char buffer[16];
    std::snprintf(buffer, sizeof(buffer), "_%04zX", offset);
    return std::string(buffer);
}

producer::ScriptCommandRecord script_deferred_record(std::uint32_t opcode, std::string name,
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
}

void script_branch_order_tests() {
    // Branch into an already-decoded block: S3 is discovered after
    // S2 but falls through into it, so emission must follow source
    // order.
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
        // Recompute relative operands against absolute member
        // offsets.
        const auto write_rel = [&](std::size_t body_at, std::size_t target_member_offset) {
            const std::int64_t from = static_cast<std::int64_t>(8U + body_at + 4U);
            const std::int64_t rel = static_cast<std::int64_t>(target_member_offset) - from;
            put_u32(patch.bytes, body_at, static_cast<std::uint32_t>(rel));
        };
        write_rel(goto_s2_at, s2_offset);
        write_rel(goto_s3_at, s3_offset);
        auto run = script_member_run(patch.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_deferred_record(4, "ScrCmd_DeferredThing", {1, 2}),
                                      script_command_record(28, "ScrCmd_GoToIf", {2, 4})},
                                     {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.result.instruction_count == 7U);
            const std::size_t s3_step = run.bundle.find("[1] = 66");
            const std::size_t s2_step = run.bundle.find("[1] = 67");
            PORTEMON_CHECK(s3_step != std::string::npos && s2_step != std::string::npos &&
                           s3_step < s2_step);
            PORTEMON_CHECK(run.bundle.find("deferred (test_deferred_reason): test deferred note") !=
                           std::string::npos);
        }
    }
}

void script_restart_fallthrough_tests() {
    // RestartCurrentScript falls through to the End that follows
    // it.
    {
        BodyBuilder body;
        body.u16(21);
        body.u16(2);
        body.u16(4);
        body.u8(0x7e);
        body.u16(0x7777);
        auto run = script_member_run(body.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_deferred_record(4, "ScrCmd_DeferredThing", {1, 2}),
                                      script_command_record(21, "ScrCmd_RestartCurrentScript", {})},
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
}

void script_unsupported_opcode_tests() {
    // An opcode with no lowering emits an unsupported step, not a
    // failure.
    {
        BodyBuilder body;
        body.u16(4);
        body.u8(9);
        body.u8(8);
        body.u16(2);
        auto run = script_member_run(body.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(4, "ScrCmd_LoadByte", {1, 1})},
                                     {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            PORTEMON_CHECK(run.result.unsupported.size() == 1U &&
                           run.result.unsupported.front().opcode == 4U);
            PORTEMON_CHECK(run.bundle.find("originalName = \"ScrCmd_LoadByte\"") !=
                           std::string::npos);
        }
    }
}

void script_menu_cancel_value_belongs_to_multichoice() {
    // Only the multichoice family has a B-cancel result; in the list family
    // B picks the last row, which the menu host resolves at runtime.
    const auto bundle_for = [](std::string name) {
        BodyBuilder body;
        body.u16(66);
        body.u8(1);
        body.u8(1);
        body.u8(0);
        body.u8(1);
        body.u16(0x800cU);
        body.u16(2);
        auto run = script_member_run(body.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(66, std::move(name), {1, 1, 1, 1, 2})},
                                     {});
        PORTEMON_CHECK(run.ok);
        return run.bundle;
    };
    const std::string multichoice = bundle_for("ScrCmd_MultichoiceInitStdGmm");
    PORTEMON_CHECK(multichoice.find("op = \"menu_begin\"") != std::string::npos);
    PORTEMON_CHECK(multichoice.find("cancelValue = 65534") != std::string::npos);
    const std::string list = bundle_for("ScrCmd_MenuInitStdGmm");
    PORTEMON_CHECK(list.find("op = \"menu_begin\"") != std::string::npos);
    PORTEMON_CHECK(list.find("cancelValue") == std::string::npos);
}

void script_object_facing_and_map_unlock_lower_to_their_operations() {
    BodyBuilder body;
    body.u16(622);
    body.u16(255);
    body.u16(0x800cU);
    body.u16(804);
    body.u8(2);
    body.u16(2);
    auto run =
        script_member_run(body.bytes,
                          {script_command_record(2, "ScrCmd_End", {}),
                           script_command_record(622, "ScrCmd_GetObjectFacing", {2, 2}),
                           script_command_record(804, "ScrCmd_SetPokegearMapUnlockLevel", {1})},
                          {});
    PORTEMON_CHECK(run.ok);
    PORTEMON_CHECK(run.has_result && run.result.unsupported.empty());
    PORTEMON_CHECK(run.bundle.find("{ op = \"get_object_facing\", actor = { ref = \"actor\", "
                                   "special = \"player\" }, result = ") != std::string::npos);
    PORTEMON_CHECK(run.bundle.find("{ op = \"pokegear_set_map_unlock_level\", level = 2") !=
                   std::string::npos);
}

void script_cinematic_asset_need_tests() {
    // The legend cinematic needs the appearance scene of its destination:
    // destination 1 is the Whirl Islands scene, anything else the Bell Tower.
    const auto need_for = [](std::uint16_t destination) {
        BodyBuilder body;
        body.u16(773);
        body.u16(destination);
        body.u16(2);
        auto run = script_member_run(body.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(773, "ScrCmd_Cinematic", {2})},
                                     {});
        PORTEMON_CHECK(run.ok);
        return run.result.asset_needs;
    };
    PORTEMON_CHECK((need_for(0) == std::vector<std::string>{"field-effect:ho_oh_appearance"}));
    PORTEMON_CHECK((need_for(1) == std::vector<std::string>{"field-effect:lugia_appearance"}));
}

void script_jump_compare_branch_tests() {
    // A jump to the branch half of a compare+branch pair keeps its
    // label.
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
            put_u32(patch.bytes, body_at,
                    static_cast<std::uint32_t>(static_cast<std::int64_t>(target) - from));
        };
        write_rel(goto_at, branch_offset);
        write_rel(gotoif_rel_at, end_offset);
        auto run = script_member_run(patch.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(10, "ScrCmd_CheckFlag", {2}),
                                      script_command_record(22, "ScrCmd_GoTo", {4}),
                                      script_command_record(28, "ScrCmd_GoToIf", {2, 4})},
                                     {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            const std::string label = script_hex_label(branch_offset);
            PORTEMON_CHECK(run.bundle.find("{ op = \"label\", name = \"" + label + "\"") !=
                           std::string::npos);
            PORTEMON_CHECK(run.bundle.find("target = \"" + label + "\"") != std::string::npos);
        }
    }
}

void script_variable_operand_tests() {
    // Variable-valued operands of 210/348/452 render as variable
    // references.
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
            script_member_run(body.bytes,
                              {script_command_record(2, "ScrCmd_End", {}),
                               script_command_record(210, "ScrCmd_BufferMapSecName", {2, 2}),
                               script_command_record(348, "ScrCmd_WaitButtonOrDelay", {2}),
                               script_command_record(452, "ScrCmd_ShowPokemonPicWindow", {2, 1})},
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
}

void script_far_label_tests() {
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
        put_u32(patch.bytes, goto_at,
                static_cast<std::uint32_t>(static_cast<std::int64_t>(far_offset) - from));
        auto run = script_member_run(patch.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(22, "ScrCmd_GoTo", {4})},
                                     {});
        PORTEMON_CHECK(run.ok);
        if (run.ok) {
            const std::string label = script_hex_label(far_offset);
            PORTEMON_CHECK(run.bundle.find("{ op = \"label\", name = \"" + label + "\"") !=
                           std::string::npos);
        }
    }
}

void script_movement_cap_tests() {
    // A movement block whose expansions pass the fragment cap fails
    // cleanly.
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
        put_u32(patch.bytes, apply_rel_at,
                static_cast<std::uint32_t>(static_cast<std::int64_t>(block_offset) - from));
        auto run = script_member_run(patch.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(94, "ScrCmd_ApplyMovement", {2, 4}),
                                      script_command_record(95, "ScrCmd_WaitMovement", {})},
                                     {{105U, "MoveAction_105", 1U}, {254U, "EndMovement", 1U}});
        PORTEMON_CHECK(!run.ok);
    }
}

void script_goto_width_reject_tests() {
    // GoTo with a 2-byte operand width is rejected, never
    // dereferenced.
    {
        BodyBuilder body;
        body.u16(22);
        body.u16(0);
        body.u16(2);
        auto run = script_member_run(body.bytes,
                                     {script_command_record(2, "ScrCmd_End", {}),
                                      script_command_record(22, "ScrCmd_GoTo", {2})},
                                     {});
        PORTEMON_CHECK(!run.ok);
    }
}

void script_member_branch_order_restart_and_unsupported_tests() {
    script_branch_order_tests();
    script_restart_fallthrough_tests();
    script_unsupported_opcode_tests();
    script_menu_cancel_value_belongs_to_multichoice();
    script_object_facing_and_map_unlock_lower_to_their_operations();
    script_cinematic_asset_need_tests();
    script_jump_compare_branch_tests();
    script_variable_operand_tests();
    script_far_label_tests();
    script_movement_cap_tests();
    script_goto_width_reject_tests();
}

template <typename Number>
InputValue script_schema_command_record(const Number& number, std::uint32_t opcode,
                                        std::string name, std::vector<std::uint32_t> command_widths,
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
}

template <typename Number>
InputValue script_schema_movement_record(const Number& number, std::uint32_t code, std::string name,
                                         std::uint32_t args) {
    return record({std::string("id"), std::string("value")}, number(code),
                  record({std::string("name"), std::string("args")},
                         InputValue::string(std::move(name)), number(args)));
}

template <typename Number, typename Source>
void script_schema_member_tests(const InputValue& member_outputs, const Number& number,
                                const Source& source) {
    std::vector<InputValue> command_records;
    command_records.push_back(script_schema_command_record(number, 2, "ScrCmd_End", {}));
    command_records.push_back(script_schema_command_record(number, 4, "ScrCmd_LoadByte", {1, 1},
                                                           "continue_same_tick", "deferred",
                                                           "load_byte_reason"));
    command_records.push_back(script_schema_command_record(number, 20, "ScrCmd_CallStd", {2}));
    command_records.push_back(script_schema_command_record(number, 22, "ScrCmd_GoTo", {4}));
    auto command_catalog =
        table({std::int64_t{1}, std::int64_t{2}, std::int64_t{3}, std::int64_t{4}},
              std::move(command_records));
    std::vector<InputValue> movement_records;
    movement_records.push_back(script_schema_movement_record(number, 0, "FaceNorth", 1));
    movement_records.push_back(script_schema_movement_record(number, 254, "EndMovement", 1));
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
            const auto& command_entry = operation->command_catalog[1];
            PORTEMON_CHECK(command_entry.classification &&
                           *command_entry.classification == "continue_same_tick");
            PORTEMON_CHECK(command_entry.disposition && *command_entry.disposition == "deferred");
            PORTEMON_CHECK(command_entry.deferred_reason &&
                           *command_entry.deferred_reason == "load_byte_reason");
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
}

template <typename EmptyArray, typename Number, typename Source>
void script_schema_malformed_tests(const InputValue& member_outputs, const Number& number,
                                   const Source& source, const EmptyArray& empty_array) {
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
    auto end_command = script_schema_command_record(number, 2, "ScrCmd_End", {});
    std::vector<InputValue> end_commands;
    end_commands.push_back(std::move(end_command));
    auto end_catalog = table({std::int64_t{1}}, std::move(end_commands));
    std::vector<InputValue> malformed_movement_records;
    malformed_movement_records.push_back(
        script_schema_movement_record(number, 254, "EndMovement", 1));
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
}

// The summary closes each script's audio and asset needs over the scripts it
// jumps to; a member publishes the union of its own scripts' closures, never
// the closure of every script of a member it merely shares with a target.
void script_summary_closes_targets_per_script() {
    constexpr std::string_view key = "0123456789abcdef0123456789abcdef01234567";
    const std::string marker = "script-cache-v8:" + std::string(40, 'a') + ":" + std::string(key);
    producer::SourceInventory inventory;
    inventory.script_member_ids = {0U, 1U};
    inventory.script_members = {
        {0U, {{0U, "script.a"}, {1U, "script.b"}}},
        {1U, {{0U, "script.0c"}}},
    };
    inventory.script_generation_key = std::string(key);
    inventory.script_marker = marker;
    const auto member_artifact = [&](std::uint32_t member_id,
                                     std::vector<producer::ScriptMemberResourceFacts> facts) {
        producer::ScriptMemberResult member{member_id,
                                            std::string(key),
                                            std::string(key) +
                                                ":member:" + std::to_string(member_id),
                                            inventory.script_members[member_id].resources,
                                            {},
                                            std::move(facts),
                                            {},
                                            {},
                                            {},
                                            2U,
                                            2U,
                                            {}};
        for (const auto& fact : member.resource_facts)
            member.source_offsets.push_back(fact.source_offset);
        const std::string path = "data/generated/script/generations/" + std::string(key) + "/" +
                                 (member_id == 0U ? "0000" : "0001") + ".lua";
        auto blob = storage::StoredBlob::pack(bytes("return {}\n"));
        PORTEMON_CHECK(blob);
        return producer::DependencyArtifact{
            producer::JobRef{"script-member", "script-member:" + std::to_string(member_id)},
            std::make_shared<const producer::OperationResult>(std::move(member)),
            {{path, std::move(blob).value()}}};
    };
    const auto facts = [](std::uint32_t index, std::string id, std::vector<std::string> audio,
                          std::vector<std::string> targets, std::vector<std::string> assets) {
        return producer::ScriptMemberResourceFacts{index,
                                                   std::move(id),
                                                   index,
                                                   1U,
                                                   1U,
                                                   std::move(audio),
                                                   std::move(targets),
                                                   std::move(assets),
                                                   {},
                                                   {}};
    };
    std::vector<producer::DependencyArtifact> dependencies;
    dependencies.push_back({producer::JobRef{"source-plan", ""},
                            std::make_shared<const producer::OperationResult>(inventory),
                            {}});
    dependencies.push_back(
        member_artifact(0U, {facts(0U, "script.a", {"SEQ_A"}, {}, {"field-effect:a"}),
                             facts(1U, "script.b", {"SEQ_B"}, {}, {})}));
    dependencies.push_back(member_artifact(1U, {facts(0U, "script.0c", {}, {"script.a"}, {})}));
    producer::ScriptSummaryOperation operation{{"data/generated/script/active/index.lua"},
                                               {"data/generated/script/active/coverage.md"}};
    auto artifact = producer::execute_operation(
        producer::Operation{operation}, producer::JobRef{"script-summary", ""},
        {producer::JobRef{"source-plan", ""}, producer::JobRef{"script-member", "script-member:0"},
         producer::JobRef{"script-member", "script-member:1"}},
        {}, dependencies, nullptr, producer::OperationSelector{});
    PORTEMON_CHECK(artifact);
    if (!artifact)
        return;
    const auto* summary = std::get_if<producer::ScriptSummaryResult>(&artifact.value().result);
    PORTEMON_CHECK(summary != nullptr && summary->member_audio.size() == 2U);
    if (summary == nullptr || summary->member_audio.size() != 2U)
        return;
    PORTEMON_CHECK(
        (summary->member_audio[0].sequences == std::vector<std::string>{"SEQ_A", "SEQ_B"}));
    PORTEMON_CHECK((summary->member_audio[1].sequences == std::vector<std::string>{"SEQ_A"}));

    // The index lists its resources in sorted id order, not member order.
    auto index = artifact.value().outputs.front().blob.materialize();
    PORTEMON_CHECK(index);
    if (!index)
        return;
    const auto index_bytes = index.value()->bytes();
    const std::string index_text = bytes_as_text(index_bytes);
    const auto first = index_text.find("id = \"script.0c\"");
    const auto second = index_text.find("id = \"script.a\"");
    PORTEMON_CHECK(first != std::string::npos && second != std::string::npos && first < second);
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
    script_schema_member_tests(member_outputs, number, source);

    script_schema_malformed_tests(member_outputs, number, source, empty_array);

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

} // namespace

void producer_operation_script_tests() {
    startup_loader_decode_rejects_invalid_subjects();
    intro_resdat_screen_animation_decode_rejects();
    ending_blank_and_picture_script_decode_rejects();
    script_member_variant_movement_and_reachability_tests();
    script_member_branch_order_restart_and_unsupported_tests();
    script_summary_closes_targets_per_script();
    script_operation_schemas_are_strict_and_keep_cache_paths();
}

} // namespace portemon::runtime::tests
