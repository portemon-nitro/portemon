// UI data producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_mon_footprint_atlas_metadata(lua_State* state,
                                       const producer::MonFootprintAtlasResult& atlas) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", atlas.path);
    lua_pushinteger(state, static_cast<lua_Integer>(atlas.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(atlas.height));
    lua_setfield(state, result, "height");
    return;
}
void push_phonebook_metadata(lua_State* state, const producer::PhonebookResult& phonebook) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(phonebook.records.size()), 0);
    for (std::size_t index = 0; index < phonebook.records.size(); ++index) {
        const auto& record = phonebook.records[index];
        lua_createtable(state, 0, 12);
        const auto push_field = [&state](const char* name, std::uint32_t value) {
            lua_pushinteger(state, static_cast<lua_Integer>(value));
            lua_setfield(state, -2, name);
        };
        push_field("id", record.id);
        push_field("entryType", record.entry_type);
        push_field("trainerClass", record.trainer_class);
        push_field("trainerId", record.trainer_id);
        push_field("mapId", record.map_id);
        push_field("gift", record.gift);
        push_field("phoneScriptIfLocal", record.phone_script_if_local);
        push_field("greetingMsgSet", record.greeting_msg_set);
        push_field("rematchWeekday", record.rematch_weekday);
        push_field("rematchTimeOfDay", record.rematch_time_of_day);
        push_field("randomCallGroup", record.random_call_group);
        lua_createtable(state, static_cast<int>(record.sort_weights.size()), 0);
        for (std::size_t weight = 0; weight < record.sort_weights.size(); ++weight) {
            lua_pushinteger(state, static_cast<lua_Integer>(record.sort_weights[weight]));
            lua_rawseti(state, -2, lua_array_index(weight));
        }
        lua_setfield(state, -2, "sortWeights");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "records");
    return;
}
void push_message_entries_metadata(lua_State* state,
                                   const producer::MessageEntriesResult& messages) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(messages.entries.size()), 0);
    for (std::size_t index = 0; index < messages.entries.size(); ++index) {
        const auto& entry = messages.entries[index];
        lua_createtable(state, 0, 3);
        lua_pushinteger(state, static_cast<lua_Integer>(entry.id));
        lua_setfield(state, -2, "id");
        push_string_field(state, -1, "text", entry.text);
        lua_createtable(state, lua_array_length(entry.tokens.size()), 0);
        for (std::size_t token_index = 0; token_index < entry.tokens.size(); ++token_index) {
            lua_pushinteger(state, static_cast<lua_Integer>(entry.tokens[token_index]));
            lua_rawseti(state, -2, lua_array_index(token_index));
        }
        lua_setfield(state, -2, "tokens");
        if (entry.has_token_records) {
            push_literal_value(state, entry.token_records);
            lua_setfield(state, -2, "tokenRecords");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "entries");
    if (!messages.bank_sha1.empty()) {
        push_string_field(state, result, "bankSha1", messages.bank_sha1);
        lua_pushinteger(state, static_cast<lua_Integer>(messages.bank_size));
        lua_setfield(state, result, "bankSize");
        lua_pushinteger(state, static_cast<lua_Integer>(messages.bank_entry_count));
        lua_setfield(state, result, "bankEntryCount");
    }
    return;
}
void push_overlay_words_metadata(lua_State* state, const producer::OverlayWordsResult& overlay) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(overlay.words.size()), 0);
    for (std::size_t index = 0; index < overlay.words.size(); ++index) {
        lua_pushinteger(state, static_cast<lua_Integer>(overlay.words[index]));
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "words");
    return;
}
void push_field_font_metadata(lua_State* state, const producer::FieldFontResult& font) {
    lua_createtable(state, 0, 24);
    const int result = lua_gettop(state);
    const auto push_u32 = [state, result](const char* name, std::uint32_t value) {
        lua_pushinteger(state, static_cast<lua_Integer>(value));
        lua_setfield(state, result, name);
    };
    push_u32("fontId", font.font_id);
    push_u32("memberId", font.member_id);
    push_string_field(state, result, "sha1", font.sha1);
    push_string_field(state, result, "focusIndicatorMemberSha1", font.focus_indicator_member_sha1);
    push_string_field(state, result, "paletteMemberSha1", font.palette_member_sha1);
    push_string_field(state, result, "archiveSha1", font.archive_sha1);
    push_u32("archiveFileId", font.archive_file_id);
    push_string_field(state, result, "archiveSymbol", font.archive_symbol);
    push_string_field(state, result, "archiveAlias", font.archive_alias);
    push_u32("archiveNarcId", font.archive_narc_id);
    push_string_field(state, result, "archivePath", font.archive_path);
    push_u32("lineHeight", font.line_height);
    push_u32("glyphCount", font.glyph_count);
    push_u32("fallbackCode", font.fallback_code);
    push_u32("fixedWidth", font.fixed_width);
    push_u32("fixedHeight", font.fixed_height);
    push_u32("atlasWidth", font.atlas_width);
    push_u32("atlasHeight", font.atlas_height);
    push_u32("atlasBaseHeight", font.atlas_base_height);
    push_u32("glyphsPerRow", font.glyphs_per_row);
    push_string_field(state, result, "atlasPath", font.atlas_path);
    push_string_field(state, result, "maskAtlasPath", font.mask_atlas_path);
    push_string_field(state, result, "focusIndicatorsPath", font.focus_indicators_path);
    lua_createtable(state, lua_array_length(font.glyphs.size()), 0);
    for (std::size_t index = 0; index < font.glyphs.size(); ++index) {
        const auto& glyph = font.glyphs[index];
        lua_createtable(state, 0, 6);
        lua_pushinteger(state, static_cast<lua_Integer>(glyph.code));
        lua_setfield(state, -2, "code");
        lua_pushinteger(state, static_cast<lua_Integer>(glyph.x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(glyph.y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(glyph.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(glyph.height));
        lua_setfield(state, -2, "height");
        if (glyph.advance) {
            lua_pushinteger(state, static_cast<lua_Integer>(*glyph.advance));
            lua_setfield(state, -2, "advance");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "glyphs");
    lua_createtable(state, 0, lua_array_length(font.charmap.size()));
    for (const auto& entry : font.charmap) {
        lua_pushinteger(state, static_cast<lua_Integer>(entry.code));
        lua_pushlstring(state, entry.text.data(), entry.text.size());
        lua_insert(state, -2);
        lua_settable(state, -3);
    }
    lua_setfield(state, result, "charmap");
    lua_createtable(state, lua_array_length(font.palette.size()), 0);
    for (std::size_t index = 0; index < font.palette.size(); ++index) {
        const auto& color = font.palette[index];
        lua_createtable(state, 0, 3);
        lua_pushinteger(state, static_cast<lua_Integer>(color.r));
        lua_setfield(state, -2, "r");
        lua_pushinteger(state, static_cast<lua_Integer>(color.g));
        lua_setfield(state, -2, "g");
        lua_pushinteger(state, static_cast<lua_Integer>(color.b));
        lua_setfield(state, -2, "b");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "palette");
    return;
}
void push_pokedex_metadata(lua_State* state, const producer::PokedexResult& pokedex) {
    lua_createtable(state, 0, 5);
    const int result = lua_gettop(state);
    push_string_field(state, result, "nativeLanguage", pokedex.native_language);
    lua_createtable(state, lua_array_length(pokedex.species_order.size()), 0);
    for (std::size_t index = 0; index < pokedex.species_order.size(); ++index) {
        lua_pushlstring(state, pokedex.species_order[index].data(),
                        pokedex.species_order[index].size());
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "speciesOrder");
    lua_createtable(state, lua_array_length(pokedex.region_bounds.size()), 0);
    for (std::size_t index = 0; index < pokedex.region_bounds.size(); ++index) {
        const producer::PokedexRegionBoundsResult& entry = pokedex.region_bounds[index];
        lua_createtable(state, 0, 5);
        push_string_field(state, -1, "region", entry.region);
        lua_pushinteger(state, static_cast<lua_Integer>(entry.x));
        lua_setfield(state, -2, "x");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.y));
        lua_setfield(state, -2, "y");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.height));
        lua_setfield(state, -2, "height");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "regionBounds");
    lua_createtable(state, lua_array_length(pokedex.back_y_offset.size()), 0);
    for (std::size_t index = 0; index < pokedex.back_y_offset.size(); ++index) {
        const producer::PokedexBackYOffsetResult& row = pokedex.back_y_offset[index];
        lua_createtable(state, 0, 4);
        push_string_field(state, -1, "key", row.key);
        lua_pushinteger(state, static_cast<lua_Integer>(row.form));
        lua_setfield(state, -2, "form");
        lua_pushboolean(state, row.female);
        lua_setfield(state, -2, "female");
        lua_pushinteger(state, static_cast<lua_Integer>(row.offset));
        lua_setfield(state, -2, "offset");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "backYOffset");
    push_literal_value(state, pokedex.text_bindings);
    lua_setfield(state, result, "textBindings");
    return;
}
void push_source_facts_metadata(lua_State* state, const producer::SourceFactsResult& facts) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(facts.facts.size()), 0);
    for (std::size_t index = 0; index < facts.facts.size(); ++index) {
        const auto& fact = facts.facts[index];
        lua_createtable(state, 0, 3);
        push_string_field(state, -1, "role", fact.role);
        push_string_field(state, -1, "sha1", fact.sha1);
        lua_pushinteger(state, static_cast<lua_Integer>(fact.size));
        lua_setfield(state, -2, "size");
        if (fact.file_id) {
            lua_pushinteger(state, static_cast<lua_Integer>(*fact.file_id));
            lua_setfield(state, -2, "fileId");
        }
        if (fact.member_count) {
            lua_pushinteger(state, static_cast<lua_Integer>(*fact.member_count));
            lua_setfield(state, -2, "memberCount");
        }
        if (fact.values) {
            lua_createtable(state, lua_array_length(fact.values->size()), 0);
            for (std::size_t value_index = 0; value_index < fact.values->size(); ++value_index) {
                lua_pushinteger(state, static_cast<lua_Integer>((*fact.values)[value_index]));
                lua_rawseti(state, -2, lua_array_index(value_index));
            }
            lua_setfield(state, -2, "values");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "facts");
    return;
}
void push_follower_model_textures_metadata(lua_State* state,
                                           const producer::FollowerModelTexturesResult& textures) {
    const auto push_sequence =
        [&state](const producer::FollowerModelTextureSequenceResult& sequence) {
            lua_createtable(state, 0, 3);
            const int sequence_table = lua_gettop(state);
            push_string_field(state, sequence_table, "playMode", sequence.play_mode);
            lua_pushinteger(state, static_cast<lua_Integer>(sequence.loop_start_frame_idx));
            lua_setfield(state, sequence_table, "loopStartFrameIdx");
            lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
            for (std::size_t index = 0; index < sequence.frames.size(); ++index) {
                const auto& frame = sequence.frames[index];
                lua_createtable(state, 0, 8);
                push_string_field(state, -1, "path", frame.path);
                lua_pushinteger(state, static_cast<lua_Integer>(frame.width));
                lua_setfield(state, -2, "width");
                lua_pushinteger(state, static_cast<lua_Integer>(frame.height));
                lua_setfield(state, -2, "height");
                lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_x));
                lua_setfield(state, -2, "originX");
                lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_y));
                lua_setfield(state, -2, "originY");
                lua_pushinteger(state, static_cast<lua_Integer>(frame.duration));
                lua_setfield(state, -2, "duration");
                lua_pushboolean(state, frame.empty_cell ? 1 : 0);
                lua_setfield(state, -2, "emptyCell");
                push_string_field(state, -1, "bytesSha1", frame.bytes_sha1);
                lua_rawseti(state, -2, lua_array_index(index));
            }
            lua_setfield(state, sequence_table, "frames");
        };
    const auto push_sequences =
        [&state, &push_sequence](
            const std::vector<producer::FollowerModelTextureSequenceResult>& sequences) {
            lua_createtable(state, lua_array_length(sequences.size()), 0);
            for (std::size_t index = 0; index < sequences.size(); ++index) {
                push_sequence(sequences[index]);
                lua_rawseti(state, -2, lua_array_index(index));
            }
        };
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(textures.entries.size()), 0);
    for (std::size_t index = 0; index < textures.entries.size(); ++index) {
        const auto& entry = textures.entries[index];
        lua_createtable(state, 0, 9);
        const int entry_table = lua_gettop(state);
        push_string_field(state, entry_table, "key", entry.key);
        lua_pushinteger(state, static_cast<lua_Integer>(entry.species));
        lua_setfield(state, entry_table, "species");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.form));
        lua_setfield(state, entry_table, "form");
        push_string_field(state, entry_table, "gender", entry.gender);
        lua_pushboolean(state, entry.large ? 1 : 0);
        lua_setfield(state, entry_table, "large");
        push_sequences(entry.ow_normal);
        lua_setfield(state, entry_table, "owNormal");
        push_sequences(entry.ow_shiny);
        lua_setfield(state, entry_table, "owShiny");
        push_sequence(entry.icon_normal);
        lua_setfield(state, entry_table, "iconNormal");
        push_sequence(entry.icon_shiny);
        lua_setfield(state, entry_table, "iconShiny");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "entries");
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
