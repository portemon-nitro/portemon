// Source-inventory snapshot result encode/decode pair.
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <array>
#include <limits>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Json json_source_inventory(const producer::SourceInventory& inventory) {
    Json cells = Json::array();
    for (const auto& cell : inventory.cells)
        cells.push_back(Json{{"matrixMemberId", cell.matrix_member_id}, {"index", cell.index}});
    const auto descriptor_json = [](const producer::SourceCellDescriptor& cell) {
        Json record{{"index", cell.selector.index},
                    {"x", cell.x},
                    {"z", cell.z},
                    {"mapHeaderId", cell.map_header_id},
                    {"altitude", cell.altitude},
                    {"landDataMemberId", cell.land_data_member_id},
                    {"areaDataMemberId", cell.area_data_member_id}};
        if (cell.headerless)
            record["headerless"] = true;
        if (cell.area_type)
            record["areaType"] = *cell.area_type;
        return record;
    };
    Json cell_index = Json::array();
    for (const auto& matrix : inventory.cell_index) {
        Json descriptors = Json::array();
        for (const auto& cell : matrix.cells)
            descriptors.push_back(descriptor_json(cell));
        Json matrix_record{{"matrixMemberId", matrix.matrix_member_id},
                           {"width", matrix.width},
                           {"height", matrix.height},
                           {"cells", std::move(descriptors)}};
        if (!matrix.safari_variants.empty()) {
            Json variants = Json::array();
            for (const auto& variant : matrix.safari_variants)
                variants.push_back(descriptor_json(variant));
            matrix_record["safariVariants"] = std::move(variants);
        }
        cell_index.push_back(std::move(matrix_record));
    }
    Json map_cells = Json::array();
    for (const auto& map : inventory.map_cells) {
        Json selectors = Json::array();
        for (const auto& cell : map.cells)
            selectors.push_back(
                Json{{"matrixMemberId", cell.matrix_member_id}, {"index", cell.index}});
        map_cells.push_back(Json{{"mapId", map.map_id}, {"cells", std::move(selectors)}});
    }
    Json sequences = Json::array();
    for (const auto& sequence : inventory.audio_sequences) {
        Json record{{"sequenceId", sequence.sequence_id}, {"bankId", sequence.bank_id}};
        if (sequence.symbol)
            record["symbol"] = *sequence.symbol;
        sequences.push_back(std::move(record));
    }
    Json excluded = Json::array();
    for (const auto& map : inventory.excluded_maps)
        excluded.push_back(Json{{"mapId", map.map_id}, {"reason", map.reason}});
    Json script_members = Json::array();
    for (const auto& member : inventory.script_members) {
        Json resources = Json::array();
        for (const auto& resource : member.resources)
            resources.push_back(
                Json{{"scriptIndex", resource.script_index}, {"resourceId", resource.resource_id}});
        script_members.push_back(
            Json{{"memberId", member.member_id}, {"resources", std::move(resources)}});
    }
    return Json{{"type", "source_inventory"},
                {"mapIds", inventory.map_ids},
                {"messageBankIds", inventory.message_bank_ids},
                {"mapDataIds", inventory.map_data_ids},
                {"cells", std::move(cells)},
                {"cellIndex", std::move(cell_index)},
                {"mapCells", std::move(map_cells)},
                {"scriptMemberIds", inventory.script_member_ids},
                {"scriptGenerationKey", inventory.script_generation_key},
                {"scriptMarker", inventory.script_marker},
                {"scriptMemberSchema", inventory.script_member_schema},
                {"scriptMembers", std::move(script_members)},
                {"skippedScriptMemberIds", inventory.skipped_script_member_ids},
                {"audioBankIds", inventory.audio_bank_ids},
                {"audioSequences", std::move(sequences)},
                {"excludedMaps", std::move(excluded)}};
}

Result<producer::SourceInventory> decode_source_inventory(const Json& value) {
    if (!value.is_object() || value.value("type", "") != "source_inventory" || value.size() != 16 ||
        !value.at("mapIds").is_array() || !value.at("cells").is_array() ||
        !value.at("messageBankIds").is_array() || !value.at("mapDataIds").is_array() ||
        !value.at("cellIndex").is_array() || !value.at("mapCells").is_array() ||
        !value.at("scriptMemberIds").is_array() || !value.at("scriptGenerationKey").is_string() ||
        !value.at("scriptMarker").is_string() || !value.at("scriptMemberSchema").is_string() ||
        !value.at("scriptMembers").is_array() || !value.at("skippedScriptMemberIds").is_array() ||
        !value.at("audioBankIds").is_array() || !value.at("audioSequences").is_array() ||
        !value.at("excludedMaps").is_array())
        return Result<producer::SourceInventory>::failure(malformed("snapshot result is invalid"));

    producer::SourceInventory inventory;
    const auto read_ids = [](const Json& records, std::vector<std::uint32_t>& ids) {
        for (const Json& record : records) {
            std::uint64_t id = 0;
            if (!exact_unsigned(record, std::numeric_limits<std::uint32_t>::max(), id))
                return false;
            ids.push_back(static_cast<std::uint32_t>(id));
        }
        return std::is_sorted(ids.begin(), ids.end()) &&
               std::adjacent_find(ids.begin(), ids.end()) == ids.end();
    };
    const auto read_cell = [](const Json& record, producer::SourceCellSelector& cell) {
        if (!record.is_object() || record.size() != 2 || !record.contains("matrixMemberId") ||
            !record.contains("index"))
            return false;
        std::uint64_t member = 0;
        std::uint64_t index = 0;
        if (!exact_unsigned(record.at("matrixMemberId"), std::numeric_limits<std::uint32_t>::max(),
                            member) ||
            !exact_unsigned(record.at("index"), std::numeric_limits<std::uint32_t>::max(), index))
            return false;
        cell = {static_cast<std::uint32_t>(member), static_cast<std::uint32_t>(index)};
        return true;
    };
    if (!read_ids(value.at("mapIds"), inventory.map_ids) ||
        !read_ids(value.at("messageBankIds"), inventory.message_bank_ids) ||
        !read_ids(value.at("mapDataIds"), inventory.map_data_ids) ||
        !read_ids(value.at("scriptMemberIds"), inventory.script_member_ids) ||
        !read_ids(value.at("skippedScriptMemberIds"), inventory.skipped_script_member_ids) ||
        !read_ids(value.at("audioBankIds"), inventory.audio_bank_ids))
        return Result<producer::SourceInventory>::failure(
            malformed("snapshot result IDs are invalid"));
    inventory.script_generation_key = value.at("scriptGenerationKey").get<std::string>();
    inventory.script_marker = value.at("scriptMarker").get<std::string>();
    inventory.script_member_schema = value.at("scriptMemberSchema").get<std::string>();
    for (const Json& record : value.at("cells")) {
        producer::SourceCellSelector cell{};
        if (!read_cell(record, cell))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot cell selector is invalid"));
        inventory.cells.push_back(cell);
    }
    const auto cell_less = [](const auto& left, const auto& right) {
        return left.matrix_member_id < right.matrix_member_id ||
               (left.matrix_member_id == right.matrix_member_id && left.index < right.index);
    };
    if (!std::is_sorted(inventory.cells.begin(), inventory.cells.end(), cell_less) ||
        std::adjacent_find(inventory.cells.begin(), inventory.cells.end()) != inventory.cells.end())
        return Result<producer::SourceInventory>::failure(
            malformed("snapshot cells are not canonical"));
    for (const Json& record : value.at("cellIndex")) {
        if (!record.is_object() || (record.size() != 4 && record.size() != 5) ||
            !record.contains("matrixMemberId") || !record.contains("width") ||
            !record.contains("height") || !record.contains("cells") ||
            !record.at("cells").is_array() ||
            (record.size() == 5 && !record.contains("safariVariants")))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot cell index is invalid"));
        std::uint64_t member = 0;
        std::uint64_t width = 0;
        std::uint64_t height = 0;
        if (!exact_unsigned(record.at("matrixMemberId"), std::numeric_limits<std::uint32_t>::max(),
                            member) ||
            !exact_unsigned(record.at("width"), 255, width) ||
            !exact_unsigned(record.at("height"), 255, height))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot cell index dimensions are invalid"));
        producer::SourceCellMatrix matrix{static_cast<std::uint32_t>(member),
                                          static_cast<std::uint32_t>(width),
                                          static_cast<std::uint32_t>(height),
                                          {},
                                          {}};
        const auto read_descriptor = [&matrix](const Json& cell,
                                               producer::SourceCellDescriptor& descriptor) {
            if (!cell.is_object() || (cell.size() != 7 && cell.size() != 8 && cell.size() != 9) ||
                !cell.contains("index") || !cell.contains("x") || !cell.contains("z") ||
                !cell.contains("mapHeaderId") || !cell.contains("altitude") ||
                !cell.contains("landDataMemberId") || !cell.contains("areaDataMemberId") ||
                (cell.contains("headerless") &&
                 (!cell.at("headerless").is_boolean() || !cell.at("headerless").get<bool>())))
                return false;
            std::array<std::uint64_t, 7> fields{};
            const std::array<const char*, 7> names{
                "index",           "x", "z", "mapHeaderId", "altitude", "landDataMemberId",
                "areaDataMemberId"};
            for (std::size_t index = 0; index < names.size(); ++index) {
                if (!exact_unsigned(cell.at(names[index]),
                                    std::numeric_limits<std::uint32_t>::max(), fields[index]))
                    return false;
            }
            std::optional<std::uint32_t> area_type;
            if (cell.contains("areaType")) {
                std::uint64_t parsed = 0;
                if (!exact_unsigned(cell.at("areaType"), std::numeric_limits<std::uint32_t>::max(),
                                    parsed))
                    return false;
                area_type = static_cast<std::uint32_t>(parsed);
            }
            descriptor = {{matrix.matrix_member_id, static_cast<std::uint32_t>(fields[0])},
                          static_cast<std::uint32_t>(fields[1]),
                          static_cast<std::uint32_t>(fields[2]),
                          static_cast<std::uint32_t>(fields[3]),
                          static_cast<std::uint32_t>(fields[4]),
                          static_cast<std::uint32_t>(fields[5]),
                          static_cast<std::uint32_t>(fields[6]),
                          cell.value("headerless", false),
                          area_type};
            return true;
        };
        for (const Json& cell : record.at("cells")) {
            producer::SourceCellDescriptor descriptor{};
            if (!read_descriptor(cell, descriptor))
                return Result<producer::SourceInventory>::failure(
                    malformed("snapshot cell descriptor is invalid"));
            matrix.cells.push_back(descriptor);
        }
        if (record.contains("safariVariants")) {
            if (!record.at("safariVariants").is_array())
                return Result<producer::SourceInventory>::failure(
                    malformed("snapshot cell index is invalid"));
            for (const Json& cell : record.at("safariVariants")) {
                producer::SourceCellDescriptor descriptor{};
                if (!read_descriptor(cell, descriptor))
                    return Result<producer::SourceInventory>::failure(
                        malformed("snapshot safari variant descriptor is invalid"));
                matrix.safari_variants.push_back(descriptor);
            }
        }
        inventory.cell_index.push_back(std::move(matrix));
    }
    for (const Json& record : value.at("scriptMembers")) {
        if (!record.is_object() || record.size() != 2 || !record.contains("memberId") ||
            !record.contains("resources") || !record.at("resources").is_array())
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot script member is invalid"));
        std::uint64_t member_id = 0;
        if (!exact_unsigned(record.at("memberId"), std::numeric_limits<std::uint32_t>::max(),
                            member_id))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot script member ID is invalid"));
        producer::SourceScriptMember member{static_cast<std::uint32_t>(member_id), {}};
        for (const Json& resource : record.at("resources")) {
            if (!resource.is_object() || resource.size() != 2 ||
                !resource.contains("scriptIndex") || !resource.contains("resourceId") ||
                !resource.at("resourceId").is_string())
                return Result<producer::SourceInventory>::failure(
                    malformed("snapshot script resource is invalid"));
            std::uint64_t script_index = 0;
            if (!exact_unsigned(resource.at("scriptIndex"),
                                std::numeric_limits<std::uint32_t>::max(), script_index))
                return Result<producer::SourceInventory>::failure(
                    malformed("snapshot script index is invalid"));
            member.resources.push_back({static_cast<std::uint32_t>(script_index),
                                        resource.at("resourceId").get<std::string>()});
        }
        inventory.script_members.push_back(std::move(member));
    }
    std::uint32_t previous_map = 0;
    bool first_map = true;
    for (const Json& record : value.at("mapCells")) {
        if (!record.is_object() || record.size() != 2 || !record.contains("mapId") ||
            !record.contains("cells") || !record.at("cells").is_array())
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot map cells are invalid"));
        std::uint64_t map_id = 0;
        if (!exact_unsigned(record.at("mapId"), std::numeric_limits<std::uint32_t>::max(),
                            map_id) ||
            (!first_map && map_id <= previous_map))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot map IDs are not canonical"));
        first_map = false;
        previous_map = static_cast<std::uint32_t>(map_id);
        producer::SourceMapCells map{previous_map, {}};
        for (const Json& selector : record.at("cells")) {
            producer::SourceCellSelector cell{};
            if (!read_cell(selector, cell))
                return Result<producer::SourceInventory>::failure(
                    malformed("snapshot map cell selector is invalid"));
            map.cells.push_back(cell);
        }
        if (!std::is_sorted(map.cells.begin(), map.cells.end(), cell_less) ||
            std::adjacent_find(map.cells.begin(), map.cells.end()) != map.cells.end() ||
            !std::all_of(map.cells.begin(), map.cells.end(), [&](const auto& cell) {
                return std::binary_search(inventory.cells.begin(), inventory.cells.end(), cell,
                                          cell_less);
            }))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot map cell edge is invalid"));
        inventory.map_cells.push_back(std::move(map));
    }
    for (const Json& record : value.at("audioSequences")) {
        if (!record.is_object() || (record.size() != 2 && record.size() != 3) ||
            !record.contains("sequenceId") || !record.contains("bankId"))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot audio sequence is invalid"));
        std::uint64_t sequence_id = 0;
        std::uint64_t bank_id = 0;
        if (!exact_unsigned(record.at("sequenceId"), std::numeric_limits<std::uint32_t>::max(),
                            sequence_id) ||
            !exact_unsigned(record.at("bankId"), std::numeric_limits<std::uint32_t>::max(),
                            bank_id) ||
            (record.size() == 3 &&
             (!record.contains("symbol") || !record.at("symbol").is_string())))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot audio sequence fields are invalid"));
        inventory.audio_sequences.push_back(
            {static_cast<std::uint32_t>(sequence_id),
             record.size() == 3 ? std::optional(record.at("symbol").get<std::string>())
                                : std::nullopt,
             static_cast<std::uint32_t>(bank_id)});
    }
    for (const Json& record : value.at("excludedMaps")) {
        if (!record.is_object() || record.size() != 2 || !record.contains("mapId") ||
            !record.contains("reason") || !record.at("reason").is_string())
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot excluded map is invalid"));
        std::uint64_t map_id = 0;
        if (!exact_unsigned(record.at("mapId"), std::numeric_limits<std::uint32_t>::max(), map_id))
            return Result<producer::SourceInventory>::failure(
                malformed("snapshot excluded map ID is invalid"));
        inventory.excluded_maps.push_back(
            {static_cast<std::uint32_t>(map_id), record.at("reason").get<std::string>()});
    }
    auto valid = producer::validate_source_inventory(inventory);
    if (!valid)
        return Result<producer::SourceInventory>::failure(
            malformed("snapshot source inventory is invalid"));
    return Result<producer::SourceInventory>::success(std::move(inventory));
}

} // namespace portemon::runtime::storage::snapshot_detail
