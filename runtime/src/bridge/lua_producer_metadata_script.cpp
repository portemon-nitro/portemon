// Script producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

namespace {

void push_cell_sequence(lua_State* state, const std::vector<producer::SourceCellSelector>& cells) {
    lua_createtable(state, lua_array_length(cells.size()), 0);
    for (std::size_t index = 0; index < cells.size(); ++index) {
        lua_createtable(state, 0, 2);
        set_field(state, -1, "matrixMemberId",
                  static_cast<std::int64_t>(cells[index].matrix_member_id));
        set_field(state, -1, "index", static_cast<std::int64_t>(cells[index].index));
        lua_rawseti(state, -2, lua_array_index(index));
    }
}

} // namespace

void push_script_member_metadata(lua_State* state, const producer::ScriptMemberResult& member) {
    lua_createtable(state, 0, 9);
    const int result = lua_gettop(state);
    set_field(state, result, "memberId", static_cast<std::int64_t>(member.member_id));
    set_field(state, result, "generationKey", member.generation_key);
    set_field(state, result, "marker", member.marker);
    lua_createtable(state, lua_array_length(member.resources.size()), 0);
    for (std::size_t index = 0; index < member.resources.size(); ++index) {
        const auto& resource = member.resources[index];
        lua_createtable(state, 0, 2);
        set_field(state, -1, "scriptIndex", static_cast<std::int64_t>(resource.script_index));
        set_field(state, -1, "resourceId", resource.resource_id);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "resources");
    lua_createtable(state, lua_array_length(member.resource_facts.size()), 0);
    for (std::size_t index = 0; index < member.resource_facts.size(); ++index) {
        const auto& facts = member.resource_facts[index];
        lua_createtable(state, 0, 10);
        set_field(state, -1, "scriptIndex", static_cast<std::int64_t>(facts.script_index));
        set_field(state, -1, "resourceId", facts.resource_id);
        set_field(state, -1, "sourceOffset", static_cast<std::int64_t>(facts.source_offset));
        set_field(state, -1, "instructionCount",
                  static_cast<std::int64_t>(facts.instruction_count));
        set_field(state, -1, "reachableInstructionCount",
                  static_cast<std::int64_t>(facts.reachable_instruction_count));
        for (const auto& [name, values] :
             std::array<std::pair<const char*, const std::vector<std::string>*>, 3>{
                 std::pair{"audioSequences", &facts.audio_sequences},
                 std::pair{"scriptTargets", &facts.script_targets},
                 std::pair{"assetNeeds", &facts.asset_needs}}) {
            lua_createtable(state, lua_array_length(values->size()), 0);
            for (std::size_t value_index = 0; value_index < values->size(); ++value_index) {
                const std::string& value = (*values)[value_index];
                lua_pushlstring(state, value.data(), value.size());
                lua_rawseti(state, -2, lua_array_index(value_index));
            }
            lua_setfield(state, -2, name);
        }
        lua_createtable(state, lua_array_length(facts.unsupported.size()), 0);
        for (std::size_t unsupported_index = 0; unsupported_index < facts.unsupported.size();
             ++unsupported_index) {
            const auto& unsupported = facts.unsupported[unsupported_index];
            lua_createtable(state, 0, 3);
            set_field(state, -1, "opcode", static_cast<std::int64_t>(unsupported.opcode));
            set_field(state, -1, "originalName", unsupported.original_name);
            set_field(state, -1, "sourceOffset",
                      static_cast<std::int64_t>(unsupported.source_offset));
            lua_rawseti(state, -2, lua_array_index(unsupported_index));
        }
        lua_setfield(state, -2, "unsupported");
        lua_createtable(state, lua_array_length(facts.opcodes.size()), 0);
        for (std::size_t opcode_index = 0; opcode_index < facts.opcodes.size(); ++opcode_index) {
            const auto& opcode = facts.opcodes[opcode_index];
            lua_createtable(state, 0, 4);
            set_field(state, -1, "opcode", static_cast<std::int64_t>(opcode.opcode));
            set_field(state, -1, "name", opcode.name);
            set_field(state, -1, "occurrences", static_cast<std::int64_t>(opcode.occurrences));
            set_field(state, -1, "unsupportedOccurrences",
                      static_cast<std::int64_t>(opcode.unsupported_occurrences));
            lua_rawseti(state, -2, lua_array_index(opcode_index));
        }
        lua_setfield(state, -2, "opcodes");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "resourceFacts");
    push_id_sequence(state, member.source_offsets);
    lua_setfield(state, result, "sourceOffsets");
    set_field(state, result, "instructionCount",
              static_cast<std::int64_t>(member.instruction_count));
    set_field(state, result, "reachableInstructionCount",
              static_cast<std::int64_t>(member.reachable_instruction_count));
    lua_createtable(state, lua_array_length(member.unsupported.size()), 0);
    for (std::size_t index = 0; index < member.unsupported.size(); ++index) {
        const auto& unsupported = member.unsupported[index];
        lua_createtable(state, 0, 3);
        set_field(state, -1, "opcode", static_cast<std::int64_t>(unsupported.opcode));
        set_field(state, -1, "originalName", unsupported.original_name);
        set_field(state, -1, "sourceOffset", static_cast<std::int64_t>(unsupported.source_offset));
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "unsupported");
    for (const auto& [name, values] :
         std::array<std::pair<const char*, const std::vector<std::string>*>, 3>{
             std::pair{"audioSequences", &member.audio_sequences},
             std::pair{"scriptTargets", &member.script_targets},
             std::pair{"assetNeeds", &member.asset_needs}}) {
        lua_createtable(state, lua_array_length(values->size()), 0);
        for (std::size_t index = 0; index < values->size(); ++index) {
            const std::string& value = (*values)[index];
            lua_pushlstring(state, value.data(), value.size());
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, result, name);
    }
    return;
}
void push_script_summary_metadata(lua_State* state, const producer::ScriptSummaryResult& summary) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    set_field(state, result, "generationKey", summary.generation_key);
    set_field(state, result, "marker", summary.marker);
    push_id_sequence(state, summary.member_ids);
    lua_setfield(state, result, "memberIds");
    return;
}
void push_source_inventory_metadata(lua_State* state, const producer::SourceInventory& inventory) {
    lua_createtable(state, 0, 11);
    const int result = lua_gettop(state);
    push_id_sequence(state, inventory.map_ids);
    lua_setfield(state, result, "mapIds");
    push_cell_sequence(state, inventory.cells);
    lua_setfield(state, result, "cells");
    lua_createtable(state, lua_array_length(inventory.map_cells.size()), 0);
    for (std::size_t index = 0; index < inventory.map_cells.size(); ++index) {
        const auto& map = inventory.map_cells[index];
        lua_createtable(state, 0, 2);
        set_field(state, -1, "mapId", static_cast<std::int64_t>(map.map_id));
        push_cell_sequence(state, map.cells);
        lua_setfield(state, -2, "cells");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "mapCells");
    push_id_sequence(state, inventory.message_bank_ids);
    lua_setfield(state, result, "messageBankIds");
    push_id_sequence(state, inventory.script_member_ids);
    lua_setfield(state, result, "scriptMemberIds");
    set_field(state, result, "scriptGenerationKey", inventory.script_generation_key);
    set_field(state, result, "scriptMarker", inventory.script_marker);
    push_id_sequence(state, inventory.audio_bank_ids);
    lua_setfield(state, result, "audioBankIds");
    lua_createtable(state, lua_array_length(inventory.audio_sequences.size()), 0);
    for (std::size_t index = 0; index < inventory.audio_sequences.size(); ++index) {
        const auto& sequence = inventory.audio_sequences[index];
        lua_createtable(state, 0, sequence.symbol ? 3 : 2);
        set_field(state, -1, "sequenceId", static_cast<std::int64_t>(sequence.sequence_id));
        set_field(state, -1, "bankId", static_cast<std::int64_t>(sequence.bank_id));
        if (sequence.symbol) {
            lua_pushlstring(state, sequence.symbol->data(), sequence.symbol->size());
            lua_setfield(state, -2, "symbol");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "audioSequences");
    lua_createtable(state, lua_array_length(inventory.excluded_maps.size()), 0);
    for (std::size_t index = 0; index < inventory.excluded_maps.size(); ++index) {
        const auto& excluded = inventory.excluded_maps[index];
        lua_createtable(state, 0, 2);
        set_field(state, -1, "mapId", static_cast<std::int64_t>(excluded.map_id));
        set_field(state, -1, "reason", excluded.reason);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "excludedMaps");
    lua_createtable(state, lua_array_length(inventory.cell_index.size()), 0);
    for (std::size_t index = 0; index < inventory.cell_index.size(); ++index) {
        const auto& matrix = inventory.cell_index[index];
        lua_createtable(state, 0, 4);
        set_field(state, -1, "matrixMemberId", static_cast<std::int64_t>(matrix.matrix_member_id));
        set_field(state, -1, "width", static_cast<std::int64_t>(matrix.width));
        set_field(state, -1, "height", static_cast<std::int64_t>(matrix.height));
        const auto push_descriptor = [&state](const producer::SourceCellDescriptor& cell) {
            lua_createtable(state, 0, 9);
            set_field(state, -1, "index", static_cast<std::int64_t>(cell.selector.index));
            set_field(state, -1, "x", static_cast<std::int64_t>(cell.x));
            set_field(state, -1, "z", static_cast<std::int64_t>(cell.z));
            set_field(state, -1, "mapHeaderId", static_cast<std::int64_t>(cell.map_header_id));
            set_field(state, -1, "altitude", static_cast<std::int64_t>(cell.altitude));
            set_field(state, -1, "landDataMemberId",
                      static_cast<std::int64_t>(cell.land_data_member_id));
            set_field(state, -1, "areaDataMemberId",
                      static_cast<std::int64_t>(cell.area_data_member_id));
            if (cell.headerless) {
                set_field(state, -1, "headerless", static_cast<bool>(1));
            }
            if (cell.area_type) {
                set_field(state, -1, "areaType", static_cast<std::int64_t>(*cell.area_type));
            }
        };
        lua_createtable(state, lua_array_length(matrix.cells.size()), 0);
        for (std::size_t cell_index = 0; cell_index < matrix.cells.size(); ++cell_index) {
            push_descriptor(matrix.cells[cell_index]);
            lua_rawseti(state, -2, lua_array_index(cell_index));
        }
        lua_setfield(state, -2, "cells");
        if (!matrix.safari_variants.empty()) {
            lua_createtable(state, lua_array_length(matrix.safari_variants.size()), 0);
            for (std::size_t variant_index = 0; variant_index < matrix.safari_variants.size();
                 ++variant_index) {
                push_descriptor(matrix.safari_variants[variant_index]);
                lua_rawseti(state, -2, lua_array_index(variant_index));
            }
            lua_setfield(state, -2, "safariVariants");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "cellIndex");
}

} // namespace portemon::runtime::bridge::lua_producer_detail
