// Mon and Pokedex operation decoding.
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

std::vector<std::byte> pokedex_member_bytes(std::string_view text) {
    std::vector<std::byte> bytes(text.size());
    for (std::size_t index = 0; index < text.size(); ++index)
        bytes[index] = static_cast<std::byte>(text[index]);
    return bytes;
}

std::string pokedex_u16le(std::uint16_t value) {
    return std::string{static_cast<char>(value & 0xffU), static_cast<char>((value >> 8U) & 0xffU)};
}

std::string pokedex_u32le(std::uint32_t value) {
    return std::string{static_cast<char>(value & 0xffU), static_cast<char>((value >> 8U) & 0xffU),
                       static_cast<char>((value >> 16U) & 0xffU),
                       static_cast<char>((value >> 24U) & 0xffU)};
}

std::vector<std::byte> pokedex_u16_list(const std::vector<std::uint16_t>& values) {
    std::string bytes;
    for (const std::uint16_t value : values)
        bytes += pokedex_u16le(value);
    return pokedex_member_bytes(bytes);
}

std::vector<std::byte> pokedex_u32_list(const std::vector<std::uint32_t>& values) {
    std::string bytes;
    for (const std::uint32_t value : values)
        bytes += pokedex_u32le(value);
    return pokedex_member_bytes(bytes);
}

std::vector<std::vector<std::byte>> pokedex_measures() {
    std::vector<std::vector<std::byte>> members(96);
    members[0] = pokedex_u32_list({0, 10, 20, 30});
    members[1] = pokedex_u32_list({0, 100, 200, 300});
    members[2] = pokedex_member_bytes(std::string(4, '\0'));
    for (std::uint32_t member_id = 3; member_id <= 10U; ++member_id) {
        std::string scales;
        for (std::uint32_t index = 0; index < 4U; ++index)
            scales += pokedex_u16le(static_cast<std::uint16_t>(member_id * 10U + index));
        members[member_id] = pokedex_member_bytes(scales);
    }
    members[11] = pokedex_u16_list({2, 1, 3});
    members[12] = pokedex_u16_list({1, 2});
    members[13] = pokedex_u16_list({1, 2, 3});
    for (std::uint32_t member_id = 14; member_id <= 17U; ++member_id)
        members[member_id] = pokedex_u16_list({1, 2, 3});
    members[18] = pokedex_u16_list({1});
    members[62] = pokedex_u16_list({1});
    members[79] = pokedex_u16_list({2});
    return members;
}

std::vector<std::vector<std::byte>> pokedex_slider() {
    std::vector<std::vector<std::byte>> members(2);
    members[0] = pokedex_member_bytes(pokedex_u16le(1) + pokedex_u16le(10) + pokedex_u16le(2) +
                                      pokedex_u16le(20));
    members[1] = pokedex_member_bytes(std::string{'\0', '\x02', '\x04', '\x03'});
    return members;
}

std::vector<std::vector<std::byte>>
pokedex_habitat(const producer::PokedexDataOperation& operation) {
    std::vector<std::vector<std::byte>> members(64);
    std::string dungeon;
    for (std::uint32_t index = 0; index < 26U; ++index)
        dungeon += std::string{static_cast<char>(index), static_cast<char>(index + 1U), '\0', '\0'};
    members[0] = pokedex_member_bytes(dungeon);
    std::string outdoor;
    for (std::uint32_t index = 0; index < 70U; ++index) {
        outdoor += std::string{static_cast<char>(index % 40U), '\x01', '\x03', '\x04'};
        outdoor += std::string(32, static_cast<char>(index % 250U));
    }
    members[1] = pokedex_member_bytes(outdoor);
    for (const std::uint32_t base : operation.habitat_bases) {
        for (std::uint32_t slot = 0; slot <= 4U; ++slot) {
            members[base + slot] = slot == 4U ? pokedex_u32_list({0}) : pokedex_u32_list({1, 0});
        }
    }
    return members;
}

std::vector<std::vector<std::byte>> pokedex_inverse() {
    return std::vector<std::vector<std::byte>>{pokedex_u16_list({0, 1, 2, 0})};
}

std::vector<std::vector<std::byte>> pokedex_portrait_y() {
    std::vector<std::vector<std::byte>> members(16);
    members[5] = pokedex_member_bytes(std::string("\x0b", 1));
    members[8] = pokedex_member_bytes(std::string("\x0c", 1));
    members[12] = pokedex_member_bytes(std::string("\x15", 1));
    members[13] = pokedex_member_bytes(std::string("\x14", 1));
    return members;
}

std::vector<std::vector<std::byte>> pokedex_portrait_y_alt() {
    std::vector<std::vector<std::byte>> members(4);
    members[0] = pokedex_member_bytes(std::string("\x07", 1));
    members[1] = pokedex_member_bytes(std::string("\x09", 1));
    return members;
}

auto pokedex_assemble(const producer::PokedexDataOperation& operation,
                      const std::vector<std::vector<std::byte>>& base_members,
                      const std::map<std::string, producer::pokedex_data::SpeciesFacts>& species,
                      const std::string& rom_sha1) {
    const auto origin_members = pokedex_measures();
    const auto slider_members = pokedex_slider();
    const auto habitat_members = pokedex_habitat(operation);
    const auto inverse_members = pokedex_inverse();
    const auto portrait_members = pokedex_portrait_y();
    const auto portrait_alt_members = pokedex_portrait_y_alt();
    producer::pokedex_data::Archives archives{
        base_members,    origin_members,   slider_members,      habitat_members,
        inverse_members, portrait_members, portrait_alt_members};
    const std::vector<producer::pokedex_data::ArchiveInput> inputs{
        {operation.measures_base_path, std::string(40U, 'a'), operation.measures_member_count},
        {operation.measures_origin_path, std::string(40U, 'b'), operation.measures_member_count},
        {operation.slider_path, std::string(40U, 'c'), operation.slider_member_count},
        {operation.habitat_path, std::string(40U, 'e'), operation.habitat_member_count},
        {operation.johto_inverse_path, std::string(40U, 'f'), operation.inverse_member_count},
        {operation.portrait_y_path, std::string(40U, '1'), operation.portrait_y_member_count},
        {operation.portrait_y_alt_path, std::string(40U, '2'),
         operation.portrait_y_alt_member_count},
    };
    return producer::pokedex_data::assemble_catalog(operation, archives, inputs, species, rom_sha1);
}

void pokedex_catalog_checks(
    const producer::PokedexDataOperation& operation,
    const std::map<std::string, producer::pokedex_data::SpeciesFacts>& species,
    const std::string& rom_sha1) {
    const auto artifacts = pokedex_assemble(operation, pokedex_measures(), species, rom_sha1);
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
        auto broken = pokedex_measures();
        broken[0] = pokedex_u32_list({0, 10});
        PORTEMON_CHECK(!pokedex_assemble(operation, broken, species, rom_sha1));
    }
    {
        auto broken = pokedex_measures();
        broken[12] = pokedex_u16_list({2, 1});
        PORTEMON_CHECK(!pokedex_assemble(operation, broken, species, rom_sha1));
    }
}

void pokedex_data_operation_tests() {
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

    const std::map<std::string, producer::pokedex_data::SpeciesFacts> species{
        {"AA", {1, 0, {0}}},
        {"BB", {2, 254, {0, 1}}},
        {"CC", {3, 127, {0}}},
    };
    const std::string rom_sha1(40U, 'd');
    pokedex_catalog_checks(operation, species, rom_sha1);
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

} // namespace

void producer_operation_mon_tests() {
    mon_catalog_operation_uses_closed_source_and_output_bindings();
    mon_layout_operation_uses_closed_source_and_output_bindings();
    pokedex_data_operation_tests();
    mon_indexed_portrait_operation_tests();
}

} // namespace portemon::runtime::tests
