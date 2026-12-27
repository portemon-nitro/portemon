// Miscellaneous producer operation identities and contracts.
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

template <typename Number> auto operation_decode_map_catalog(const Number& number) {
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
}

void operation_decode_emit_tests() {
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
}

void operation_decode_g2d_screen_tests() {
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
}

template <typename Number, typename OutputId, typename OutputKey, typename RomSource>
void operation_decode_field_cell_tests(const InputValue& cell_outputs,
                                       const InputValue& cell_parameters,
                                       const InputValue& cell_sources, const Number& number,
                                       const OutputId& output_id, const OutputKey& output_key,
                                       const RomSource& rom_source) {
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
}

template <typename Number>
void operation_decode_map_tests(const InputValue& map_outputs, const InputValue& map_parameters,
                                const InputValue& map_sources, const Number& number) {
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
}

template <typename Number>
void operation_decode_starter_lab_tests(const InputValue& cell_outputs, InputValue& cell_parameters,
                                        const InputValue& cell_sources,
                                        const InputValue& map_outputs, InputValue& map_parameters,
                                        const InputValue& map_sources, const Number& number) {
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
                values.push_back(operation_decode_map_catalog(number));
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
        auto invalid_starter_lab =
            table({InputKey{"symbol"}, InputKey{"modelMemberId"}, InputKey{"positions"}}, [&] {
                std::vector<InputValue> values;
                values.push_back(InputValue::string("MAP_NEW_BARK_ELMS_LAB_1F"));
                values.push_back(number(141));
                values.push_back(table({}, {}));
                return values;
            }());
        std::vector<InputValue> invalid_starter_values;
        invalid_starter_values.push_back(operation_decode_map_catalog(number));
        invalid_starter_values.push_back(std::move(invalid_starter_lab));
        auto invalid_starter_parameters = table({InputKey{"mapCatalog"}, InputKey{"starterLab"}},
                                                std::move(invalid_starter_values));
        PORTEMON_CHECK(!producer::decode_operation("hgss.field_cell", cell_sources,
                                                   invalid_starter_parameters, cell_outputs));
    }
}

template <typename Number, typename OutputFile, typename RomSource>
void operation_decode_field_cell_index_tests(const Number& number, const OutputFile& output_file,
                                             const RomSource& rom_source) {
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
}

template <typename Number, typename OutputFile, typename RomSource>
void operation_decode_world_catalog_tests(const InputValue& world_outputs, const Number& number,
                                          const OutputFile& output_file,
                                          const RomSource& rom_source) {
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
}

template <typename Number, typename OutputFile>
void operation_decode_camera_weather_tests(const InputValue& world_outputs, const Number& number,
                                           const OutputFile& output_file) {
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
}

template <typename Number, typename RomSource>
void operation_decode_message_bank_tests(const Number& number, const RomSource& rom_source) {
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
}

template <typename Number, typename RomSource>
void operation_decode_audio_bank_tests(const Number& number, const RomSource& rom_source) {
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

void operation_decode_tests() {
    operation_decode_emit_tests();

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
    operation_decode_g2d_screen_tests();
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
    auto catalog = operation_decode_map_catalog(number);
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
    operation_decode_field_cell_tests(cell_outputs, cell_parameters, cell_sources, number,
                                      output_id, output_key, rom_source);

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
                  values.reserve(14);
                  for (int index = 0; index < 14; ++index)
                      values.push_back(fog_preset());
                  return values;
              }());
    auto map_parameters = table({InputKey{"mapCatalog"}, InputKey{"fogPresets"}}, [&] {
        std::vector<InputValue> values;
        values.push_back(operation_decode_map_catalog(number));
        values.push_back(std::move(fog_presets));
        return values;
    }());
    operation_decode_map_tests(map_outputs, map_parameters, map_sources, number);

    operation_decode_starter_lab_tests(cell_outputs, cell_parameters, cell_sources, map_outputs,
                                       map_parameters, map_sources, number);

    operation_decode_field_cell_index_tests(number, output_file, rom_source);

    std::vector<InputValue> world_output_values;
    world_output_values.push_back(output_file("data/generated/world.lua"));
    auto world_outputs = table({std::string("world")}, std::move(world_output_values));
    operation_decode_world_catalog_tests(world_outputs, number, output_file, rom_source);

    operation_decode_camera_weather_tests(world_outputs, number, output_file);

    operation_decode_message_bank_tests(number, rom_source);

    operation_decode_audio_bank_tests(number, rom_source);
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

template <typename ArrayEntries, typename Artifacts, typename StringField>
void easy_chat_artifact_checks_tests(const std::string& rom_sha1, const ArrayEntries& array_entries,
                                     const Artifacts& artifacts, const StringField& string_field) {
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
}

template <typename JoinUnits, typename MatMember, typename Sub>
void easy_chat_rejects_tests(const producer::EasyChatDataOperation& operation,
                             const std::vector<std::vector<std::byte>>& members,
                             const std::map<std::uint32_t, std::string>& species,
                             const std::string& archive_sha1, const std::string& rom_sha1,
                             const JoinUnits& join_units, const MatMember& mat_member,
                             const Sub& sub) {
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
    easy_chat_artifact_checks_tests(rom_sha1, array_entries, artifacts, string_field);
    easy_chat_rejects_tests(operation, members, species, archive_sha1, rom_sha1, join_units,
                            mat_member, sub);
}

struct StepSpec final {
    std::int32_t next = -1;
    std::uint32_t duration = 0;
    std::int32_t x_offset = 0;
};

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_terminal_track_tests(const std::array<StepSpec, 10>& inactive_steps,
                                  const CompileWith& compile_with,
                                  const MetadataMember& metadata_member,
                                  const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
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
}

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_frame_lane_tests(const std::array<StepSpec, 10>& inactive_steps,
                              const CompileWith& compile_with,
                              const MetadataMember& metadata_member,
                              const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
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
}

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_sine_channel_tests(const std::array<StepSpec, 10>& inactive_steps,
                                const CompileWith& compile_with,
                                const MetadataMember& metadata_member,
                                const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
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
}

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_fallback_program_tests(const std::array<StepSpec, 10>& inactive_steps,
                                    const CompileWith& compile_with,
                                    const MetadataMember& metadata_member,
                                    const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
    // Program ids at or above the fallback limit bake program 0.
    {
        const auto metadata = metadata_member(10U, 0U, 200U, 0U, inactive_steps, 0, 0);
        const std::map<std::uint32_t, std::vector<std::byte>> programs{{0U, program_member({0})}};
        const auto result = compile_with(metadata, programs, {Selection{"TEN", 10U}});
        PORTEMON_CHECK(result && result.value().programs_used.size() == 1U &&
                       result.value().programs_used[0] == 0U);
    }
}

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_malformed_program_tests(const std::array<StepSpec, 10>& inactive_steps,
                                     const CompileWith& compile_with,
                                     const MetadataMember& metadata_member,
                                     const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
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
}

template <typename CompileWith, typename MetadataMember, typename ProgramMember>
void picture_header_projection_tests(const std::array<StepSpec, 10>& inactive_steps,
                                     const CompileWith& compile_with,
                                     const MetadataMember& metadata_member,
                                     const ProgramMember& program_member) {
    using namespace producer::picture_tracks;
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
}

void picture_closed_decode_tests() {
    using namespace producer::picture_tracks;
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

void picture_tracks_operation_tests() {
    using namespace producer::picture_tracks;
    const auto metadata_member =
        [](std::uint32_t species, std::uint8_t cry, std::uint8_t program, std::uint8_t motion_delay,
           const std::array<StepSpec, 10>& steps, std::int32_t place_x, std::int32_t place_y) {
            std::vector<std::byte> body(std::size_t{494U} * 89U, std::byte{0});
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
    const auto program_member = [](const std::vector<std::int32_t>& words) {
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
    picture_terminal_track_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_frame_lane_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_sine_channel_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_fallback_program_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_malformed_program_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_header_projection_tests(inactive_steps, compile_with, metadata_member, program_member);
    picture_closed_decode_tests();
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

} // namespace

void producer_operation_misc_tests() {
    queued_source_inspection_cancellation_releases_its_source_owner();
    executor_shutdown_settles_queued_source_inspection_owners();
    running_source_inspection_cancellation_discards_its_completion();
    profile_identity_tests();
    operation_decode_tests();
    operation_behavior_tests();
    source_inventory_validation_tests();
    dependency_artifact_contract_tests();
    easy_chat_data_operation_tests();
    picture_tracks_operation_tests();
    footprint_atlas_operation_tests();
    selector_canonical_identity_tests();
}

} // namespace portemon::runtime::tests
