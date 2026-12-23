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
        lua_pushinteger(state, static_cast<lua_Integer>(cells[index].matrix_member_id));
        lua_setfield(state, -2, "matrixMemberId");
        lua_pushinteger(state, static_cast<lua_Integer>(cells[index].index));
        lua_setfield(state, -2, "index");
        lua_rawseti(state, -2, lua_array_index(index));
    }
}

} // namespace

void push_script_member_metadata(lua_State* state, const producer::ScriptMemberResult& member) {
    lua_createtable(state, 0, 9);
    const int result = lua_gettop(state);
    lua_pushinteger(state, static_cast<lua_Integer>(member.member_id));
    lua_setfield(state, result, "memberId");
    push_string_field(state, result, "generationKey", member.generation_key);
    push_string_field(state, result, "marker", member.marker);
    lua_createtable(state, lua_array_length(member.resources.size()), 0);
    for (std::size_t index = 0; index < member.resources.size(); ++index) {
        const auto& resource = member.resources[index];
        lua_createtable(state, 0, 2);
        lua_pushinteger(state, static_cast<lua_Integer>(resource.script_index));
        lua_setfield(state, -2, "scriptIndex");
        push_string_field(state, -1, "resourceId", resource.resource_id);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "resources");
    lua_createtable(state, lua_array_length(member.resource_facts.size()), 0);
    for (std::size_t index = 0; index < member.resource_facts.size(); ++index) {
        const auto& facts = member.resource_facts[index];
        lua_createtable(state, 0, 10);
        lua_pushinteger(state, static_cast<lua_Integer>(facts.script_index));
        lua_setfield(state, -2, "scriptIndex");
        push_string_field(state, -1, "resourceId", facts.resource_id);
        lua_pushinteger(state, static_cast<lua_Integer>(facts.source_offset));
        lua_setfield(state, -2, "sourceOffset");
        lua_pushinteger(state, static_cast<lua_Integer>(facts.instruction_count));
        lua_setfield(state, -2, "instructionCount");
        lua_pushinteger(state, static_cast<lua_Integer>(facts.reachable_instruction_count));
        lua_setfield(state, -2, "reachableInstructionCount");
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
            lua_pushinteger(state, static_cast<lua_Integer>(unsupported.opcode));
            lua_setfield(state, -2, "opcode");
            push_string_field(state, -1, "originalName", unsupported.original_name);
            lua_pushinteger(state, static_cast<lua_Integer>(unsupported.source_offset));
            lua_setfield(state, -2, "sourceOffset");
            lua_rawseti(state, -2, lua_array_index(unsupported_index));
        }
        lua_setfield(state, -2, "unsupported");
        lua_createtable(state, lua_array_length(facts.opcodes.size()), 0);
        for (std::size_t opcode_index = 0; opcode_index < facts.opcodes.size(); ++opcode_index) {
            const auto& opcode = facts.opcodes[opcode_index];
            lua_createtable(state, 0, 4);
            lua_pushinteger(state, static_cast<lua_Integer>(opcode.opcode));
            lua_setfield(state, -2, "opcode");
            push_string_field(state, -1, "name", opcode.name);
            lua_pushinteger(state, static_cast<lua_Integer>(opcode.occurrences));
            lua_setfield(state, -2, "occurrences");
            lua_pushinteger(state, static_cast<lua_Integer>(opcode.unsupported_occurrences));
            lua_setfield(state, -2, "unsupportedOccurrences");
            lua_rawseti(state, -2, lua_array_index(opcode_index));
        }
        lua_setfield(state, -2, "opcodes");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "resourceFacts");
    push_id_sequence(state, member.source_offsets);
    lua_setfield(state, result, "sourceOffsets");
    lua_pushinteger(state, static_cast<lua_Integer>(member.instruction_count));
    lua_setfield(state, result, "instructionCount");
    lua_pushinteger(state, static_cast<lua_Integer>(member.reachable_instruction_count));
    lua_setfield(state, result, "reachableInstructionCount");
    lua_createtable(state, lua_array_length(member.unsupported.size()), 0);
    for (std::size_t index = 0; index < member.unsupported.size(); ++index) {
        const auto& unsupported = member.unsupported[index];
        lua_createtable(state, 0, 3);
        lua_pushinteger(state, static_cast<lua_Integer>(unsupported.opcode));
        lua_setfield(state, -2, "opcode");
        push_string_field(state, -1, "originalName", unsupported.original_name);
        lua_pushinteger(state, static_cast<lua_Integer>(unsupported.source_offset));
        lua_setfield(state, -2, "sourceOffset");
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
    push_string_field(state, result, "generationKey", summary.generation_key);
    push_string_field(state, result, "marker", summary.marker);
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
        lua_pushinteger(state, static_cast<lua_Integer>(map.map_id));
        lua_setfield(state, -2, "mapId");
        push_cell_sequence(state, map.cells);
        lua_setfield(state, -2, "cells");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "mapCells");
    push_id_sequence(state, inventory.message_bank_ids);
    lua_setfield(state, result, "messageBankIds");
    push_id_sequence(state, inventory.script_member_ids);
    lua_setfield(state, result, "scriptMemberIds");
    push_string_field(state, result, "scriptGenerationKey", inventory.script_generation_key);
    push_string_field(state, result, "scriptMarker", inventory.script_marker);
    push_id_sequence(state, inventory.audio_bank_ids);
    lua_setfield(state, result, "audioBankIds");
    lua_createtable(state, lua_array_length(inventory.audio_sequences.size()), 0);
    for (std::size_t index = 0; index < inventory.audio_sequences.size(); ++index) {
        const auto& sequence = inventory.audio_sequences[index];
        lua_createtable(state, 0, sequence.symbol ? 3 : 2);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.sequence_id));
        lua_setfield(state, -2, "sequenceId");
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.bank_id));
        lua_setfield(state, -2, "bankId");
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
        lua_pushinteger(state, static_cast<lua_Integer>(excluded.map_id));
        lua_setfield(state, -2, "mapId");
        lua_pushlstring(state, excluded.reason.data(), excluded.reason.size());
        lua_setfield(state, -2, "reason");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "excludedMaps");
    lua_createtable(state, lua_array_length(inventory.cell_index.size()), 0);
    for (std::size_t index = 0; index < inventory.cell_index.size(); ++index) {
        const auto& matrix = inventory.cell_index[index];
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(matrix.matrix_member_id));
        lua_setfield(state, -2, "matrixMemberId");
        lua_pushinteger(state, static_cast<lua_Integer>(matrix.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(matrix.height));
        lua_setfield(state, -2, "height");
        const auto push_descriptor = [&state](const producer::SourceCellDescriptor& cell) {
            lua_createtable(state, 0, 9);
            lua_pushinteger(state, static_cast<lua_Integer>(cell.selector.index));
            lua_setfield(state, -2, "index");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.x));
            lua_setfield(state, -2, "x");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.z));
            lua_setfield(state, -2, "z");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.map_header_id));
            lua_setfield(state, -2, "mapHeaderId");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.altitude));
            lua_setfield(state, -2, "altitude");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.land_data_member_id));
            lua_setfield(state, -2, "landDataMemberId");
            lua_pushinteger(state, static_cast<lua_Integer>(cell.area_data_member_id));
            lua_setfield(state, -2, "areaDataMemberId");
            if (cell.headerless) {
                lua_pushboolean(state, 1);
                lua_setfield(state, -2, "headerless");
            }
            if (cell.area_type) {
                lua_pushinteger(state, static_cast<lua_Integer>(*cell.area_type));
                lua_setfield(state, -2, "areaType");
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
