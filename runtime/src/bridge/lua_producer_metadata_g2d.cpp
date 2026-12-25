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
    set_field(state, result, "path", cell.path);
    set_field(state, result, "width", static_cast<std::int64_t>(cell.width));
    set_field(state, result, "height", static_cast<std::int64_t>(cell.height));
    set_field(state, result, "originX", static_cast<std::int64_t>(cell.origin_x));
    set_field(state, result, "originY", static_cast<std::int64_t>(cell.origin_y));
    if (!cell.bytes_sha1.empty())
        set_field(state, result, "bytesSha1", cell.bytes_sha1);
    return;
}
void push_g2d_cell_bank_metadata(lua_State* state, const producer::G2dCellBankResult& bank) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(bank.cells.size()), 0);
    for (std::size_t index = 0; index < bank.cells.size(); ++index) {
        const producer::G2dCellBankCellResult& cell = bank.cells[index];
        lua_createtable(state, 0, 5);
        set_field(state, -1, "path", cell.path);
        set_field(state, -1, "width", static_cast<std::int64_t>(cell.width));
        set_field(state, -1, "height", static_cast<std::int64_t>(cell.height));
        set_field(state, -1, "originX", static_cast<std::int64_t>(cell.origin_x));
        set_field(state, -1, "originY", static_cast<std::int64_t>(cell.origin_y));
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
        set_field(state, -1, "id", static_cast<std::int64_t>(member.id));
        set_field(state, -1, "kind", member.kind);
        set_field(state, -1, "compressed", static_cast<bool>(member.compressed));
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "members");
    return;
}
void push_g2d_tiles_metadata(lua_State* state, const producer::G2dTilesResult& tiles) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    set_field(state, result, "path", tiles.path);
    set_field(state, result, "width", static_cast<std::int64_t>(tiles.width));
    set_field(state, result, "height", static_cast<std::int64_t>(tiles.height));
    if (!tiles.source_index_path.empty()) {
        set_field(state, result, "sourceIndexPath", tiles.source_index_path);
        set_field(state, result, "sourceIndexSha1", tiles.source_index_sha1);
    }
    if (!tiles.pixels_sha1.empty())
        set_field(state, result, "pixelsSha1", tiles.pixels_sha1);
    return;
}
void push_g2d_animation_metadata(lua_State* state, const producer::G2dAnimationResult& animation) {
    lua_createtable(state, 0, 3);
    const int result = lua_gettop(state);
    set_field(state, result, "playMode", animation.play_mode);
    set_field(state, result, "loopStartFrameIdx",
              static_cast<std::int64_t>(animation.loop_start_frame_idx));
    lua_createtable(state, lua_array_length(animation.frames.size()), 0);
    for (std::size_t index = 0; index < animation.frames.size(); ++index) {
        const auto& frame = animation.frames[index];
        lua_createtable(state, 0, 7);
        set_field(state, -1, "path", frame.path);
        set_field(state, -1, "frameId", static_cast<std::int64_t>(frame.frame_id));
        set_field(state, -1, "width", static_cast<std::int64_t>(frame.width));
        set_field(state, -1, "height", static_cast<std::int64_t>(frame.height));
        set_field(state, -1, "originX", static_cast<std::int64_t>(frame.origin_x));
        set_field(state, -1, "originY", static_cast<std::int64_t>(frame.origin_y));
        set_field(state, -1, "duration", static_cast<std::int64_t>(frame.duration));
        set_field(state, -1, "emptyCell", static_cast<bool>(frame.empty_cell ? 1 : 0));
        set_field(state, -1, "userAttr", static_cast<std::int64_t>(frame.user_attr));
        if (!frame.bytes_sha1.empty())
            set_field(state, -1, "bytesSha1", frame.bytes_sha1);
        if (!frame.mask_path.empty())
            set_field(state, -1, "maskPath", frame.mask_path);
        if (!frame.pixels_sha1.empty()) {
            set_field(state, -1, "pixelsSha1", frame.pixels_sha1);
            lua_createtable(state, lua_array_length(frame.source_indices.size()), 0);
            for (std::size_t variant_index = 0; variant_index < frame.source_indices.size();
                 ++variant_index) {
                const auto& variant = frame.source_indices[variant_index];
                lua_createtable(state, 0, 3);
                set_field(state, -1, "firstSlot", static_cast<std::int64_t>(variant.first_slot));
                set_field(state, -1, "path", variant.path);
                set_field(state, -1, "sha1", variant.sha1);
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
        set_field(state, -1, "sequenceId", static_cast<std::int64_t>(sequence.sequence_id));
        set_field(state, -1, "playMode", sequence.play_mode);
        set_field(state, -1, "loopStartFrameIdx",
                  static_cast<std::int64_t>(sequence.loop_start_frame_idx));
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t index = 0; index < sequence.frames.size(); ++index) {
            const auto& frame = sequence.frames[index];
            lua_createtable(state, 0, 7);
            set_field(state, -1, "path", frame.path);
            set_field(state, -1, "frameId", static_cast<std::int64_t>(frame.frame_id));
            set_field(state, -1, "width", static_cast<std::int64_t>(frame.width));
            set_field(state, -1, "height", static_cast<std::int64_t>(frame.height));
            set_field(state, -1, "originX", static_cast<std::int64_t>(frame.origin_x));
            set_field(state, -1, "originY", static_cast<std::int64_t>(frame.origin_y));
            set_field(state, -1, "duration", static_cast<std::int64_t>(frame.duration));
            set_field(state, -1, "emptyCell", static_cast<bool>(frame.empty_cell ? 1 : 0));
            set_field(state, -1, "userAttr", static_cast<std::int64_t>(frame.user_attr));
            if (!frame.pixels_sha1.empty()) {
                set_field(state, -1, "pixelsSha1", frame.pixels_sha1);
                lua_createtable(state, lua_array_length(frame.source_indices.size()), 0);
                for (std::size_t variant_index = 0; variant_index < frame.source_indices.size();
                     ++variant_index) {
                    const auto& variant = frame.source_indices[variant_index];
                    lua_createtable(state, 0, 3);
                    set_field(state, -1, "firstSlot",
                              static_cast<std::int64_t>(variant.first_slot));
                    set_field(state, -1, "path", variant.path);
                    set_field(state, -1, "sha1", variant.sha1);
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
    set_field(state, result, "metadataSha1", tracks.metadata_sha1);
    push_id_sequence(state, tracks.programs_used);
    lua_setfield(state, result, "programsUsed");
    lua_createtable(state, lua_array_length(tracks.program_sha1s.size()), 0);
    for (std::size_t index = 0; index < tracks.program_sha1s.size(); ++index) {
        lua_createtable(state, 0, 2);
        set_field(state, -1, "programId",
                  static_cast<std::int64_t>(tracks.program_sha1s[index].program_id));
        set_field(state, -1, "sha1", tracks.program_sha1s[index].sha1);
        lua_rawseti(state, -2, lua_array_index(index));
    }
    lua_setfield(state, result, "programSha1s");
    lua_createtable(state, lua_array_length(tracks.tracks.size()), 0);
    for (std::size_t index = 0; index < tracks.tracks.size(); ++index) {
        const producer::PictureTrackResultEntry& track = tracks.tracks[index];
        lua_createtable(state, 0, 6);
        const int track_table = lua_gettop(state);
        set_field(state, track_table, "key", track.key);
        set_field(state, track_table, "cryDelayTicks",
                  static_cast<std::int64_t>(track.cry_delay_ticks));
        lua_createtable(state, 0, 2);
        set_field(state, -1, "offsetX", static_cast<std::int64_t>(track.placement_x));
        set_field(state, -1, "offsetY", static_cast<std::int64_t>(track.placement_y));
        lua_setfield(state, track_table, "placement");
        set_field(state, track_table, "terminal", static_cast<bool>(track.terminal ? 1 : 0));
        set_field(state, track_table, "loopFrom", static_cast<std::int64_t>(track.loop_from));
        set_field(state, track_table, "programId", static_cast<std::int64_t>(track.program_id));
        if (track.has_script) {
            const auto push_script = [&state, &track](const char* field_name,
                                                      const producer::PictureScriptResult& script) {
                lua_createtable(state, 0, 2);
                const int script_table = lua_gettop(state);
                set_field(state, script_table, "cryDelay",
                          static_cast<std::int64_t>(script.cry_delay));
                lua_createtable(state, lua_array_length(script.steps.size()), 0);
                for (std::size_t step_index = 0; step_index < script.steps.size(); ++step_index) {
                    const auto& step = script.steps[step_index];
                    lua_createtable(state, 0, 3);
                    const int step_table = lua_gettop(state);
                    set_field(state, step_table, "next", static_cast<std::int64_t>(step.next));
                    set_field(state, step_table, "duration",
                              static_cast<std::int64_t>(step.duration));
                    set_field(state, step_table, "xOffset",
                              static_cast<std::int64_t>(step.x_offset));
                    if (track.has_headers) {
                        set_field(state, step_table, "auxiliary",
                                  static_cast<std::int64_t>(step.auxiliary));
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
                set_field(state, header_table, "programId",
                          static_cast<std::int64_t>(header.program_id));
                set_field(state, header_table, "delay", static_cast<std::int64_t>(header.delay));
                set_field(state, header_table, "cryDelay",
                          static_cast<std::int64_t>(header.cry_delay));
                set_field(state, header_table, "totalTicks",
                          static_cast<std::int64_t>(header.total_ticks));
                lua_setfield(state, track_table, field_name);
            };
            push_header("frontHeader", track.front_header);
            push_header("backHeader", track.back_header);
            set_field(state, track_table, "shadowSize",
                      static_cast<std::int64_t>(track.shadow_size));
        }
        lua_createtable(state, lua_array_length(track.samples.size()), 0);
        for (std::size_t sample_index = 0; sample_index < track.samples.size(); ++sample_index) {
            const producer::PictureTrackSampleResult& sample = track.samples[sample_index];
            lua_createtable(state, 0, 9);
            const int sample_table = lua_gettop(state);
            set_field(state, sample_table, "durationTicks",
                      static_cast<std::int64_t>(sample.duration_ticks));
            set_field(state, sample_table, "frameIndex",
                      static_cast<std::int64_t>(sample.frame_index));
            set_field(state, sample_table, "offsetX", static_cast<std::int64_t>(sample.offset_x));
            set_field(state, sample_table, "offsetY", static_cast<std::int64_t>(sample.offset_y));
            set_field(state, sample_table, "scaleX", static_cast<double>(sample.scale_x));
            set_field(state, sample_table, "scaleY", static_cast<double>(sample.scale_y));
            set_field(state, sample_table, "rotationTurns",
                      static_cast<double>(sample.rotation_turns));
            set_field(state, sample_table, "visible", static_cast<bool>(sample.visible ? 1 : 0));
            if (sample.has_blend) {
                lua_createtable(state, 0, 2);
                lua_createtable(state, 0, 3);
                set_field(state, -1, "r", static_cast<std::int64_t>(sample.blend.r));
                set_field(state, -1, "g", static_cast<std::int64_t>(sample.blend.g));
                set_field(state, -1, "b", static_cast<std::int64_t>(sample.blend.b));
                lua_setfield(state, -2, "target");
                set_field(state, -1, "coefficient",
                          static_cast<std::int64_t>(sample.blend.coefficient));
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
            set_field(state, program_table, "programId",
                      static_cast<std::int64_t>(program.program_id));
            lua_createtable(state, static_cast<int>(program.samples.size()), 0);
            const int samples_table = lua_gettop(state);
            for (std::size_t sample_index = 0; sample_index < program.samples.size();
                 ++sample_index) {
                const producer::PictureTrackSampleResult& sample = program.samples[sample_index];
                lua_createtable(state, 0, 9);
                const int sample_table = lua_gettop(state);
                set_field(state, sample_table, "durationTicks",
                          static_cast<std::int64_t>(sample.duration_ticks));
                set_field(state, sample_table, "frameIndex",
                          static_cast<std::int64_t>(sample.frame_index));
                set_field(state, sample_table, "offsetX",
                          static_cast<std::int64_t>(sample.offset_x));
                set_field(state, sample_table, "offsetY",
                          static_cast<std::int64_t>(sample.offset_y));
                set_field(state, sample_table, "scaleX", static_cast<double>(sample.scale_x));
                set_field(state, sample_table, "scaleY", static_cast<double>(sample.scale_y));
                set_field(state, sample_table, "rotationTurns",
                          static_cast<double>(sample.rotation_turns));
                set_field(state, sample_table, "visible",
                          static_cast<bool>(sample.visible ? 1 : 0));
                if (sample.has_blend) {
                    lua_createtable(state, 0, 2);
                    lua_createtable(state, 0, 3);
                    set_field(state, -1, "r", static_cast<std::int64_t>(sample.blend.r));
                    set_field(state, -1, "g", static_cast<std::int64_t>(sample.blend.g));
                    set_field(state, -1, "b", static_cast<std::int64_t>(sample.blend.b));
                    lua_setfield(state, -2, "target");
                    set_field(state, -1, "coefficient",
                              static_cast<std::int64_t>(sample.blend.coefficient));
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
    set_field(state, result, "headerRecordCount",
              static_cast<std::int64_t>(resdat.header_record_count));
    return;
}
void push_g2d_palette_metadata(lua_State* state, const producer::G2dPaletteResult& palette) {
    lua_createtable(state, 0, 1);
    const int result = lua_gettop(state);
    lua_createtable(state, lua_array_length(palette.entries.size()), 0);
    for (std::size_t index = 0; index < palette.entries.size(); ++index) {
        const auto& entry = palette.entries[index];
        lua_createtable(state, 0, 6);
        set_field(state, -1, "bank", static_cast<std::int64_t>(entry.bank));
        set_field(state, -1, "index", static_cast<std::int64_t>(entry.index));
        set_field(state, -1, "r", static_cast<std::int64_t>(entry.r));
        set_field(state, -1, "g", static_cast<std::int64_t>(entry.g));
        set_field(state, -1, "b", static_cast<std::int64_t>(entry.b));
        set_field(state, -1, "a", static_cast<std::int64_t>(entry.a));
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
        set_field(state, -1, "sequenceId", static_cast<std::int64_t>(sequence.sequence_id));
        set_field(state, -1, "playMode", sequence.play_mode);
        set_field(state, -1, "loopStartFrameIdx",
                  static_cast<std::int64_t>(sequence.loop_start_frame_idx));
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < sequence.frames.size(); ++frame_index) {
            const auto& frame = sequence.frames[frame_index];
            lua_createtable(state, 0, 5);
            set_field(state, -1, "frameId", static_cast<std::int64_t>(frame.frame_id));
            set_field(state, -1, "cell", static_cast<std::int64_t>(frame.cell));
            set_field(state, -1, "translateX", static_cast<std::int64_t>(frame.translate_x));
            set_field(state, -1, "translateY", static_cast<std::int64_t>(frame.translate_y));
            set_field(state, -1, "duration", static_cast<std::int64_t>(frame.duration));
            set_field(state, -1, "element", frame.element);
            set_field(state, -1, "scaleX", static_cast<double>(frame.scale_x));
            set_field(state, -1, "scaleY", static_cast<double>(frame.scale_y));
            set_field(state, -1, "rotation", static_cast<double>(frame.rotation));
            lua_createtable(state, lua_array_length(frame.objects.size()), 0);
            for (std::size_t object_index = 0; object_index < frame.objects.size();
                 ++object_index) {
                const auto& object = frame.objects[object_index];
                lua_createtable(state, 0, 6);
                set_field(state, -1, "x", static_cast<std::int64_t>(object.x));
                set_field(state, -1, "y", static_cast<std::int64_t>(object.y));
                set_field(state, -1, "tile", static_cast<std::int64_t>(object.tile));
                set_field(state, -1, "palette", static_cast<std::int64_t>(object.palette));
                set_field(state, -1, "width", static_cast<std::int64_t>(object.width));
                set_field(state, -1, "height", static_cast<std::int64_t>(object.height));
                set_field(state, -1, "flipH", static_cast<bool>(object.flip_h));
                set_field(state, -1, "flipV", static_cast<bool>(object.flip_v));
                set_field(state, -1, "affine", static_cast<bool>(object.affine));
                set_field(state, -1, "disabled", static_cast<bool>(object.disabled));
                set_field(state, -1, "mode", static_cast<std::int64_t>(object.mode));
                set_field(state, -1, "mosaic", static_cast<bool>(object.mosaic));
                set_field(state, -1, "color256", static_cast<bool>(object.color_256));
                set_field(state, -1, "priority", static_cast<std::int64_t>(object.priority));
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
    set_field(state, result, "path", screen.path);
    set_field(state, result, "width", static_cast<std::int64_t>(screen.width));
    set_field(state, result, "height", static_cast<std::int64_t>(screen.height));
    if (!screen.indices_path.empty())
        set_field(state, result, "indicesPath", screen.indices_path);
    if (!screen.pixels_sha1.empty())
        set_field(state, result, "pixelsSha1", screen.pixels_sha1);
    if (!screen.bytes_sha1.empty())
        set_field(state, result, "bytesSha1", screen.bytes_sha1);
    if (!screen.source_index_path.empty()) {
        set_field(state, result, "sourceIndexPath", screen.source_index_path);
        set_field(state, result, "sourceIndexSha1", screen.source_index_sha1);
    }
    if (!screen.mask_path.empty()) {
        set_field(state, result, "maskPath", screen.mask_path);
        set_field(state, result, "maskSha1", screen.mask_sha1);
    }
    if (!screen.frames.empty()) {
        lua_createtable(state, lua_array_length(screen.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < screen.frames.size(); ++frame_index) {
            const auto& frame = screen.frames[frame_index];
            lua_createtable(state, 0, 7);
            set_field(state, -1, "path", frame.path);
            set_field(state, -1, "width", static_cast<std::int64_t>(frame.width));
            set_field(state, -1, "height", static_cast<std::int64_t>(frame.height));
            set_field(state, -1, "originX", static_cast<std::int64_t>(frame.origin_x));
            set_field(state, -1, "originY", static_cast<std::int64_t>(frame.origin_y));
            set_field(state, -1, "sourceWidth", static_cast<std::int64_t>(frame.source_width));
            set_field(state, -1, "sourceHeight", static_cast<std::int64_t>(frame.source_height));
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
        set_field(state, entry_table, "key", entry.key);
        set_field(state, entry_table, "path", entry.path);
        set_field(state, entry_table, "width", static_cast<std::int64_t>(entry.width));
        set_field(state, entry_table, "height", static_cast<std::int64_t>(entry.height));
        if (!entry.pixels_sha1.empty())
            set_field(state, entry_table, "pixelsSha1", entry.pixels_sha1);
        if (!entry.source_index_path.empty()) {
            set_field(state, entry_table, "sourceIndexPath", entry.source_index_path);
            set_field(state, entry_table, "sourceIndexSha1", entry.source_index_sha1);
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
        set_field(state, -1, "narcId", static_cast<std::int64_t>(record.narc_id));
        set_field(state, -1, "fileId", static_cast<std::int64_t>(record.file_id));
        set_field(state, -1, "compressed", static_cast<bool>(record.compressed ? 1 : 0));
        set_field(state, -1, "sha1", record.sha1);
        set_field(state, -1, "objectId", static_cast<std::int64_t>(record.object_id));
        set_field(state, -1, "vram", static_cast<std::int64_t>(record.vram));
        set_field(state, -1, "bankCount", static_cast<std::int64_t>(record.bank_count));
        set_field(state, -1, "decodedSha1", record.decoded_sha1);
        lua_setfield(state, -2, role);
    };
    push_record("character", resdat.character);
    push_record("palette", resdat.palette);
    push_record("cell", resdat.cell);
    push_record("animation", resdat.animation);
    set_field(state, result, "firstFramePath", resdat.first_frame_path);
    lua_createtable(state, lua_array_length(resdat.sequences.size()), 0);
    for (std::size_t sequence_index = 0; sequence_index < resdat.sequences.size();
         ++sequence_index) {
        const auto& sequence = resdat.sequences[sequence_index];
        lua_createtable(state, 0, 4);
        set_field(state, -1, "sequenceId", static_cast<std::int64_t>(sequence.sequence_id));
        set_field(state, -1, "playMode", sequence.play_mode);
        set_field(state, -1, "loopStartFrameIdx",
                  static_cast<std::int64_t>(sequence.loop_start_frame_idx));
        lua_createtable(state, lua_array_length(sequence.frames.size()), 0);
        for (std::size_t frame_index = 0; frame_index < sequence.frames.size(); ++frame_index) {
            const auto& frame = sequence.frames[frame_index];
            lua_createtable(state, 0, 14);
            set_field(state, -1, "path", frame.path);
            set_field(state, -1, "frameId", static_cast<std::int64_t>(frame.frame_id));
            set_field(state, -1, "cell", static_cast<std::int64_t>(frame.cell));
            set_field(state, -1, "duration", static_cast<std::int64_t>(frame.duration));
            set_field(state, -1, "element", frame.element);
            set_field(state, -1, "scaleX", static_cast<double>(frame.scale_x));
            set_field(state, -1, "scaleY", static_cast<double>(frame.scale_y));
            set_field(state, -1, "rotation", static_cast<double>(frame.rotation));
            set_field(state, -1, "translateX", static_cast<std::int64_t>(frame.translate_x));
            set_field(state, -1, "translateY", static_cast<std::int64_t>(frame.translate_y));
            set_field(state, -1, "width", static_cast<std::int64_t>(frame.width));
            set_field(state, -1, "height", static_cast<std::int64_t>(frame.height));
            set_field(state, -1, "originX", static_cast<std::int64_t>(frame.origin_x));
            set_field(state, -1, "originY", static_cast<std::int64_t>(frame.origin_y));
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
                set_field(state, -1, "objectId", static_cast<std::int64_t>(record.object_id));
                set_field(state, -1, "narcId", static_cast<std::int64_t>(record.narc_id));
                set_field(state, -1, "fileId", static_cast<std::int64_t>(record.file_id));
                set_field(state, -1, "compressed", static_cast<bool>(record.compressed ? 1 : 0));
                set_field(state, -1, "vram", static_cast<std::int64_t>(record.vram));
                set_field(state, -1, "bankCount", static_cast<std::int64_t>(record.bank_count));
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
            set_field(state, -1, "characterId", static_cast<std::int64_t>(row.character_id));
            set_field(state, -1, "paletteId", static_cast<std::int64_t>(row.palette_id));
            set_field(state, -1, "cellId", static_cast<std::int64_t>(row.cell_id));
            set_field(state, -1, "animationId", static_cast<std::int64_t>(row.animation_id));
            lua_rawseti(state, -2, lua_array_index(row_index));
        }
        lua_setfield(state, result, "headerSets");
    }
    if (resdat.absolute_palette) {
        lua_createtable(state, 0, 5);
        set_field(state, -1, "objectId",
                  static_cast<std::int64_t>(resdat.absolute_palette->object_id));
        set_field(state, -1, "narcId", static_cast<std::int64_t>(resdat.absolute_palette->narc_id));
        set_field(state, -1, "fileId", static_cast<std::int64_t>(resdat.absolute_palette->file_id));
        set_field(state, -1, "localBank",
                  static_cast<std::int64_t>(resdat.absolute_palette->local_bank));
        set_field(state, -1, "decodedSha1", resdat.absolute_palette->decoded_sha1);
        lua_setfield(state, result, "absolutePalette");
    }
    return;
}

} // namespace portemon::runtime::bridge::lua_producer_detail
