// G2D producer metadata Lua projections.
#include "runtime/src/bridge/lua_producer_detail.hpp"

extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace portemon::runtime::bridge::lua_producer_detail {

void push_g2d_cell_metadata(lua_State* state, const producer::G2dCellResult& cell) {
    lua_createtable(state, 0, 5);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", cell.path);
    lua_pushinteger(state, static_cast<lua_Integer>(cell.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(cell.height));
    lua_setfield(state, result, "height");
    lua_pushinteger(state, static_cast<lua_Integer>(cell.origin_x));
    lua_setfield(state, result, "originX");
    lua_pushinteger(state, static_cast<lua_Integer>(cell.origin_y));
    lua_setfield(state, result, "originY");
    if (!cell.bytes_sha1.empty())
        push_string_field(state, result, "bytesSha1", cell.bytes_sha1);
    return;
}
void push_g2d_cell_bank_metadata(lua_State* state, const producer::G2dCellBankResult& bank) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(bank.cells.size()), 0);
    for (std::size_t index = 0; index < bank.cells.size(); ++index) {
        const producer::G2dCellBankCellResult& cell = bank.cells[index];
        lua_createtable(state, 0, 5);
        push_string_field(state, -1, "path", cell.path);
        lua_pushinteger(state, static_cast<lua_Integer>(cell.width));
        lua_setfield(state, -2, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(cell.height));
        lua_setfield(state, -2, "height");
        lua_pushinteger(state, static_cast<lua_Integer>(cell.origin_x));
        lua_setfield(state, -2, "originX");
        lua_pushinteger(state, static_cast<lua_Integer>(cell.origin_y));
        lua_setfield(state, -2, "originY");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "cells");
    return;
}
void push_g2d_archive_scan_metadata(lua_State* state, const producer::G2dArchiveScanResult& scan) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(scan.members.size()), 0);
    for (std::size_t index = 0; index < scan.members.size(); ++index) {
        const producer::G2dArchiveScanMemberResult& member = scan.members[index];
        lua_createtable(state, 0, 3);
        lua_pushinteger(state, static_cast<lua_Integer>(member.id));
        lua_setfield(state, -2, "id");
        push_string_field(state, -1, "kind", member.kind);
        lua_pushboolean(state, member.compressed);
        lua_setfield(state, -2, "compressed");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "members");
    return;
}
void push_g2d_tiles_metadata(lua_State* state, const producer::G2dTilesResult& tiles) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", tiles.path);
    lua_pushinteger(state, static_cast<lua_Integer>(tiles.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(tiles.height));
    lua_setfield(state, result, "height");
    if (!tiles.source_index_path.empty()) {
        push_string_field(state, result, "sourceIndexPath", tiles.source_index_path);
        push_string_field(state, result, "sourceIndexSha1", tiles.source_index_sha1);
    }
    if (!tiles.pixels_sha1.empty())
        push_string_field(state, result, "pixelsSha1", tiles.pixels_sha1);
    return;
}
void push_g2d_animation_metadata(lua_State* state, const producer::G2dAnimationResult& animation) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    push_string_field(state, result, "playMode", animation.play_mode);
    lua_pushinteger(state, static_cast<lua_Integer>(animation.loop_start_frame_idx));
    lua_setfield(state, result, "loopStartFrameIdx");
    lua_createtable(state, lua_array_length(animation.frames.size()), 0);
    for (std::size_t index = 0; index < animation.frames.size(); ++index) {
        const auto& frame = animation.frames[index];
        lua_createtable(state, 0, 7);
        push_string_field(state, -1, "path", frame.path);
        lua_pushinteger(state, static_cast<lua_Integer>(frame.frame_id));
        lua_setfield(state, -2, "frameId");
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
        lua_pushinteger(state, static_cast<lua_Integer>(frame.user_attr));
        lua_setfield(state, -2, "userAttr");
        if (!frame.bytes_sha1.empty())
            push_string_field(state, -1, "bytesSha1", frame.bytes_sha1);
        if (!frame.mask_path.empty())
            push_string_field(state, -1, "maskPath", frame.mask_path);
        if (!frame.pixels_sha1.empty()) {
            push_string_field(state, -1, "pixelsSha1", frame.pixels_sha1);
            lua_createtable(state, lua_array_length(frame.source_indices.size()), 0);
            for (std::size_t variant_index = 0; variant_index < frame.source_indices.size();
                 ++variant_index) {
                const auto& variant = frame.source_indices[variant_index];
                lua_createtable(state, 0, 3);
                lua_pushinteger(state, static_cast<lua_Integer>(variant.first_slot));
                lua_setfield(state, -2, "firstSlot");
                push_string_field(state, -1, "path", variant.path);
                push_string_field(state, -1, "sha1", variant.sha1);
                lua_rawseti(state, -2, lua_array_index(variant_index));
            }
            lua_setfield(state, -2, "sourceIndices");
        }
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "frames");
    return;
}
void push_g2d_animation_bank_metadata(lua_State* state,
                                      const producer::G2dAnimationBankResult& bank) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(bank.sequences.size()), 0);
    for (std::size_t sequence_index = 0; sequence_index < bank.sequences.size(); ++sequence_index) {
        const auto& sequence = bank.sequences[sequence_index];
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.sequence_id));
        lua_setfield(state, -2, "sequenceId");
        push_string_field(state, -1, "playMode", sequence.play_mode);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.loop_start_frame_idx));
        lua_setfield(state, -2, "loopStartFrameIdx");
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t index = 0; index < sequence.frames.size(); ++index) {
            const auto& frame = sequence.frames[index];
            lua_createtable(state, 0, 7);
            push_string_field(state, -1, "path", frame.path);
            lua_pushinteger(state, static_cast<lua_Integer>(frame.frame_id));
            lua_setfield(state, -2, "frameId");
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
            lua_pushinteger(state, static_cast<lua_Integer>(frame.user_attr));
            lua_setfield(state, -2, "userAttr");
            if (!frame.pixels_sha1.empty()) {
                push_string_field(state, -1, "pixelsSha1", frame.pixels_sha1);
                lua_createtable(state, lua_array_length(frame.source_indices.size()), 0);
                for (std::size_t variant_index = 0; variant_index < frame.source_indices.size();
                     ++variant_index) {
                    const auto& variant = frame.source_indices[variant_index];
                    lua_createtable(state, 0, 3);
                    lua_pushinteger(state, static_cast<lua_Integer>(variant.first_slot));
                    lua_setfield(state, -2, "firstSlot");
                    push_string_field(state, -1, "path", variant.path);
                    push_string_field(state, -1, "sha1", variant.sha1);
                    lua_rawseti(state, -2, lua_array_index(variant_index));
                }
                lua_setfield(state, -2, "sourceIndices");
            }
            lua_rawseti(state, -2, lua_array_index(index));
        }
        lua_setfield(state, -2, "frames");
        lua_rawseti(state, -2, lua_array_index(sequence_index));
    }
    lua_setfield(state, result, "sequences");
    return;
}
void push_picture_tracks_metadata(lua_State* state, const producer::PictureTracksResult& tracks) {
    lua_createtable(state, 0, 4);
    const int result = lua_gettop(state);
    push_string_field(state, result, "metadataSha1", tracks.metadata_sha1);
    push_id_sequence(state, tracks.programs_used);
    lua_setfield(state, result, "programsUsed");
    lua_createtable(state, lua_array_length(tracks.program_sha1s.size()), 0);
    for (std::size_t index = 0; index < tracks.program_sha1s.size(); ++index) {
        lua_createtable(state, 0, 2);
        lua_pushinteger(state, static_cast<lua_Integer>(tracks.program_sha1s[index].program_id));
        lua_setfield(state, -2, "programId");
        push_string_field(state, -1, "sha1", tracks.program_sha1s[index].sha1);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "programSha1s");
    lua_createtable(state, lua_array_length(tracks.tracks.size()), 0);
    for (std::size_t index = 0; index < tracks.tracks.size(); ++index) {
        const producer::PictureTrackResultEntry& track = tracks.tracks[index];
        lua_createtable(state, 0, 6);
        const int track_table = lua_gettop(state);
        push_string_field(state, track_table, "key", track.key);
        lua_pushinteger(state, track.cry_delay_ticks);
        lua_setfield(state, track_table, "cryDelayTicks");
        lua_createtable(state, 0, 2);
        lua_pushinteger(state, track.placement_x);
        lua_setfield(state, -2, "offsetX");
        lua_pushinteger(state, track.placement_y);
        lua_setfield(state, -2, "offsetY");
        lua_setfield(state, track_table, "placement");
        lua_pushboolean(state, track.terminal ? 1 : 0);
        lua_setfield(state, track_table, "terminal");
        lua_pushinteger(state, track.loop_from);
        lua_setfield(state, track_table, "loopFrom");
        lua_pushinteger(state, static_cast<lua_Integer>(track.program_id));
        lua_setfield(state, track_table, "programId");
        if (track.has_script) {
            const auto push_script = [&state, &track](const char* field_name,
                                                      const producer::PictureScriptResult& script) {
                lua_createtable(state, 0, 2);
                const int script_table = lua_gettop(state);
                lua_pushinteger(state, script.cry_delay);
                lua_setfield(state, script_table, "cryDelay");
                lua_createtable(state, lua_array_length(script.steps.size()), 0);
                for (std::size_t step_index = 0; step_index < script.steps.size(); ++step_index) {
                    const auto& step = script.steps[step_index];
                    lua_createtable(state, 0, 3);
                    const int step_table = lua_gettop(state);
                    lua_pushinteger(state, step.next);
                    lua_setfield(state, step_table, "next");
                    lua_pushinteger(state, step.duration);
                    lua_setfield(state, step_table, "duration");
                    lua_pushinteger(state, step.x_offset);
                    lua_setfield(state, step_table, "xOffset");
                    if (track.has_headers) {
                        lua_pushinteger(state, step.auxiliary);
                        lua_setfield(state, step_table, "auxiliary");
                    }
                    lua_rawseti(state, -2, lua_array_index(step_index));
                }
                lua_setfield(state, script_table, "steps");
                lua_setfield(state, -2, field_name);
            };
            push_script("frontScript", track.front_script);
            push_script("backScript", track.back_script);
        }
        if (track.has_headers) {
            const auto push_header = [&state,
                                      track_table](const char* field_name,
                                                   const producer::PictureHeaderResult& header) {
                lua_createtable(state, 0, 4);
                const int header_table = lua_gettop(state);
                lua_pushinteger(state, static_cast<lua_Integer>(header.program_id));
                lua_setfield(state, header_table, "programId");
                lua_pushinteger(state, header.delay);
                lua_setfield(state, header_table, "delay");
                lua_pushinteger(state, header.cry_delay);
                lua_setfield(state, header_table, "cryDelay");
                lua_pushinteger(state, header.total_ticks);
                lua_setfield(state, header_table, "totalTicks");
                lua_setfield(state, track_table, field_name);
            };
            push_header("frontHeader", track.front_header);
            push_header("backHeader", track.back_header);
            lua_pushinteger(state, static_cast<lua_Integer>(track.shadow_size));
            lua_setfield(state, track_table, "shadowSize");
        }
        lua_createtable(state, lua_array_length(track.samples.size()), 0);
        for (std::size_t sample_index = 0; sample_index < track.samples.size(); ++sample_index) {
            const producer::PictureTrackSampleResult& sample = track.samples[sample_index];
            lua_createtable(state, 0, 9);
            const int sample_table = lua_gettop(state);
            lua_pushinteger(state, sample.duration_ticks);
            lua_setfield(state, sample_table, "durationTicks");
            lua_pushinteger(state, sample.frame_index);
            lua_setfield(state, sample_table, "frameIndex");
            lua_pushinteger(state, sample.offset_x);
            lua_setfield(state, sample_table, "offsetX");
            lua_pushinteger(state, sample.offset_y);
            lua_setfield(state, sample_table, "offsetY");
            lua_pushnumber(state, sample.scale_x);
            lua_setfield(state, sample_table, "scaleX");
            lua_pushnumber(state, sample.scale_y);
            lua_setfield(state, sample_table, "scaleY");
            lua_pushnumber(state, sample.rotation_turns);
            lua_setfield(state, sample_table, "rotationTurns");
            lua_pushboolean(state, sample.visible ? 1 : 0);
            lua_setfield(state, sample_table, "visible");
            if (sample.has_blend) {
                lua_createtable(state, 0, 2);
                lua_createtable(state, 0, 3);
                lua_pushinteger(state, sample.blend.r);
                lua_setfield(state, -2, "r");
                lua_pushinteger(state, sample.blend.g);
                lua_setfield(state, -2, "g");
                lua_pushinteger(state, sample.blend.b);
                lua_setfield(state, -2, "b");
                lua_setfield(state, -2, "target");
                lua_pushinteger(state, sample.blend.coefficient);
                lua_setfield(state, -2, "coefficient");
                lua_setfield(state, sample_table, "paletteBlend");
            }
            lua_rawseti(state, -2, lua_array_index(sample_index));
        }
        lua_setfield(state, track_table, "samples");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "tracks");
    if (!tracks.header_programs.empty()) {
        lua_createtable(state, static_cast<int>(tracks.header_programs.size()), 0);
        const int programs_table = lua_gettop(state);
        for (std::size_t program_index = 0; program_index < tracks.header_programs.size();
             ++program_index) {
            const producer::PictureProgramSamplesResult& program =
                tracks.header_programs[program_index];
            lua_createtable(state, 0, 2);
            const int program_table = lua_gettop(state);
            lua_pushinteger(state, static_cast<lua_Integer>(program.program_id));
            lua_setfield(state, program_table, "programId");
            lua_createtable(state, static_cast<int>(program.samples.size()), 0);
            const int samples_table = lua_gettop(state);
            for (std::size_t sample_index = 0; sample_index < program.samples.size();
                 ++sample_index) {
                const producer::PictureTrackSampleResult& sample = program.samples[sample_index];
                lua_createtable(state, 0, 9);
                const int sample_table = lua_gettop(state);
                lua_pushinteger(state, sample.duration_ticks);
                lua_setfield(state, sample_table, "durationTicks");
                lua_pushinteger(state, sample.frame_index);
                lua_setfield(state, sample_table, "frameIndex");
                lua_pushinteger(state, sample.offset_x);
                lua_setfield(state, sample_table, "offsetX");
                lua_pushinteger(state, sample.offset_y);
                lua_setfield(state, sample_table, "offsetY");
                lua_pushnumber(state, sample.scale_x);
                lua_setfield(state, sample_table, "scaleX");
                lua_pushnumber(state, sample.scale_y);
                lua_setfield(state, sample_table, "scaleY");
                lua_pushnumber(state, sample.rotation_turns);
                lua_setfield(state, sample_table, "rotationTurns");
                lua_pushboolean(state, sample.visible ? 1 : 0);
                lua_setfield(state, sample_table, "visible");
                if (sample.has_blend) {
                    lua_createtable(state, 0, 2);
                    lua_createtable(state, 0, 3);
                    lua_pushinteger(state, sample.blend.r);
                    lua_setfield(state, -2, "r");
                    lua_pushinteger(state, sample.blend.g);
                    lua_setfield(state, -2, "g");
                    lua_pushinteger(state, sample.blend.b);
                    lua_setfield(state, -2, "b");
                    lua_setfield(state, -2, "target");
                    lua_pushinteger(state, sample.blend.coefficient);
                    lua_setfield(state, -2, "coefficient");
                    lua_setfield(state, sample_table, "paletteBlend");
                }
                lua_rawseti(state, samples_table, lua_array_index(sample_index));
            }
            lua_setfield(state, program_table, "samples");
            lua_rawseti(state, programs_table, lua_array_index(program_index));
        }
        lua_setfield(state, result, "headerPrograms");
    }
    return;
}
void push_resdat_validate_metadata(lua_State* state, const producer::ResdatValidateResult& resdat) {
    lua_createtable(state, 0, 2);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(resdat.list_record_counts.size()), 0);
    for (std::size_t index = 0; index < resdat.list_record_counts.size(); ++index) {
        lua_pushinteger(state, static_cast<lua_Integer>(resdat.list_record_counts[index]));
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "listRecordCounts");
    lua_pushinteger(state, static_cast<lua_Integer>(resdat.header_record_count));
    lua_setfield(state, result, "headerRecordCount");
    return;
}
void push_g2d_palette_metadata(lua_State* state, const producer::G2dPaletteResult& palette) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(palette.entries.size()), 0);
    for (std::size_t index = 0; index < palette.entries.size(); ++index) {
        const auto& entry = palette.entries[index];
        lua_createtable(state, 0, 6);
        lua_pushinteger(state, static_cast<lua_Integer>(entry.bank));
        lua_setfield(state, -2, "bank");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.index));
        lua_setfield(state, -2, "index");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.r));
        lua_setfield(state, -2, "r");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.g));
        lua_setfield(state, -2, "g");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.b));
        lua_setfield(state, -2, "b");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.a));
        lua_setfield(state, -2, "a");
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "entries");
    return;
}
void push_g2d_animation_metadata_metadata(
    lua_State* state, const producer::G2dAnimationMetadataResult& animation_metadata) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(animation_metadata.sequences.size()), 0);
    for (std::size_t sequence_index = 0; sequence_index < animation_metadata.sequences.size();
         ++sequence_index) {
        const auto& sequence = animation_metadata.sequences[sequence_index];
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.sequence_id));
        lua_setfield(state, -2, "sequenceId");
        push_string_field(state, -1, "playMode", sequence.play_mode);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.loop_start_frame_idx));
        lua_setfield(state, -2, "loopStartFrameIdx");
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < sequence.frames.size(); ++frame_index) {
            const auto& frame = sequence.frames[frame_index];
            lua_createtable(state, 0, 5);
            lua_pushinteger(state, static_cast<lua_Integer>(frame.frame_id));
            lua_setfield(state, -2, "frameId");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.cell));
            lua_setfield(state, -2, "cell");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.translate_x));
            lua_setfield(state, -2, "translateX");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.translate_y));
            lua_setfield(state, -2, "translateY");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.duration));
            lua_setfield(state, -2, "duration");
            push_string_field(state, -1, "element", frame.element);
            lua_pushnumber(state, frame.scale_x);
            lua_setfield(state, -2, "scaleX");
            lua_pushnumber(state, frame.scale_y);
            lua_setfield(state, -2, "scaleY");
            lua_pushnumber(state, frame.rotation);
            lua_setfield(state, -2, "rotation");
            lua_createtable(state, lua_array_length(frame.objects.size()), 0);
            for (std::size_t object_index = 0; object_index < frame.objects.size();
                 ++object_index) {
                const auto& object = frame.objects[object_index];
                lua_createtable(state, 0, 6);
                lua_pushinteger(state, object.x);
                lua_setfield(state, -2, "x");
                lua_pushinteger(state, object.y);
                lua_setfield(state, -2, "y");
                lua_pushinteger(state, static_cast<lua_Integer>(object.tile));
                lua_setfield(state, -2, "tile");
                lua_pushinteger(state, static_cast<lua_Integer>(object.palette));
                lua_setfield(state, -2, "palette");
                lua_pushinteger(state, static_cast<lua_Integer>(object.width));
                lua_setfield(state, -2, "width");
                lua_pushinteger(state, static_cast<lua_Integer>(object.height));
                lua_setfield(state, -2, "height");
                lua_pushboolean(state, object.flip_h);
                lua_setfield(state, -2, "flipH");
                lua_pushboolean(state, object.flip_v);
                lua_setfield(state, -2, "flipV");
                lua_pushboolean(state, object.affine);
                lua_setfield(state, -2, "affine");
                lua_pushboolean(state, object.disabled);
                lua_setfield(state, -2, "disabled");
                lua_pushinteger(state, static_cast<lua_Integer>(object.mode));
                lua_setfield(state, -2, "mode");
                lua_pushboolean(state, object.mosaic);
                lua_setfield(state, -2, "mosaic");
                lua_pushboolean(state, object.color_256);
                lua_setfield(state, -2, "color256");
                lua_pushinteger(state, static_cast<lua_Integer>(object.priority));
                lua_setfield(state, -2, "priority");
                lua_rawseti(state, -2, lua_array_index(object_index));
            }
            lua_setfield(state, -2, "objects");
            lua_rawseti(state, -2, lua_array_index(frame_index));
        }
        lua_setfield(state, -2, "frames");
        lua_rawseti(state, -2, lua_array_index(sequence_index));
    }
    lua_setfield(state, result, "sequences");
    return;
}
void push_g2d_screen_metadata(lua_State* state, const producer::G2dScreenResult& screen) {
    lua_createtable(state, 0, 4);
    const int result = lua_gettop(state);
    push_string_field(state, result, "path", screen.path);
    lua_pushinteger(state, static_cast<lua_Integer>(screen.width));
    lua_setfield(state, result, "width");
    lua_pushinteger(state, static_cast<lua_Integer>(screen.height));
    lua_setfield(state, result, "height");
    if (!screen.indices_path.empty())
        push_string_field(state, result, "indicesPath", screen.indices_path);
    if (!screen.pixels_sha1.empty())
        push_string_field(state, result, "pixelsSha1", screen.pixels_sha1);
    if (!screen.bytes_sha1.empty())
        push_string_field(state, result, "bytesSha1", screen.bytes_sha1);
    if (!screen.source_index_path.empty()) {
        push_string_field(state, result, "sourceIndexPath", screen.source_index_path);
        push_string_field(state, result, "sourceIndexSha1", screen.source_index_sha1);
    }
    if (!screen.mask_path.empty()) {
        push_string_field(state, result, "maskPath", screen.mask_path);
        push_string_field(state, result, "maskSha1", screen.mask_sha1);
    }
    if (!screen.frames.empty()) {
        lua_createtable(state, lua_array_length(screen.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < screen.frames.size(); ++frame_index) {
            const auto& frame = screen.frames[frame_index];
            lua_createtable(state, 0, 7);
            push_string_field(state, -1, "path", frame.path);
            lua_pushinteger(state, static_cast<lua_Integer>(frame.width));
            lua_setfield(state, -2, "width");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.height));
            lua_setfield(state, -2, "height");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_x));
            lua_setfield(state, -2, "originX");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_y));
            lua_setfield(state, -2, "originY");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.source_width));
            lua_setfield(state, -2, "sourceWidth");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.source_height));
            lua_setfield(state, -2, "sourceHeight");
            lua_rawseti(state, -2, lua_array_index(frame_index));
        }
        lua_setfield(state, result, "frames");
    }
    return;
}

void push_g2d_screen_renders_metadata(lua_State* state,
                                      const producer::G2dScreenRendersResult& renders) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, static_cast<int>(renders.renders.size()), 0);
    const int renders_table = lua_gettop(state);
    for (std::size_t index = 0; index < renders.renders.size(); ++index) {
        const producer::G2dScreenRenderResultEntry& entry = renders.renders[index];
        lua_createtable(state, 0, 6);
        const int entry_table = lua_gettop(state);
        push_string_field(state, entry_table, "key", entry.key);
        push_string_field(state, entry_table, "path", entry.path);
        lua_pushinteger(state, static_cast<lua_Integer>(entry.width));
        lua_setfield(state, entry_table, "width");
        lua_pushinteger(state, static_cast<lua_Integer>(entry.height));
        lua_setfield(state, entry_table, "height");
        if (!entry.pixels_sha1.empty())
            push_string_field(state, entry_table, "pixelsSha1", entry.pixels_sha1);
        if (!entry.source_index_path.empty()) {
            push_string_field(state, entry_table, "sourceIndexPath", entry.source_index_path);
            push_string_field(state, entry_table, "sourceIndexSha1", entry.source_index_sha1);
        }
        lua_rawseti(state, renders_table, lua_array_index(index));
    }
    lua_setfield(state, result, "renders");
}
void push_g2d_resdat_frames_metadata(lua_State* state, const producer::ResdatFramesResult& resdat) {
    lua_createtable(state, 0, 6);
    const int result = lua_gettop(state);
    const auto push_record = [state](const char* role,
                                     const producer::ResdatResourceRecordResult& record) {
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(record.narc_id));
        lua_setfield(state, -2, "narcId");
        lua_pushinteger(state, static_cast<lua_Integer>(record.file_id));
        lua_setfield(state, -2, "fileId");
        lua_pushboolean(state, record.compressed ? 1 : 0);
        lua_setfield(state, -2, "compressed");
        push_string_field(state, -1, "sha1", record.sha1);
        lua_pushinteger(state, static_cast<lua_Integer>(record.object_id));
        lua_setfield(state, -2, "objectId");
        lua_pushinteger(state, static_cast<lua_Integer>(record.vram));
        lua_setfield(state, -2, "vram");
        lua_pushinteger(state, static_cast<lua_Integer>(record.bank_count));
        lua_setfield(state, -2, "bankCount");
        push_string_field(state, -1, "decodedSha1", record.decoded_sha1);
        lua_setfield(state, -2, role);
    };
    push_record("character", resdat.character);
    push_record("palette", resdat.palette);
    push_record("cell", resdat.cell);
    push_record("animation", resdat.animation);
    push_string_field(state, result, "firstFramePath", resdat.first_frame_path);
    lua_createtable(state, lua_array_length(resdat.sequences.size()), 0);
    for (std::size_t sequence_index = 0; sequence_index < resdat.sequences.size();
         ++sequence_index) {
        const auto& sequence = resdat.sequences[sequence_index];
        lua_createtable(state, 0, 4);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.sequence_id));
        lua_setfield(state, -2, "sequenceId");
        push_string_field(state, -1, "playMode", sequence.play_mode);
        lua_pushinteger(state, static_cast<lua_Integer>(sequence.loop_start_frame_idx));
        lua_setfield(state, -2, "loopStartFrameIdx");
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < sequence.frames.size(); ++frame_index) {
            const auto& frame = sequence.frames[frame_index];
            lua_createtable(state, 0, 14);
            push_string_field(state, -1, "path", frame.path);
            lua_pushinteger(state, static_cast<lua_Integer>(frame.frame_id));
            lua_setfield(state, -2, "frameId");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.cell));
            lua_setfield(state, -2, "cell");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.duration));
            lua_setfield(state, -2, "duration");
            push_string_field(state, -1, "element", frame.element);
            lua_pushnumber(state, frame.scale_x);
            lua_setfield(state, -2, "scaleX");
            lua_pushnumber(state, frame.scale_y);
            lua_setfield(state, -2, "scaleY");
            lua_pushnumber(state, frame.rotation);
            lua_setfield(state, -2, "rotation");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.translate_x));
            lua_setfield(state, -2, "translateX");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.translate_y));
            lua_setfield(state, -2, "translateY");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.width));
            lua_setfield(state, -2, "width");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.height));
            lua_setfield(state, -2, "height");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_x));
            lua_setfield(state, -2, "originX");
            lua_pushinteger(state, static_cast<lua_Integer>(frame.origin_y));
            lua_setfield(state, -2, "originY");
            lua_rawseti(state, -2, lua_array_index(frame_index));
        }
        lua_setfield(state, -2, "frames");
        lua_rawseti(state, -2, lua_array_index(sequence_index));
    }
    lua_setfield(state, result, "sequences");
    if (!resdat.lists.empty()) {
        lua_createtable(state, lua_array_length(resdat.lists.size()), 0);
        for (std::size_t list_index = 0; list_index < resdat.lists.size(); ++list_index) {
            const auto& list = resdat.lists[list_index];
            lua_createtable(state, lua_array_length(list.size()), 0);
            for (std::size_t record_index = 0; record_index < list.size(); ++record_index) {
                const auto& record = list[record_index];
                lua_createtable(state, 0, 6);
                lua_pushinteger(state, static_cast<lua_Integer>(record.object_id));
                lua_setfield(state, -2, "objectId");
                lua_pushinteger(state, static_cast<lua_Integer>(record.narc_id));
                lua_setfield(state, -2, "narcId");
                lua_pushinteger(state, static_cast<lua_Integer>(record.file_id));
                lua_setfield(state, -2, "fileId");
                lua_pushboolean(state, record.compressed ? 1 : 0);
                lua_setfield(state, -2, "compressed");
                lua_pushinteger(state, static_cast<lua_Integer>(record.vram));
                lua_setfield(state, -2, "vram");
                lua_pushinteger(state, static_cast<lua_Integer>(record.bank_count));
                lua_setfield(state, -2, "bankCount");
                lua_rawseti(state, -2, lua_array_index(record_index));
            }
            lua_rawseti(state, -2, lua_array_index(list_index));
        }
        lua_setfield(state, result, "lists");
    }
    if (!resdat.header_sets.empty()) {
        lua_createtable(state, lua_array_length(resdat.header_sets.size()), 0);
        for (std::size_t row_index = 0; row_index < resdat.header_sets.size(); ++row_index) {
            const auto& row = resdat.header_sets[row_index];
            lua_createtable(state, 0, 4);
            lua_pushinteger(state, static_cast<lua_Integer>(row.character_id));
            lua_setfield(state, -2, "characterId");
            lua_pushinteger(state, static_cast<lua_Integer>(row.palette_id));
            lua_setfield(state, -2, "paletteId");
            lua_pushinteger(state, static_cast<lua_Integer>(row.cell_id));
            lua_setfield(state, -2, "cellId");
            lua_pushinteger(state, static_cast<lua_Integer>(row.animation_id));
            lua_setfield(state, -2, "animationId");
            lua_rawseti(state, -2, lua_array_index(row_index));
        }
        lua_setfield(state, result, "headerSets");
    }
    if (resdat.absolute_palette) {
        lua_createtable(state, 0, 5);
        lua_pushinteger(state, static_cast<lua_Integer>(resdat.absolute_palette->object_id));
        lua_setfield(state, -2, "objectId");
        lua_pushinteger(state, static_cast<lua_Integer>(resdat.absolute_palette->narc_id));
        lua_setfield(state, -2, "narcId");
        lua_pushinteger(state, static_cast<lua_Integer>(resdat.absolute_palette->file_id));
        lua_setfield(state, -2, "fileId");
        lua_pushinteger(state, static_cast<lua_Integer>(resdat.absolute_palette->local_bank));
        lua_setfield(state, -2, "localBank");
        push_string_field(state, -1, "decodedSha1", resdat.absolute_palette->decoded_sha1);
        lua_setfield(state, result, "absolutePalette");
    }
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
