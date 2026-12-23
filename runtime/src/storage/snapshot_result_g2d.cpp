// G2D snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <set>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::G2dCellResult> decode_g2d_cell(const Json& value) {
    if (!exact_fields(value,
                      {"type", "path", "width", "height", "originX", "originY", "bytesSha1"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty() ||
        !value.at("bytesSha1").is_string())
        return Result<producer::G2dCellResult>::failure(
            malformed("snapshot g2d-cell result is invalid"));
    producer::G2dCellResult result;
    result.path = value.at("path").get<std::string>();
    result.bytes_sha1 = value.at("bytesSha1").get<std::string>();
    if (!result.bytes_sha1.empty() && result.bytes_sha1.size() != 40U)
        return Result<producer::G2dCellResult>::failure(
            malformed("snapshot g2d-cell result is invalid"));
    if (!read_u32(value.at("width"), result.width) || result.width == 0U || result.width > 4096U ||
        !read_u32(value.at("height"), result.height) || result.height == 0U ||
        result.height > 4096U || !read_i32(value.at("originX"), result.origin_x) ||
        result.origin_x < -4096 || result.origin_x > 4096 ||
        !read_i32(value.at("originY"), result.origin_y) || result.origin_y < -4096 ||
        result.origin_y > 4096)
        return Result<producer::G2dCellResult>::failure(
            malformed("snapshot g2d-cell dimensions are invalid"));
    return Result<producer::G2dCellResult>::success(std::move(result));
}
Result<producer::G2dCellBankResult> decode_g2d_cell_bank(const Json& value) {
    if (!exact_fields(value, {"type", "cells"}) || !value.at("cells").is_array() ||
        value.at("cells").empty() || value.at("cells").size() > 4096U)
        return Result<producer::G2dCellBankResult>::failure(
            malformed("snapshot g2d-cell-bank result is invalid"));
    producer::G2dCellBankResult result;
    for (const Json& item : value.at("cells")) {
        if (!exact_fields(item, {"path", "width", "height", "originX", "originY"}) ||
            !item.at("path").is_string() || item.at("path").get<std::string>().empty())
            return Result<producer::G2dCellBankResult>::failure(
                malformed("snapshot g2d-cell-bank result is invalid"));
        producer::G2dCellBankCellResult cell;
        cell.path = item.at("path").get<std::string>();
        if (!read_u32(item.at("width"), cell.width) || cell.width == 0U || cell.width > 4096U ||
            !read_u32(item.at("height"), cell.height) || cell.height == 0U || cell.height > 4096U ||
            !read_i32(item.at("originX"), cell.origin_x) || cell.origin_x < -4096 ||
            cell.origin_x > 4096 || !read_i32(item.at("originY"), cell.origin_y) ||
            cell.origin_y < -4096 || cell.origin_y > 4096)
            return Result<producer::G2dCellBankResult>::failure(
                malformed("snapshot g2d-cell-bank dimensions are invalid"));
        result.cells.push_back(std::move(cell));
    }
    return Result<producer::G2dCellBankResult>::success(std::move(result));
}
Result<producer::G2dArchiveScanResult> decode_g2d_archive_scan(const Json& value) {
    if (!exact_fields(value, {"type", "members"}) || !value.at("members").is_array() ||
        value.at("members").empty() || value.at("members").size() > 65536U)
        return Result<producer::G2dArchiveScanResult>::failure(
            malformed("snapshot g2d-archive-scan result is invalid"));
    producer::G2dArchiveScanResult result;
    for (std::size_t index = 0; index < value.at("members").size(); ++index) {
        const Json& item = value.at("members")[index];
        if (!exact_fields(item, {"id", "kind", "compressed"}) || !item.at("kind").is_string() ||
            !item.at("compressed").is_boolean())
            return Result<producer::G2dArchiveScanResult>::failure(
                malformed("snapshot g2d-archive-scan result is invalid"));
        producer::G2dArchiveScanMemberResult member;
        member.kind = item.at("kind").get<std::string>();
        member.compressed = item.at("compressed").get<bool>();
        if ((member.kind != "character" && member.kind != "palette" && member.kind != "cell" &&
             member.kind != "animation" && member.kind != "screen") ||
            !read_u32(item.at("id"), member.id) || member.id != static_cast<std::uint32_t>(index))
            return Result<producer::G2dArchiveScanResult>::failure(
                malformed("snapshot g2d-archive-scan result is invalid"));
        result.members.push_back(std::move(member));
    }
    return Result<producer::G2dArchiveScanResult>::success(std::move(result));
}
Result<producer::G2dTilesResult> decode_g2d_tiles(const Json& value) {
    if (!exact_fields(value, {"type", "path", "width", "height", "sourceIndexPath",
                              "sourceIndexSha1", "pixelsSha1"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty() ||
        !value.at("sourceIndexPath").is_string() || !value.at("sourceIndexSha1").is_string() ||
        !value.at("pixelsSha1").is_string())
        return Result<producer::G2dTilesResult>::failure(
            malformed("snapshot g2d-tiles result is invalid"));
    producer::G2dTilesResult result;
    result.path = value.at("path").get<std::string>();
    result.source_index_path = value.at("sourceIndexPath").get<std::string>();
    result.source_index_sha1 = value.at("sourceIndexSha1").get<std::string>();
    result.pixels_sha1 = value.at("pixelsSha1").get<std::string>();
    if (!read_u32(value.at("width"), result.width) || result.width == 0U ||
        result.width % 8U != 0U || result.width > 4096U ||
        !read_u32(value.at("height"), result.height) || result.height == 0U ||
        result.height % 8U != 0U || result.height > 4096U)
        return Result<producer::G2dTilesResult>::failure(
            malformed("snapshot g2d-tiles dimensions are invalid"));
    return Result<producer::G2dTilesResult>::success(std::move(result));
}
Result<producer::G2dAnimationResult> decode_g2d_animation(const Json& value) {
    if (!exact_fields(value, {"type", "playMode", "loopStartFrameIdx", "frames"}) ||
        !value.at("playMode").is_string() || !value.at("frames").is_array())
        return Result<producer::G2dAnimationResult>::failure(
            malformed("snapshot g2d-animation result is invalid"));
    producer::G2dAnimationResult result;
    result.play_mode = value.at("playMode").get<std::string>();
    if (result.play_mode != "forward" && result.play_mode != "forward_loop" &&
        result.play_mode != "reverse" && result.play_mode != "reverse_loop")
        return Result<producer::G2dAnimationResult>::failure(
            malformed("snapshot g2d-animation play mode is invalid"));
    if (!read_u32(value.at("loopStartFrameIdx"), result.loop_start_frame_idx) ||
        result.loop_start_frame_idx > 65535U || value.at("frames").empty() ||
        value.at("frames").size() > 4096U)
        return Result<producer::G2dAnimationResult>::failure(
            malformed("snapshot g2d-animation frames are invalid"));
    std::set<std::uint32_t> frame_ids;
    for (const Json& item : value.at("frames")) {
        if (!allowed_fields(item,
                            {"path", "frameId", "width", "height", "originX", "originY", "duration",
                             "emptyCell", "pixelsSha1", "bytesSha1", "sourceIndices"},
                            {"maskPath", "pixels"}) ||
            (item.contains("pixels") && !item.at("pixels").is_string()) ||
            !item.at("emptyCell").is_boolean() || !item.at("path").is_string() ||
            !item.at("pixelsSha1").is_string() || !item.at("bytesSha1").is_string() ||
            !item.at("sourceIndices").is_array())
            return Result<producer::G2dAnimationResult>::failure(
                malformed("snapshot g2d-animation frame is invalid"));
        producer::G2dAnimationFrameResult frame;
        frame.path = item.at("path").get<std::string>();
        frame.empty_cell = item.at("emptyCell").get<bool>();
        frame.pixels_sha1 = item.at("pixelsSha1").get<std::string>();
        frame.bytes_sha1 = item.at("bytesSha1").get<std::string>();
        if (item.contains("pixels"))
            frame.pixels = item.at("pixels").get<std::string>();
        if (item.contains("maskPath")) {
            if (!item.at("maskPath").is_string() || item.at("maskPath").get<std::string>().empty())
                return Result<producer::G2dAnimationResult>::failure(
                    malformed("snapshot g2d-animation frame is invalid"));
            frame.mask_path = item.at("maskPath").get<std::string>();
        }
        for (const Json& variant : item.at("sourceIndices")) {
            if (!exact_fields(variant, {"firstSlot", "path", "sha1"}) ||
                !variant.at("path").is_string() || variant.at("path").get<std::string>().empty() ||
                !variant.at("sha1").is_string() ||
                variant.at("sha1").get<std::string>().size() != 40U)
                return Result<producer::G2dAnimationResult>::failure(
                    malformed("snapshot g2d-animation frame is invalid"));
            producer::G2dAnimationSourceIndexResult entry;
            if (!read_u32(variant.at("firstSlot"), entry.first_slot) || entry.first_slot > 223U)
                return Result<producer::G2dAnimationResult>::failure(
                    malformed("snapshot g2d-animation frame is invalid"));
            entry.path = variant.at("path").get<std::string>();
            entry.sha1 = variant.at("sha1").get<std::string>();
            frame.source_indices.push_back(std::move(entry));
        }
        if (!read_u32(item.at("frameId"), frame.frame_id) ||
            !frame_ids.insert(frame.frame_id).second || !read_u32(item.at("width"), frame.width) ||
            frame.width > 4096U || !read_u32(item.at("height"), frame.height) ||
            frame.height > 4096U || !read_i32(item.at("originX"), frame.origin_x) ||
            frame.origin_x < -8192 || frame.origin_x > 8192 ||
            !read_i32(item.at("originY"), frame.origin_y) || frame.origin_y < -8192 ||
            frame.origin_y > 8192 || !read_u32(item.at("duration"), frame.duration) ||
            frame.duration > 65535U)
            return Result<producer::G2dAnimationResult>::failure(
                malformed("snapshot g2d-animation frame is invalid"));
        // Producer validation commits exactly two frame shapes: a blank
        // empty-cell frame (0x0, no path, hashes, or source indices) and
        // a published frame (positive dimensions, non-empty path).
        const bool blank_frame = frame.empty_cell && frame.width == 0U && frame.height == 0U;
        if ((blank_frame && (!frame.path.empty() || !frame.pixels_sha1.empty() ||
                             !frame.bytes_sha1.empty() || !frame.source_indices.empty())) ||
            (!blank_frame && (frame.width == 0U || frame.height == 0U)) ||
            (!blank_frame && frame.path.empty()))
            return Result<producer::G2dAnimationResult>::failure(
                malformed("snapshot g2d-animation frame is invalid"));
        result.frames.push_back(std::move(frame));
    }
    return Result<producer::G2dAnimationResult>::success(std::move(result));
}
Result<producer::G2dAnimationBankResult> decode_g2d_animation_bank(const Json& value) {
    if (!exact_fields(value, {"type", "sequences"}) || !value.at("sequences").is_array() ||
        value.at("sequences").size() > 4096U)
        return Result<producer::G2dAnimationBankResult>::failure(
            malformed("snapshot g2d-animation-bank result is invalid"));
    producer::G2dAnimationBankResult result;
    std::set<std::uint32_t> sequence_ids;
    std::set<std::string> paths;
    for (const Json& item : value.at("sequences")) {
        if (!exact_fields(item, {"sequenceId", "playMode", "loopStartFrameIdx", "frames"}) ||
            !item.at("playMode").is_string() || !item.at("frames").is_array() ||
            item.at("frames").size() > 4096U)
            return Result<producer::G2dAnimationBankResult>::failure(
                malformed("snapshot g2d-animation-bank sequence is invalid"));
        producer::G2dAnimationBankSequenceResult sequence;
        sequence.play_mode = item.at("playMode").get<std::string>();
        if (sequence.play_mode != "forward" && sequence.play_mode != "forward_loop" &&
            sequence.play_mode != "reverse" && sequence.play_mode != "reverse_loop")
            return Result<producer::G2dAnimationBankResult>::failure(
                malformed("snapshot g2d-animation-bank play mode is invalid"));
        if (!read_u32(item.at("sequenceId"), sequence.sequence_id) ||
            !sequence_ids.insert(sequence.sequence_id).second ||
            !read_u32(item.at("loopStartFrameIdx"), sequence.loop_start_frame_idx) ||
            sequence.loop_start_frame_idx > 65535U)
            return Result<producer::G2dAnimationBankResult>::failure(
                malformed("snapshot g2d-animation-bank sequence is invalid"));
        std::set<std::uint32_t> frame_ids;
        for (const Json& frame_item : item.at("frames")) {
            if (!allowed_fields(frame_item,
                                {"path", "frameId", "width", "height", "originX", "originY",
                                 "duration", "emptyCell", "pixelsSha1", "bytesSha1",
                                 "sourceIndices"},
                                {"maskPath", "pixels"}) ||
                (frame_item.contains("pixels") && !frame_item.at("pixels").is_string()) ||
                !frame_item.at("emptyCell").is_boolean() || !frame_item.at("path").is_string() ||
                frame_item.at("path").get<std::string>().empty() ||
                !frame_item.at("pixelsSha1").is_string() ||
                !frame_item.at("bytesSha1").is_string() ||
                !frame_item.at("sourceIndices").is_array())
                return Result<producer::G2dAnimationBankResult>::failure(
                    malformed("snapshot g2d-animation-bank frame is invalid"));
            producer::G2dAnimationFrameResult frame;
            frame.path = frame_item.at("path").get<std::string>();
            frame.empty_cell = frame_item.at("emptyCell").get<bool>();
            frame.pixels_sha1 = frame_item.at("pixelsSha1").get<std::string>();
            frame.bytes_sha1 = frame_item.at("bytesSha1").get<std::string>();
            if (frame_item.contains("pixels"))
                frame.pixels = frame_item.at("pixels").get<std::string>();
            if (frame_item.contains("maskPath")) {
                if (!frame_item.at("maskPath").is_string() ||
                    frame_item.at("maskPath").get<std::string>().empty())
                    return Result<producer::G2dAnimationBankResult>::failure(
                        malformed("snapshot g2d-animation-bank frame is invalid"));
                frame.mask_path = frame_item.at("maskPath").get<std::string>();
            }
            for (const Json& variant : frame_item.at("sourceIndices")) {
                if (!exact_fields(variant, {"firstSlot", "path", "sha1"}) ||
                    !variant.at("path").is_string() ||
                    variant.at("path").get<std::string>().empty() ||
                    !variant.at("sha1").is_string() ||
                    variant.at("sha1").get<std::string>().size() != 40U)
                    return Result<producer::G2dAnimationBankResult>::failure(
                        malformed("snapshot g2d-animation-bank frame is invalid"));
                producer::G2dAnimationSourceIndexResult entry;
                if (!read_u32(variant.at("firstSlot"), entry.first_slot) ||
                    entry.first_slot > 223U ||
                    !paths.insert(variant.at("path").get<std::string>()).second)
                    return Result<producer::G2dAnimationBankResult>::failure(
                        malformed("snapshot g2d-animation-bank frame is invalid"));
                entry.path = variant.at("path").get<std::string>();
                entry.sha1 = variant.at("sha1").get<std::string>();
                frame.source_indices.push_back(std::move(entry));
            }
            if (!read_u32(frame_item.at("frameId"), frame.frame_id) ||
                !frame_ids.insert(frame.frame_id).second ||
                !read_u32(frame_item.at("width"), frame.width) || frame.width == 0U ||
                frame.width > 4096U || !read_u32(frame_item.at("height"), frame.height) ||
                frame.height == 0U || frame.height > 4096U ||
                !read_i32(frame_item.at("originX"), frame.origin_x) || frame.origin_x < -8192 ||
                frame.origin_x > 8192 || !read_i32(frame_item.at("originY"), frame.origin_y) ||
                frame.origin_y < -8192 || frame.origin_y > 8192 ||
                !read_u32(frame_item.at("duration"), frame.duration) || frame.duration > 65535U)
                return Result<producer::G2dAnimationBankResult>::failure(
                    malformed("snapshot g2d-animation-bank frame is invalid"));
            sequence.frames.push_back(std::move(frame));
        }
        result.sequences.push_back(std::move(sequence));
    }
    return Result<producer::G2dAnimationBankResult>::success(std::move(result));
}
Result<producer::PictureTracksResult> decode_picture_tracks(const Json& value) {
    if (!allowed_fields(value, {"type", "metadataSha1", "programsUsed", "programSha1s", "tracks"},
                        {"headerPrograms"}) ||
        !value.at("programsUsed").is_array() || value.at("programsUsed").size() > 1024U ||
        !value.at("programSha1s").is_array() ||
        value.at("programSha1s").size() != value.at("programsUsed").size() ||
        !value.at("tracks").is_array() || value.at("tracks").empty() ||
        value.at("tracks").size() > 1024U)
        return Result<producer::PictureTracksResult>::failure(
            malformed("snapshot picture tracks result is invalid"));
    producer::PictureTracksResult result;
    if (!value.at("metadataSha1").is_string() ||
        value.at("metadataSha1").get<std::string>().size() != 40U)
        return Result<producer::PictureTracksResult>::failure(
            malformed("snapshot picture tracks result is invalid"));
    result.metadata_sha1 = value.at("metadataSha1").get<std::string>();
    for (const Json& item : value.at("programsUsed")) {
        std::uint32_t program_id = 0;
        if (!read_u32(item, program_id))
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        result.programs_used.push_back(program_id);
    }
    for (std::size_t index = 0; index < value.at("programSha1s").size(); ++index) {
        const Json& item = value.at("programSha1s").at(index);
        if (!exact_fields(item, {"programId", "sha1"}) || !item.at("sha1").is_string() ||
            item.at("sha1").get<std::string>().size() != 40U)
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        producer::PictureProgramHashResult hash;
        if (!read_u32(item.at("programId"), hash.program_id) ||
            hash.program_id != result.programs_used[index])
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        hash.sha1 = item.at("sha1").get<std::string>();
        result.program_sha1s.push_back(std::move(hash));
    }
    const auto decode_script = [](const Json& script_item, producer::PictureScriptResult& script) {
        if (!exact_fields(script_item, {"cryDelay", "steps"}) ||
            !script_item.at("steps").is_array() || script_item.at("steps").size() != 10U)
            return false;
        script.steps.clear();
        if (!read_i32(script_item.at("cryDelay"), script.cry_delay))
            return false;
        for (const Json& step_item : script_item.at("steps")) {
            if (!allowed_fields(step_item, {"next", "duration", "xOffset"}, {"auxiliary"}))
                return false;
            producer::PictureScriptStepResult step;
            if (!read_i32(step_item.at("next"), step.next) ||
                !read_i32(step_item.at("duration"), step.duration) ||
                !read_i32(step_item.at("xOffset"), step.x_offset) ||
                (step_item.contains("auxiliary") &&
                 !read_i32(step_item.at("auxiliary"), step.auxiliary)))
                return false;
            script.steps.push_back(step);
        }
        return true;
    };
    for (const Json& item : value.at("tracks")) {
        const bool has_front = item.contains("frontScript");
        const bool has_back = item.contains("backScript");
        if (has_front != has_back ||
            !allowed_fields(
                item,
                {"key", "cryDelayTicks", "placementX", "placementY", "terminal", "loopFrom",
                 "programId", "samples"},
                {"frontScript", "backScript", "frontHeader", "backHeader", "shadowSize"}) ||
            !item.at("key").is_string() || item.at("key").get<std::string>().empty() ||
            !item.at("terminal").is_boolean() || !item.at("samples").is_array() ||
            item.at("samples").empty() || item.at("samples").size() > 65536U)
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        producer::PictureTrackResultEntry track;
        track.key = item.at("key").get<std::string>();
        track.terminal = item.at("terminal").get<bool>();
        if (!read_u32(item.at("programId"), track.program_id) ||
            !read_i32(item.at("cryDelayTicks"), track.cry_delay_ticks) ||
            !read_i32(item.at("placementX"), track.placement_x) ||
            !read_i32(item.at("placementY"), track.placement_y) ||
            !read_i32(item.at("loopFrom"), track.loop_from) ||
            (track.terminal ? track.loop_from != 0 : track.loop_from < 1))
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        for (const Json& sample_item : item.at("samples")) {
            if (!exact_fields(sample_item,
                              {"durationTicks", "frameIndex", "offsetX", "offsetY", "scaleX",
                               "scaleY", "rotationTurns", "visible", "blend"}) ||
                !sample_item.at("visible").is_boolean())
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
            producer::PictureTrackSampleResult sample;
            sample.visible = sample_item.at("visible").get<bool>();
            if (!read_i32(sample_item.at("durationTicks"), sample.duration_ticks) ||
                sample.duration_ticks < 1 ||
                !read_i32(sample_item.at("frameIndex"), sample.frame_index) ||
                !read_i32(sample_item.at("offsetX"), sample.offset_x) ||
                !read_i32(sample_item.at("offsetY"), sample.offset_y) ||
                !read_finite(sample_item.at("scaleX"), sample.scale_x) ||
                !read_finite(sample_item.at("scaleY"), sample.scale_y) ||
                !read_finite(sample_item.at("rotationTurns"), sample.rotation_turns))
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
            if (!sample_item.at("blend").is_null()) {
                const Json& blend = sample_item.at("blend");
                if (!exact_fields(blend, {"r", "g", "b", "coefficient"}) ||
                    !read_i32(blend.at("r"), sample.blend.r) ||
                    !read_i32(blend.at("g"), sample.blend.g) ||
                    !read_i32(blend.at("b"), sample.blend.b) ||
                    !read_i32(blend.at("coefficient"), sample.blend.coefficient))
                    return Result<producer::PictureTracksResult>::failure(
                        malformed("snapshot picture tracks result is invalid"));
                sample.has_blend = true;
            }
            track.samples.push_back(sample);
        }
        if (has_front) {
            track.has_script = true;
            if (!decode_script(item.at("frontScript"), track.front_script) ||
                !decode_script(item.at("backScript"), track.back_script))
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
        }
        const bool has_front_header = item.contains("frontHeader");
        const bool has_back_header = item.contains("backHeader");
        const bool has_shadow_size = item.contains("shadowSize");
        if (has_front_header != has_back_header || has_front_header != has_shadow_size)
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        if (has_front_header) {
            const auto decode_header = [](const Json& header_item,
                                          producer::PictureHeaderResult& header) {
                if (!exact_fields(header_item, {"programId", "delay", "cryDelay", "totalTicks"}))
                    return false;
                return read_u32(header_item.at("programId"), header.program_id) &&
                       read_i32(header_item.at("delay"), header.delay) &&
                       read_i32(header_item.at("cryDelay"), header.cry_delay) &&
                       read_i32(header_item.at("totalTicks"), header.total_ticks);
            };
            track.has_headers = true;
            if (!decode_header(item.at("frontHeader"), track.front_header) ||
                !decode_header(item.at("backHeader"), track.back_header) ||
                !read_u32(item.at("shadowSize"), track.shadow_size) || track.shadow_size > 255U)
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
        }
        result.tracks.push_back(std::move(track));
    }
    if (value.contains("headerPrograms")) {
        const Json& programs = value.at("headerPrograms");
        if (!programs.is_array() || programs.size() != result.programs_used.size())
            return Result<producer::PictureTracksResult>::failure(
                malformed("snapshot picture tracks result is invalid"));
        for (std::size_t index = 0; index < programs.size(); ++index) {
            const Json& program_item = programs.at(index);
            if (!exact_fields(program_item, {"programId", "samples"}) ||
                !program_item.at("samples").is_array() || program_item.at("samples").empty() ||
                program_item.at("samples").size() > 65536U)
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
            producer::PictureProgramSamplesResult program;
            if (!read_u32(program_item.at("programId"), program.program_id) ||
                program.program_id != result.programs_used[index])
                return Result<producer::PictureTracksResult>::failure(
                    malformed("snapshot picture tracks result is invalid"));
            for (const Json& sample_item : program_item.at("samples")) {
                if (!exact_fields(sample_item,
                                  {"durationTicks", "frameIndex", "offsetX", "offsetY", "scaleX",
                                   "scaleY", "rotationTurns", "visible", "blend"}) ||
                    !sample_item.at("visible").is_boolean())
                    return Result<producer::PictureTracksResult>::failure(
                        malformed("snapshot picture tracks result is invalid"));
                producer::PictureTrackSampleResult sample;
                sample.visible = sample_item.at("visible").get<bool>();
                if (!read_i32(sample_item.at("durationTicks"), sample.duration_ticks) ||
                    sample.duration_ticks < 1 ||
                    !read_i32(sample_item.at("frameIndex"), sample.frame_index) ||
                    !read_i32(sample_item.at("offsetX"), sample.offset_x) ||
                    !read_i32(sample_item.at("offsetY"), sample.offset_y) ||
                    !read_finite(sample_item.at("scaleX"), sample.scale_x) ||
                    !read_finite(sample_item.at("scaleY"), sample.scale_y) ||
                    !read_finite(sample_item.at("rotationTurns"), sample.rotation_turns))
                    return Result<producer::PictureTracksResult>::failure(
                        malformed("snapshot picture tracks result is invalid"));
                if (!sample_item.at("blend").is_null()) {
                    const Json& blend = sample_item.at("blend");
                    if (!exact_fields(blend, {"r", "g", "b", "coefficient"}) ||
                        !read_i32(blend.at("r"), sample.blend.r) ||
                        !read_i32(blend.at("g"), sample.blend.g) ||
                        !read_i32(blend.at("b"), sample.blend.b) ||
                        !read_i32(blend.at("coefficient"), sample.blend.coefficient))
                        return Result<producer::PictureTracksResult>::failure(
                            malformed("snapshot picture tracks result is invalid"));
                    sample.has_blend = true;
                }
                program.samples.push_back(sample);
            }
            result.header_programs.push_back(std::move(program));
        }
    }
    return Result<producer::PictureTracksResult>::success(std::move(result));
}
Result<producer::ResdatValidateResult> decode_resdat_validate(const Json& value) {
    if (!exact_fields(value, {"type", "listRecordCounts", "headerRecordCount"}) ||
        !value.at("listRecordCounts").is_array() || value.at("listRecordCounts").empty() ||
        value.at("listRecordCounts").size() > 64U)
        return Result<producer::ResdatValidateResult>::failure(
            malformed("snapshot resdat-validate result is invalid"));
    producer::ResdatValidateResult result;
    for (const Json& item : value.at("listRecordCounts")) {
        std::uint32_t count = 0;
        if (!read_u32(item, count))
            return Result<producer::ResdatValidateResult>::failure(
                malformed("snapshot resdat-validate result is invalid"));
        result.list_record_counts.push_back(count);
    }
    if (!read_u32(value.at("headerRecordCount"), result.header_record_count))
        return Result<producer::ResdatValidateResult>::failure(
            malformed("snapshot resdat-validate result is invalid"));
    return Result<producer::ResdatValidateResult>::success(std::move(result));
}
Result<producer::G2dPaletteResult> decode_g2d_palette(const Json& value) {
    if (!exact_fields(value, {"type", "entries"}) || !value.at("entries").is_array() ||
        value.at("entries").empty() || value.at("entries").size() > 65536U)
        return Result<producer::G2dPaletteResult>::failure(
            malformed("snapshot g2d-palette result is invalid"));
    producer::G2dPaletteResult result;
    for (const Json& item : value.at("entries")) {
        if (!exact_fields(item, {"bank", "index", "r", "g", "b", "a"}))
            return Result<producer::G2dPaletteResult>::failure(
                malformed("snapshot g2d-palette entry is invalid"));
        producer::G2dPaletteEntryResult entry;
        std::uint64_t red = 0;
        std::uint64_t green = 0;
        std::uint64_t blue = 0;
        std::uint64_t alpha = 0;
        if (!read_u32(item.at("bank"), entry.bank) || entry.bank > 255U ||
            !read_u32(item.at("index"), entry.index) || entry.index > 65535U ||
            !exact_unsigned(item.at("r"), 255U, red) ||
            !exact_unsigned(item.at("g"), 255U, green) ||
            !exact_unsigned(item.at("b"), 255U, blue) ||
            !exact_unsigned(item.at("a"), 255U, alpha) || alpha != 255U)
            return Result<producer::G2dPaletteResult>::failure(
                malformed("snapshot g2d-palette entry is invalid"));
        entry.r = static_cast<std::uint8_t>(red);
        entry.g = static_cast<std::uint8_t>(green);
        entry.b = static_cast<std::uint8_t>(blue);
        entry.a = static_cast<std::uint8_t>(alpha);
        result.entries.push_back(entry);
    }
    return Result<producer::G2dPaletteResult>::success(std::move(result));
}
Result<producer::G2dAnimationMetadataResult> decode_g2d_animation_metadata(const Json& value) {
    if (!exact_fields(value, {"type", "sequences"}) || !value.at("sequences").is_array() ||
        value.at("sequences").empty() || value.at("sequences").size() > 4096U)
        return Result<producer::G2dAnimationMetadataResult>::failure(
            malformed("snapshot g2d-animation-metadata result is invalid"));
    producer::G2dAnimationMetadataResult result;
    std::set<std::uint32_t> sequence_ids;
    for (const Json& item : value.at("sequences")) {
        if (!exact_fields(item, {"sequenceId", "playMode", "loopStartFrameIdx", "frames"}) ||
            !item.at("playMode").is_string() || item.at("playMode").get<std::string>().empty() ||
            !item.at("frames").is_array() || item.at("frames").empty() ||
            item.at("frames").size() > 4096U)
            return Result<producer::G2dAnimationMetadataResult>::failure(
                malformed("snapshot g2d-animation-metadata sequence is invalid"));
        producer::G2dAnimationMetadataSequenceResult sequence;
        if (!read_u32(item.at("sequenceId"), sequence.sequence_id) ||
            !sequence_ids.insert(sequence.sequence_id).second ||
            !read_u32(item.at("loopStartFrameIdx"), sequence.loop_start_frame_idx) ||
            sequence.loop_start_frame_idx >= item.at("frames").size())
            return Result<producer::G2dAnimationMetadataResult>::failure(
                malformed("snapshot g2d-animation-metadata sequence is invalid"));
        sequence.play_mode = item.at("playMode").get<std::string>();
        std::set<std::uint32_t> frame_ids;
        for (const Json& frame_item : item.at("frames")) {
            if (!exact_fields(frame_item,
                              {"frameId", "cell", "translateX", "translateY", "duration", "element",
                               "scaleX", "scaleY", "rotation", "objects"}) ||
                !frame_item.at("objects").is_array() || frame_item.at("objects").size() > 65535U)
                return Result<producer::G2dAnimationMetadataResult>::failure(
                    malformed("snapshot g2d-animation-metadata frame is invalid"));
            producer::G2dAnimationMetadataFrameResult frame;
            if (!read_u32(frame_item.at("frameId"), frame.frame_id) ||
                !frame_ids.insert(frame.frame_id).second ||
                !read_u32(frame_item.at("cell"), frame.cell) || frame.cell > 65535U ||
                !read_i32(frame_item.at("translateX"), frame.translate_x) ||
                !read_i32(frame_item.at("translateY"), frame.translate_y) ||
                !read_u32(frame_item.at("duration"), frame.duration) || frame.duration > 65535U ||
                !frame_item.at("element").is_string() ||
                !read_finite(frame_item.at("scaleX"), frame.scale_x) ||
                !read_finite(frame_item.at("scaleY"), frame.scale_y) ||
                !read_finite(frame_item.at("rotation"), frame.rotation))
                return Result<producer::G2dAnimationMetadataResult>::failure(
                    malformed("snapshot g2d-animation-metadata frame is invalid"));
            frame.element = frame_item.at("element").get<std::string>();
            if (frame.element != "none" && frame.element != "translate" &&
                frame.element != "affine")
                return Result<producer::G2dAnimationMetadataResult>::failure(
                    malformed("snapshot g2d-animation-metadata frame is invalid"));
            for (const Json& object_item : frame_item.at("objects")) {
                if (!exact_fields(object_item, {"x", "y", "tile", "palette", "width", "height",
                                                "flipH", "flipV", "affine", "disabled", "mode",
                                                "mosaic", "color256", "priority"}) ||
                    !object_item.at("flipH").is_boolean() ||
                    !object_item.at("flipV").is_boolean() ||
                    !object_item.at("affine").is_boolean() ||
                    !object_item.at("disabled").is_boolean() ||
                    !object_item.at("mosaic").is_boolean() ||
                    !object_item.at("color256").is_boolean())
                    return Result<producer::G2dAnimationMetadataResult>::failure(
                        malformed("snapshot g2d-animation-metadata frame is invalid"));
                producer::G2dAnimationMetadataObjectResult object;
                if (!read_i32(object_item.at("x"), object.x) || object.x < -4096 ||
                    object.x > 4096 || !read_i32(object_item.at("y"), object.y) ||
                    object.y < -4096 || object.y > 4096 ||
                    !read_u32(object_item.at("tile"), object.tile) || object.tile > 65535U ||
                    !read_u32(object_item.at("palette"), object.palette) || object.palette > 15U ||
                    !read_u32(object_item.at("width"), object.width) || object.width == 0U ||
                    object.width > 4096U || !read_u32(object_item.at("height"), object.height) ||
                    object.height == 0U || object.height > 4096U ||
                    !read_u32(object_item.at("mode"), object.mode) || object.mode > 3U ||
                    !read_u32(object_item.at("priority"), object.priority) || object.priority > 3U)
                    return Result<producer::G2dAnimationMetadataResult>::failure(
                        malformed("snapshot g2d-animation-metadata frame is invalid"));
                object.flip_h = object_item.at("flipH").get<bool>();
                object.flip_v = object_item.at("flipV").get<bool>();
                object.affine = object_item.at("affine").get<bool>();
                object.disabled = object_item.at("disabled").get<bool>();
                object.mosaic = object_item.at("mosaic").get<bool>();
                object.color_256 = object_item.at("color256").get<bool>();
                frame.objects.push_back(object);
            }
            sequence.frames.push_back(frame);
        }
        result.sequences.push_back(std::move(sequence));
    }
    return Result<producer::G2dAnimationMetadataResult>::success(std::move(result));
}
Result<producer::ResdatFramesResult> decode_g2d_resdat_frames(const Json& value) {
    const auto malformed_resdat = []() {
        return Result<producer::ResdatFramesResult>::failure(
            malformed("snapshot resdat-frames result is invalid"));
    };
    if (!allowed_fields(
            value,
            {"type", "character", "palette", "cell", "animation", "sequences", "firstFramePath"},
            {"lists", "headerSets", "absolutePalette"}) ||
        !value.at("firstFramePath").is_string() || !value.at("sequences").is_array() ||
        value.at("sequences").empty() || value.at("sequences").size() > 64U)
        return malformed_resdat();
    producer::ResdatFramesResult result;
    result.first_frame_path = value.at("firstFramePath").get<std::string>();
    const auto read_record = [&value](const char* role,
                                      producer::ResdatResourceRecordResult& record) {
        const Json& item = value.at(role);
        if (!item.is_object() ||
            !allowed_fields(item, {"narcId", "fileId", "compressed", "sha1"},
                            {"objectId", "vram", "bankCount", "decodedSha1"}) ||
            !item.at("compressed").is_boolean() || !item.at("sha1").is_string() ||
            item.at("sha1").get<std::string>().size() != 40U ||
            !read_u32(item.at("narcId"), record.narc_id) ||
            !read_u32(item.at("fileId"), record.file_id))
            return false;
        record.compressed = item.at("compressed").get<bool>();
        record.sha1 = item.at("sha1").get<std::string>();
        if (item.contains("objectId") && !read_u32(item.at("objectId"), record.object_id))
            return false;
        if (item.contains("vram") && !read_u32(item.at("vram"), record.vram))
            return false;
        if (item.contains("bankCount") && !read_u32(item.at("bankCount"), record.bank_count))
            return false;
        if (item.contains("decodedSha1")) {
            if (!item.at("decodedSha1").is_string() ||
                (item.at("decodedSha1").get<std::string>().size() != 0U &&
                 item.at("decodedSha1").get<std::string>().size() != 40U))
                return false;
            record.decoded_sha1 = item.at("decodedSha1").get<std::string>();
        }
        return true;
    };
    if (!read_record("character", result.character) || !read_record("palette", result.palette) ||
        !read_record("cell", result.cell) || !read_record("animation", result.animation))
        return malformed_resdat();
    std::set<std::uint32_t> sequence_ids;
    std::set<std::string> paths;
    for (const Json& item : value.at("sequences")) {
        if (!exact_fields(item, {"sequenceId", "playMode", "loopStartFrameIdx", "frames"}) ||
            !item.at("playMode").is_string() || item.at("playMode").get<std::string>().empty() ||
            !item.at("frames").is_array() || item.at("frames").empty() ||
            item.at("frames").size() > 4096U)
            return malformed_resdat();
        producer::ResdatSequenceResult sequence;
        if (!read_u32(item.at("sequenceId"), sequence.sequence_id) ||
            !sequence_ids.insert(sequence.sequence_id).second ||
            !read_u32(item.at("loopStartFrameIdx"), sequence.loop_start_frame_idx) ||
            sequence.loop_start_frame_idx >= item.at("frames").size())
            return malformed_resdat();
        sequence.play_mode = item.at("playMode").get<std::string>();
        std::set<std::uint32_t> frame_ids;
        for (const Json& frame_item : item.at("frames")) {
            if (!exact_fields(frame_item,
                              {"path", "frameId", "cell", "duration", "element", "scaleX", "scaleY",
                               "rotation", "translateX", "translateY", "width", "height", "originX",
                               "originY"}) ||
                !frame_item.at("path").is_string() ||
                frame_item.at("path").get<std::string>().empty() ||
                !frame_item.at("element").is_string())
                return malformed_resdat();
            producer::ResdatFrameResult frame;
            frame.path = frame_item.at("path").get<std::string>();
            frame.element = frame_item.at("element").get<std::string>();
            frame.sequence_id = sequence.sequence_id;
            if (!paths.insert(frame.path).second ||
                !read_u32(frame_item.at("frameId"), frame.frame_id) ||
                !frame_ids.insert(frame.frame_id).second ||
                !read_u32(frame_item.at("cell"), frame.cell) || frame.cell > 65535U ||
                !read_u32(frame_item.at("duration"), frame.duration) || frame.duration > 65535U ||
                !read_finite(frame_item.at("scaleX"), frame.scale_x) ||
                !read_finite(frame_item.at("scaleY"), frame.scale_y) ||
                !read_finite(frame_item.at("rotation"), frame.rotation) ||
                !read_i32(frame_item.at("translateX"), frame.translate_x) ||
                !read_i32(frame_item.at("translateY"), frame.translate_y) ||
                !read_u32(frame_item.at("width"), frame.width) || frame.width == 0U ||
                frame.width > 4096U || !read_u32(frame_item.at("height"), frame.height) ||
                frame.height == 0U || frame.height > 4096U ||
                !read_i32(frame_item.at("originX"), frame.origin_x) || frame.origin_x < -8192 ||
                frame.origin_x > 8192 || !read_i32(frame_item.at("originY"), frame.origin_y) ||
                frame.origin_y < -8192 || frame.origin_y > 8192 ||
                (frame.element != "none" && frame.element != "translate" &&
                 frame.element != "affine"))
                return malformed_resdat();
            sequence.frames.push_back(std::move(frame));
        }
        result.sequences.push_back(std::move(sequence));
    }
    if (value.contains("lists") && !value.at("lists").empty()) {
        const Json& lists = value.at("lists");
        if (!lists.is_array() || lists.size() != 4U)
            return malformed_resdat();
        for (const Json& list : lists) {
            if (!list.is_array() || list.size() > 65536U)
                return malformed_resdat();
            std::vector<producer::ResdatRecordProjection> projection;
            for (const Json& item : list) {
                if (!item.is_object() ||
                    !exact_fields(item, {"objectId", "narcId", "fileId", "compressed", "vram",
                                         "bankCount"}) ||
                    !item.at("compressed").is_boolean())
                    return malformed_resdat();
                producer::ResdatRecordProjection record;
                record.compressed = item.at("compressed").get<bool>();
                if (!read_u32(item.at("objectId"), record.object_id) ||
                    !read_u32(item.at("narcId"), record.narc_id) ||
                    !read_u32(item.at("fileId"), record.file_id) ||
                    !read_u32(item.at("vram"), record.vram) ||
                    !read_u32(item.at("bankCount"), record.bank_count))
                    return malformed_resdat();
                projection.push_back(record);
            }
            result.lists.push_back(std::move(projection));
        }
    }
    if (value.contains("headerSets") && !value.at("headerSets").empty()) {
        const Json& header_sets = value.at("headerSets");
        if (!header_sets.is_array() || header_sets.size() > 65536U)
            return malformed_resdat();
        for (const Json& item : header_sets) {
            if (!item.is_object() ||
                !exact_fields(item, {"characterId", "paletteId", "cellId", "animationId"}))
                return malformed_resdat();
            producer::ResdatHeaderSetProjection row;
            if (!read_u32(item.at("characterId"), row.character_id) ||
                !read_u32(item.at("paletteId"), row.palette_id) ||
                !read_u32(item.at("cellId"), row.cell_id) ||
                !read_u32(item.at("animationId"), row.animation_id))
                return malformed_resdat();
            result.header_sets.push_back(row);
        }
    }
    if (value.contains("absolutePalette") && !value.at("absolutePalette").is_null()) {
        const Json& item = value.at("absolutePalette");
        if (!item.is_object() ||
            !exact_fields(item, {"objectId", "narcId", "fileId", "localBank", "decodedSha1"}) ||
            !item.at("decodedSha1").is_string() ||
            item.at("decodedSha1").get<std::string>().size() != 40U)
            return malformed_resdat();
        producer::ResdatAbsolutePaletteResult absolute;
        absolute.decoded_sha1 = item.at("decodedSha1").get<std::string>();
        if (!read_u32(item.at("objectId"), absolute.object_id) ||
            !read_u32(item.at("narcId"), absolute.narc_id) ||
            !read_u32(item.at("fileId"), absolute.file_id) ||
            !read_u32(item.at("localBank"), absolute.local_bank))
            return malformed_resdat();
        result.absolute_palette = absolute;
    }
    return Result<producer::ResdatFramesResult>::success(std::move(result));
}
Result<producer::G2dScreenResult> decode_g2d_screen(const Json& value) {
    if (!allowed_fields(
            value, {"type", "path", "width", "height", "indicesPath", "pixelsSha1", "bytesSha1"},
            {"frames", "sourceIndexPath", "sourceIndexSha1", "maskPath", "maskSha1"}) ||
        !value.at("path").is_string() || value.at("path").get<std::string>().empty() ||
        !value.at("indicesPath").is_string() || !value.at("pixelsSha1").is_string() ||
        !value.at("bytesSha1").is_string())
        return Result<producer::G2dScreenResult>::failure(
            malformed("snapshot g2d-screen result is invalid"));
    producer::G2dScreenResult result;
    result.path = value.at("path").get<std::string>();
    result.indices_path = value.at("indicesPath").get<std::string>();
    result.pixels_sha1 = value.at("pixelsSha1").get<std::string>();
    result.bytes_sha1 = value.at("bytesSha1").get<std::string>();
    if (value.contains("sourceIndexPath"))
        result.source_index_path = value.at("sourceIndexPath").get<std::string>();
    if (value.contains("sourceIndexSha1"))
        result.source_index_sha1 = value.at("sourceIndexSha1").get<std::string>();
    if (value.contains("maskPath"))
        result.mask_path = value.at("maskPath").get<std::string>();
    if (value.contains("maskSha1"))
        result.mask_sha1 = value.at("maskSha1").get<std::string>();
    if (!read_u32(value.at("width"), result.width) ||
        !read_u32(value.at("height"), result.height) || result.width == 0U || result.height == 0U)
        return Result<producer::G2dScreenResult>::failure(
            malformed("snapshot g2d-screen result is invalid"));
    if (value.contains("frames") && !value.at("frames").empty()) {
        const Json& frames = value.at("frames");
        if (!frames.is_array() || frames.size() > 4096U)
            return Result<producer::G2dScreenResult>::failure(
                malformed("snapshot g2d-screen result is invalid"));
        for (const Json& item : frames) {
            if (!item.is_object() ||
                !exact_fields(item, {"path", "width", "height", "originX", "originY", "sourceWidth",
                                     "sourceHeight"}) ||
                !item.at("path").is_string() || item.at("path").get<std::string>().empty())
                return Result<producer::G2dScreenResult>::failure(
                    malformed("snapshot g2d-screen result is invalid"));
            producer::G2dScreenFrameResult frame;
            frame.path = item.at("path").get<std::string>();
            if (!read_u32(item.at("width"), frame.width) || frame.width == 0U ||
                frame.width > 4096U || !read_u32(item.at("height"), frame.height) ||
                frame.height == 0U || frame.height > 4096U ||
                !read_i32(item.at("originX"), frame.origin_x) ||
                !read_i32(item.at("originY"), frame.origin_y) ||
                !read_u32(item.at("sourceWidth"), frame.source_width) || frame.source_width == 0U ||
                frame.source_width > 4096U ||
                !read_u32(item.at("sourceHeight"), frame.source_height) ||
                frame.source_height == 0U || frame.source_height > 4096U)
                return Result<producer::G2dScreenResult>::failure(
                    malformed("snapshot g2d-screen result is invalid"));
            result.frames.push_back(std::move(frame));
        }
    }
    return Result<producer::G2dScreenResult>::success(std::move(result));
}
Json json_g2d_cell(const producer::G2dCellResult& cell_image) {
    return Json{{"type", "g2d_cell"},
                {"path", cell_image.path},
                {"width", cell_image.width},
                {"height", cell_image.height},
                {"originX", cell_image.origin_x},
                {"originY", cell_image.origin_y},
                {"bytesSha1", cell_image.bytes_sha1}};
}
Json json_g2d_cell_bank(const producer::G2dCellBankResult& cell_bank) {
    Json bank_cells = Json::array();
    for (const producer::G2dCellBankCellResult& bank_cell : cell_bank.cells) {
        bank_cells.push_back(Json{{"path", bank_cell.path},
                                  {"width", bank_cell.width},
                                  {"height", bank_cell.height},
                                  {"originX", bank_cell.origin_x},
                                  {"originY", bank_cell.origin_y}});
    }
    return Json{{"type", "g2d_cell_bank"}, {"cells", std::move(bank_cells)}};
}
Json json_g2d_archive_scan(const producer::G2dArchiveScanResult& scan_result) {
    Json scan_members = Json::array();
    for (const producer::G2dArchiveScanMemberResult& scan_member : scan_result.members) {
        scan_members.push_back(Json{{"id", scan_member.id},
                                    {"kind", scan_member.kind},
                                    {"compressed", scan_member.compressed}});
    }
    return Json{{"type", "g2d_archive_scan"}, {"members", std::move(scan_members)}};
}
Json json_g2d_tiles(const producer::G2dTilesResult& tiles) {
    return Json{{"type", "g2d_tiles"},
                {"path", tiles.path},
                {"width", tiles.width},
                {"height", tiles.height},
                {"sourceIndexPath", tiles.source_index_path},
                {"sourceIndexSha1", tiles.source_index_sha1},
                {"pixelsSha1", tiles.pixels_sha1}};
}
Json json_g2d_animation(const producer::G2dAnimationResult& animation_image) {
    Json frames = Json::array();
    for (const producer::G2dAnimationFrameResult& frame : animation_image.frames) {
        Json indices = Json::array();
        for (const producer::G2dAnimationSourceIndexResult& variant : frame.source_indices)
            indices.push_back(Json{
                {"firstSlot", variant.first_slot}, {"path", variant.path}, {"sha1", variant.sha1}});
        Json frame_json{{"path", frame.path},
                        {"frameId", frame.frame_id},
                        {"width", frame.width},
                        {"height", frame.height},
                        {"originX", frame.origin_x},
                        {"originY", frame.origin_y},
                        {"duration", frame.duration},
                        {"emptyCell", frame.empty_cell},
                        {"pixelsSha1", frame.pixels_sha1},
                        {"bytesSha1", frame.bytes_sha1},
                        {"sourceIndices", std::move(indices)}};
        if (!frame.mask_path.empty())
            frame_json["maskPath"] = frame.mask_path;
        if (!frame.pixels.empty())
            frame_json["pixels"] = frame.pixels;
        frames.push_back(std::move(frame_json));
    }
    return Json{{"type", "g2d_animation"},
                {"playMode", animation_image.play_mode},
                {"loopStartFrameIdx", animation_image.loop_start_frame_idx},
                {"frames", std::move(frames)}};
}
Json json_g2d_animation_bank(const producer::G2dAnimationBankResult& bank) {
    Json sequences = Json::array();
    for (const producer::G2dAnimationBankSequenceResult& sequence : bank.sequences) {
        Json frames = Json::array();
        for (const producer::G2dAnimationFrameResult& frame : sequence.frames) {
            Json indices = Json::array();
            for (const producer::G2dAnimationSourceIndexResult& variant : frame.source_indices)
                indices.push_back(Json{{"firstSlot", variant.first_slot},
                                       {"path", variant.path},
                                       {"sha1", variant.sha1}});
            Json frame_json{{"path", frame.path},
                            {"frameId", frame.frame_id},
                            {"width", frame.width},
                            {"height", frame.height},
                            {"originX", frame.origin_x},
                            {"originY", frame.origin_y},
                            {"duration", frame.duration},
                            {"emptyCell", frame.empty_cell},
                            {"pixelsSha1", frame.pixels_sha1},
                            {"bytesSha1", frame.bytes_sha1},
                            {"sourceIndices", std::move(indices)}};
            if (!frame.mask_path.empty())
                frame_json["maskPath"] = frame.mask_path;
            if (!frame.pixels.empty())
                frame_json["pixels"] = frame.pixels;
            frames.push_back(std::move(frame_json));
        }
        sequences.push_back(Json{{"sequenceId", sequence.sequence_id},
                                 {"playMode", sequence.play_mode},
                                 {"loopStartFrameIdx", sequence.loop_start_frame_idx},
                                 {"frames", std::move(frames)}});
    }
    return Json{{"type", "g2d_animation_bank"}, {"sequences", std::move(sequences)}};
}
Json json_picture_tracks(const producer::PictureTracksResult& tracks) {
    Json programs = Json::array();
    for (const std::uint32_t program_id : tracks.programs_used)
        programs.push_back(program_id);
    Json hashes = Json::array();
    for (const producer::PictureProgramHashResult& hash : tracks.program_sha1s)
        hashes.push_back(Json{{"programId", hash.program_id}, {"sha1", hash.sha1}});
    Json track_items = Json::array();
    for (const producer::PictureTrackResultEntry& track : tracks.tracks) {
        Json samples = Json::array();
        for (const producer::PictureTrackSampleResult& sample : track.samples) {
            Json blend = Json(nullptr);
            if (sample.has_blend) {
                blend = Json{{"r", sample.blend.r},
                             {"g", sample.blend.g},
                             {"b", sample.blend.b},
                             {"coefficient", sample.blend.coefficient}};
            }
            samples.push_back(Json{{"durationTicks", sample.duration_ticks},
                                   {"frameIndex", sample.frame_index},
                                   {"offsetX", sample.offset_x},
                                   {"offsetY", sample.offset_y},
                                   {"scaleX", sample.scale_x},
                                   {"scaleY", sample.scale_y},
                                   {"rotationTurns", sample.rotation_turns},
                                   {"visible", sample.visible},
                                   {"blend", std::move(blend)}});
        }
        Json track_item{{"key", track.key},
                        {"cryDelayTicks", track.cry_delay_ticks},
                        {"placementX", track.placement_x},
                        {"placementY", track.placement_y},
                        {"terminal", track.terminal},
                        {"loopFrom", track.loop_from},
                        {"programId", track.program_id},
                        {"samples", std::move(samples)}};
        if (track.has_script) {
            const auto json_script = [&track](const producer::PictureScriptResult& script) {
                Json steps = Json::array();
                for (const producer::PictureScriptStepResult& step : script.steps) {
                    Json step_item{{"next", step.next},
                                   {"duration", step.duration},
                                   {"xOffset", step.x_offset}};
                    if (track.has_headers)
                        step_item["auxiliary"] = step.auxiliary;
                    steps.push_back(std::move(step_item));
                }
                return Json{{"cryDelay", script.cry_delay}, {"steps", std::move(steps)}};
            };
            track_item["frontScript"] = json_script(track.front_script);
            track_item["backScript"] = json_script(track.back_script);
        }
        if (track.has_headers) {
            const auto json_header = [](const producer::PictureHeaderResult& header) {
                return Json{{"programId", header.program_id},
                            {"delay", header.delay},
                            {"cryDelay", header.cry_delay},
                            {"totalTicks", header.total_ticks}};
            };
            track_item["frontHeader"] = json_header(track.front_header);
            track_item["backHeader"] = json_header(track.back_header);
            track_item["shadowSize"] = track.shadow_size;
        }
        track_items.push_back(std::move(track_item));
    }
    Json result{{"type", "picture_tracks"},
                {"metadataSha1", tracks.metadata_sha1},
                {"programsUsed", std::move(programs)},
                {"programSha1s", std::move(hashes)},
                {"tracks", std::move(track_items)}};
    if (!tracks.header_programs.empty()) {
        Json header_programs = Json::array();
        for (const producer::PictureProgramSamplesResult& program : tracks.header_programs) {
            Json samples = Json::array();
            for (const producer::PictureTrackSampleResult& sample : program.samples) {
                Json blend = Json(nullptr);
                if (sample.has_blend) {
                    blend = Json{{"r", sample.blend.r},
                                 {"g", sample.blend.g},
                                 {"b", sample.blend.b},
                                 {"coefficient", sample.blend.coefficient}};
                }
                samples.push_back(Json{{"durationTicks", sample.duration_ticks},
                                       {"frameIndex", sample.frame_index},
                                       {"offsetX", sample.offset_x},
                                       {"offsetY", sample.offset_y},
                                       {"scaleX", sample.scale_x},
                                       {"scaleY", sample.scale_y},
                                       {"rotationTurns", sample.rotation_turns},
                                       {"visible", sample.visible},
                                       {"blend", std::move(blend)}});
            }
            header_programs.push_back(
                Json{{"programId", program.program_id}, {"samples", std::move(samples)}});
        }
        result["headerPrograms"] = std::move(header_programs);
    }
    return result;
}
Json json_resdat_validate(const producer::ResdatValidateResult& resdat_validation) {
    Json counts = Json::array();
    for (const std::uint32_t count : resdat_validation.list_record_counts)
        counts.push_back(count);
    return Json{{"type", "resdat_validate"},
                {"listRecordCounts", std::move(counts)},
                {"headerRecordCount", resdat_validation.header_record_count}};
}
Json json_g2d_palette(const producer::G2dPaletteResult& palette) {
    Json entries = Json::array();
    for (const producer::G2dPaletteEntryResult& entry : palette.entries)
        entries.push_back(Json{{"bank", entry.bank},
                               {"index", entry.index},
                               {"r", entry.r},
                               {"g", entry.g},
                               {"b", entry.b},
                               {"a", entry.a}});
    return Json{{"type", "g2d_palette"}, {"entries", std::move(entries)}};
}
Json json_g2d_animation_metadata(const producer::G2dAnimationMetadataResult& animation_metadata) {
    Json sequences = Json::array();
    for (const producer::G2dAnimationMetadataSequenceResult& sequence :
         animation_metadata.sequences) {
        Json frames = Json::array();
        for (const producer::G2dAnimationMetadataFrameResult& frame : sequence.frames) {
            Json objects = Json::array();
            for (const producer::G2dAnimationMetadataObjectResult& object : frame.objects)
                objects.push_back(Json{{"x", object.x},
                                       {"y", object.y},
                                       {"tile", object.tile},
                                       {"palette", object.palette},
                                       {"width", object.width},
                                       {"height", object.height},
                                       {"flipH", object.flip_h},
                                       {"flipV", object.flip_v},
                                       {"affine", object.affine},
                                       {"disabled", object.disabled},
                                       {"mode", object.mode},
                                       {"mosaic", object.mosaic},
                                       {"color256", object.color_256},
                                       {"priority", object.priority}});
            frames.push_back(Json{{"frameId", frame.frame_id},
                                  {"cell", frame.cell},
                                  {"translateX", frame.translate_x},
                                  {"translateY", frame.translate_y},
                                  {"duration", frame.duration},
                                  {"element", frame.element},
                                  {"scaleX", frame.scale_x},
                                  {"scaleY", frame.scale_y},
                                  {"rotation", frame.rotation},
                                  {"objects", std::move(objects)}});
        }
        sequences.push_back(Json{{"sequenceId", sequence.sequence_id},
                                 {"playMode", sequence.play_mode},
                                 {"loopStartFrameIdx", sequence.loop_start_frame_idx},
                                 {"frames", std::move(frames)}});
    }
    return Json{{"type", "g2d_animation_metadata"}, {"sequences", std::move(sequences)}};
}
Json json_g2d_resdat_frames(const producer::ResdatFramesResult& resdat) {
    const auto record_json = [](const producer::ResdatResourceRecordResult& record) {
        return Json{{"narcId", record.narc_id},        {"fileId", record.file_id},
                    {"compressed", record.compressed}, {"sha1", record.sha1},
                    {"objectId", record.object_id},    {"vram", record.vram},
                    {"bankCount", record.bank_count},  {"decodedSha1", record.decoded_sha1}};
    };
    Json sequences = Json::array();
    for (const producer::ResdatSequenceResult& sequence : resdat.sequences) {
        Json frames = Json::array();
        for (const producer::ResdatFrameResult& frame : sequence.frames)
            frames.push_back(Json{{"path", frame.path},
                                  {"frameId", frame.frame_id},
                                  {"cell", frame.cell},
                                  {"duration", frame.duration},
                                  {"element", frame.element},
                                  {"scaleX", frame.scale_x},
                                  {"scaleY", frame.scale_y},
                                  {"rotation", frame.rotation},
                                  {"translateX", frame.translate_x},
                                  {"translateY", frame.translate_y},
                                  {"width", frame.width},
                                  {"height", frame.height},
                                  {"originX", frame.origin_x},
                                  {"originY", frame.origin_y}});
        sequences.push_back(Json{{"sequenceId", sequence.sequence_id},
                                 {"playMode", sequence.play_mode},
                                 {"loopStartFrameIdx", sequence.loop_start_frame_idx},
                                 {"frames", std::move(frames)}});
    }
    Json lists = Json::array();
    for (const auto& list : resdat.lists) {
        Json projected = Json::array();
        for (const producer::ResdatRecordProjection& record : list)
            projected.push_back(Json{{"objectId", record.object_id},
                                     {"narcId", record.narc_id},
                                     {"fileId", record.file_id},
                                     {"compressed", record.compressed},
                                     {"vram", record.vram},
                                     {"bankCount", record.bank_count}});
        lists.push_back(std::move(projected));
    }
    Json header_sets = Json::array();
    for (const producer::ResdatHeaderSetProjection& row : resdat.header_sets)
        header_sets.push_back(Json{{"characterId", row.character_id},
                                   {"paletteId", row.palette_id},
                                   {"cellId", row.cell_id},
                                   {"animationId", row.animation_id}});
    Json absolute = Json(nullptr);
    if (resdat.absolute_palette)
        absolute = Json{{"objectId", resdat.absolute_palette->object_id},
                        {"narcId", resdat.absolute_palette->narc_id},
                        {"fileId", resdat.absolute_palette->file_id},
                        {"localBank", resdat.absolute_palette->local_bank},
                        {"decodedSha1", resdat.absolute_palette->decoded_sha1}};
    return Json{{"type", "g2d_resdat_frames"},
                {"character", record_json(resdat.character)},
                {"palette", record_json(resdat.palette)},
                {"cell", record_json(resdat.cell)},
                {"animation", record_json(resdat.animation)},
                {"sequences", std::move(sequences)},
                {"firstFramePath", resdat.first_frame_path},
                {"lists", std::move(lists)},
                {"headerSets", std::move(header_sets)},
                {"absolutePalette", std::move(absolute)}};
}
Json json_g2d_screen(const producer::G2dScreenResult& screen) {
    Json frames = Json::array();
    for (const producer::G2dScreenFrameResult& frame : screen.frames)
        frames.push_back(Json{{"path", frame.path},
                              {"width", frame.width},
                              {"height", frame.height},
                              {"originX", frame.origin_x},
                              {"originY", frame.origin_y},
                              {"sourceWidth", frame.source_width},
                              {"sourceHeight", frame.source_height}});
    return Json{{"type", "g2d_screen"},
                {"path", screen.path},
                {"width", screen.width},
                {"height", screen.height},
                {"indicesPath", screen.indices_path},
                {"pixelsSha1", screen.pixels_sha1},
                {"bytesSha1", screen.bytes_sha1},
                {"sourceIndexPath", screen.source_index_path},
                {"sourceIndexSha1", screen.source_index_sha1},
                {"maskPath", screen.mask_path},
                {"maskSha1", screen.mask_sha1},
                {"frames", std::move(frames)}};
}

Result<producer::G2dScreenRendersResult> decode_g2d_screen_renders(const Json& value) {
    if (!exact_fields(value, {"type", "renders"}) || !value.at("renders").is_array() ||
        value.at("renders").empty() || value.at("renders").size() > 1024U)
        return Result<producer::G2dScreenRendersResult>::failure(
            malformed("snapshot g2d-screen-renders result is invalid"));
    producer::G2dScreenRendersResult result;
    for (const Json& item : value.at("renders")) {
        if (!allowed_fields(item, {"key", "path", "width", "height", "pixelsSha1"},
                            {"sourceIndexPath", "sourceIndexSha1"}) ||
            !item.at("key").is_string() || item.at("key").get<std::string>().empty() ||
            !item.at("path").is_string() || item.at("path").get<std::string>().empty() ||
            !item.at("pixelsSha1").is_string())
            return Result<producer::G2dScreenRendersResult>::failure(
                malformed("snapshot g2d-screen-renders result is invalid"));
        producer::G2dScreenRenderResultEntry entry;
        entry.key = item.at("key").get<std::string>();
        entry.path = item.at("path").get<std::string>();
        entry.pixels_sha1 = item.at("pixelsSha1").get<std::string>();
        if (!read_u32(item.at("width"), entry.width) || entry.width == 0U || entry.width > 4096U ||
            !read_u32(item.at("height"), entry.height) || entry.height == 0U ||
            entry.height > 4096U)
            return Result<producer::G2dScreenRendersResult>::failure(
                malformed("snapshot g2d-screen-renders result is invalid"));
        if (item.contains("sourceIndexPath")) {
            if (!item.at("sourceIndexPath").is_string() || !item.contains("sourceIndexSha1") ||
                !item.at("sourceIndexSha1").is_string())
                return Result<producer::G2dScreenRendersResult>::failure(
                    malformed("snapshot g2d-screen-renders result is invalid"));
            entry.source_index_path = item.at("sourceIndexPath").get<std::string>();
            entry.source_index_sha1 = item.at("sourceIndexSha1").get<std::string>();
        }
        result.renders.push_back(std::move(entry));
    }
    return Result<producer::G2dScreenRendersResult>::success(std::move(result));
}
Json json_g2d_screen_renders(const producer::G2dScreenRendersResult& renders) {
    Json items = Json::array();
    for (const producer::G2dScreenRenderResultEntry& entry : renders.renders) {
        Json item{{"key", entry.key},
                  {"path", entry.path},
                  {"width", entry.width},
                  {"height", entry.height},
                  {"pixelsSha1", entry.pixels_sha1}};
        if (!entry.source_index_path.empty()) {
            item["sourceIndexPath"] = entry.source_index_path;
            item["sourceIndexSha1"] = entry.source_index_sha1;
        }
        items.push_back(std::move(item));
    }
    return Json{{"type", "g2d_screen_renders"}, {"renders", std::move(items)}};
}

} // namespace portemon::runtime::storage::snapshot_detail
