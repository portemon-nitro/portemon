// Source-plan discovery: map cells, script members, and audio sequences.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/map/cells.hpp"
#include "runtime/src/producer/script/script_operation.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

Result<std::monostate>
append_safari_variants(SourceCellMatrix& matrix, const map::MapMatrix& matrix_data,
                       const std::map<std::uint32_t, std::uint32_t>& area_data_by_header,
                       std::size_t width, std::size_t height, std::size_t count) {
    // Safari alternate descriptors: six inner slots keep
    // their canonical header/altitude/area identity while
    // the land member is substituted by 652 + areaType and
    // the index reserves past every canonical index. Slot
    // facts come from the raw source cells, never from the
    // canonical descriptor list (whose slot land members
    // are placeholders the runtime substitution replaces).
    constexpr std::uint32_t safari_matrix_member_id = 212U;
    constexpr std::uint32_t safari_area_type_count = 12U;
    constexpr std::uint32_t safari_first_land_member = 652U;
    if (!matrix_data.has_headers || width < 4U || height < 3U)
        return Result<std::monostate>::failure(invalid("safari matrix cannot publish variants"));
    const std::uint32_t base_count = static_cast<std::uint32_t>(count);
    for (std::uint32_t slot = 0; slot < 6U; ++slot) {
        const std::uint32_t slot_x = 1U + slot % 3U;
        const std::uint32_t slot_z = 1U + slot / 3U;
        const std::size_t slot_index = slot_z * width + slot_x;
        const std::uint32_t slot_header = matrix_data.cells[slot_index].map_header_id;
        const auto slot_area = area_data_by_header.find(slot_header);
        if (slot_area == area_data_by_header.end())
            return Result<std::monostate>::failure(
                invalid("safari variant slot header is invalid"));
        const std::uint32_t slot_altitude = matrix_data.cells[slot_index].altitude;
        for (std::uint32_t area_type = 0; area_type < safari_area_type_count; ++area_type) {
            matrix.safari_variants.push_back(SourceCellDescriptor{
                {safari_matrix_member_id, base_count + slot * safari_area_type_count + area_type},
                slot_x,
                slot_z,
                slot_header,
                slot_altitude,
                safari_first_land_member + area_type,
                slot_area->second,
                false,
                area_type});
        }
    }
    return Result<std::monostate>::success();
}

SourceCellMatrix
build_cell_matrix(const SourceMapRecord& record, const map::MapMatrix& matrix_data,
                  const std::map<std::uint32_t, std::uint32_t>& area_data_by_header,
                  std::map<std::uint32_t, std::uint32_t>& matrix_owner_counts, std::size_t width,
                  std::size_t height) {
    SourceCellMatrix matrix{record.matrix_member_id,
                            static_cast<std::uint32_t>(width),
                            static_cast<std::uint32_t>(height),
                            {},
                            {}};
    for (const map::MatrixCell& cell : matrix_data.cells) {
        const auto area_data = area_data_by_header.find(cell.map_header_id);
        if (area_data == area_data_by_header.end() || cell.land_data_member_id == 0xffffU)
            continue;
        matrix.cells.push_back(SourceCellDescriptor{
            {record.matrix_member_id, cell.index},
            cell.x,
            cell.z,
            cell.map_header_id,
            cell.altitude,
            static_cast<std::uint16_t>(cell.land_data_member_id),
            area_data->second,
            !matrix_data.has_headers && matrix_owner_counts[record.matrix_member_id] > 1U,
            std::nullopt});
    }
    return matrix;
}

Result<SourceInventory>
discover_source_maps(const SourcePlan& plan, const rom::SourceOwner& source,
                     const std::shared_ptr<storage::ByteAccounting>& accounting) {
    SourceInventory inventory;
    inventory.message_bank_ids = plan.message_bank_ids;
    inventory.map_data_ids = plan.map_data_ids;
    const auto selector_less = [](const auto& left, const auto& right) {
        return left.matrix_member_id < right.matrix_member_id ||
               (left.matrix_member_id == right.matrix_member_id && left.index < right.index);
    };
    std::map<SourceCellSelector, bool, decltype(selector_less)> cells(selector_less);
    std::map<std::uint32_t, SourceMapCells> maps;
    std::map<std::uint32_t, std::uint32_t> area_data_by_header;
    std::map<std::uint32_t, std::uint32_t> matrix_owner_counts;
    for (const SourceMapRecord& record : plan.map_catalog) {
        area_data_by_header.emplace(record.id, record.area_data_member_id);
        ++matrix_owner_counts[record.matrix_member_id];
    }
    std::set<std::uint32_t> indexed_matrices;
    for (const SourceMapRecord& record : plan.map_catalog) {
        auto member = rom::read_narc_member(source, plan.map_matrices_path, record.matrix_member_id,
                                            accounting);
        if (!member)
            return Result<SourceInventory>::failure(member.error());
        auto decoded_matrix = map::decode_map_matrix(member.value()->bytes(), record.id);
        if (!decoded_matrix)
            return Result<SourceInventory>::failure(decoded_matrix.error());
        const map::MapMatrix& matrix_data = decoded_matrix.value();
        const std::size_t width = matrix_data.width;
        const std::size_t height = matrix_data.height;
        const std::size_t count = width * height;
        if (indexed_matrices.insert(record.matrix_member_id).second) {
            SourceCellMatrix matrix = build_cell_matrix(record, matrix_data, area_data_by_header,
                                                        matrix_owner_counts, width, height);
            if (record.matrix_member_id == 212U) {
                if (const auto safari = append_safari_variants(
                        matrix, matrix_data, area_data_by_header, width, height, count);
                    !safari)
                    return Result<SourceInventory>::failure(safari.error());
            }
            inventory.cell_index.push_back(std::move(matrix));
        }
        SourceMapCells map{record.id, {}};
        std::vector<std::size_t> matching_cells;
        for (const map::MatrixCell& cell : matrix_data.cells) {
            if (cell.map_header_id == record.id)
                matching_cells.push_back(cell.index);
        }
        if (record.id == 0) {
            inventory.excluded_maps.push_back({record.id, "default_header_filler"});
            continue;
        }
        if (matching_cells.empty()) {
            inventory.excluded_maps.push_back({record.id, "no_matching_cell"});
            continue;
        }
        for (const std::size_t index : matching_cells) {
            if (matrix_data.cells[index].land_data_member_id == 0xffffU)
                continue;
            const SourceCellSelector selector{record.matrix_member_id,
                                              static_cast<std::uint32_t>(index)};
            map.cells.push_back(selector);
            cells.emplace(selector, true);
        }
        inventory.map_ids.push_back(record.id);
        maps.emplace(record.id, std::move(map));
    }
    for (const auto& [selector, _] : cells)
        inventory.cells.push_back(selector);
    std::sort(inventory.cell_index.begin(), inventory.cell_index.end(),
              [](const auto& left, const auto& right) {
                  return left.matrix_member_id < right.matrix_member_id;
              });
    for (auto& [_, map] : maps)
        inventory.map_cells.push_back(std::move(map));
    auto valid = validate_source_inventory(inventory);
    if (!valid)
        return Result<SourceInventory>::failure(valid.error());
    return Result<SourceInventory>::success(std::move(inventory));
}

struct ScriptDiscovery final {
    std::vector<std::uint32_t> member_ids;
    std::vector<SourceScriptMember> members;
    std::vector<std::uint32_t> skipped_member_ids;
};

std::string script_resource_id(const SourcePlan& plan, std::uint32_t member_id,
                               std::uint32_t script_index) {
    for (const SourceScriptGroup& group : plan.std_script_groups) {
        if (group.member != member_id ||
            script_index > std::numeric_limits<std::uint32_t>::max() - group.threshold)
            continue;
        const std::uint32_t name_id = group.threshold + script_index;
        const auto name = std::lower_bound(
            plan.std_script_names.begin(), plan.std_script_names.end(), name_id,
            [](const SourceScriptName& record, std::uint32_t id) { return record.id < id; });
        if (name != plan.std_script_names.end() && name->id == name_id)
            return "common." + name->value;
    }
    return "vanilla.hgss.scr_seq." + zero_padded(member_id, 4) + ".script_" +
           zero_padded(script_index, 3);
}

Result<ScriptDiscovery>
discover_script_members(const SourcePlan& plan, const rom::SourceOwner& source,
                        const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto directory = rom::inspect_narc(source, plan.scripts_path);
    if (!directory)
        return Result<ScriptDiscovery>::failure(directory.error());
    ScriptDiscovery discovery;
    for (const rom::NarcMember& record : directory.value()->members) {
        auto member =
            rom::read_narc_member(source, plan.scripts_path, record.member_id, accounting);
        if (!member)
            return Result<ScriptDiscovery>::failure(member.error());
        const auto bytes = member.value()->bytes();
        std::size_t position = 0;
        SourceScriptMember scripts{record.member_id, {}};
        while (position <= bytes.size() && bytes.size() - position >= 4) {
            if (u16(bytes, position) == 0xfd13U)
                break;
            const std::size_t relative = u32(bytes, position);
            const std::size_t remaining = bytes.size() - position - 4;
            if (relative >= remaining)
                break;
            if (scripts.resources.size() > std::numeric_limits<std::uint32_t>::max())
                return Result<ScriptDiscovery>::failure(
                    invalid("script member has too many entries"));
            const auto script_index = static_cast<std::uint32_t>(scripts.resources.size());
            scripts.resources.push_back(
                {script_index, script_resource_id(plan, record.member_id, script_index)});
            position += 4;
        }
        if (scripts.resources.empty()) {
            discovery.skipped_member_ids.push_back(record.member_id);
        } else {
            discovery.member_ids.push_back(record.member_id);
            discovery.members.push_back(std::move(scripts));
        }
    }
    return Result<ScriptDiscovery>::success(std::move(discovery));
}

Result<std::pair<std::string, std::string>>
script_generation_identity(const SourcePlan& plan, const rom::SourceOwner& source,
                           std::string_view producer_fingerprint, std::string_view version_id,
                           std::shared_ptr<storage::ByteAccounting> accounting) {
    auto file_id = rom::file_id_for_path(source, plan.scripts_path);
    if (!file_id)
        return Result<std::pair<std::string, std::string>>::failure(file_id.error());
    auto archive = rom::read_file(source, plan.scripts_path, std::move(accounting));
    if (!archive)
        return Result<std::pair<std::string, std::string>>::failure(archive.error());
    const SourceScriptConfig& config = plan.script_config;
    const LiteralValue dependencies = literal_record(
        {{"cacheFormat", literal_string(config.cache_format)},
         {"contract", literal_string(config.index_schema)},
         {"producerFingerprint", literal_string(std::string(producer_fingerprint))},
         {"commandCatalog", literal_string(config.command_catalog)},
         {"stdCatalog", literal_string(config.std_catalog)},
         {"memberBanks", literal_string(config.member_banks)},
         {"version", literal_string(std::string(version_id))},
         {"versionRomSha1", literal_string(source->sha1())},
         {"scrSeqNarc",
          literal_record({{"symbol", literal_string(config.archive_symbol)},
                          {"alias", literal_string(config.archive_alias)},
                          {"narcId", literal_number(config.archive_narc_id)},
                          {"fileId", literal_number(file_id.value())},
                          {"path", literal_string(plan.scripts_path)},
                          {"sha1", literal_string(codec::sha1_hex(archive.value()->bytes()))}})}});
    auto encoded = codec::encode_lua_data(dependencies);
    if (!encoded)
        return Result<std::pair<std::string, std::string>>::failure(encoded.error());
    const std::string key = codec::sha1_hex(std::as_bytes(std::span(encoded.value())));
    return Result<std::pair<std::string, std::string>>::success(
        {key, config.cache_format + ":" + source->sha1() + ":" + key});
}

Result<std::pair<std::vector<std::uint32_t>, std::vector<SourceAudioSequence>>>
discover_audio_plan(const SourcePlan& plan, const rom::SourceOwner& source,
                    std::shared_ptr<storage::ByteAccounting> accounting) {
    using AudioPlan = std::pair<std::vector<std::uint32_t>, std::vector<SourceAudioSequence>>;
    auto owner = rom::read_file(source, plan.sound_path, std::move(accounting));
    if (!owner)
        return Result<AudioPlan>::failure(owner.error());
    const auto bytes = owner.value()->bytes();
    const auto fail = [](const char* message) {
        return Result<AudioPlan>::failure(invalid(message));
    };
    auto closure = validate_sdat_file_closure(bytes);
    if (!closure)
        return Result<AudioPlan>::failure(closure.error());
    if (bytes.size() < 0x30 ||
        !std::equal(std::string_view("SDAT").begin(), std::string_view("SDAT").end(),
                    static_cast<const char*>(static_cast<const void*>(bytes.data()))) ||
        u16(bytes, 4) != 0xfeffU || u16(bytes, 6) != 0x0100U)
        return fail("source-plan SDAT header is malformed");
    const std::size_t declared_size = u32(bytes, 8);
    const std::size_t header_size = u16(bytes, 12);
    const std::size_t block_count = u16(bytes, 14);
    if (declared_size > bytes.size() || declared_size < 0x30 ||
        (block_count != 3 && block_count != 4) || header_size < 0x10 + block_count * 8 ||
        header_size > declared_size)
        return fail("source-plan SDAT bounds are invalid");
    const std::size_t info_offset = u32(bytes, 0x18);
    const std::size_t info_size = u32(bytes, 0x1c);
    if (info_offset < header_size || info_offset > declared_size ||
        info_size > declared_size - info_offset || info_size < 0x28 ||
        !std::equal(
            std::string_view("INFO").begin(), std::string_view("INFO").end(),
            static_cast<const char*>(static_cast<const void*>(bytes.data() + info_offset))) ||
        u32(bytes, info_offset + 4) != info_size)
        return fail("source-plan SDAT INFO block is malformed");

    const auto section_records = [&](std::size_t section_index, std::size_t record_size,
                                     std::vector<std::optional<std::size_t>>& records) {
        const std::size_t list_offset = u32(bytes, info_offset + 8 + section_index * 4);
        if (list_offset > info_size || info_size - list_offset < 4)
            return false;
        const std::size_t count = u32(bytes, info_offset + list_offset);
        if (count > (info_size - list_offset - 4) / 4)
            return false;
        records.reserve(count);
        for (std::size_t record_index = 0; record_index < count; ++record_index) {
            const std::size_t slot_offset =
                u32(bytes, info_offset + list_offset + 4 + record_index * 4);
            if (slot_offset != 0 &&
                (slot_offset > info_size || record_size > info_size - slot_offset))
                return false;
            records.push_back(slot_offset == 0 ? std::nullopt
                                               : std::optional<std::size_t>(slot_offset));
        }
        return true;
    };
    std::vector<std::optional<std::size_t>> sequence_records;
    std::vector<std::optional<std::size_t>> bank_records;
    if (!section_records(0, 12, sequence_records) || !section_records(2, 12, bank_records))
        return fail("source-plan SDAT INFO records exceed their block");
    std::vector<std::uint32_t> bank_ids;
    for (std::size_t bank_id = 0; bank_id < bank_records.size(); ++bank_id) {
        if (bank_records[bank_id])
            bank_ids.push_back(static_cast<std::uint32_t>(bank_id));
    }
    std::map<std::uint32_t, std::uint32_t> sequence_banks;
    for (std::size_t sequence_id = 0; sequence_id < sequence_records.size(); ++sequence_id) {
        const std::optional<std::size_t>& slot = sequence_records[sequence_id];
        if (!slot)
            continue;
        const std::size_t record = info_offset + *slot;
        const std::uint32_t bank_id = u16(bytes, record + 4);
        if (bank_id >= bank_records.size() || !bank_records[bank_id])
            return fail("source-plan SDAT sequence names an unused bank");
        sequence_banks.emplace(static_cast<std::uint32_t>(sequence_id), bank_id);
    }
    std::vector<SourceAudioSequence> sequences;
    for (const auto& [sequence_id, bank_id] : sequence_banks) {
        const auto first =
            std::lower_bound(plan.sequence_symbols.begin(), plan.sequence_symbols.end(),
                             sequence_id, [](const SourceSequenceSymbol& symbol, std::uint32_t id) {
                                 return symbol.sequence_id < id;
                             });
        const auto last =
            std::upper_bound(first, plan.sequence_symbols.end(), sequence_id,
                             [](std::uint32_t id, const SourceSequenceSymbol& symbol) {
                                 return id < symbol.sequence_id;
                             });
        if (first == last) {
            sequences.push_back({sequence_id, std::nullopt, bank_id});
        } else {
            for (auto symbol = first; symbol != last; ++symbol)
                sequences.push_back({sequence_id, symbol->symbol, bank_id});
        }
    }
    return Result<AudioPlan>::success({std::move(bank_ids), std::move(sequences)});
}

} // namespace

Result<PreparedArtifact> execute_source_plan(const SourcePlan& source_plan,
                                             OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("source-plan requires a verified ROM"));
    auto inventory = discover_source_maps(source_plan, context.source_owner, context.accounting);
    if (!inventory)
        return Result<PreparedArtifact>::failure(inventory.error());
    auto script_member_ids =
        discover_script_members(source_plan, context.source_owner, context.accounting);
    if (!script_member_ids)
        return Result<PreparedArtifact>::failure(script_member_ids.error());
    inventory.value().script_member_ids = std::move(script_member_ids.value().member_ids);
    inventory.value().script_members = std::move(script_member_ids.value().members);
    inventory.value().skipped_script_member_ids =
        std::move(script_member_ids.value().skipped_member_ids);
    auto script_identity =
        script_generation_identity(source_plan, context.source_owner, context.producer_fingerprint,
                                   context.version_id, context.accounting);
    if (!script_identity)
        return Result<PreparedArtifact>::failure(script_identity.error());
    inventory.value().script_generation_key = std::move(script_identity.value().first);
    inventory.value().script_marker = std::move(script_identity.value().second);
    inventory.value().script_member_schema = source_plan.script_config.member_schema;
    auto audio_plan = discover_audio_plan(source_plan, context.source_owner, context.accounting);
    if (!audio_plan)
        return Result<PreparedArtifact>::failure(audio_plan.error());
    inventory.value().audio_bank_ids = std::move(audio_plan.value().first);
    inventory.value().audio_sequences = std::move(audio_plan.value().second);
    auto valid = validate_source_inventory(inventory.value());
    if (!valid)
        return Result<PreparedArtifact>::failure(valid.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job,
                         std::move(context.depends),
                         {},
                         OperationResult{std::move(inventory).value()}});
}

} // namespace portemon::runtime::producer::operation_detail
