// Map and field-cell operation decode arms.
#include "runtime/src/producer/map/map_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/codec/reader.hpp"
#include "runtime/src/nitro/g3d.hpp"
#include "runtime/src/producer/field/data.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/map/scene.hpp"
#include "runtime/src/producer/map/terrain.hpp"
#include "runtime/src/producer/model/building.hpp"
#include "runtime/src/producer/model/model.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <array>
#include <cmath>
#include <cstdint>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {
// Optional starterLab selection shared by the field-cell and map profiles:
// a map-scoped runtime-prop catalog record (symbol, building member,
// prop-base positions in model units).
bool decode_starter_lab(const InputValue* value, std::optional<StarterLabSelection>& output) {
    if (value == nullptr)
        return true;
    if (!value->is_table() || !exact_fields(*value, {"symbol", "modelMemberId", "positions"}))
        return false;
    const auto& entry = value->as_table();
    StarterLabSelection starter{};
    if (!input_string(field(entry, "symbol"), starter.symbol) || starter.symbol.empty() ||
        !input_u32(field(entry, "modelMemberId"), starter.model_member_id))
        return false;
    std::vector<const InputValue*> rows;
    if (!input_array(field(entry, "positions"), rows) || rows.empty())
        return false;
    for (const InputValue* row : rows) {
        if (!row->is_table() || !exact_fields(*row, {"x", "y", "z"}))
            return false;
        std::array<std::int64_t, 3> position{};
        const auto& components = row->as_table();
        for (std::size_t axis = 0; axis < 3; ++axis) {
            const InputValue* component = field(components, axis == 0   ? "x"
                                                            : axis == 1 ? "y"
                                                                        : "z");
            if (component == nullptr || !component->is_number())
                return false;
            const double number = component->as_number();
            if (number != std::floor(number) || number < -9007199254740991.0 ||
                number > 9007199254740991.0)
                return false;
            position[axis] = static_cast<std::int64_t>(number);
        }
        starter.positions.push_back(position);
    }
    output = std::move(starter);
    return true;
}

// The recipe-owned fog preset table: exactly 14 entries indexed by
// weather id (element i + 1 addresses weather i).
bool decode_fog_presets(const InputValue* value, std::vector<FogPreset>& output) {
    std::vector<const InputValue*> records;
    if (!input_array(value, records) || records.size() != 14U)
        return false;
    output.clear();
    for (const InputValue* record : records) {
        if (record == nullptr ||
            !exact_fields(*record, {"enabled", "slope", "offset", "color", "alpha", "flashTable"}))
            return false;
        const auto& entry = record->as_table();
        FogPreset preset{};
        if (!input_boolean(field(entry, "enabled"), preset.enabled) ||
            !input_u32(field(entry, "slope"), preset.slope) ||
            !input_u32(field(entry, "offset"), preset.offset) ||
            !input_u32(field(entry, "color"), preset.color) ||
            !input_u32(field(entry, "alpha"), preset.alpha) ||
            !input_boolean(field(entry, "flashTable"), preset.flash_table))
            return false;
        output.push_back(preset);
    }
    return true;
}

// Shared full map-catalog record decoding for the map scene and map-data
// operations. Both consume the same frozen MapCatalog projection.
Result<MapCatalogRecord> decode_map_catalog_record(const InputValue* value,
                                                   std::uint32_t previous_id, bool has_previous,
                                                   std::set<std::string>& symbols,
                                                   const char* fields_error,
                                                   const char* record_error) {
    constexpr std::array<std::string_view, 32> map_fields{"id",
                                                          "symbol",
                                                          "mapCode",
                                                          "wildEncounterMemberId",
                                                          "areaDataMemberId",
                                                          "moveModelBank",
                                                          "worldMapX",
                                                          "worldMapY",
                                                          "matrixMemberId",
                                                          "scriptsMemberId",
                                                          "scriptHeaderMemberId",
                                                          "messageMemberId",
                                                          "dayMusic",
                                                          "nightMusic",
                                                          "eventMemberId",
                                                          "mapSection",
                                                          "mapSectionNativeId",
                                                          "areaIcon",
                                                          "momCallIntroParam",
                                                          "region",
                                                          "weather",
                                                          "mapType",
                                                          "cameraType",
                                                          "followMode",
                                                          "battleBackground",
                                                          "bikeAllowed",
                                                          "runningAllowedUnused",
                                                          "escapeRopeAllowed",
                                                          "flyAllowed",
                                                          "outgoingCalls",
                                                          "incomingCalls",
                                                          "radioSignal"};
    if (value == nullptr || !exact_fields(*value, map_fields))
        return Result<MapCatalogRecord>::failure(invalid(fields_error));
    const auto& entry = value->as_table();
    MapCatalogRecord map{};
    std::uint32_t section_id = 0;
    if (!input_u32(field(entry, "id"), map.id) ||
        !input_string(field(entry, "symbol"), map.symbol) || map.symbol.empty() ||
        !input_string(field(entry, "mapCode"), map.map_code) ||
        !input_u32(field(entry, "wildEncounterMemberId"), map.wild_encounter_member_id) ||
        !input_u32(field(entry, "areaDataMemberId"), map.area_data_member_id) ||
        !input_u32(field(entry, "moveModelBank"), map.move_model_bank) ||
        !input_u32(field(entry, "worldMapX"), map.world_map_x) ||
        !input_u32(field(entry, "worldMapY"), map.world_map_y) ||
        !input_u32(field(entry, "matrixMemberId"), map.matrix_member_id) ||
        !input_u32(field(entry, "scriptsMemberId"), map.scripts_member_id) ||
        !input_u32(field(entry, "scriptHeaderMemberId"), map.script_header_member_id) ||
        !input_u32(field(entry, "messageMemberId"), map.message_member_id) ||
        !input_string(field(entry, "dayMusic"), map.day_music) ||
        !input_string(field(entry, "nightMusic"), map.night_music) ||
        !input_u32(field(entry, "eventMemberId"), map.event_member_id) ||
        !input_string(field(entry, "mapSection"), map.map_section) ||
        !input_u32(field(entry, "mapSectionNativeId"), section_id) || section_id > 65535 ||
        !input_u32(field(entry, "areaIcon"), map.area_icon) ||
        !input_u32(field(entry, "momCallIntroParam"), map.mom_call_intro_param) ||
        !input_string(field(entry, "region"), map.region) ||
        !input_u32(field(entry, "weather"), map.weather) ||
        !input_string(field(entry, "mapType"), map.map_type) ||
        !input_u32(field(entry, "cameraType"), map.camera_type) ||
        !input_string(field(entry, "followMode"), map.follow_mode) ||
        !input_string(field(entry, "battleBackground"), map.battle_background) ||
        !input_boolean(field(entry, "bikeAllowed"), map.bike_allowed) ||
        !input_boolean(field(entry, "runningAllowedUnused"), map.running_allowed_unused) ||
        !input_boolean(field(entry, "escapeRopeAllowed"), map.escape_rope_allowed) ||
        !input_boolean(field(entry, "flyAllowed"), map.fly_allowed) ||
        !input_boolean(field(entry, "outgoingCalls"), map.outgoing_calls) ||
        !input_boolean(field(entry, "incomingCalls"), map.incoming_calls) ||
        !input_boolean(field(entry, "radioSignal"), map.radio_signal) ||
        (has_previous && previous_id >= map.id) || !symbols.insert(map.symbol).second)
        return Result<MapCatalogRecord>::failure(invalid(record_error));
    map.map_section_native_id = static_cast<std::uint16_t>(section_id);
    return Result<MapCatalogRecord>::success(std::move(map));
}

} // namespace

Result<Operation> decode_field_cell_index(const InputValue& sources, const InputValue& parameters,
                                          const InputValue& outputs) {
    if (!exact_fields(sources, {"mapMatrices"}) || !exact_fields(parameters, {"mapCatalog"}))
        return Result<Operation>::failure(invalid("field-cell index profile is invalid"));
    FieldCellIndexOperation operation{};
    if (!input_source_path(field(sources.as_table(), "mapMatrices"), operation.map_matrices_path))
        return Result<Operation>::failure(invalid("field-cell index matrix source is invalid"));
    auto output = decode_output(outputs, "index");
    if (!output || output.value().path != "data/generated/field/cells/index.lua")
        return Result<Operation>::failure(invalid("field-cell index output path is invalid"));
    operation.output = std::move(output).value();
    std::vector<const InputValue*> records;
    if (!input_array(field(parameters.as_table(), "mapCatalog"), records) || records.empty())
        return Result<Operation>::failure(invalid("field-cell index map catalog is invalid"));
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                                   "mapSection", "mapSectionNativeId", "followMode",
                                   "momCallIntroParam", "outgoingCalls", "incomingCalls"}))
            return Result<Operation>::failure(invalid("field-cell index map record is invalid"));
        const auto& entry = value->as_table();
        SourceMapRecord map{};
        std::uint32_t section_id = 0;
        if (!input_u32(field(entry, "id"), map.id) ||
            !input_string(field(entry, "symbol"), map.symbol) ||
            !input_string(field(entry, "mapCode"), map.map_code) ||
            !input_u32(field(entry, "matrixMemberId"), map.matrix_member_id) ||
            !input_u32(field(entry, "areaDataMemberId"), map.area_data_member_id) ||
            !input_string(field(entry, "mapSection"), map.map_section) ||
            !input_u32(field(entry, "mapSectionNativeId"), section_id) || section_id > 65535 ||
            !input_string(field(entry, "followMode"), map.follow_mode) ||
            !input_u32(field(entry, "momCallIntroParam"), map.mom_call_intro_param) ||
            !input_boolean(field(entry, "outgoingCalls"), map.outgoing_calls) ||
            !input_boolean(field(entry, "incomingCalls"), map.incoming_calls) ||
            (!operation.map_catalog.empty() && operation.map_catalog.back().id >= map.id))
            return Result<Operation>::failure(
                invalid("field-cell index map catalog is not canonical"));
        map.map_section_native_id = static_cast<std::uint16_t>(section_id);
        operation.map_catalog.push_back(std::move(map));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_world_catalog(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!exact_fields(sources, {"mapMatrices"}) || !exact_fields(parameters, {"mapCatalog"}))
        return Result<Operation>::failure(invalid("world catalog profile is invalid"));
    std::string map_matrices_path;
    if (!input_source_path(field(sources.as_table(), "mapMatrices"), map_matrices_path))
        return Result<Operation>::failure(invalid("world catalog matrix source is invalid"));
    auto output = decode_output(outputs, "world");
    if (!output || output.value().path != "data/generated/world.lua")
        return Result<Operation>::failure(invalid("world catalog output path is invalid"));
    WorldCatalogOperation operation{};
    operation.map_matrices_path = std::move(map_matrices_path);
    operation.output = std::move(output).value();
    std::vector<const InputValue*> records;
    if (!input_array(field(parameters.as_table(), "mapCatalog"), records) || records.empty())
        return Result<Operation>::failure(invalid("world catalog map catalog is invalid"));
    std::set<std::string> symbols;
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {"id", "symbol", "mapCode", "matrixMemberId", "areaDataMemberId",
                                   "mapSection", "mapSectionNativeId", "followMode",
                                   "momCallIntroParam", "outgoingCalls", "incomingCalls"}))
            return Result<Operation>::failure(invalid("world catalog map record is invalid"));
        const auto& entry = value->as_table();
        SourceMapRecord map{};
        std::uint32_t section_id = 0;
        if (!input_u32(field(entry, "id"), map.id) ||
            !input_string(field(entry, "symbol"), map.symbol) || map.symbol.empty() ||
            !input_string(field(entry, "mapCode"), map.map_code) ||
            !input_u32(field(entry, "matrixMemberId"), map.matrix_member_id) ||
            !input_u32(field(entry, "areaDataMemberId"), map.area_data_member_id) ||
            !input_string(field(entry, "mapSection"), map.map_section) || map.map_section.empty() ||
            !input_u32(field(entry, "mapSectionNativeId"), section_id) || section_id > 65535 ||
            !input_string(field(entry, "followMode"), map.follow_mode) ||
            !input_u32(field(entry, "momCallIntroParam"), map.mom_call_intro_param) ||
            !input_boolean(field(entry, "outgoingCalls"), map.outgoing_calls) ||
            !input_boolean(field(entry, "incomingCalls"), map.incoming_calls) ||
            (map.follow_mode != "ALLOW" && map.follow_mode != "HEIGHT_RESTRICT" &&
             map.follow_mode != "PREVENT") ||
            !symbols.insert(map.symbol).second ||
            (!operation.map_catalog.empty() && operation.map_catalog.back().id >= map.id))
            return Result<Operation>::failure(
                invalid("world catalog map records are not canonical"));
        map.map_section_native_id = static_cast<std::uint16_t>(section_id);
        operation.map_catalog.push_back(std::move(map));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_map(const InputValue& sources, const InputValue& parameters,
                             const InputValue& outputs) {
    if (!exact_fields(sources, {"areaData"}) ||
        !(exact_fields(parameters, {"mapCatalog", "fogPresets"}) ||
          exact_fields(parameters, {"mapCatalog", "starterLab", "fogPresets"})) ||
        !exact_fields(outputs, {"mapDirectory"}))
        return Result<Operation>::failure(invalid("map profile bindings are invalid"));
    MapOperation operation{};
    if (!input_source_path(field(sources.as_table(), "areaData"), operation.area_data_path))
        return Result<Operation>::failure(invalid("map source path is invalid"));
    std::vector<const InputValue*> records;
    if (!input_array(field(parameters.as_table(), "mapCatalog"), records) || records.empty())
        return Result<Operation>::failure(invalid("map catalog is invalid"));
    std::set<std::string> symbols;
    for (const InputValue* value : records) {
        auto record = decode_map_catalog_record(
            value, operation.map_catalog.empty() ? 0U : operation.map_catalog.back().id,
            !operation.map_catalog.empty(), symbols, "map catalog record has invalid fields",
            "map catalog records are invalid");
        if (!record)
            return Result<Operation>::failure(record.error());
        operation.map_catalog.push_back(std::move(record).value());
    }
    if (!decode_fog_presets(field(parameters.as_table(), "fogPresets"), operation.fog_presets))
        return Result<Operation>::failure(invalid("map fog presets are invalid"));
    if (!decode_starter_lab(field(parameters.as_table(), "starterLab"), operation.starter_lab))
        return Result<Operation>::failure(invalid("map starterLab selection is invalid"));
    const InputValue* output = field(outputs.as_table(), "mapDirectory");
    if (output == nullptr || !exact_fields(*output, {"kind", "directory", "suffix", "minDigits"}))
        return Result<Operation>::failure(invalid("map directory binding is invalid"));
    const auto& binding = output->as_table();
    const InputValue* kind = field(binding, "kind");
    const InputValue* suffix = field(binding, "suffix");
    std::uint32_t min_digits = 0;
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
        !input_string(field(binding, "directory"), operation.map_directory.directory) ||
        suffix == nullptr || !suffix->is_string() ||
        !input_u32(field(binding, "minDigits"), min_digits) || min_digits > 10 ||
        operation.map_directory.directory != "data/generated/maps/" ||
        !suffix->as_string().empty() || min_digits != 4)
        return Result<Operation>::failure(invalid("map directory binding is invalid"));
    operation.map_directory.suffix = suffix->as_string();
    operation.map_directory.min_digits = static_cast<std::uint8_t>(min_digits);
    return Result<Operation>::success(Operation{std::move(operation)});
}

static bool read_map_data_id_output(const InputValue& outputs, std::string_view role,
                                    std::string_view suffix, SelectorIdOutput& output) {
    const InputValue* descriptor = field(outputs.as_table(), role);
    if (descriptor == nullptr ||
        !exact_fields(*descriptor, {"kind", "directory", "suffix", "minDigits"}))
        return false;
    const auto& binding = descriptor->as_table();
    std::string directory;
    std::string resolved_suffix;
    std::uint32_t min_digits = 0;
    const InputValue* kind = field(binding, "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
        !input_string(field(binding, "directory"), directory) ||
        directory != "data/generated/field/maps/" ||
        !input_string(field(binding, "suffix"), resolved_suffix) || resolved_suffix != suffix ||
        !input_u32(field(binding, "minDigits"), min_digits) || min_digits != 4)
        return false;
    output = SelectorIdOutput{std::move(directory), std::move(resolved_suffix)};
    return true;
}

static bool read_field_cell_output(const InputValue& outputs, std::string_view role,
                                   std::string_view suffix, SelectorIdOutput& output,
                                   std::string& cell_output_directory) {
    const InputValue* descriptor = field(outputs.as_table(), role);
    if (descriptor == nullptr ||
        !exact_fields(*descriptor, {"kind", "directory", "suffix", "minDigits"}))
        return false;
    const auto& binding = descriptor->as_table();
    std::string directory;
    std::string resolved_suffix;
    std::uint32_t min_digits = 0;
    const InputValue* kind = field(binding, "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "id" ||
        !input_string(field(binding, "directory"), directory) ||
        !input_string(field(binding, "suffix"), resolved_suffix) || resolved_suffix != suffix ||
        !input_u32(field(binding, "minDigits"), min_digits) || min_digits != 0 ||
        !valid_generated_file_path(directory + std::string(suffix)))
        return false;
    if (cell_output_directory.empty())
        cell_output_directory = directory;
    else if (cell_output_directory != directory)
        return false;
    output = SelectorIdOutput{std::move(directory), std::move(resolved_suffix)};
    return true;
}

static bool read_field_cell_key(const InputValue& outputs, std::string_view role,
                                std::string& directory, std::string& suffix) {
    const InputValue* value = field(outputs.as_table(), role);
    if (value == nullptr || !exact_fields(*value, {"kind", "directory", "suffix"}))
        return false;
    const auto& entry = value->as_table();
    const InputValue* kind = field(entry, "kind");
    if (kind == nullptr || !kind->is_string() || kind->as_string() != "key" ||
        !input_string(field(entry, "directory"), directory) ||
        !input_string(field(entry, "suffix"), suffix))
        return false;
    return directory.starts_with("assets/generated/") || directory.starts_with("data/generated/");
}
static Result<std::monostate> decode_map_catalog_records(const InputValue& parameters,
                                                         MapDataOperation& operation) {
    std::vector<const InputValue*> catalog_records;
    if (!input_array(field(parameters.as_table(), "mapCatalog"), catalog_records) ||
        catalog_records.empty())
        return Result<std::monostate>::failure(invalid("map-data map catalog is invalid"));
    std::set<std::string> catalog_symbols;
    for (const InputValue* value : catalog_records) {
        auto record = decode_map_catalog_record(
            value, operation.map_catalog.empty() ? 0U : operation.map_catalog.back().id,
            !operation.map_catalog.empty(), catalog_symbols,
            "map-data map catalog record has invalid fields",
            "map-data map catalog records are invalid");
        if (!record)
            return Result<std::monostate>::failure(record.error());
        if (record.value().wild_encounter_member_id > 255U)
            return Result<std::monostate>::failure(
                invalid("map-data encounter member is out of range"));
        operation.map_catalog.push_back(std::move(record).value());
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_archives(const InputValue& parameters,
                                                  MapDataOperation& operation) {
    constexpr std::array<std::string_view, 7> map_data_aliases{
        "zone_events", "field_script_headers", "map_matrices",       "land_data",
        "area_data",   "rock_smash_items",     "headbutt_encounters"};
    std::vector<const InputValue*> archive_records;
    if (!input_array(field(parameters.as_table(), "archives"), archive_records) ||
        archive_records.size() != map_data_aliases.size())
        return Result<std::monostate>::failure(invalid("map-data archive identities are invalid"));
    for (std::size_t index = 0; index < map_data_aliases.size(); ++index) {
        const InputValue* value = archive_records[index];
        if (!exact_fields(*value, {"symbol", "alias", "narcId"}))
            return Result<std::monostate>::failure(
                invalid("map-data archive identity has invalid fields"));
        const auto& entry = value->as_table();
        MapDataArchiveIdentity identity{};
        if (!input_string(field(entry, "symbol"), identity.symbol) ||
            !input_string(field(entry, "alias"), identity.alias) ||
            identity.alias != map_data_aliases[index] ||
            !input_u32(field(entry, "narcId"), identity.narc_id))
            return Result<std::monostate>::failure(invalid("map-data archive identity is invalid"));
        operation.archives[index] = std::move(identity);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_trainer_ranges(const InputValue& parameters,
                                                        MapDataOperation& operation) {
    std::vector<const InputValue*> trainer_ranges;
    if (!input_array(field(parameters.as_table(), "trainerRanges"), trainer_ranges) ||
        trainer_ranges.size() != 2U)
        return Result<std::monostate>::failure(invalid("map-data trainer ranges are invalid"));
    for (const InputValue* value : trainer_ranges) {
        if (!exact_fields(*value, {"rangeStart", "partner"}))
            return Result<std::monostate>::failure(
                invalid("map-data trainer range has invalid fields"));
        MapDataTrainerRange range{};
        std::string partner;
        if (!input_u32(field(value->as_table(), "rangeStart"), range.range_start) ||
            !input_string(field(value->as_table(), "partner"), partner) ||
            (partner != "first" && partner != "second"))
            return Result<std::monostate>::failure(invalid("map-data trainer range is invalid"));
        range.partner = std::move(partner);
        operation.trainer_ranges.push_back(std::move(range));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_sight_types(const InputValue& parameters,
                                                     MapDataOperation& operation) {
    std::vector<const InputValue*> sight_types;
    if (!input_array(field(parameters.as_table(), "trainerSightTypes"), sight_types) ||
        sight_types.empty())
        return Result<std::monostate>::failure(invalid("map-data trainer sight types are invalid"));
    for (const InputValue* value : sight_types) {
        if (!exact_fields(*value, {"id", "value"}))
            return Result<std::monostate>::failure(
                invalid("map-data trainer sight type has invalid fields"));
        MapDataSightType entry{};
        if (!input_u32(field(value->as_table(), "id"), entry.id) ||
            !input_u32(field(value->as_table(), "value"), entry.value) ||
            (!operation.trainer_sight_types.empty() &&
             operation.trainer_sight_types.back().id >= entry.id))
            return Result<std::monostate>::failure(
                invalid("map-data trainer sight types are not canonical"));
        operation.trainer_sight_types.push_back(entry);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_environments(const InputValue& parameters,
                                                      MapDataOperation& operation) {
    std::vector<const InputValue*> environments;
    if (!input_array(field(parameters.as_table(), "transitionEnvironments"), environments) ||
        environments.empty())
        return Result<std::monostate>::failure(
            invalid("map-data transition environments are invalid"));
    for (const InputValue* value : environments) {
        if (!exact_fields(*value, {"mapType", "environment"}))
            return Result<std::monostate>::failure(
                invalid("map-data transition environment has invalid fields"));
        MapDataTransitionEnvironment entry{};
        if (!input_string(field(value->as_table(), "mapType"), entry.map_type) ||
            !input_string(field(value->as_table(), "environment"), entry.environment) ||
            (entry.environment != "cave" && entry.environment != "outdoors" &&
             entry.environment != "building") ||
            (!operation.transition_environments.empty() &&
             operation.transition_environments.back().map_type >= entry.map_type))
            return Result<std::monostate>::failure(
                invalid("map-data transition environments are not canonical"));
        operation.transition_environments.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_backgrounds(const InputValue& parameters,
                                                     MapDataOperation& operation) {
    std::vector<const InputValue*> backgrounds;
    if (!input_array(field(parameters.as_table(), "battleBackgrounds"), backgrounds) ||
        backgrounds.empty())
        return Result<std::monostate>::failure(invalid("map-data battle backgrounds are invalid"));
    for (const InputValue* value : backgrounds) {
        std::string background;
        if (!value->is_string() || !input_string(value, background) ||
            (!operation.battle_backgrounds.empty() &&
             operation.battle_backgrounds.back() >= background))
            return Result<std::monostate>::failure(
                invalid("map-data battle backgrounds are not canonical"));
        operation.battle_backgrounds.push_back(std::move(background));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_move_policy(const InputValue& parameters,
                                                     MapDataOperation& operation) {
    const InputValue* move_policy = field(parameters.as_table(), "fieldMovePolicy");
    if (move_policy == nullptr ||
        !exact_fields(*move_policy, {"alphFlashRoom", "alphEscapeRopeRoom", "icePathB2F",
                                     "unionColosseum", "entryFlypoints"}))
        return Result<std::monostate>::failure(invalid("map-data field-move policy is invalid"));
    {
        const auto& policy = move_policy->as_table();
        MapDataFieldMovePolicy parsed{};
        if (!input_string(field(policy, "alphFlashRoom"), parsed.alph_flash_room) ||
            !input_string(field(policy, "alphEscapeRopeRoom"), parsed.alph_escape_rope_room) ||
            !input_string(field(policy, "icePathB2F"), parsed.ice_path_b2f))
            return Result<std::monostate>::failure(
                invalid("map-data field-move rooms are invalid"));
        std::vector<const InputValue*> union_maps;
        if (!input_array(field(policy, "unionColosseum"), union_maps) || union_maps.empty())
            return Result<std::monostate>::failure(
                invalid("map-data union colosseum selection is invalid"));
        for (const InputValue* value : union_maps) {
            std::string symbol;
            if (!value->is_string() || !input_string(value, symbol) ||
                (!parsed.union_colosseum.empty() && parsed.union_colosseum.back() >= symbol))
                return Result<std::monostate>::failure(
                    invalid("map-data union colosseum selection is not canonical"));
            parsed.union_colosseum.push_back(std::move(symbol));
        }
        std::vector<const InputValue*> flypoints;
        if (!input_array(field(policy, "entryFlypoints"), flypoints) || flypoints.empty())
            return Result<std::monostate>::failure(invalid("map-data entry flypoints are invalid"));
        for (const InputValue* value : flypoints) {
            if (!exact_fields(*value, {"symbol", "index"}))
                return Result<std::monostate>::failure(
                    invalid("map-data entry flypoint has invalid fields"));
            MapDataFlypoint entry{};
            if (!input_string(field(value->as_table(), "symbol"), entry.symbol) ||
                !input_u32(field(value->as_table(), "index"), entry.index) || entry.index >= 38U ||
                (!parsed.entry_flypoints.empty() &&
                 parsed.entry_flypoints.back().symbol >= entry.symbol))
                return Result<std::monostate>::failure(
                    invalid("map-data entry flypoints are not canonical"));
            parsed.entry_flypoints.push_back(std::move(entry));
        }
        operation.field_move_policy = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_obstacles(const InputValue& parameters,
                                                   MapDataOperation& operation) {
    std::vector<const InputValue*> obstacles;
    if (!input_array(field(parameters.as_table(), "obstacleKinds"), obstacles) || obstacles.empty())
        return Result<std::monostate>::failure(invalid("map-data obstacle kinds are invalid"));
    for (const InputValue* value : obstacles) {
        if (!exact_fields(*value, {"spriteId", "kind"}))
            return Result<std::monostate>::failure(
                invalid("map-data obstacle kind has invalid fields"));
        MapDataObstacleKind entry{};
        std::string kind;
        if (!input_u32(field(value->as_table(), "spriteId"), entry.sprite_id) ||
            !input_string(field(value->as_table(), "kind"), kind) ||
            (kind != "cut_tree" && kind != "smash_rock" && kind != "strength_boulder") ||
            (!operation.obstacle_kinds.empty() &&
             operation.obstacle_kinds.back().sprite_id >= entry.sprite_id))
            return Result<std::monostate>::failure(
                invalid("map-data obstacle kinds are not canonical"));
        entry.kind = std::move(kind);
        operation.obstacle_kinds.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_apricorn(const InputValue& parameters,
                                                  MapDataOperation& operation) {
    const InputValue* apricorn = field(parameters.as_table(), "apricorn");
    if (apricorn == nullptr ||
        !exact_fields(*apricorn, {"treeByIndex", "treeSpriteIdByKey", "depletedTreeSpriteId"}))
        return Result<std::monostate>::failure(invalid("map-data apricorn selection is invalid"));
    {
        const auto& config = apricorn->as_table();
        MapDataApricorn parsed{};
        std::vector<const InputValue*> trees;
        if (!input_array(field(config, "treeByIndex"), trees) || trees.size() != 31U)
            return Result<std::monostate>::failure(
                invalid("map-data apricorn tree index is invalid"));
        for (std::size_t index = 0; index < trees.size(); ++index) {
            const InputValue* value = trees[index];
            if (!exact_fields(*value, {"index", "key"}))
                return Result<std::monostate>::failure(
                    invalid("map-data apricorn tree has invalid fields"));
            MapDataApricornTree entry{};
            std::string key;
            if (!input_u32(field(value->as_table(), "index"), entry.index) ||
                entry.index != index || !input_string(field(value->as_table(), "key"), key))
                return Result<std::monostate>::failure(
                    invalid("map-data apricorn tree index is not canonical"));
            entry.key = std::move(key);
            parsed.tree_by_index.push_back(std::move(entry));
        }
        std::vector<const InputValue*> sprites;
        if (!input_array(field(config, "treeSpriteIdByKey"), sprites) || sprites.empty())
            return Result<std::monostate>::failure(
                invalid("map-data apricorn sprites are invalid"));
        for (const InputValue* value : sprites) {
            if (!exact_fields(*value, {"key", "spriteId"}))
                return Result<std::monostate>::failure(
                    invalid("map-data apricorn sprite has invalid fields"));
            MapDataApricornSprite entry{};
            if (!input_string(field(value->as_table(), "key"), entry.key) ||
                !input_u32(field(value->as_table(), "spriteId"), entry.sprite_id) ||
                (!parsed.tree_sprite_id_by_key.empty() &&
                 parsed.tree_sprite_id_by_key.back().key >= entry.key))
                return Result<std::monostate>::failure(
                    invalid("map-data apricorn sprites are not canonical"));
            parsed.tree_sprite_id_by_key.push_back(std::move(entry));
        }
        if (!input_u32(field(config, "depletedTreeSpriteId"), parsed.depleted_tree_sprite_id))
            return Result<std::monostate>::failure(
                invalid("map-data apricorn depleted sprite is invalid"));
        operation.apricorn = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_movements(const InputValue& parameters,
                                                   MapDataOperation& operation) {
    std::vector<const InputValue*> movements;
    if (!input_array(field(parameters.as_table(), "movementTypes"), movements) ||
        movements.size() != 57U)
        return Result<std::monostate>::failure(invalid("map-data movement types are invalid"));
    for (const InputValue* value : movements) {
        std::string movement_name;
        if (!value->is_string() || !input_string(value, movement_name))
            return Result<std::monostate>::failure(invalid("map-data movement name is invalid"));
        operation.movement_types.push_back(std::move(movement_name));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_std_scripts(const InputValue& parameters,
                                                     MapDataOperation& operation) {
    const InputValue* std_scripts = field(parameters.as_table(), "stdScripts");
    if (std_scripts == nullptr || !exact_fields(*std_scripts, {"names", "groups"}))
        return Result<std::monostate>::failure(invalid("map-data standard scripts are invalid"));
    {
        const auto& scripts = std_scripts->as_table();
        MapDataStdScripts parsed{};
        std::vector<const InputValue*> names;
        if (!input_array(field(scripts, "names"), names) || names.empty())
            return Result<std::monostate>::failure(
                invalid("map-data standard script names are invalid"));
        for (const InputValue* value : names) {
            if (!exact_fields(*value, {"id", "value"}))
                return Result<std::monostate>::failure(
                    invalid("map-data standard script name has invalid fields"));
            MapDataStdScriptName entry{};
            if (!input_u32(field(value->as_table(), "id"), entry.id) ||
                !input_string(field(value->as_table(), "value"), entry.value) ||
                (!parsed.names.empty() && parsed.names.back().id >= entry.id))
                return Result<std::monostate>::failure(
                    invalid("map-data standard script names are not canonical"));
            parsed.names.push_back(std::move(entry));
        }
        std::vector<const InputValue*> groups;
        if (!input_array(field(scripts, "groups"), groups))
            return Result<std::monostate>::failure(
                invalid("map-data standard script groups are invalid"));
        for (const InputValue* value : groups) {
            if (!exact_fields(*value, {"threshold", "member"}))
                return Result<std::monostate>::failure(
                    invalid("map-data standard script group has invalid fields"));
            MapDataStdScriptGroup entry{};
            if (!input_u32(field(value->as_table(), "threshold"), entry.threshold) ||
                !input_u32(field(value->as_table(), "member"), entry.member))
                return Result<std::monostate>::failure(
                    invalid("map-data standard script group is invalid"));
            parsed.groups.push_back(entry);
        }
        operation.std_scripts = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_species_keys(const InputValue& parameters,
                                                      MapDataOperation& operation) {
    std::vector<const InputValue*> species_keys;
    if (!input_array(field(parameters.as_table(), "monSpeciesKeys"), species_keys) ||
        species_keys.empty())
        return Result<std::monostate>::failure(invalid("map-data species keys are invalid"));
    for (const InputValue* value : species_keys) {
        if (!exact_fields(*value, {"id", "key"}))
            return Result<std::monostate>::failure(
                invalid("map-data species key has invalid fields"));
        MapDataSpeciesKey entry{};
        if (!input_u32(field(value->as_table(), "id"), entry.id) ||
            !input_string(field(value->as_table(), "key"), entry.key) ||
            (!operation.mon_species_keys.empty() &&
             operation.mon_species_keys.back().id >= entry.id))
            return Result<std::monostate>::failure(
                invalid("map-data species keys are not canonical"));
        operation.mon_species_keys.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_flag_music_overrides(const InputValue::Table& policy,
                                                              MapDataAudio& parsed) {
    std::vector<const InputValue*> flag_overrides;
    if (!input_array(field(policy, "flagMusicOverrides"), flag_overrides) || flag_overrides.empty())
        return Result<std::monostate>::failure(
            invalid("map-data flag music overrides are invalid"));
    for (const InputValue* value : flag_overrides) {
        if (!exact_fields(*value, {"map", "flagId", "sequence"}))
            return Result<std::monostate>::failure(
                invalid("map-data flag music override has invalid fields"));
        MapDataFlagOverride entry{};
        if (!input_string(field(value->as_table(), "map"), entry.map) ||
            !input_u32(field(value->as_table(), "flagId"), entry.flag_id) ||
            entry.flag_id > 0xffffU ||
            !input_string(field(value->as_table(), "sequence"), entry.sequence))
            return Result<std::monostate>::failure(
                invalid("map-data flag music override is invalid"));
        parsed.flag_music_overrides.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_traversal_overrides(const InputValue::Table& policy,
                                                             MapDataAudio& parsed) {
    std::vector<const InputValue*> traversal_overrides;
    if (!input_array(field(policy, "traversalOverrides"), traversal_overrides) ||
        traversal_overrides.empty())
        return Result<std::monostate>::failure(invalid("map-data traversal overrides are invalid"));
    for (const InputValue* value : traversal_overrides) {
        if (!value->is_table())
            return Result<std::monostate>::failure(
                invalid("map-data traversal override has invalid fields"));
        const auto& entry_table = value->as_table();
        const InputValue* unless = field(entry_table, "unlessFlagId");
        MapDataTraversalOverride entry{};
        if (!input_string(field(entry_table, "traversal"), entry.traversal) ||
            !input_string(field(entry_table, "sequence"), entry.sequence))
            return Result<std::monostate>::failure(
                invalid("map-data traversal override is invalid"));
        if (unless != nullptr) {
            std::uint32_t flag_id = 0;
            if (!input_u32(unless, flag_id) || flag_id > 0xffffU)
                return Result<std::monostate>::failure(
                    invalid("map-data traversal override is invalid"));
            entry.unless_flag_id = flag_id;
        }
        if ((unless == nullptr && entry_table.keys.size() != 2) ||
            (unless != nullptr && entry_table.keys.size() != 3))
            return Result<std::monostate>::failure(
                invalid("map-data traversal override has invalid fields"));
        parsed.traversal_overrides.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_soundplates(const InputValue::Table& policy,
                                                     MapDataAudio& parsed) {
    std::vector<const InputValue*> soundplates;
    if (!input_array(field(policy, "soundplates"), soundplates) || soundplates.empty())
        return Result<std::monostate>::failure(invalid("map-data soundplates are invalid"));
    for (std::size_t index = 0; index < soundplates.size(); ++index) {
        const InputValue* value = soundplates[index];
        if (!value->is_table())
            return Result<std::monostate>::failure(
                invalid("map-data soundplate has invalid fields"));
        const auto& entry_table = value->as_table();
        const InputValue* disable = field(entry_table, "disableWhen");
        const InputValue* use_field_music_bank = field(entry_table, "useFieldMusicBank");
        MapDataSoundplate entry{};
        std::vector<const InputValue*> ambient;
        if (!input_u32(field(entry_table, "soundId"), entry.sound_id) || entry.sound_id != index ||
            !input_string(field(entry_table, "sequence"), entry.sequence) ||
            use_field_music_bank == nullptr || !use_field_music_bank->is_boolean() ||
            !input_array(field(entry_table, "ambientLevels"), ambient) || ambient.size() != 3U)
            return Result<std::monostate>::failure(invalid("map-data soundplate is invalid"));
        entry.use_field_music_bank = use_field_music_bank->as_boolean();
        for (std::size_t level = 0; level < 3U; ++level) {
            if (!input_u32(ambient[level], entry.ambient_levels[level]) ||
                entry.ambient_levels[level] > 127U)
                return Result<std::monostate>::failure(
                    invalid("map-data soundplate ambient level is invalid"));
        }
        if (disable != nullptr) {
            if (!disable->is_table())
                return Result<std::monostate>::failure(
                    invalid("map-data soundplate disable rule has invalid fields"));
            const auto& rule = disable->as_table();
            MapDataSoundDisable disable_rule{};
            const InputValue* map = field(rule, "map");
            if (!input_u32(field(rule, "flagId"), disable_rule.flag_id) ||
                disable_rule.flag_id > 0xffffU ||
                (map != nullptr && !input_string(map, disable_rule.map.emplace())) ||
                (map == nullptr && rule.keys.size() != 1) ||
                (map != nullptr && rule.keys.size() != 2))
                return Result<std::monostate>::failure(
                    invalid("map-data soundplate disable rule is invalid"));
            entry.disable_when = std::move(disable_rule);
        }
        if ((disable == nullptr && entry_table.keys.size() != 4) ||
            (disable != nullptr && entry_table.keys.size() != 5))
            return Result<std::monostate>::failure(
                invalid("map-data soundplate has invalid fields"));
        parsed.soundplates.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_bgm_duck_targets(const InputValue::Table& policy,
                                                          MapDataAudio& parsed) {
    std::vector<const InputValue*> duck_targets;
    if (!input_array(field(policy, "bgmDuckTargets"), duck_targets) || duck_targets.size() != 3U)
        return Result<std::monostate>::failure(invalid("map-data BGM duck targets are invalid"));
    for (std::size_t index = 0; index < 3U; ++index) {
        if (!input_u32(duck_targets[index], parsed.bgm_duck_targets[index]) ||
            parsed.bgm_duck_targets[index] > 127U)
            return Result<std::monostate>::failure(invalid("map-data BGM duck target is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_audio(const InputValue& parameters,
                                               MapDataOperation& operation) {
    const InputValue* audio = field(parameters.as_table(), "audio");
    if (audio == nullptr || !exact_fields(*audio, {"flagMusicOverrides", "traversalOverrides",
                                                   "soundplates", "bgmDuckTargets"}))
        return Result<std::monostate>::failure(invalid("map-data audio policy is invalid"));
    {
        const auto& policy = audio->as_table();
        MapDataAudio parsed{};
        if (auto step = decode_map_flag_music_overrides(policy, parsed); !step)
            return step;
        if (auto step = decode_map_traversal_overrides(policy, parsed); !step)
            return step;
        if (auto step = decode_map_soundplates(policy, parsed); !step)
            return step;
        if (auto step = decode_map_bgm_duck_targets(policy, parsed); !step)
            return step;
        operation.audio = std::move(parsed);
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_rock_tables(const InputValue& parameters,
                                                     MapDataOperation& operation) {
    std::vector<const InputValue*> rock_tables;
    if (!input_array(field(parameters.as_table(), "rockSmashTables"), rock_tables) ||
        rock_tables.size() != 3U)
        return Result<std::monostate>::failure(invalid("map-data rock smash tables are invalid"));
    for (std::size_t index = 0; index < 3U; ++index) {
        const InputValue* value = rock_tables[index];
        if (!exact_fields(*value, {"tableType", "items"}))
            return Result<std::monostate>::failure(
                invalid("map-data rock smash table has invalid fields"));
        MapDataRockSmashTable entry{};
        std::vector<const InputValue*> items;
        if (!input_u32(field(value->as_table(), "tableType"), entry.table_type) ||
            entry.table_type != index || !input_array(field(value->as_table(), "items"), items) ||
            items.size() != 8U)
            return Result<std::monostate>::failure(invalid("map-data rock smash table is invalid"));
        for (std::size_t item = 0; item < 8U; ++item) {
            std::string key;
            if (!items[item]->is_string() || !input_string(items[item], key))
                return Result<std::monostate>::failure(
                    invalid("map-data rock smash item is invalid"));
            entry.items[item] = std::move(key);
        }
        operation.rock_smash_tables.push_back(std::move(entry));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_map_slot_weights(const InputValue& parameters,
                                                      MapDataOperation& operation) {
    std::vector<const InputValue*> slot_weights;
    if (!input_array(field(parameters.as_table(), "headbuttSlotWeights"), slot_weights) ||
        slot_weights.size() != 6U)
        return Result<std::monostate>::failure(
            invalid("map-data headbutt slot weights are invalid"));
    for (std::size_t index = 0; index < 6U; ++index) {
        if (!input_u32(slot_weights[index], operation.headbutt_slot_weights[index]))
            return Result<std::monostate>::failure(
                invalid("map-data headbutt slot weight is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_field_cell_catalog(const InputValue& parameters,
                                                        FieldCellOperation& operation) {
    constexpr std::array<std::string_view, 32> map_fields{"id",
                                                          "symbol",
                                                          "mapCode",
                                                          "wildEncounterMemberId",
                                                          "areaDataMemberId",
                                                          "moveModelBank",
                                                          "worldMapX",
                                                          "worldMapY",
                                                          "matrixMemberId",
                                                          "scriptsMemberId",
                                                          "scriptHeaderMemberId",
                                                          "messageMemberId",
                                                          "dayMusic",
                                                          "nightMusic",
                                                          "eventMemberId",
                                                          "mapSection",
                                                          "mapSectionNativeId",
                                                          "areaIcon",
                                                          "momCallIntroParam",
                                                          "region",
                                                          "weather",
                                                          "mapType",
                                                          "cameraType",
                                                          "followMode",
                                                          "battleBackground",
                                                          "bikeAllowed",
                                                          "runningAllowedUnused",
                                                          "escapeRopeAllowed",
                                                          "flyAllowed",
                                                          "outgoingCalls",
                                                          "incomingCalls",
                                                          "radioSignal"};
    std::vector<const InputValue*> records;
    if (!input_array(field(parameters.as_table(), "mapCatalog"), records) || records.empty())
        return Result<std::monostate>::failure(invalid("field-cell map catalog is invalid"));
    for (const InputValue* value : records) {
        if (!exact_fields(*value, {map_fields[0],  map_fields[1],  map_fields[2],  map_fields[3],
                                   map_fields[4],  map_fields[5],  map_fields[6],  map_fields[7],
                                   map_fields[8],  map_fields[9],  map_fields[10], map_fields[11],
                                   map_fields[12], map_fields[13], map_fields[14], map_fields[15],
                                   map_fields[16], map_fields[17], map_fields[18], map_fields[19],
                                   map_fields[20], map_fields[21], map_fields[22], map_fields[23],
                                   map_fields[24], map_fields[25], map_fields[26], map_fields[27],
                                   map_fields[28], map_fields[29], map_fields[30], map_fields[31]}))
            return Result<std::monostate>::failure(
                invalid("field-cell map catalog record is invalid"));
        const auto& entry = value->as_table();
        constexpr std::array<std::string_view, 16> numeric_fields{"id",
                                                                  "wildEncounterMemberId",
                                                                  "areaDataMemberId",
                                                                  "moveModelBank",
                                                                  "worldMapX",
                                                                  "worldMapY",
                                                                  "matrixMemberId",
                                                                  "scriptsMemberId",
                                                                  "scriptHeaderMemberId",
                                                                  "messageMemberId",
                                                                  "eventMemberId",
                                                                  "mapSectionNativeId",
                                                                  "areaIcon",
                                                                  "momCallIntroParam",
                                                                  "weather",
                                                                  "cameraType"};
        constexpr std::array<std::string_view, 7> boolean_fields{
            "bikeAllowed",   "runningAllowedUnused", "escapeRopeAllowed", "flyAllowed",
            "outgoingCalls", "incomingCalls",        "radioSignal"};
        constexpr std::array<std::string_view, 9> string_fields{
            "symbol", "mapCode", "dayMusic",   "nightMusic",      "mapSection",
            "region", "mapType", "followMode", "battleBackground"};
        for (const auto key : numeric_fields) {
            std::uint32_t ignored = 0;
            if (!input_u32(field(entry, key), ignored))
                return Result<std::monostate>::failure(
                    Error{ErrorCode::invalid_input,
                          "field-cell catalog number is invalid: " + std::string(key)});
        }
        for (const auto key : boolean_fields) {
            const InputValue* member = field(entry, key);
            if (member == nullptr || !member->is_boolean())
                return Result<std::monostate>::failure(
                    invalid("field-cell catalog flag is invalid"));
        }
        for (const auto key : string_fields) {
            std::string ignored;
            if (!input_string(field(entry, key), ignored))
                return Result<std::monostate>::failure(
                    invalid("field-cell catalog string is invalid"));
        }
        SourceMapRecord record{};
        std::uint32_t section_id = 0;
        if (!input_u32(field(entry, "id"), record.id) ||
            !input_string(field(entry, "symbol"), record.symbol) ||
            !input_string(field(entry, "mapCode"), record.map_code) ||
            !input_u32(field(entry, "matrixMemberId"), record.matrix_member_id) ||
            !input_u32(field(entry, "areaDataMemberId"), record.area_data_member_id) ||
            !input_string(field(entry, "mapSection"), record.map_section) ||
            !input_u32(field(entry, "mapSectionNativeId"), section_id) || section_id > 65535 ||
            !input_string(field(entry, "followMode"), record.follow_mode) ||
            (!operation.map_catalog.empty() && operation.map_catalog.back().id >= record.id))
            return Result<std::monostate>::failure(
                invalid("field-cell map catalog is not canonical"));
        record.map_section_native_id = static_cast<std::uint16_t>(section_id);
        operation.map_catalog.push_back(std::move(record));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_field_cell_terminal_models(const InputValue& parameters,
                                                                FieldCellOperation& operation) {
    if (const InputValue* terminal_value = field(parameters.as_table(), "terminalModels")) {
        std::vector<const InputValue*> terminal_values;
        if (!input_array(terminal_value, terminal_values) || terminal_values.empty() ||
            terminal_values.size() > 64U)
            return Result<std::monostate>::failure(
                invalid("field-cell terminal models are invalid"));
        for (const InputValue* row : terminal_values) {
            std::string archive_alias;
            std::uint32_t member_id = 0;
            if (row == nullptr || !exact_fields(*row, {"archiveAlias", "memberId"}) ||
                !input_string(field(row->as_table(), "archiveAlias"), archive_alias) ||
                !input_u32(field(row->as_table(), "memberId"), member_id))
                return Result<std::monostate>::failure(
                    invalid("field-cell terminal models are invalid"));
            // Only interior terminal models stamp field cells; other
            // archives keep their own producer seams.
            if (archive_alias == "interior_build_models")
                operation.terminal_model_members.push_back(member_id);
        }
        if (operation.terminal_model_members.empty() ||
            !std::is_sorted(operation.terminal_model_members.begin(),
                            operation.terminal_model_members.end()) ||
            std::adjacent_find(operation.terminal_model_members.begin(),
                               operation.terminal_model_members.end()) !=
                operation.terminal_model_members.end())
            return Result<std::monostate>::failure(
                invalid("field-cell terminal models are invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_field_cell_extra_bindings(const InputValue& parameters,
                                                               FieldCellOperation& operation) {
    if (const InputValue* bindings_value = field(parameters.as_table(), "extraClipBindings")) {
        std::vector<const InputValue*> binding_values;
        if (!input_array(bindings_value, binding_values) || binding_values.empty() ||
            binding_values.size() > 64U)
            return Result<std::monostate>::failure(
                invalid("field-cell extra clip bindings are invalid"));
        for (const InputValue* row : binding_values) {
            if (row == nullptr ||
                !optional_fields(*row,
                                 {"targetMemberId", "sourceMemberId", "idPrefix", "perRecordIndex",
                                  "firstClipOnly", "interiorOnly"},
                                 {"targetMemberId", "idPrefix"}))
                return Result<std::monostate>::failure(
                    invalid("field-cell extra clip bindings are invalid"));
            FieldCellExtraClipBinding binding{};
            const auto read_bool = [&row](std::string_view name, bool& output) {
                const InputValue* value = field(row->as_table(), name);
                if (value == nullptr)
                    return true;
                if (!value->is_boolean())
                    return false;
                output = value->as_boolean();
                return true;
            };
            if (!input_u32(field(row->as_table(), "targetMemberId"), binding.target_member_id) ||
                !input_string(field(row->as_table(), "idPrefix"), binding.id_prefix) ||
                binding.id_prefix.empty() ||
                !read_bool("perRecordIndex", binding.per_record_index) ||
                !read_bool("firstClipOnly", binding.first_clip_only) ||
                !read_bool("interiorOnly", binding.interior_only))
                return Result<std::monostate>::failure(
                    invalid("field-cell extra clip bindings are invalid"));
            if (const InputValue* source_value = field(row->as_table(), "sourceMemberId")) {
                if (!input_u32(source_value, binding.source_member_id))
                    return Result<std::monostate>::failure(
                        invalid("field-cell extra clip bindings are invalid"));
            } else {
                binding.source_member_id = binding.target_member_id;
            }
            operation.extra_clip_bindings.push_back(std::move(binding));
        }
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_map_data(const InputValue& sources, const InputValue& parameters,
                                  const InputValue& outputs) {
    constexpr std::array<std::string_view, 7> map_data_sources{
        "zoneEvents", "scriptHeaders", "mapMatrices", "landData",
        "areaData",   "rockSmash",     "headbutt"};
    constexpr std::array<std::string_view, 16> map_data_parameters{"mapCatalog",
                                                                   "archives",
                                                                   "trainerRanges",
                                                                   "trainerSightTypes",
                                                                   "transitionEnvironments",
                                                                   "battleBackgrounds",
                                                                   "fieldMovePolicy",
                                                                   "obstacleKinds",
                                                                   "apricorn",
                                                                   "movementTypes",
                                                                   "stdScripts",
                                                                   "monSpeciesKeys",
                                                                   "audio",
                                                                   "rockSmashTables",
                                                                   "headbuttSlotWeights",
                                                                   "fogPresets"};
    if (!exact_fields(sources, map_data_sources) ||
        !exact_fields(parameters, map_data_parameters) ||
        !exact_fields(outputs, {"field", "dependencies", "marker"}))
        return Result<Operation>::failure(invalid("map-data profile bindings are invalid"));
    MapDataOperation operation{};
    for (std::size_t index = 0; index < map_data_sources.size(); ++index) {
        if (!input_source_path(field(sources.as_table(), map_data_sources[index]),
                               operation.source_paths[index]))
            return Result<Operation>::failure(invalid("map-data source path is invalid"));
    }
    if (auto step = decode_map_catalog_records(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!decode_fog_presets(field(parameters.as_table(), "fogPresets"), operation.fog_presets))
        return Result<Operation>::failure(invalid("map-data fog presets are invalid"));
    if (auto step = decode_map_archives(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_trainer_ranges(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_sight_types(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_environments(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_backgrounds(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_move_policy(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_obstacles(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_apricorn(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_movements(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_std_scripts(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_species_keys(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_audio(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_rock_tables(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_map_slot_weights(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!read_map_data_id_output(outputs, "field", "/field.lua", operation.field) ||
        !read_map_data_id_output(outputs, "dependencies", "/dependencies.lua",
                                 operation.dependencies) ||
        !read_map_data_id_output(outputs, "marker", "/complete", operation.marker))
        return Result<Operation>::failure(invalid("map-data output bindings are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_field_cell(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    constexpr std::array<std::string_view, 13> source_names{
        "mapMatrices",         "areaData",
        "areaBuildConfig",     "landData",
        "mapTextures",         "buildingTextures",
        "interiorBuildModels", "interiorBuildAnimList",
        "exteriorBuildModels", "exteriorBuildAnimList",
        "buildAnim",           "fieldTextureAnimations",
        "fieldAreaTextureSrt"};
    if (!exact_fields(sources, {source_names[0], source_names[1], source_names[2], source_names[3],
                                source_names[4], source_names[5], source_names[6], source_names[7],
                                source_names[8], source_names[9], source_names[10],
                                source_names[11], source_names[12]}) ||
        !optional_fields(parameters,
                         {"mapCatalog", "starterLab", "terminalModels", "extraClipBindings"},
                         {"mapCatalog"}) ||
        !exact_fields(outputs, {"cell", "collision", "terrain", "dependencies", "marker",
                                "modelBank", "textureBank", "model"}))
        return Result<Operation>::failure(invalid("field-cell profile bindings are invalid"));
    FieldCellOperation operation{};
    for (std::size_t index = 0; index < source_names.size(); ++index) {
        const InputValue* source = field(sources.as_table(), source_names[index]);
        if (!input_source_path(source, operation.source_paths[index]))
            return Result<Operation>::failure(invalid("field-cell source path is invalid"));
    }
    if (auto step = decode_field_cell_catalog(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (!decode_starter_lab(field(parameters.as_table(), "starterLab"), operation.starter_lab))
        return Result<Operation>::failure(invalid("field-cell starterLab selection is invalid"));
    if (auto step = decode_field_cell_terminal_models(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_field_cell_extra_bindings(parameters, operation); !step)
        return Result<Operation>::failure(step.error());

    std::string cell_output_directory;
    if (!read_field_cell_output(outputs, "cell", "/cell.lua", operation.cell,
                                cell_output_directory) ||
        !read_field_cell_output(outputs, "collision", "/collision.g4collision", operation.collision,
                                cell_output_directory) ||
        !read_field_cell_output(outputs, "terrain", "/terrain.lua", operation.terrain,
                                cell_output_directory) ||
        !read_field_cell_output(outputs, "dependencies", "/dependencies.lua",
                                operation.dependencies, cell_output_directory) ||
        !read_field_cell_output(outputs, "marker", "/complete", operation.marker,
                                cell_output_directory))
        return Result<Operation>::failure(invalid("field-cell file outputs are invalid"));
    if (!read_field_cell_key(outputs, "modelBank", operation.model_directory,
                             operation.model_suffix) ||
        !read_field_cell_key(outputs, "textureBank", operation.texture_bank_directory,
                             operation.texture_bank_suffix) ||
        !read_field_cell_key(outputs, "model", operation.model_descriptor_directory,
                             operation.model_descriptor_suffix))
        return Result<Operation>::failure(invalid("field-cell key outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<OperationSelector> validate_field_cell_selector(const InputValue& selector) {
    SourceCellSelector cell{};
    if (!exact_fields(selector, {"matrixMemberId", "index"}) ||
        !input_u32(field(selector.as_table(), "matrixMemberId"), cell.matrix_member_id) ||
        !input_u32(field(selector.as_table(), "index"), cell.index))
        return Result<OperationSelector>::failure(invalid("field-cell selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{cell});
}

Result<OperationSelector> validate_map_selector(const Operation& operation,
                                                const InputValue& selector) {
    const auto& map_operation = std::get<MapOperation>(operation);
    MapSelector selected{};
    if (!exact_fields(selector, {"mapId"}) ||
        !input_u32(field(selector.as_table(), "mapId"), selected.map_id))
        return Result<OperationSelector>::failure(invalid("map selector is invalid"));
    bool found = false;
    for (const MapCatalogRecord& record : map_operation.map_catalog) {
        if (record.id == selected.map_id) {
            found = true;
            break;
        }
    }
    if (!found)
        return Result<OperationSelector>::failure(
            invalid("map selector is absent from its profile"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<OperationSelector> validate_map_data_selector(const Operation& operation,
                                                     const InputValue& selector) {
    const auto& map_data = std::get<MapDataOperation>(operation);
    MapSelector selected{};
    if (!exact_fields(selector, {"mapId"}) ||
        !input_u32(field(selector.as_table(), "mapId"), selected.map_id))
        return Result<OperationSelector>::failure(invalid("map-data selector is invalid"));
    const std::vector<MapCatalogRecord>* map_catalog = &map_data.map_catalog;
    bool found = false;
    for (const MapCatalogRecord& record : *map_catalog) {
        if (record.id == selected.map_id) {
            found = true;
            break;
        }
    }
    if (!found)
        return Result<OperationSelector>::failure(
            invalid("map-data selector is absent from its profile"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<std::monostate> validate_field_cell_selected_result(const OperationSelector& selector,
                                                           const OperationResult& result) {
    const auto* selected_cell = std::get_if<SourceCellSelector>(&selector);
    const auto* result_cell = std::get_if<FieldCellResult>(&result);
    if (selected_cell == nullptr || result_cell == nullptr ||
        result_cell->matrix_member_id != selected_cell->matrix_member_id ||
        result_cell->index != selected_cell->index)
        return Result<std::monostate>::failure(
            invalid("field-cell result does not match its selector"));
    return validate_field_cell_result(*result_cell);
}

Result<std::monostate> validate_map_data_selected_result(const Operation& operation,
                                                         const OperationSelector& selector,
                                                         const OperationResult& result) {
    const auto& map_data = std::get<MapDataOperation>(operation);
    const auto* selected = std::get_if<MapSelector>(&selector);
    if (selected == nullptr || !std::holds_alternative<std::monostate>(result))
        return Result<std::monostate>::failure(
            invalid("map-data result does not match its selector"));
    const std::vector<MapCatalogRecord>* map_catalog = &map_data.map_catalog;
    bool found = false;
    for (const MapCatalogRecord& record : *map_catalog) {
        if (record.id == selected->map_id) {
            found = true;
            break;
        }
    }
    if (!found)
        return Result<std::monostate>::failure(
            invalid("map-data selector is absent from its profile"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_map_selected_result(const Operation& operation,
                                                    const OperationSelector& selector,
                                                    const OperationResult& result) {
    if (!std::holds_alternative<MapSelector>(selector))
        return Result<std::monostate>::failure(invalid("map selector is required"));
    return validate_operation_result(operation, result);
}

Result<std::monostate>
validate_field_cell_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths) {
    const auto* cell = std::get_if<FieldCellResult>(&result);
    if (cell == nullptr)
        return Result<std::monostate>::success();
    auto valid = validate_field_cell_result(*cell);
    if (!valid)
        return valid;
    std::set<std::string> outputs(output_paths.begin(), output_paths.end());
    std::set<std::string> required{
        "data/generated/field/cells/" + std::to_string(cell->matrix_member_id) + "/" +
            std::to_string(cell->index) + "/cell.lua",
        cell->collision.file,
        cell->terrain.file,
    };
    for (const FieldCellBatch& batch : cell->batches)
        required.insert(batch.geometry.file);
    const auto add_texture = [&required](const FieldCellTexture& texture) {
        if (const auto* path = std::get_if<std::string>(&texture))
            required.insert(*path);
        else
            required.insert(std::get<FieldCellTextureReference>(texture).file);
    };
    for (const FieldCellMaterial& material : cell->materials) {
        if (material.texture)
            add_texture(*material.texture);
        if (material.texture_swap) {
            for (const FieldCellTextureSwapStep& step : material.texture_swap->steps)
                add_texture(step.texture);
        }
    }
    for (const std::string& path : required) {
        if (!outputs.contains(path))
            return Result<std::monostate>::failure(
                invalid("field-cell result references an uncommitted file"));
    }
    return Result<std::monostate>::success();
}
namespace {
Result<std::string> encode_field_cell_index(const SourceInventory& inventory) {
    std::vector<LiteralValue> matrices;
    matrices.reserve(inventory.cell_index.size());
    for (const SourceCellMatrix& matrix : inventory.cell_index) {
        std::vector<LiteralValue> cells;
        cells.reserve(matrix.cells.size());
        const auto cell_record = [](const SourceCellDescriptor& cell) {
            std::vector<std::pair<std::string, LiteralValue>> fields{
                {"matrixMemberId", literal_number(cell.selector.matrix_member_id)},
                {"index", literal_number(cell.selector.index)},
                {"x", literal_number(cell.x)},
                {"z", literal_number(cell.z)},
                {"mapHeaderId", literal_number(cell.map_header_id)},
                {"altitude", literal_number(cell.altitude)},
                {"landDataMemberId", literal_number(cell.land_data_member_id)},
                {"areaDataMemberId", literal_number(cell.area_data_member_id)},
                {"file", literal_string("data/generated/field/cells/" +
                                        std::to_string(cell.selector.matrix_member_id) + "/" +
                                        std::to_string(cell.selector.index) + "/cell.lua")}};
            if (cell.headerless)
                fields.emplace_back("headerless", literal_boolean(true));
            if (cell.area_type)
                fields.emplace_back("areaType", literal_number(*cell.area_type));
            return literal_record(std::move(fields));
        };
        for (const SourceCellDescriptor& cell : matrix.cells)
            cells.push_back(cell_record(cell));
        std::vector<std::pair<std::string, LiteralValue>> matrix_fields{
            {"matrixMemberId", literal_number(matrix.matrix_member_id)},
            {"width", literal_number(matrix.width)},
            {"height", literal_number(matrix.height)},
            {"cells", literal_array(std::move(cells))}};
        if (!matrix.safari_variants.empty()) {
            std::vector<LiteralValue> variants;
            variants.reserve(matrix.safari_variants.size());
            for (const SourceCellDescriptor& variant : matrix.safari_variants)
                variants.push_back(cell_record(variant));
            matrix_fields.emplace_back("safariVariants", literal_array(std::move(variants)));
        }
        matrices.push_back(literal_record(std::move(matrix_fields)));
    }
    auto literal = literal_record({{"schema", literal_string("g4-field-cell-index-v3")},
                                   {"matrices", literal_array(std::move(matrices))}});
    return codec::encode_lua_data(literal);
}

Result<std::string>
encode_world_catalog(const WorldCatalogOperation& operation, const rom::SourceOwner& source,
                     const std::shared_ptr<storage::ByteAccounting>& accounting) {
    std::map<std::uint32_t, map::MapMatrix> matrices;
    std::vector<LiteralValue> maps;
    std::vector<LiteralValue> excluded;
    std::vector<std::pair<std::uint32_t, LiteralValue>> by_id;
    std::vector<std::pair<std::string, LiteralValue>> by_symbol;
    maps.reserve(operation.map_catalog.size());
    by_id.reserve(operation.map_catalog.size());
    by_symbol.reserve(operation.map_catalog.size());
    for (const SourceMapRecord& record : operation.map_catalog) {
        auto found = matrices.find(record.matrix_member_id);
        if (found == matrices.end()) {
            auto member = rom::read_narc_member(source, operation.map_matrices_path,
                                                record.matrix_member_id, accounting);
            if (!member)
                return Result<std::string>::failure(member.error());
            auto decoded = map::decode_map_matrix(member.value()->bytes(), record.id);
            if (!decoded)
                return Result<std::string>::failure(decoded.error());
            found = matrices.emplace(record.matrix_member_id, std::move(decoded).value()).first;
        }
        const map::MapMatrix& matrix = found->second;
        std::vector<std::size_t> matching;
        for (std::size_t index = 0; index < matrix.cells.size(); ++index)
            if (!matrix.has_headers || matrix.cells[index].map_header_id == record.id)
                matching.push_back(index);
        const char* reason = nullptr;
        std::size_t chosen = 0;
        if (record.id == 0) {
            reason = "default_header_filler";
        } else if (matching.empty()) {
            reason = "no_matching_cell";
        } else {
            std::vector<const map::MatrixCell*> pool;
            pool.reserve(matching.size());
            for (const std::size_t index : matching)
                pool.push_back(&matrix.cells[index]);
            const map::MatrixCell* selected =
                map::select_representative_cell_ptr<map::MatrixCell>(pool);
            assert(selected != nullptr);
            chosen = selected->index;
        }
        if (reason != nullptr) {
            excluded.push_back(literal_record(
                {{"id", literal_number(record.id)},
                 {"symbol", literal_string(record.symbol)},
                 {"reason", literal_string(reason)},
                 {"matchCount", literal_number(static_cast<std::uint32_t>(matching.size()))}}));
            continue;
        }
        const std::uint32_t x = static_cast<std::uint32_t>(chosen % matrix.width);
        const std::uint32_t z = static_cast<std::uint32_t>(chosen / matrix.width);
        const std::size_t array_index = maps.size() + 1;
        maps.push_back(literal_record(
            {{"id", literal_number(record.id)},
             {"symbol", literal_string(record.symbol)},
             {"mapCode", literal_string(record.map_code)},
             {"mapSection", literal_string(record.map_section)},
             {"mapSectionNativeId",
              literal_number(static_cast<std::uint32_t>(record.map_section_native_id))},
             {"followMode", literal_string(record.follow_mode)},
             {"outgoingCalls", literal_boolean(record.outgoing_calls)},
             {"incomingCalls", literal_boolean(record.incoming_calls)},
             {"momCallIntroParam", literal_number(record.mom_call_intro_param)},
             {"width", literal_number(matrix.width)},
             {"height", literal_number(matrix.height)},
             {"matrix",
              literal_record(
                  {{"memberId", literal_number(record.matrix_member_id)},
                   {"x", literal_number(x)},
                   {"z", literal_number(z)},
                   {"index", literal_number(static_cast<std::uint32_t>(chosen))},
                   {"landDataMemberId", literal_number(matrix.cells[chosen].land_data_member_id)},
                   {"selection", literal_string(matching.size() == 1 ? "unique_cell"
                                                                     : "matching_region_centroid")},
                   {"matchCount", literal_number(static_cast<std::uint32_t>(matching.size()))}})},
             {"worldOriginX", literal_number(static_cast<double>(x) * 32.0)},
             {"worldOriginZ", literal_number(static_cast<double>(z) * 32.0)}}));
        by_id.emplace_back(record.id, literal_number(static_cast<std::uint32_t>(array_index)));
        by_symbol.emplace_back(record.symbol, literal_number(record.id));
    }
    auto manifest = literal_record(
        {{"schema", literal_string("g4-world-v2")},
         {"maps", literal_array(std::move(maps))},
         {"byId", literal_numeric_record(std::move(by_id))},
         {"bySymbol", literal_record(std::move(by_symbol))},
         {"analysis",
          literal_record({{"mapHeaderCount", literal_number(static_cast<std::uint32_t>(
                                                 operation.map_catalog.size()))},
                          {"renderableCount", literal_number(static_cast<std::uint32_t>(
                                                  operation.map_catalog.size() - excluded.size()))},
                          {"excluded", literal_array(std::move(excluded))},
                          {"compileExcluded", literal_array({})}})}});
    return codec::encode_lua_data(manifest);
}

} // namespace

Result<PreparedArtifact> execute_field_cell_index(const FieldCellIndexOperation& index_operation,
                                                  OperationExecutionContext context) {
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (const auto* source_inventory = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("field-cell index has ambiguous source-plan dependencies"));
            inventory = source_inventory;
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("field-cell index requires a source-plan dependency result"));
    std::vector<std::uint32_t> expected_matrices;
    expected_matrices.reserve(index_operation.map_catalog.size());
    for (const SourceMapRecord& map : index_operation.map_catalog)
        expected_matrices.push_back(map.matrix_member_id);
    std::sort(expected_matrices.begin(), expected_matrices.end());
    expected_matrices.erase(std::unique(expected_matrices.begin(), expected_matrices.end()),
                            expected_matrices.end());
    std::vector<std::uint32_t> actual_matrices;
    actual_matrices.reserve(inventory->cell_index.size());
    for (const SourceCellMatrix& matrix : inventory->cell_index)
        actual_matrices.push_back(matrix.matrix_member_id);
    if (actual_matrices != expected_matrices)
        return Result<PreparedArtifact>::failure(
            invalid("field-cell index dependency matrices disagree with its profile"));
    auto source = encode_field_cell_index(*inventory);
    if (!source)
        return Result<PreparedArtifact>::failure(source.error());
    auto logical = make_buffer(source.value(), context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({index_operation.output.path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), OperationResult{}});
}

Result<PreparedArtifact> execute_world_catalog(const WorldCatalogOperation& world_operation,
                                               OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("world catalog requires a verified ROM"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (const auto* source_inventory = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("world catalog has ambiguous source-plan dependencies"));
            inventory = source_inventory;
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("world catalog requires a source-plan dependency result"));
    std::vector<std::uint32_t> expected_ids;
    expected_ids.reserve(world_operation.map_catalog.size());
    for (const SourceMapRecord& map : world_operation.map_catalog)
        expected_ids.push_back(map.id);
    std::vector<std::uint32_t> actual_ids = inventory->map_ids;
    for (const SourceExcludedMap& map : inventory->excluded_maps)
        actual_ids.push_back(map.map_id);
    std::sort(actual_ids.begin(), actual_ids.end());
    if (actual_ids != expected_ids)
        return Result<PreparedArtifact>::failure(
            invalid("world catalog dependency map identities disagree with its profile"));
    auto source = encode_world_catalog(world_operation, context.source_owner, context.accounting);
    if (!source)
        return Result<PreparedArtifact>::failure(source.error());
    auto logical = make_buffer(source.value(), context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({world_operation.output.path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), OperationResult{}});
}

TextureSwapPack synthetic_texture_swap_pack(const nitro::g3d::TexturePack& replacement_pack,
                                            const nitro::g3d::TexturePack& base_pack,
                                            const nitro::g3d::PaletteRecord& base_palette) {
    TextureSwapPack swap;
    swap.pack = replacement_pack;
    swap.source_bytes.reserve(replacement_pack.source.size() + base_pack.source.size());
    swap.source_bytes.insert(swap.source_bytes.end(), replacement_pack.source.begin(),
                             replacement_pack.source.end());
    swap.source_bytes.insert(swap.source_bytes.end(), base_pack.source.begin(),
                             base_pack.source.end());
    swap.pack.source =
        std::span<const std::byte>(swap.source_bytes.data(), swap.source_bytes.size());
    swap.pack.palette_data_offset = base_pack.palette_data_offset + replacement_pack.source.size();
    swap.pack.palette_data_end = base_pack.palette_data_end + replacement_pack.source.size();
    nitro::g3d::PaletteRecord shifted = base_palette;
    shifted.data_absolute += replacement_pack.source.size();
    swap.pack.palettes = {shifted};
    return swap;
}

namespace {
struct FieldCellSource final {
    SourceCellDescriptor descriptor;
    map::AreaData area;
    map::LandData land;
    map::BdhcData terrain;
    storage::ImmutableBuffer map_texture_source;
    nitro::g3d::TexturePack map_textures;
};

struct BuiltBuildingModel final {
    std::uint32_t member_id;
    std::string key;
    std::string descriptor_path;
    std::vector<std::byte> descriptor_bytes;
    std::string source_sha1;
    std::map<std::string, std::vector<std::byte>> model_banks;
    std::map<std::string, std::string> texture_banks;
};

Result<BuiltBuildingModel> compile_static_building_model(
    const FieldCellOperation& operation, const FieldCellSource& source_cell,
    const map::BuildingPlacement& placement, const rom::SourceOwner& source,
    const std::shared_ptr<storage::ByteAccounting>& accounting) {
    const std::uint32_t member_id = placement.model_member_id;
    const model::BuildingArchives archives{"",
                                           "",
                                           "",
                                           operation.source_paths[2],
                                           operation.source_paths[5],
                                           operation.source_paths[6],
                                           operation.source_paths[7],
                                           operation.source_paths[8],
                                           operation.source_paths[9],
                                           operation.source_paths[10],
                                           {},
                                           {},
                                           {},
                                           {},
                                           false};
    // HGSS instantiates only the props the area's build config lists;
    // a placement of any other model draws model 0, the dummy box,
    // bound to its own embedded TEX0 (dummy substitution, never an
    // error). The placement keeps its own member id for cell binding.
    auto config_member = rom::read_narc_member(
        source, archives.area_build_config, source_cell.area.building_texture_pack_id, accounting);
    if (!config_member)
        return Result<BuiltBuildingModel>::failure(config_member.error());
    const auto config_bytes = config_member.value()->bytes();
    const codec::Reader config(config_bytes);
    const auto count = config.u16le(0);
    if (!count || count.value() > (config_bytes.size() - 2U) / 2U)
        return Result<BuiltBuildingModel>::failure(
            Error{ErrorCode::invalid_input, "area build config is malformed"});
    bool loaded = false;
    for (std::uint32_t index = 0; index < count.value(); ++index) {
        const auto configured = config.u16le(2U + index * 2U);
        if (!configured)
            return Result<BuiltBuildingModel>::failure(configured.error());
        loaded |= configured.value() == member_id;
    }
    const std::uint32_t effective_member_id = loaded ? member_id : 0U;
    std::vector<model::BuildingExtraClipBinding> extra_bindings;
    extra_bindings.reserve(operation.extra_clip_bindings.size());
    for (const FieldCellExtraClipBinding& binding : operation.extra_clip_bindings) {
        extra_bindings.push_back(model::BuildingExtraClipBinding{
            binding.target_member_id, binding.source_member_id, binding.id_prefix,
            binding.per_record_index, binding.first_clip_only, binding.interior_only});
    }
    auto compiled = model::compile_building_model(
        source, archives, source_cell.area, &source_cell.land, effective_member_id, std::nullopt,
        false, operation.model_directory, operation.model_suffix, operation.texture_bank_directory,
        operation.texture_bank_suffix, accounting, extra_bindings);
    if (!compiled)
        return Result<BuiltBuildingModel>::failure(compiled.error());
    auto& static_projection = compiled.value().static_projection;
    if (!static_projection) {
        // Animated buildings compile to dynamic descriptors (the Lua
        // DynamicModelCompiler path); the identity key and banks come
        // straight from the compiled core.
        auto encoded_dynamic = codec::encode_lua_data(compiled.value().descriptor);
        if (!encoded_dynamic)
            return Result<BuiltBuildingModel>::failure(encoded_dynamic.error());
        const std::string dynamic_path = operation.model_descriptor_directory + [&] {
            std::string safe = compiled.value().identity_key;
            std::replace(safe.begin(), safe.end(), ':', '_');
            return safe;
        }() + operation.model_descriptor_suffix;
        const auto encoded_span = std::as_bytes(
            std::span(encoded_dynamic.value().data(), encoded_dynamic.value().size()));
        return Result<BuiltBuildingModel>::success(BuiltBuildingModel{
            member_id, compiled.value().identity_key, dynamic_path,
            std::vector<std::byte>(encoded_span.begin(), encoded_span.end()),
            compiled.value().model_sha1, std::move(compiled.value().geometry_banks),
            std::move(compiled.value().texture_banks)});
    }
    const bool outdoor = source_cell.area.area_type_raw == 1;
    auto projection = Result<model::StaticModelProjection>::success(std::move(*static_projection));
    const std::string source_sha1 = compiled.value().model_sha1;
    std::vector<LiteralValue> batches;
    batches.reserve(projection.value().batches.size());
    for (const FieldCellBatch& batch : projection.value().batches)
        batches.push_back(model::static_model_batch(batch));
    std::vector<LiteralValue> materials;
    materials.reserve(projection.value().materials.size());
    for (const FieldCellMaterial& material : projection.value().materials)
        materials.push_back(model::static_model_material(material, false));
    LiteralValue batch_values = literal_array(std::move(batches));
    LiteralValue material_values = literal_array(std::move(materials));
    LiteralValue identity = literal_record({{"schema", literal_string("g4-model-v7")},
                                            {"memberId", literal_number(member_id)},
                                            {"kind", literal_string("static")},
                                            {"batches", batch_values},
                                            {"materials", material_values}});
    auto identity_key =
        model::building_model_key(outdoor ? "outdoor" : "indoor", member_id, identity);
    if (!identity_key)
        return Result<BuiltBuildingModel>::failure(identity_key.error());
    const std::string key = std::move(identity_key).value();
    auto encoded_descriptor =
        codec::encode_lua_data(literal_record({{"schema", literal_string("g4-model-v7")},
                                               {"key", literal_string(key)},
                                               {"memberId", literal_number(member_id)},
                                               {"kind", literal_string("static")},
                                               {"batches", std::move(batch_values)},
                                               {"materials", std::move(material_values)}}));
    if (!encoded_descriptor)
        return Result<BuiltBuildingModel>::failure(encoded_descriptor.error());
    const auto encoded_span = std::as_bytes(
        std::span(encoded_descriptor.value().data(), encoded_descriptor.value().size()));
    const std::string path = operation.model_descriptor_directory + [&key] {
        std::string safe = key;
        std::replace(safe.begin(), safe.end(), ':', '_');
        return safe;
    }() + operation.model_descriptor_suffix;
    return Result<BuiltBuildingModel>::success(BuiltBuildingModel{
        member_id, key, path, std::vector<std::byte>(encoded_span.begin(), encoded_span.end()),
        source_sha1, std::move(projection.value().model_banks),
        std::move(projection.value().texture_banks)});
}

LiteralValue literal_field_cell_batch(const FieldCellBatch& batch) {
    return model::static_model_batch(batch);
}

LiteralValue literal_field_cell_material(const FieldCellMaterial& material) {
    return model::static_model_material(material, true);
}

LiteralValue literal_field_cell_animation_channel(const FieldCellAnimationChannel& channel) {
    if (const auto* constant = std::get_if<std::int64_t>(&channel.source))
        return literal_record(
            {{"source", literal_string("constant")}, {"value", literal_number(*constant)}});
    const auto& curve = std::get<FieldCellAnimationChannelCurve>(channel.source);
    std::vector<LiteralValue> keys;
    keys.reserve(curve.keys.size());
    for (std::int64_t key : curve.keys)
        keys.push_back(literal_number(key));
    return literal_record({{"source", literal_string("curve")},
                           {"rate", literal_number(static_cast<std::uint32_t>(curve.rate))},
                           {"limit", literal_number(curve.limit)},
                           {"storage", literal_string(curve.storage)},
                           {"keys", literal_array(std::move(keys))}});
}

LiteralValue literal_field_cell_animation_clip(const FieldCellTextureSrtClip& clip) {
    std::vector<LiteralValue> tracks;
    tracks.reserve(clip.tracks.size());
    for (const FieldCellAnimationTrack& track : clip.tracks)
        tracks.push_back(literal_record({{"target", literal_string(track.target)},
                                         {"targetIndex", literal_number(track.target_index)}}));
    std::vector<LiteralValue> targets;
    targets.reserve(clip.targets.size());
    for (const FieldCellAnimationTarget& target : clip.targets)
        targets.push_back(literal_record(
            {{"name", literal_string(target.name)},
             {"index", literal_number(target.index)},
             {"channels",
              literal_record(
                  {{"transS", literal_field_cell_animation_channel(target.channels.trans_s)},
                   {"transT", literal_field_cell_animation_channel(target.channels.trans_t)},
                   {"rot", literal_field_cell_animation_channel(target.channels.rot)},
                   {"scaleS", literal_field_cell_animation_channel(target.channels.scale_s)},
                   {"scaleT", literal_field_cell_animation_channel(target.channels.scale_t)}})}}));
    std::vector<LiteralValue> semantic_names;
    semantic_names.reserve(clip.semantic_names.size());
    for (const std::string& name : clip.semantic_names)
        semantic_names.push_back(literal_string(name));
    return literal_record(
        {{"id", literal_string(clip.id)},
         {"name", literal_string(clip.name)},
         {"category", literal_string(clip.category)},
         {"kind", literal_string(clip.kind)},
         {"frameCount", literal_number(clip.frame_count)},
         {"tracks", literal_array(std::move(tracks))},
         {"semanticNames", literal_array(std::move(semantic_names))},
         {"compiled", literal_record({{"targets", literal_array(std::move(targets))}})}});
}

LiteralValue literal_field_cell_result(const FieldCellResult& cell) {
    std::vector<LiteralValue> batches;
    batches.reserve(cell.batches.size());
    for (const FieldCellBatch& batch : cell.batches)
        batches.push_back(literal_field_cell_batch(batch));
    std::vector<LiteralValue> materials;
    materials.reserve(cell.materials.size());
    for (const FieldCellMaterial& material : cell.materials)
        materials.push_back(literal_field_cell_material(material));
    std::vector<LiteralValue> buildings;
    buildings.reserve(cell.building_instances.size());
    for (const FieldCellBuildingInstance& building : cell.building_instances) {
        std::vector<LiteralValue> transform;
        transform.reserve(building.transform.size());
        for (double value : building.transform)
            transform.push_back(literal_number(value));
        std::vector<std::pair<std::string, LiteralValue>> building_fields{
            {"placementIndex", literal_number(building.placement_index)},
            {"modelKey", literal_string(building.model_key)},
            {"transform", literal_array(std::move(transform))}};
        if (building.semantic_role)
            building_fields.emplace_back("semanticRole", literal_string(*building.semantic_role));
        buildings.push_back(literal_record(std::move(building_fields)));
    }
    std::vector<std::pair<std::uint32_t, LiteralValue>> model_keys;
    model_keys.reserve(cell.model_key_of.size());
    for (const auto& [member_id, key] : cell.model_key_of)
        model_keys.emplace_back(member_id, literal_string(key));
    LiteralValue texture_srt = literal_boolean(false);
    if (const auto* clip =
            std::get_if<FieldCellTextureSrtClip>(&cell.terrain_animations.texture_srt))
        texture_srt = literal_field_cell_animation_clip(*clip);
    auto terrain_animation = literal_record({{"textureSrt", std::move(texture_srt)}});
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"schema", literal_string(cell.schema)},
        {"matrixMemberId", literal_number(cell.matrix_member_id)},
        {"index", literal_number(cell.index)},
        {"x", literal_number(cell.x)},
        {"z", literal_number(cell.z)},
        {"mapHeaderId", literal_number(cell.map_header_id)}};
    if (cell.headerless)
        fields.emplace_back("headerless", literal_boolean(true));
    fields.insert(
        fields.end(),
        {{"origin", literal_record({{"x", literal_number(cell.origin.x)},
                                    {"y", literal_number(cell.origin.y)},
                                    {"z", literal_number(cell.origin.z)}})},
         {"altitude", literal_number(cell.altitude)},
         {"landDataMemberId", literal_number(cell.land_data_member_id)},
         {"areaDataMemberId", literal_number(cell.area_data_member_id)},
         {"batches", literal_array(std::move(batches))},
         {"materials", literal_array(std::move(materials))},
         {"collision", literal_record({{"width", literal_number(cell.collision.width)},
                                       {"height", literal_number(cell.collision.height)},
                                       {"file", literal_string(cell.collision.file)}})},
         {"terrain", literal_record({{"schema", literal_string(cell.terrain.schema)},
                                     {"file", literal_string(cell.terrain.file)}})},
         {"buildingInstances", literal_array(std::move(buildings))},
         {"terrainAnimations", std::move(terrain_animation)},
         {"calibration",
          literal_record(
              {{"modelExtentTilesX", literal_number(cell.calibration.model_extent_tiles_x)},
               {"modelExtentTilesZ", literal_number(cell.calibration.model_extent_tiles_z)},
               {"posScale", literal_number(cell.calibration.pos_scale)}})},
         {"modelKeyOf", literal_numeric_record(std::move(model_keys))}});
    return literal_record(std::move(fields));
}

LiteralValue literal_bdhc_terrain(const FieldCellSource& source) {
    const map::BdhcData& bdhc = source.terrain;
    const std::vector<LiteralValue> points = [&] {
        std::vector<LiteralValue> values;
        values.reserve(bdhc.points.size());
        for (const auto& point : bdhc.points)
            values.push_back(literal_record(
                {{"id", literal_number(static_cast<std::uint32_t>(point.id))},
                 {"raw0", literal_number(static_cast<std::uint32_t>(point.raw0))},
                 {"x", literal_number(static_cast<double>(point.x))},
                 {"raw4", literal_number(static_cast<std::uint32_t>(point.raw4))},
                 {"z", literal_number(static_cast<double>(point.z))},
                 {"localEdgeX", literal_number(static_cast<double>(point.local_edge_x))},
                 {"localEdgeZ", literal_number(static_cast<double>(point.local_edge_z))}}));
        return values;
    }();
    std::vector<LiteralValue> slopes;
    slopes.reserve(bdhc.slopes.size());
    for (const auto& slope : bdhc.slopes)
        slopes.push_back(
            literal_record({{"id", literal_number(static_cast<std::uint32_t>(slope.id))},
                            {"nxRaw", literal_number(static_cast<double>(slope.nx_raw))},
                            {"nyRaw", literal_number(static_cast<double>(slope.ny_raw))},
                            {"nzRaw", literal_number(static_cast<double>(slope.nz_raw))},
                            {"normal", literal_record({{"x", literal_number(slope.normal[0])},
                                                       {"y", literal_number(slope.normal[1])},
                                                       {"z", literal_number(slope.normal[2])}})}}));
    std::vector<LiteralValue> heights;
    heights.reserve(bdhc.heights.size());
    for (const auto& height : bdhc.heights)
        heights.push_back(
            literal_record({{"id", literal_number(static_cast<std::uint32_t>(height.id))},
                            {"raw", literal_number(static_cast<double>(height.raw))},
                            {"distance", literal_number(height.distance)}}));
    std::vector<LiteralValue> plates;
    plates.reserve(bdhc.plates.size());
    for (const auto& plate : bdhc.plates)
        plates.push_back(literal_record(
            {{"id", literal_number(static_cast<std::uint32_t>(plate.id))},
             {"minPointIndex", literal_number(static_cast<std::uint32_t>(plate.min_point_index))},
             {"maxPointIndex", literal_number(static_cast<std::uint32_t>(plate.max_point_index))},
             {"slopeIndex", literal_number(static_cast<std::uint32_t>(plate.slope_index))},
             {"heightIndex", literal_number(static_cast<std::uint32_t>(plate.height_index))},
             {"minX", literal_number(static_cast<double>(plate.min_x))},
             {"minZ", literal_number(static_cast<double>(plate.min_z))},
             {"maxX", literal_number(static_cast<double>(plate.max_x))},
             {"maxZ", literal_number(static_cast<double>(plate.max_z))},
             {"normal", literal_record({{"x", literal_number(plate.plane.normal[0])},
                                        {"y", literal_number(plate.plane.normal[1])},
                                        {"z", literal_number(plate.plane.normal[2])}})},
             {"distance", literal_number(plate.plane.distance)},
             {"slopeClass", literal_string(plate.slope_class)},
             {"walkable", literal_boolean(plate.walkable)}}));
    std::vector<LiteralValue> strips;
    for (const auto& strip : bdhc.strips) {
        std::vector<LiteralValue> access;
        access.reserve(strip.access_entries.size());
        for (const auto id : strip.access_entries)
            access.push_back(literal_number(static_cast<std::uint32_t>(id)));
        strips.push_back(literal_record(
            {{"id", literal_number(static_cast<std::uint32_t>(strip.id))},
             {"reserved", literal_number(static_cast<std::uint32_t>(strip.reserved))},
             {"maxZ", literal_number(static_cast<double>(strip.max_z))},
             {"accessCount",
              literal_number(static_cast<std::uint32_t>(strip.access_entries.size()))},
             {"accessStart", literal_number(static_cast<std::uint32_t>(strip.access_start))},
             {"accessEntries", literal_array(std::move(access))}}));
    }
    std::vector<LiteralValue> access_entries;
    access_entries.reserve(bdhc.access_entries.size());
    for (const auto id : bdhc.access_entries)
        access_entries.push_back(literal_number(static_cast<std::uint32_t>(id)));
    const auto to_array = [](const std::vector<LiteralValue>& values) {
        return literal_array(values);
    };
    const std::string terrain_hash = codec::sha1_hex(source.land.bdhc_bytes);
    return literal_record(
        {{"schema", literal_string("g4-terrain-surfaces-v1")},
         {"sourceFormat", literal_string("hgss-bdhc-v1")},
         {"source", literal_record({{"landDataMemberId",
                                     literal_number(source.descriptor.land_data_member_id)},
                                    {"bdhcOffset", literal_number(source.land.bdhc_offset)},
                                    {"bdhcSize", literal_number(static_cast<std::uint32_t>(
                                                     source.land.bdhc_bytes.size()))},
                                    {"bdhcSha1", literal_string(terrain_hash)}})},
         {"counts",
          literal_record(
              {{"points", literal_number(static_cast<std::uint32_t>(bdhc.points.size()))},
               {"slopes", literal_number(static_cast<std::uint32_t>(bdhc.slopes.size()))},
               {"heights", literal_number(static_cast<std::uint32_t>(bdhc.heights.size()))},
               {"plates", literal_number(static_cast<std::uint32_t>(bdhc.plates.size()))},
               {"strips", literal_number(static_cast<std::uint32_t>(bdhc.strips.size()))},
               {"accessEntries",
                literal_number(static_cast<std::uint32_t>(bdhc.access_entries.size()))}})},
         {"points", to_array(points)},
         {"slopes", literal_array(std::move(slopes))},
         {"heights", literal_array(std::move(heights))},
         {"plates", literal_array(std::move(plates))},
         {"strips", literal_array(std::move(strips))},
         {"accessEntries", literal_array(std::move(access_entries))}});
}

LiteralValue building_instance_literal(const FieldCellBuildingInstance& building) {
    std::vector<LiteralValue> transform;
    transform.reserve(building.transform.size());
    for (double value : building.transform)
        transform.push_back(literal_number(value));
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"placementIndex", literal_number(building.placement_index)},
        {"modelKey", literal_string(building.model_key)},
        {"transform", literal_array(std::move(transform))}};
    if (building.semantic_role)
        fields.emplace_back("semanticRole", literal_string(*building.semantic_role));
    return literal_record(std::move(fields));
}

LiteralValue cell_identity_literal(const SourceCellDescriptor& descriptor,
                                   std::string_view producer_fingerprint) {
    return literal_record(
        {{"producerFingerprint", literal_string(std::string(producer_fingerprint))},
         {"cacheFormat", literal_string("field-cell-cache-v4")},
         {"indexSchema", literal_string("g4-field-cell-index-v3")},
         {"cellSchema", literal_string("g4-field-cell-v5")},
         {"descriptor",
          literal_record({{"matrixMemberId", literal_number(descriptor.selector.matrix_member_id)},
                          {"index", literal_number(descriptor.selector.index)},
                          {"x", literal_number(descriptor.x)},
                          {"z", literal_number(descriptor.z)},
                          {"mapHeaderId", literal_number(descriptor.map_header_id)},
                          {"altitude", literal_number(descriptor.altitude)},
                          {"landDataMemberId", literal_number(descriptor.land_data_member_id)},
                          {"areaDataMemberId", literal_number(descriptor.area_data_member_id)}})}});
}
Result<FieldCellSource>
read_field_cell_source(const FieldCellOperation& operation, const rom::SourceOwner& source,
                       const SourceCellSelector& selector,
                       const std::vector<DependencyArtifact>& dependencies,
                       const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!source)
        return Result<FieldCellSource>::failure(invalid("field-cell requires a verified ROM"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : dependencies) {
        if (const auto* candidate = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<FieldCellSource>::failure(
                    invalid("field-cell has ambiguous source-plan dependency results"));
            inventory = candidate;
        }
    }
    if (inventory == nullptr)
        return Result<FieldCellSource>::failure(
            invalid("field-cell requires a source-plan dependency result"));
    const auto matrix =
        std::find_if(inventory->cell_index.begin(), inventory->cell_index.end(),
                     [&selector](const SourceCellMatrix& candidate) {
                         return candidate.matrix_member_id == selector.matrix_member_id;
                     });
    if (matrix == inventory->cell_index.end())
        return Result<FieldCellSource>::failure(
            invalid("field-cell matrix is absent from source plan"));
    const auto descriptor = std::find_if(matrix->cells.begin(), matrix->cells.end(),
                                         [&selector](const SourceCellDescriptor& candidate) {
                                             return candidate.selector == selector;
                                         });
    const auto variant_descriptor =
        descriptor == matrix->cells.end()
            ? std::find_if(matrix->safari_variants.begin(), matrix->safari_variants.end(),
                           [&selector](const SourceCellDescriptor& candidate) {
                               return candidate.selector == selector;
                           })
            : matrix->safari_variants.end();
    if (descriptor == matrix->cells.end() && variant_descriptor == matrix->safari_variants.end())
        return Result<FieldCellSource>::failure(
            invalid("field-cell selector is absent from source plan"));
    const bool is_variant = variant_descriptor != matrix->safari_variants.end();
    const SourceCellDescriptor& active_descriptor = is_variant ? *variant_descriptor : *descriptor;
    const auto first_map =
        std::find_if(operation.map_catalog.begin(), operation.map_catalog.end(),
                     [&selector](const SourceMapRecord& candidate) {
                         return candidate.matrix_member_id == selector.matrix_member_id;
                     });
    if (first_map == operation.map_catalog.end())
        return Result<FieldCellSource>::failure(invalid("field-cell matrix has no catalog owner"));
    auto matrix_member = rom::read_narc_member(source, operation.source_paths[0],
                                               selector.matrix_member_id, accounting);
    if (!matrix_member)
        return Result<FieldCellSource>::failure(matrix_member.error());
    auto decoded_matrix = map::decode_map_matrix(matrix_member.value()->bytes(), first_map->id);
    if (!decoded_matrix)
        return Result<FieldCellSource>::failure(decoded_matrix.error());
    const std::uint32_t slot_index =
        is_variant ? active_descriptor.z * decoded_matrix.value().width + active_descriptor.x
                   : selector.index;
    if (slot_index >= decoded_matrix.value().cells.size())
        return Result<FieldCellSource>::failure(
            invalid("field-cell selector is outside the source matrix"));
    const map::MatrixCell& cell = decoded_matrix.value().cells[slot_index];
    if (cell.x != active_descriptor.x || cell.z != active_descriptor.z ||
        cell.map_header_id != active_descriptor.map_header_id ||
        cell.altitude != active_descriptor.altitude ||
        (!is_variant && cell.land_data_member_id != active_descriptor.land_data_member_id) ||
        (!is_variant && cell.index != active_descriptor.selector.index))
        return Result<FieldCellSource>::failure(
            invalid("field-cell source matrix disagrees with the source-plan descriptor"));
    const auto header = std::find_if(operation.map_catalog.begin(), operation.map_catalog.end(),
                                     [&active_descriptor](const SourceMapRecord& candidate) {
                                         return candidate.id == active_descriptor.map_header_id;
                                     });
    if (header == operation.map_catalog.end() ||
        header->area_data_member_id != active_descriptor.area_data_member_id)
        return Result<FieldCellSource>::failure(
            invalid("field-cell source-plan area-data identity disagrees with the profile"));
    auto area_member = rom::read_narc_member(source, operation.source_paths[1],
                                             active_descriptor.area_data_member_id, accounting);
    if (!area_member)
        return Result<FieldCellSource>::failure(area_member.error());
    auto area = map::decode_area_data(area_member.value()->bytes());
    if (!area)
        return Result<FieldCellSource>::failure(area.error());
    auto land_member = rom::read_narc_member(source, operation.source_paths[3],
                                             active_descriptor.land_data_member_id, accounting);
    if (!land_member)
        return Result<FieldCellSource>::failure(land_member.error());
    auto land = map::decode_land_data(land_member.value()->bytes());
    if (!land)
        return Result<FieldCellSource>::failure(land.error());
    auto terrain = map::decode_bdhc(land.value().bdhc_bytes);
    if (!terrain)
        return Result<FieldCellSource>::failure(terrain.error());
    auto texture_member = rom::read_narc_member(source, operation.source_paths[4],
                                                area.value().map_texture_pack_id, accounting);
    if (!texture_member)
        return Result<FieldCellSource>::failure(texture_member.error());
    storage::ImmutableBuffer texture_source = std::move(texture_member).value();
    auto textures = nitro::g3d::decode_btx0(texture_source->bytes());
    if (!textures)
        return Result<FieldCellSource>::failure(textures.error());
    return Result<FieldCellSource>::success(FieldCellSource{
        active_descriptor, std::move(area).value(), std::move(land).value(),
        std::move(terrain).value(), std::move(texture_source), std::move(textures).value()});
}

} // namespace

Result<PreparedArtifact> execute_map_data(const MapDataOperation& map_data_operation,
                                          OperationExecutionContext context) {
    const auto* selected_map = std::get_if<MapSelector>(&context.selector);
    if (selected_map == nullptr)
        return Result<PreparedArtifact>::failure(invalid("map-data selector is required"));
    return field_data::compile_map_data(map_data_operation, context.job, std::move(context.depends),
                                        context.source_owner, context.accounting, *selected_map,
                                        context.producer_fingerprint, context.version_id);
}

struct TextureSwapRecord final {
    std::uint32_t index = 0;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> steps;
};

static Result<std::monostate>
decode_texture_swap_records(const OperationExecutionContext& context,
                            const FieldCellOperation& field_cell_operation,
                            std::map<std::string, TextureSwapRecord>& records_by_name) {
    auto table_member = rom::read_narc_member(
        context.source_owner, field_cell_operation.source_paths[11], 0, context.accounting);
    if (!table_member)
        return Result<std::monostate>::failure(table_member.error());
    const auto table_bytes = table_member.value()->bytes();
    const auto byte_at = [&table_bytes](std::size_t offset) {
        return std::to_integer<unsigned int>(table_bytes[offset]);
    };
    const auto u32_at = [&byte_at](std::size_t offset) {
        return byte_at(offset) | (byte_at(offset + 1U) << 8U) | (byte_at(offset + 2U) << 16U) |
               (byte_at(offset + 3U) << 24U);
    };
    if (table_bytes.size() < 4U)
        return Result<std::monostate>::failure(
            invalid("field texture-animation table is truncated"));
    const std::uint32_t record_count = u32_at(0);
    if (record_count > (table_bytes.size() - 4U) / 52U)
        return Result<std::monostate>::failure(
            invalid("field texture-animation table is truncated"));
    for (std::uint32_t record_index = 0; record_index < record_count; ++record_index) {
        const std::size_t offset = 4U + record_index * 52U;
        std::string name;
        for (std::size_t at = 0; at < 16U; ++at) {
            const char character = static_cast<char>(byte_at(offset + at));
            if (character == '\0')
                break;
            name.push_back(character);
        }
        if (name.empty() || records_by_name.contains(name))
            return Result<std::monostate>::failure(
                invalid("field texture-animation record name is empty or duplicated"));
        TextureSwapRecord record{record_index, {}};
        bool terminated = false;
        for (std::size_t pair = 0; pair < 18U; ++pair) {
            const std::uint32_t texture_index = byte_at(offset + 16U + pair * 2U);
            const std::uint32_t duration = byte_at(offset + 16U + pair * 2U + 1U);
            if (texture_index == 0xffU) {
                terminated = true;
                break;
            }
            record.steps.emplace_back(texture_index, duration);
        }
        if (!terminated || record.steps.empty())
            return Result<std::monostate>::failure(
                invalid("field texture-animation record schedule is malformed"));
        records_by_name.emplace(std::move(name), std::move(record));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> append_texture_swap_steps(
    const FieldCellOperation& field_cell_operation, const nitro::g3d::TexturePack& replacement_pack,
    const nitro::g3d::TexturePack& base_pack, const nitro::g3d::TextureRecord& base_texture,
    const FieldCellTextureReference& reference, const TextureSwapRecord& record,
    FieldCellTextureSwap& swap, model::StaticModelProjection& central_model) {
    for (const auto& [texture_index, duration] : record.steps) {
        const nitro::g3d::TextureRecord* replacement_texture = nullptr;
        for (const nitro::g3d::TextureRecord& candidate : replacement_pack.textures)
            if (candidate.index == texture_index) {
                replacement_texture = &candidate;
                break;
            }
        if (replacement_texture == nullptr)
            return Result<std::monostate>::failure(
                invalid("field texture-animation replacement texture is incompatible"));
        if (replacement_texture->format != base_texture.format ||
            replacement_texture->width != base_texture.width ||
            replacement_texture->height != base_texture.height ||
            replacement_texture->data_size != base_texture.data_size)
            return Result<std::monostate>::failure(
                invalid("field texture-animation replacement texture is incompatible"));
        // Replacement texels decode under the base palette: lay
        // the replacement bytes ahead of the base pack bytes in
        // one synthetic pack source so both offset spaces hold.
        std::optional<std::string_view> palette_name;
        TextureSwapPack swap_pack;
        if (base_texture.format == 7) {
            swap_pack.pack = replacement_pack;
        }
        if (base_texture.format != 7) {
            if (!reference.palette_name)
                return Result<std::monostate>::failure(
                    invalid("field texture-animation base palette is absent"));
            const auto base_palette =
                std::find_if(base_pack.palettes.begin(), base_pack.palettes.end(),
                             [&reference](const nitro::g3d::PaletteRecord& candidate) {
                                 return candidate.name == *reference.palette_name;
                             });
            if (base_palette == base_pack.palettes.end())
                return Result<std::monostate>::failure(
                    invalid("field texture-animation base palette is absent"));
            swap_pack = synthetic_texture_swap_pack(replacement_pack, base_pack, *base_palette);
            palette_name = *reference.palette_name;
        }
        auto decoded =
            nitro::g3d::decode_texture(swap_pack.pack, replacement_texture->name, palette_name);
        if (!decoded)
            return Result<std::monostate>::failure(decoded.error());
        auto encoded =
            model::encode_texture_bank(reference.texture_name, palette_name, decoded.value());
        if (!encoded)
            return Result<std::monostate>::failure(encoded.error());
        const std::string texture_path = field_cell_operation.texture_bank_directory +
                                         encoded.value().key +
                                         field_cell_operation.texture_bank_suffix;
        central_model.texture_banks.try_emplace(texture_path, std::move(encoded.value().bytes));
        swap.steps.push_back(FieldCellTextureSwapStep{
            FieldCellTextureReference{texture_path, reference.texture_name, reference.palette_name},
            duration});
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> apply_field_cell_texture_swaps(
    const FieldCellOperation& field_cell_operation, const OperationExecutionContext& context,
    const FieldCellSource& source_cell, model::StaticModelProjection& central_model) {
    // Terrain texture animation: decode the fldtanime schedule table
    // (member 0 of the field-texture-animations archive) and annotate
    // every central-terrain material whose texture name matches a
    // record with its replacement-texture swap steps. Replacement
    // frames decode their texels from the record's archive member
    // (record index + 1) under the base material's palette.
    std::map<std::string, TextureSwapRecord> records_by_name;
    if (auto step = decode_texture_swap_records(context, field_cell_operation, records_by_name);
        !step)
        return step;
    std::map<std::uint32_t, storage::ImmutableBuffer> replacement_buffers;
    std::map<std::uint32_t, nitro::g3d::TexturePack> replacement_packs;
    for (FieldCellMaterial& material : central_model.materials) {
        if (!material.texture)
            continue;
        const auto* reference = std::get_if<FieldCellTextureReference>(&*material.texture);
        if (reference == nullptr)
            continue;
        const auto record_found = records_by_name.find(reference->texture_name);
        if (record_found == records_by_name.end())
            continue;
        const TextureSwapRecord& record = record_found->second;
        const std::uint32_t replacement_member_id = record.index + 1U;
        if (!replacement_packs.contains(replacement_member_id)) {
            auto member =
                rom::read_narc_member(context.source_owner, field_cell_operation.source_paths[11],
                                      replacement_member_id, context.accounting);
            if (!member)
                return Result<std::monostate>::failure(member.error());
            auto pack = nitro::g3d::decode_btx0(member.value()->bytes());
            if (!pack)
                return Result<std::monostate>::failure(pack.error());
            replacement_buffers.emplace(replacement_member_id, member.value());
            replacement_packs.emplace(replacement_member_id, std::move(pack).value());
        }
        const nitro::g3d::TexturePack& replacement_pack =
            replacement_packs.at(replacement_member_id);
        const nitro::g3d::TexturePack& base_pack = source_cell.map_textures;
        const auto base_texture =
            std::find_if(base_pack.textures.begin(), base_pack.textures.end(),
                         [&reference](const nitro::g3d::TextureRecord& candidate) {
                             return candidate.name == reference->texture_name;
                         });
        if (base_texture == base_pack.textures.end())
            return Result<std::monostate>::failure(
                invalid("field texture-animation base texture is absent"));
        FieldCellTextureSwap swap{reference->texture_name, {}};
        if (auto step =
                append_texture_swap_steps(field_cell_operation, replacement_pack, base_pack,
                                          *base_texture, *reference, record, swap, central_model);
            !step)
            return step;
        material.texture_swap = std::move(swap);
    }
    return Result<std::monostate>::success();
}

Result<std::map<std::uint32_t, BuiltBuildingModel>> static compile_field_cell_buildings(
    const FieldCellOperation& field_cell_operation, const FieldCellSource& source_cell,
    const OperationExecutionContext& context) {
    const bool is_variant = source_cell.descriptor.area_type.has_value();
    std::map<std::uint32_t, BuiltBuildingModel> building_models;
    for (const map::BuildingPlacement& placement :
         is_variant ? std::vector<map::BuildingPlacement>{} : source_cell.land.buildings) {
        if (building_models.contains(placement.model_member_id))
            continue;
        auto building = compile_static_building_model(field_cell_operation, source_cell, placement,
                                                      context.source_owner, context.accounting);
        if (!building)
            return Result<std::map<std::uint32_t, BuiltBuildingModel>>::failure(building.error());
        building_models.emplace(placement.model_member_id, std::move(building).value());
    }
    // Starter-lab parity: when this cell's map is
    // the catalogued starter-lab map and its building member is not placed
    // by the land data, compile it as a selected extra model so the map
    // scene can reference it as a runtime prop. It joins model_key_of and
    // the emitted banks, but gains no building instance (no placement).
    if (field_cell_operation.starter_lab &&
        !building_models.contains(field_cell_operation.starter_lab->model_member_id)) {
        const auto& starter = *field_cell_operation.starter_lab;
        const auto catalog_record = std::find_if(
            field_cell_operation.map_catalog.begin(), field_cell_operation.map_catalog.end(),
            [&](const SourceMapRecord& record) {
                return record.id == source_cell.descriptor.map_header_id;
            });
        if (catalog_record != field_cell_operation.map_catalog.end() &&
            catalog_record->symbol == starter.symbol) {
            const map::BuildingPlacement selected{
                0, starter.model_member_id, {0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0}};
            auto building =
                compile_static_building_model(field_cell_operation, source_cell, selected,
                                              context.source_owner, context.accounting);
            if (!building)
                return Result<std::map<std::uint32_t, BuiltBuildingModel>>::failure(
                    building.error());
            building_models.emplace(starter.model_member_id, std::move(building).value());
        }
    }
    return Result<std::map<std::uint32_t, BuiltBuildingModel>>::success(std::move(building_models));
}

Result<FieldCellTerrainAnimations> static decode_field_cell_terrain_animations(
    const FieldCellOperation& field_cell_operation, const FieldCellSource& source_cell,
    const OperationExecutionContext& context) {
    FieldCellTerrainAnimations terrain_animations{false};
    if (source_cell.area.dynamic_texture_type != 0xffffU) {
        auto animation_member =
            rom::read_narc_member(context.source_owner, field_cell_operation.source_paths[12],
                                  source_cell.area.dynamic_texture_type, context.accounting);
        if (!animation_member)
            return Result<FieldCellTerrainAnimations>::failure(animation_member.error());
        auto animations = nitro::g3d::decode_nsbta(animation_member.value()->bytes());
        if (!animations)
            return Result<FieldCellTerrainAnimations>::failure(animations.error());
        if (animations.value().empty())
            return Result<FieldCellTerrainAnimations>::failure(
                invalid("selected field area texture SRT member has no animations"));
        const nitro::g3d::SrtAnimation& source_clip = animations.value().front();
        const auto project_channel = [](const nitro::g3d::SrtChannel& source) {
            if (const auto* constant = std::get_if<std::uint32_t>(&source))
                return FieldCellAnimationChannel{static_cast<std::int64_t>(*constant)};
            const auto& curve = std::get<nitro::g3d::SrtCurve>(source);
            return FieldCellAnimationChannel{
                FieldCellAnimationChannelCurve{curve.rate, curve.limit, curve.storage, curve.keys}};
        };
        FieldCellTextureSrtClip clip{source_clip.name,
                                     source_clip.name,
                                     "material",
                                     "texsrt",
                                     source_clip.frame_count,
                                     {},
                                     {},
                                     {}};
        clip.tracks.reserve(source_clip.targets.size());
        clip.targets.reserve(source_clip.targets.size());
        for (const nitro::g3d::SrtTarget& target : source_clip.targets) {
            clip.tracks.push_back({target.name, target.index});
            clip.targets.push_back(FieldCellAnimationTarget{
                target.name, target.index,
                FieldCellAnimationChannels{
                    project_channel(target.trans_s), project_channel(target.trans_t),
                    project_channel(target.rot), project_channel(target.scale_s),
                    project_channel(target.scale_t)}});
        }
        terrain_animations.texture_srt = std::move(clip);
    }
    return Result<FieldCellTerrainAnimations>::success(std::move(terrain_animations));
}

static Result<std::monostate> assemble_field_cell_files(
    const FieldCellOperation& field_cell_operation, const FieldCellSource& source_cell,
    model::StaticModelProjection& central_model,
    std::map<std::uint32_t, BuiltBuildingModel>& building_models, FieldCellResult& cell,
    std::map<std::string, std::vector<std::byte>>& generated_files,
    std::vector<LiteralValue>& model_shas) {
    const auto add_file = [&generated_files](std::string path, std::vector<std::byte> bytes) {
        const auto found = generated_files.find(path);
        if (found != generated_files.end())
            return found->second == bytes;
        generated_files.emplace(std::move(path), std::move(bytes));
        return true;
    };
    const auto add_text = [&add_file](std::string path, std::string bytes) {
        const auto span = std::as_bytes(std::span(bytes));
        return add_file(std::move(path), std::vector<std::byte>(span.begin(), span.end()));
    };
    for (auto& [path, bytes] : central_model.model_banks)
        if (!add_file(path, std::move(bytes)))
            return Result<std::monostate>::failure(invalid("duplicate field-cell model bank path"));
    for (auto& [path, bytes] : central_model.texture_banks)
        if (!add_text(path, std::move(bytes)))
            return Result<std::monostate>::failure(
                invalid("duplicate field-cell texture bank path"));
    for (auto& [member_id, building] : building_models) {
        cell.model_key_of.emplace(member_id, building.key);
        for (const map::BuildingPlacement& placement : source_cell.land.buildings) {
            if (placement.model_member_id == member_id) {
                const bool is_terminal =
                    source_cell.area.area_type_raw == 0U &&
                    std::find(field_cell_operation.terminal_model_members.begin(),
                              field_cell_operation.terminal_model_members.end(),
                              member_id) != field_cell_operation.terminal_model_members.end();
                const auto placement_transform = map::building_transform(placement);
                cell.building_instances.push_back(FieldCellBuildingInstance{
                    placement.index,
                    building.key,
                    {placement_transform.begin(), placement_transform.end()},
                    is_terminal ? std::optional<std::string>("pc_terminal") : std::nullopt});
            }
        }
        model_shas.push_back(literal_record({{"memberId", literal_number(member_id)},
                                             {"sha1", literal_string(building.source_sha1)}}));
        if (!add_file(building.descriptor_path, std::move(building.descriptor_bytes)))
            return Result<std::monostate>::failure(
                invalid("duplicate field-cell model descriptor path"));
        for (auto& [path, bytes] : building.model_banks)
            if (!add_file(path, std::move(bytes)))
                return Result<std::monostate>::failure(
                    invalid("duplicate field-cell model bank path"));
        for (auto& [path, bytes] : building.texture_banks)
            if (!add_text(path, std::move(bytes)))
                return Result<std::monostate>::failure(
                    invalid("duplicate field-cell texture bank path"));
    }
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> static finish_field_cell_artifact(
    OperationExecutionContext context, FieldCellResult cell, const FieldCellSource& source_cell,
    std::map<std::string, std::vector<std::byte>> generated_files, const std::string& cell_path,
    const std::string& collision_path, const std::string& terrain_path,
    const std::string& dependencies_path, const std::string& marker_path,
    std::vector<LiteralValue> model_shas) {
    const auto add_file = [&generated_files](std::string path, std::vector<std::byte> bytes) {
        const auto found = generated_files.find(path);
        if (found != generated_files.end())
            return found->second == bytes;
        generated_files.emplace(std::move(path), std::move(bytes));
        return true;
    };
    auto cell_valid = validate_field_cell_result(cell);
    if (!cell_valid)
        return Result<PreparedArtifact>::failure(cell_valid.error());

    map::CollisionGrid collision{32, 32, source_cell.land.collision};
    auto collision_bytes = map::encode_collision_grid(collision);
    if (!collision_bytes)
        return Result<PreparedArtifact>::failure(collision_bytes.error());
    auto encoded_terrain = codec::encode_lua_data(literal_bdhc_terrain(source_cell));
    if (!encoded_terrain)
        return Result<PreparedArtifact>::failure(encoded_terrain.error());

    const SourceCellDescriptor& descriptor = source_cell.descriptor;
    LiteralValue dependency_identity =
        cell_identity_literal(descriptor, context.producer_fingerprint);
    auto encoded_dependency_identity = codec::encode_lua_data(dependency_identity);
    if (!encoded_dependency_identity)
        return Result<PreparedArtifact>::failure(encoded_dependency_identity.error());
    const std::string dependency_hash = codec::sha1_hex(std::as_bytes(std::span(
        encoded_dependency_identity.value().data(), encoded_dependency_identity.value().size())));
    const std::string marker = "field-cell-cache-v4:" + context.source_owner->sha1() + ":" +
                               std::to_string(descriptor.selector.matrix_member_id) + ":" +
                               std::to_string(descriptor.selector.index) + ":" + dependency_hash;
    auto encoded_cell = codec::encode_lua_data(literal_field_cell_result(cell));
    if (!encoded_cell)
        return Result<PreparedArtifact>::failure(encoded_cell.error());
    auto encoded_dependencies = codec::encode_lua_data(
        literal_record({{"marker", literal_string(marker)},
                        {"dependencyHash", literal_string(dependency_hash)},
                        {"matrixMemberId", literal_number(descriptor.selector.matrix_member_id)},
                        {"index", literal_number(descriptor.selector.index)},
                        {"descriptor", std::move(dependency_identity)},
                        {"mapHeaderId", literal_number(descriptor.map_header_id)},
                        {"landDataMemberId", literal_number(descriptor.land_data_member_id)},
                        {"areaDataMemberId", literal_number(descriptor.area_data_member_id)},
                        {"buildingModelShas", literal_array(std::move(model_shas))}}));
    if (!encoded_dependencies)
        return Result<PreparedArtifact>::failure(encoded_dependencies.error());
    const auto as_bytes = [](std::string_view value) {
        const auto bytes = std::as_bytes(std::span(value));
        return std::vector<std::byte>(bytes.begin(), bytes.end());
    };
    if (!add_file(cell_path, as_bytes(encoded_cell.value())) ||
        !add_file(collision_path, std::move(collision_bytes).value()) ||
        !add_file(terrain_path, as_bytes(encoded_terrain.value())) ||
        !add_file(dependencies_path, as_bytes(encoded_dependencies.value())) ||
        !add_file(marker_path, as_bytes(marker)))
        return Result<PreparedArtifact>::failure(invalid("field-cell output paths collide"));

    std::vector<PreparedOutput> outputs;
    std::vector<std::string> output_paths;
    outputs.reserve(generated_files.size());
    output_paths.reserve(generated_files.size());
    for (auto& [path, bytes] : generated_files) {
        const std::string_view text(
            static_cast<const char*>(static_cast<const void*>(bytes.data())), bytes.size());
        auto logical = make_buffer(text, context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        output_paths.push_back(path);
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
    }
    auto paths_valid = validate_operation_result_paths(OperationResult{cell}, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::move(cell)}});
}

Result<PreparedArtifact> execute_field_cell(const FieldCellOperation& field_cell_operation,
                                            OperationExecutionContext context) {
    const auto* selected_cell = std::get_if<SourceCellSelector>(&context.selector);
    if (selected_cell == nullptr || context.producer_fingerprint.empty())
        return Result<PreparedArtifact>::failure(invalid("field-cell selector is required"));
    auto source_cell =
        read_field_cell_source(field_cell_operation, context.source_owner, *selected_cell,
                               context.dependency_artifacts, context.accounting);
    if (!source_cell)
        return Result<PreparedArtifact>::failure(source_cell.error());
    auto central_model = model::compile_static_model_projection(
        source_cell.value().land.map_model_bytes, source_cell.value().map_textures,
        field_cell_operation.model_directory, field_cell_operation.model_suffix,
        field_cell_operation.texture_bank_directory, field_cell_operation.texture_bank_suffix,
        true);
    if (!central_model)
        return Result<PreparedArtifact>::failure(central_model.error());
    if (auto step = apply_field_cell_texture_swaps(field_cell_operation, context,
                                                   source_cell.value(), central_model.value());
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    auto buildings_result =
        compile_field_cell_buildings(field_cell_operation, source_cell.value(), context);
    if (!buildings_result)
        return Result<PreparedArtifact>::failure(buildings_result.error());
    auto building_models = std::move(buildings_result).value();

    auto terrain_animations_result =
        decode_field_cell_terrain_animations(field_cell_operation, source_cell.value(), context);
    if (!terrain_animations_result)
        return Result<PreparedArtifact>::failure(terrain_animations_result.error());
    FieldCellTerrainAnimations terrain_animations = std::move(terrain_animations_result).value();

    const auto selected_cell_file = [selected_cell](const SelectorIdOutput& output) {
        return output.directory + "/" + std::to_string(selected_cell->matrix_member_id) + "/" +
               std::to_string(selected_cell->index) + output.suffix;
    };
    const std::string cell_path = selected_cell_file(field_cell_operation.cell);
    const std::string collision_path = selected_cell_file(field_cell_operation.collision);
    const std::string terrain_path = selected_cell_file(field_cell_operation.terrain);
    const std::string dependencies_path = selected_cell_file(field_cell_operation.dependencies);
    const std::string marker_path = selected_cell_file(field_cell_operation.marker);

    FieldCellResult cell{
        "g4-field-cell-v5",
        selected_cell->matrix_member_id,
        selected_cell->index,
        source_cell.value().descriptor.x,
        source_cell.value().descriptor.z,
        source_cell.value().descriptor.map_header_id,
        source_cell.value().descriptor.headerless,
        FieldCellOrigin{source_cell.value().descriptor.x * 32U,
                        static_cast<double>(source_cell.value().descriptor.altitude) / 2.0,
                        source_cell.value().descriptor.z * 32U},
        source_cell.value().descriptor.altitude,
        source_cell.value().descriptor.land_data_member_id,
        source_cell.value().descriptor.area_data_member_id,
        std::move(central_model.value().batches),
        std::move(central_model.value().materials),
        FieldCellCollisionReference{32, 32, collision_path},
        FieldCellTerrainReference{"g4-terrain-surfaces-v1", terrain_path},
        {},
        std::move(terrain_animations),
        FieldCellCalibration{central_model.value().model_extent_tiles_x,
                             central_model.value().model_extent_tiles_z,
                             central_model.value().position_scale},
        {}};
    std::map<std::string, std::vector<std::byte>> generated_files;
    std::vector<LiteralValue> model_shas;
    if (auto step = assemble_field_cell_files(field_cell_operation, source_cell.value(),
                                              central_model.value(), building_models, cell,
                                              generated_files, model_shas);
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    return finish_field_cell_artifact(std::move(context), std::move(cell), source_cell.value(),
                                      std::move(generated_files), cell_path, collision_path,
                                      terrain_path, dependencies_path, marker_path,
                                      std::move(model_shas));
}
struct MapAreaLighting final {
    map::AreaData area;
    std::uint8_t light_profile = 0;
    LiteralValue light_records;
    std::optional<LiteralValue> second_dungeon_records;
    std::string second_light_sha1;
    std::string light_source_sha1;
    std::string area_member_sha1;
};
Result<std::pair<
    const SourceInventory*,
    std::vector<
        const FieldCellResult*>>> static collect_map_dependencies(const OperationExecutionContext&
                                                                      context) {
    const SourceInventory* inventory = nullptr;
    std::vector<const FieldCellResult*> cell_results;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (const auto* candidate = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<
                    std::pair<const SourceInventory*, std::vector<const FieldCellResult*>>>::
                    failure(invalid("map has ambiguous source-plan results"));
            inventory = candidate;
        }
        if (const auto* cell = std::get_if<FieldCellResult>(dependency.result.get()))
            cell_results.push_back(cell);
    }
    return Result<std::pair<const SourceInventory*, std::vector<const FieldCellResult*>>>::success(
        {inventory, std::move(cell_results)});
}

static Result<MapAreaLighting> decode_map_area_lighting(const MapOperation& map_operation,
                                                        const OperationExecutionContext& context,
                                                        const MapCatalogRecord& profile_map) {
    auto area_member = rom::read_narc_member(context.source_owner, map_operation.area_data_path,
                                             profile_map.area_data_member_id, context.accounting);
    if (!area_member)
        return Result<MapAreaLighting>::failure(area_member.error());
    auto area = map::decode_area_data(area_member.value()->bytes());
    if (!area)
        return Result<MapAreaLighting>::failure(area.error());
    const std::uint8_t light_profile = map::light_profile_for(area.value());
    auto light_bytes =
        rom::read_file(context.source_owner,
                       std::string(map::light_profile_path_for(light_profile)), context.accounting);
    if (!light_bytes)
        return Result<MapAreaLighting>::failure(light_bytes.error());
    auto light_records = map::parse_light_profile_text(light_bytes.value()->bytes());

    if (!light_records)
        return Result<MapAreaLighting>::failure(light_records.error());
    // Dungeon areas (raw light type 2) also carry the second dungeon
    // profile records for the lighthouse light switch.
    std::optional<LiteralValue> second_dungeon_records;
    std::string second_light_sha1;
    if (area.value().light_type_raw == 2) {
        auto second_bytes = rom::read_file(
            context.source_owner, std::string(map::light_profile_path_for(4)), context.accounting);
        if (!second_bytes)
            return Result<MapAreaLighting>::failure(second_bytes.error());
        second_light_sha1 = codec::sha1_hex(second_bytes.value()->bytes());
        auto second_records = map::parse_light_profile_text(second_bytes.value()->bytes());
        if (!second_records)
            return Result<MapAreaLighting>::failure(second_records.error());
        second_dungeon_records = std::move(second_records).value();
    }
    return Result<MapAreaLighting>::success(
        MapAreaLighting{std::move(area).value(), light_profile, std::move(light_records).value(),
                        std::move(second_dungeon_records), second_light_sha1,
                        codec::sha1_hex(light_bytes.value()->bytes()),
                        codec::sha1_hex(area_member.value()->bytes())});
}

static LiteralValue map_catalog_record_value(const MapCatalogRecord& record) {
    return literal_record(
        {{"id", literal_number(record.id)},
         {"symbol", literal_string(record.symbol)},
         {"mapCode", literal_string(record.map_code)},
         {"wildEncounterMemberId", literal_number(record.wild_encounter_member_id)},
         {"areaDataMemberId", literal_number(record.area_data_member_id)},
         {"moveModelBank", literal_number(record.move_model_bank)},
         {"worldMapX", literal_number(record.world_map_x)},
         {"worldMapY", literal_number(record.world_map_y)},
         {"matrixMemberId", literal_number(record.matrix_member_id)},
         {"scriptsMemberId", literal_number(record.scripts_member_id)},
         {"scriptHeaderMemberId", literal_number(record.script_header_member_id)},
         {"messageMemberId", literal_number(record.message_member_id)},
         {"dayMusic", literal_string(record.day_music)},
         {"nightMusic", literal_string(record.night_music)},
         {"eventMemberId", literal_number(record.event_member_id)},
         {"mapSection", literal_string(record.map_section)},
         {"mapSectionNativeId",
          literal_number(static_cast<std::uint32_t>(record.map_section_native_id))},
         {"areaIcon", literal_number(record.area_icon)},
         {"momCallIntroParam", literal_number(record.mom_call_intro_param)},
         {"region", literal_string(record.region)},
         {"weather", literal_number(record.weather)},
         {"mapType", literal_string(record.map_type)},
         {"cameraType", literal_number(record.camera_type)},
         {"followMode", literal_string(record.follow_mode)},
         {"battleBackground", literal_string(record.battle_background)},
         {"bikeAllowed", literal_boolean(record.bike_allowed)},
         {"runningAllowedUnused", literal_boolean(record.running_allowed_unused)},
         {"escapeRopeAllowed", literal_boolean(record.escape_rope_allowed)},
         {"flyAllowed", literal_boolean(record.fly_allowed)},
         {"outgoingCalls", literal_boolean(record.outgoing_calls)},
         {"incomingCalls", literal_boolean(record.incoming_calls)},
         {"radioSignal", literal_boolean(record.radio_signal)}});
}

std::tuple<std::vector<LiteralValue>, std::vector<LiteralValue>,
           std::vector<LiteralValue>> static assemble_map_central_values(const FieldCellResult&
                                                                             central_cell) {
    const FieldCellResult* central = &central_cell;
    std::vector<LiteralValue> batch_values;
    batch_values.reserve(central->batches.size());
    for (const FieldCellBatch& batch : central->batches)
        batch_values.push_back(literal_field_cell_batch(batch));
    std::vector<LiteralValue> material_values;
    material_values.reserve(central->materials.size());
    for (const FieldCellMaterial& material : central->materials)
        material_values.push_back(literal_field_cell_material(material));
    std::vector<LiteralValue> building_values;
    building_values.reserve(central->building_instances.size());
    for (const FieldCellBuildingInstance& building : central->building_instances)
        building_values.push_back(building_instance_literal(building));
    return {std::move(batch_values), std::move(material_values), std::move(building_values)};
}

std::vector<LiteralValue> static assemble_map_neighbor_values(
    std::span<const map::SceneCell> cells, const FieldCellResult& central_cell,
    std::span<const FieldCellResult* const> cell_results) {
    const FieldCellResult* central = &central_cell;
    const auto find_cell =
        [&cell_results](const SourceCellDescriptor& descriptor) -> const FieldCellResult* {
        const auto found = std::find_if(
            cell_results.begin(), cell_results.end(), [&descriptor](const FieldCellResult* cell) {
                return cell->matrix_member_id == descriptor.selector.matrix_member_id &&
                       cell->index == descriptor.selector.index;
            });
        return found == cell_results.end() ? nullptr : *found;
    };
    std::vector<LiteralValue> neighbor_values;
    for (std::size_t i = 1; i < cells.size(); ++i) {
        const map::SceneCell& placement = cells[i];
        const FieldCellResult* cell = find_cell(placement.descriptor);
        std::vector<LiteralValue> batches;
        std::vector<LiteralValue> materials;
        batches.reserve(cell->batches.size());
        for (const FieldCellBatch& batch : cell->batches)
            batches.push_back(literal_field_cell_batch(batch));
        materials.reserve(cell->materials.size());
        for (const FieldCellMaterial& material : cell->materials)
            materials.push_back(literal_field_cell_material(material));
        neighbor_values.push_back(literal_record(
            {{"mapHeaderId", literal_number(placement.descriptor.map_header_id)},
             {"landDataMemberId", literal_number(placement.descriptor.land_data_member_id)},
             {"offsetTilesX", literal_number(static_cast<double>(placement.offset_x * 32))},
             {"offsetTilesY",
              literal_number(static_cast<double>(placement.descriptor.altitude) / 2.0 -
                             central->origin.y)},
             {"offsetTilesZ", literal_number(static_cast<double>(placement.offset_z * 32))},
             {"batches", literal_array(std::move(batches))},
             {"materials", literal_array(std::move(materials))},
             {"collision", literal_record({{"file", literal_string(cell->collision.file)}})},
             {"terrain", literal_record({{"file", literal_string(cell->terrain.file)}})}}));
    }
    return neighbor_values;
}

Result<std::vector<LiteralValue>> static assemble_map_cell_dependencies(
    std::span<const map::SceneCell> cells, const OperationExecutionContext& context) {
    std::vector<LiteralValue> cell_dependencies;
    for (const auto& placement : cells) {
        const SourceCellDescriptor& descriptor = placement.descriptor;
        LiteralValue identity = cell_identity_literal(descriptor, context.producer_fingerprint);
        auto identity_bytes = codec::encode_lua_data(identity);
        if (!identity_bytes)
            return Result<std::vector<LiteralValue>>::failure(identity_bytes.error());
        const std::string cell_hash = codec::sha1_hex(
            std::as_bytes(std::span(identity_bytes.value().data(), identity_bytes.value().size())));
        const std::string cell_marker = "field-cell-cache-v4:" + context.source_owner->sha1() +
                                        ":" + std::to_string(descriptor.selector.matrix_member_id) +
                                        ":" + std::to_string(descriptor.selector.index) + ":" +
                                        cell_hash;
        cell_dependencies.push_back(literal_record(
            {{"matrixMemberId", literal_number(descriptor.selector.matrix_member_id)},
             {"index", literal_number(descriptor.selector.index)},
             {"marker", literal_string(cell_marker)}}));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(cell_dependencies));
}

Result<std::pair<
    std::optional<LiteralValue>,
    std::optional<LiteralValue>>> static decode_map_starter_runtime(const MapOperation&
                                                                        map_operation,
                                                                    const MapCatalogRecord&
                                                                        profile_map,
                                                                    const FieldCellResult& central,
                                                                    std::uint32_t x,
                                                                    std::uint32_t z) {
    std::optional<LiteralValue> starter_runtime_props;
    std::optional<LiteralValue> starter_dependency;
    if (map_operation.starter_lab && profile_map.symbol == map_operation.starter_lab->symbol) {
        const auto& starter = *map_operation.starter_lab;
        const auto model_key = central.model_key_of.find(starter.model_member_id);
        if (model_key == central.model_key_of.end())
            return Result<std::pair<std::optional<LiteralValue>, std::optional<LiteralValue>>>::
                failure(invalid("starter-lab model is absent from the central cell"));
        constexpr double half_cell_tiles = 16.0;
        const double origin_x = static_cast<double>(x * 32U) - half_cell_tiles;
        const double origin_z = static_cast<double>(z * 32U) - half_cell_tiles;
        std::vector<LiteralValue> placements;
        std::vector<LiteralValue> dependency_positions;
        placements.reserve(starter.positions.size());
        dependency_positions.reserve(starter.positions.size());
        for (const auto& position : starter.positions) {
            std::vector<LiteralValue> transform{
                literal_number(1.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(1.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(0.0),
                literal_number(1.0),
                literal_number(0.0),
                literal_number(origin_x + static_cast<double>(position[0]) / 16.0),
                literal_number(static_cast<double>(position[1]) / 16.0),
                literal_number(origin_z + static_cast<double>(position[2]) / 16.0),
                literal_number(1.0)};
            placements.push_back(
                literal_record({{"transform", literal_array(std::move(transform))}}));
            dependency_positions.push_back(literal_record({{"x", literal_number(position[0])},
                                                           {"y", literal_number(position[1])},
                                                           {"z", literal_number(position[2])}}));
        }
        starter_runtime_props = literal_record(
            {{"starter_balls",
              literal_record({{"model", literal_string(model_key->second)},
                              {"placements", literal_array(std::move(placements))}})}});
        starter_dependency = literal_record(
            {{"starter_balls",
              literal_record(
                  {{"modelMemberId", literal_number(starter.model_member_id)},
                   {"positions", literal_array(std::move(dependency_positions))},
                   {"sceneOrigin", literal_record({{"x", literal_number(origin_x)},
                                                   {"y", literal_number(0.0)},
                                                   {"z", literal_number(origin_z)}})}})}});
    }
    return Result<std::pair<std::optional<LiteralValue>, std::optional<LiteralValue>>>::success(
        {std::move(starter_runtime_props), std::move(starter_dependency)});
}

static Result<PreparedArtifact> finish_map_artifact(
    OperationExecutionContext context, const MapCatalogRecord& profile_map,
    MapAreaLighting area_section, const FieldCellResult& central,
    const map::SceneTopology& topology, LiteralValue cell_dependency_value,
    std::optional<LiteralValue> starter_runtime_props,
    std::optional<LiteralValue> starter_dependency, std::vector<LiteralValue> batch_values,
    std::vector<LiteralValue> material_values, std::vector<LiteralValue> building_values,
    std::vector<LiteralValue> neighbor_values, LiteralValue fog, LiteralValue scene_texture_srt,
    std::vector<LiteralValue> edge_colors, const std::string& scene_path,
    const std::string& dependencies_path, const std::string& marker_path,
    const std::string& map_directory, const DependencyArtifact& central_artifact, std::uint32_t x,
    std::uint32_t z, std::uint32_t selected_map_id) {
    std::vector<std::pair<std::string, LiteralValue>> dependency_fields{
        {"cacheFormat", literal_string("map-cache-v8")},
        {"sceneSchemaVersion", literal_string("g4-map-scene-v15")},
        {"coordinateConventionVersion", literal_string("nsbmd-sbc-matrix-16-tile-v3")},
        {"vertexFormatVersion", literal_number(std::uint32_t{2})},
        {"versionRomSha1", literal_string(context.source_owner->sha1())},
        {"producerFingerprint", literal_string(std::string(context.producer_fingerprint))},
        {"mapCatalogRecord", map_catalog_record_value(profile_map)},
        {"fieldLightSourcePath",
         literal_string(std::string(map::light_profile_path_for(area_section.light_profile)))},
        {"fieldLightSourceSha1", literal_string(area_section.light_source_sha1)},
        {"cells", cell_dependency_value},
        {"areaDataMemberId", literal_number(profile_map.area_data_member_id)},
        {"areaDataMemberSha1", literal_string(area_section.area_member_sha1)}};
    if (area_section.area.light_type_raw == 2) {
        dependency_fields.emplace_back("secondDungeonFieldLightSourcePath",
                                       literal_string(std::string(map::light_profile_path_for(4))));
        dependency_fields.emplace_back("secondDungeonFieldLightSourceSha1",
                                       literal_string(area_section.second_light_sha1));
    }
    if (starter_dependency)
        dependency_fields.emplace_back("runtimeProps", std::move(*starter_dependency));
    LiteralValue dependencies = literal_record(std::move(dependency_fields));
    auto encoded_dependencies = codec::encode_lua_data(dependencies);
    if (!encoded_dependencies)
        return Result<PreparedArtifact>::failure(encoded_dependencies.error());
    LiteralValue plan_identity = literal_record(
        {{"cacheFormat", literal_string("map-cache-v8")},
         {"romSha1", literal_string(context.source_owner->sha1())},
         {"producerFingerprint", literal_string(std::string(context.producer_fingerprint))},
         {"mapId", literal_number(selected_map_id)},
         {"mapCatalogRecord", map_catalog_record_value(profile_map)},
         {"matrixMemberId", literal_number(central.matrix_member_id)},
         {"matrixIndex", literal_number(central.index)},
         {"cells", cell_dependency_value}});
    auto encoded_plan_identity = codec::encode_lua_data(plan_identity);
    if (!encoded_plan_identity)
        return Result<PreparedArtifact>::failure(encoded_plan_identity.error());
    const std::string dependency_hash = codec::sha1_hex(std::as_bytes(
        std::span(encoded_plan_identity.value().data(), encoded_plan_identity.value().size())));
    const std::string marker = "map-cache-v8:" + context.source_owner->sha1() + ":" +
                               std::to_string(selected_map_id) + ":" + dependency_hash;
    std::vector<std::pair<std::string, LiteralValue>> scene_fields{
        {"schema", literal_string("g4-map-scene-v15")},
        {"versionId", literal_string(std::string(context.version_id))},
        {"mapId", literal_number(selected_map_id)},
        {"mapSymbol", literal_string(profile_map.symbol)},
        {"type", literal_string(area_section.area.area_type_raw == 1 ? "outdoor" : "indoor")},
        {"matrix", literal_record({{"width", literal_number(topology.width)},
                                   {"height", literal_number(topology.height)},
                                   {"x", literal_number(x)},
                                   {"z", literal_number(z)},
                                   {"worldOriginX", literal_number(x * 32U)},
                                   {"worldOriginZ", literal_number(z * 32U)}})},
        {"cameraType", literal_number(profile_map.camera_type)},
        {"collision", literal_record({{"width", literal_number(central.collision.width)},
                                      {"height", literal_number(central.collision.height)},
                                      {"file", literal_string(central.collision.file)}})},
        {"terrain", literal_record({{"schema", literal_string(central.terrain.schema)},
                                    {"file", literal_string(central.terrain.file)}})},
        {"mapBatches", literal_array(std::move(batch_values))},
        {"materials", literal_array(std::move(material_values))},
        {"buildingInstances", literal_array(std::move(building_values))},
        {"neighbors", literal_array(std::move(neighbor_values))},
        {"terrainAnimations", literal_record({{"textureSrt", std::move(scene_texture_srt)}})},
        {"calibration",
         literal_record(
             {{"modelExtentTilesX", literal_number(central.calibration.model_extent_tiles_x)},
              {"modelExtentTilesZ", literal_number(central.calibration.model_extent_tiles_z)},
              {"posScale", literal_number(central.calibration.pos_scale)}})},
        {"lighting",
         [&]() {
             std::vector<std::pair<std::string, LiteralValue>> lighting_fields{
                 {"records", std::move(area_section.light_records)}};
             if (area_section.second_dungeon_records)
                 lighting_fields.emplace_back("secondDungeonRecords",
                                              std::move(*area_section.second_dungeon_records));
             return literal_record(std::move(lighting_fields));
         }()},
        {"edgeColors", literal_array(std::move(edge_colors))},
        {"weatherId", literal_number(profile_map.weather)},
        {"fog", fog}};
    if (starter_runtime_props)
        scene_fields.emplace_back("runtimeProps", std::move(*starter_runtime_props));
    LiteralValue scene = literal_record(std::move(scene_fields));
    auto encoded_scene = codec::encode_lua_data(scene);
    if (!encoded_scene)
        return Result<PreparedArtifact>::failure(encoded_scene.error());
    const auto as_bytes = [](std::string_view text) {
        const auto bytes = std::as_bytes(std::span(text));
        return std::vector<std::byte>(bytes.begin(), bytes.end());
    };
    std::map<std::string, std::vector<std::byte>> files;
    files.emplace(scene_path, as_bytes(encoded_scene.value()));
    files.emplace(dependencies_path, as_bytes(encoded_dependencies.value()));
    files.emplace(marker_path, as_bytes(marker));
    if (area_section.area.area_type_raw == 0) {
        const auto copy_dependency_output =
            [&](const std::string& source_path,
                const std::string& target_path) -> Result<std::monostate> {
            const auto output =
                std::find_if(central_artifact.outputs.begin(), central_artifact.outputs.end(),
                             [&source_path](const DependencyOutput& candidate) {
                                 return candidate.path == source_path;
                             });
            if (output == central_artifact.outputs.end())
                return Result<std::monostate>::failure(
                    invalid("indoor map central cell output is missing"));
            auto logical = output->blob.materialize();
            if (!logical)
                return Result<std::monostate>::failure(logical.error());
            const auto bytes = logical.value()->bytes();
            if (!files.emplace(target_path, std::vector<std::byte>(bytes.begin(), bytes.end()))
                     .second)
                return Result<std::monostate>::failure(
                    invalid("indoor map output path collides with its scene bundle"));
            return Result<std::monostate>::success();
        };
        auto copied_collision = copy_dependency_output(central.collision.file,
                                                       map_directory + "/collision.g4collision");
        if (!copied_collision)
            return Result<PreparedArtifact>::failure(copied_collision.error());
        auto copied_terrain =
            copy_dependency_output(central.terrain.file, map_directory + "/terrain.lua");
        if (!copied_terrain)
            return Result<PreparedArtifact>::failure(copied_terrain.error());
    }
    std::vector<PreparedOutput> outputs;
    for (auto& [path, bytes] : files) {
        auto logical = make_buffer(
            std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                             bytes.size()),
            context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        outputs.push_back(PreparedOutput{path, std::move(packed).value()});
    }
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::monostate{}}});
}

Result<PreparedArtifact> execute_map(const MapOperation& map_operation,
                                     OperationExecutionContext context) {
    const auto* selected = std::get_if<MapSelector>(&context.selector);
    if (selected == nullptr || context.source_owner == nullptr || context.version_id.empty() ||
        context.producer_fingerprint.empty())
        return Result<PreparedArtifact>::failure(invalid("map execution context is incomplete"));
    const auto profile_map =
        std::find_if(map_operation.map_catalog.begin(), map_operation.map_catalog.end(),
                     [selected](const auto& record) { return record.id == selected->map_id; });
    if (profile_map == map_operation.map_catalog.end())
        return Result<PreparedArtifact>::failure(
            invalid("map selector is absent from its profile"));

    auto dependencies_result = collect_map_dependencies(context);
    if (!dependencies_result)
        return Result<PreparedArtifact>::failure(dependencies_result.error());
    auto [inventory, cell_results] = std::move(dependencies_result).value();
    if (inventory == nullptr || cell_results.empty())
        return Result<PreparedArtifact>::failure(
            invalid("map requires source-plan and field-cell dependency results"));
    auto topology = map::select_scene_topology(*inventory, map_operation, selected->map_id);
    if (!topology)
        return Result<PreparedArtifact>::failure(topology.error());
    const auto find_cell =
        [&cell_results](const SourceCellDescriptor& descriptor) -> const FieldCellResult* {
        const auto found = std::find_if(
            cell_results.begin(), cell_results.end(), [&descriptor](const FieldCellResult* cell) {
                return cell->matrix_member_id == descriptor.selector.matrix_member_id &&
                       cell->index == descriptor.selector.index;
            });
        return found == cell_results.end() ? nullptr : *found;
    };
    const FieldCellResult* central = find_cell(topology.value().central);
    if (central == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("map central field-cell result is missing"));
    const DependencyArtifact* central_artifact = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        const auto* cell = std::get_if<FieldCellResult>(dependency.result.get());
        if (cell == central) {
            central_artifact = &dependency;
            break;
        }
    }
    if (central_artifact == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("map central field-cell artifact is unavailable"));
    for (std::size_t i = 1; i < topology.value().cells.size(); ++i) {
        if (find_cell(topology.value().cells[i].descriptor) == nullptr)
            return Result<PreparedArtifact>::failure(
                invalid("map neighbor field-cell result is missing"));
    }

    auto area_result = decode_map_area_lighting(map_operation, context, *profile_map);
    if (!area_result)
        return Result<PreparedArtifact>::failure(area_result.error());
    auto area_section = std::move(area_result).value();
    auto [batch_values, material_values, building_values] = assemble_map_central_values(*central);

    auto neighbor_values =
        assemble_map_neighbor_values(topology.value().cells, *central, cell_results);

    const std::uint32_t x = topology.value().matrix_x;
    const std::uint32_t z = topology.value().matrix_z;
    std::string map_id_text = std::to_string(selected->map_id);
    if (map_id_text.size() < map_operation.map_directory.min_digits)
        map_id_text.insert(0, map_operation.map_directory.min_digits - map_id_text.size(), '0');
    const std::string map_directory =
        map_operation.map_directory.directory + map_id_text + map_operation.map_directory.suffix;
    const std::string scene_path = map_directory + "/scene.lua";
    const std::string dependencies_path = map_directory + "/dependencies.lua";
    const std::string marker_path = map_directory + "/complete";
    if (profile_map->weather > 13)
        return Result<PreparedArtifact>::failure(invalid("map weather is outside HGSS presets"));
    const FogPreset& fog_preset = map_operation.fog_presets[profile_map->weather];
    std::vector<LiteralValue> fog_table;
    fog_table.reserve(32);
    for (std::uint32_t index = 0; index < 32; ++index)
        fog_table.push_back(literal_number(fog_preset.flash_table ? 255U : index * 4U));
    const LiteralValue fog = literal_record({{"enabled", literal_boolean(fog_preset.enabled)},
                                             {"slope", literal_number(fog_preset.slope)},
                                             {"offset", literal_number(fog_preset.offset)},
                                             {"color", literal_number(fog_preset.color)},
                                             {"alpha", literal_number(fog_preset.alpha)},
                                             {"table", literal_array(std::move(fog_table))}});
    LiteralValue scene_texture_srt = literal_boolean(false);
    if (const auto* clip =
            std::get_if<FieldCellTextureSrtClip>(&central->terrain_animations.texture_srt))
        scene_texture_srt = literal_field_cell_animation_clip(*clip);
    std::vector<LiteralValue> edge_colors;
    const bool second_edge_table = area_section.area.light_type_raw != 0;
    edge_colors.reserve(8);
    for (std::uint32_t index = 0; index < 8; ++index)
        edge_colors.push_back(literal_number(index == 0 && !second_edge_table ? 0U : 4228U));
    auto cell_deps_result = assemble_map_cell_dependencies(topology.value().cells, context);
    if (!cell_deps_result)
        return Result<PreparedArtifact>::failure(cell_deps_result.error());
    LiteralValue cell_dependency_value = literal_array(std::move(cell_deps_result).value());

    // Starter-lab runtime props: only the
    // catalogued starter-lab map carries them; every other map's scene and
    // dependencies stay byte-identical.
    auto starter_result = decode_map_starter_runtime(map_operation, *profile_map, *central, x, z);
    if (!starter_result)
        return Result<PreparedArtifact>::failure(starter_result.error());
    auto [starter_runtime_props, starter_dependency] = std::move(starter_result).value();

    return finish_map_artifact(
        std::move(context), *profile_map, std::move(area_section), *central, topology.value(),
        std::move(cell_dependency_value), std::move(starter_runtime_props),
        std::move(starter_dependency), std::move(batch_values), std::move(material_values),
        std::move(building_values), std::move(neighbor_values), fog, std::move(scene_texture_srt),
        std::move(edge_colors), scene_path, dependencies_path, marker_path, map_directory,
        *central_artifact, x, z, selected->map_id);
}

} // namespace portemon::runtime::producer::operation_detail
