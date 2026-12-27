// Engine-free projection of committed operation results into the literal
// tree that Lua lookups and finalize leaf references observe.
//
// Results whose fields map one-to-one onto Lua keys project through the
// shared field lists in storage/result_fields.hpp (the entry supplies the
// Lua key). Shapes that omit non-empty fields, renumber sequences or nest
// differently stay hand-written below.
#include "runtime/src/producer/result_projection.hpp"

#include "runtime/src/storage/result_fields.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <concepts>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {
namespace {

// One table under construction. Absent (nil) values are omitted, sequence
// numbering starts at one and a nil element still consumes its number, as a
// Lua table written element by element behaves.
class TableBuilder final {
  public:
    TableBuilder& set(std::string_view key, LiteralValue value) {
        if (!std::holds_alternative<std::monostate>(value.value))
            entries_.push_back(LiteralEntry{LiteralKey{std::string(key)}, std::move(value)});
        return *this;
    }

    TableBuilder& put(std::int64_t key, LiteralValue value) {
        if (!std::holds_alternative<std::monostate>(value.value))
            entries_.push_back(LiteralEntry{LiteralKey{key}, std::move(value)});
        return *this;
    }

    TableBuilder& put(LiteralKey key, LiteralValue value) {
        if (!std::holds_alternative<std::monostate>(value.value))
            entries_.push_back(LiteralEntry{std::move(key), std::move(value)});
        return *this;
    }

    TableBuilder& append(LiteralValue value) { return put(next_++, std::move(value)); }

    [[nodiscard]] LiteralValue finish() {
        std::sort(
            entries_.begin(), entries_.end(),
            [](const LiteralEntry& a, const LiteralEntry& b) { return a.key.value < b.key.value; });
        auto table = std::make_shared<LiteralValue::Table>();
        table->entries = std::move(entries_);
        return LiteralValue{LiteralValue::TableOwner(std::move(table))};
    }

  private:
    std::vector<LiteralEntry> entries_;
    std::int64_t next_ = 1;
};

LiteralValue nil() { return LiteralValue{}; }
LiteralValue flag(bool value) { return LiteralValue{value}; }
LiteralValue str(const std::string& value) { return LiteralValue{value}; }
// lua_pushstring semantics: the text ends at the first NUL.
LiteralValue c_str_text(const std::string& value) {
    return LiteralValue{std::string(value.c_str())};
}

template <class T>
    requires(std::is_arithmetic_v<T> && !std::same_as<T, bool>)
LiteralValue num(T value) {
    return LiteralValue{static_cast<double>(value)};
}

template <class Range> LiteralValue number_sequence(const Range& values) {
    TableBuilder table;
    for (const auto& value : values)
        table.append(num(value));
    return table.finish();
}

LiteralValue string_sequence(const std::vector<std::string>& values) {
    TableBuilder table;
    for (const std::string& value : values)
        table.append(str(value));
    return table.finish();
}

LiteralValue c_string_sequence(const std::vector<std::string>& values) {
    TableBuilder table;
    for (const std::string& value : values)
        table.append(c_str_text(value));
    return table.finish();
}

template <class Element, class Project>
LiteralValue sequence(const std::vector<Element>& values, Project&& project) {
    TableBuilder table;
    for (const Element& value : values)
        table.append(project(value));
    return table.finish();
}

// --- field-list projection --------------------------------------------------

template <class T> constexpr bool is_optional = false;
template <class T> constexpr bool is_optional<std::optional<T>> = true;
template <class T> constexpr bool is_vector = false;
template <class T> constexpr bool is_vector<std::vector<T>> = true;
template <class T> constexpr bool is_array = false;
template <class T, std::size_t N> constexpr bool is_array<std::array<T, N>> = true;
template <class T> constexpr bool is_map = false;
template <class K, class V> constexpr bool is_map<std::map<K, V>> = true;
template <class T> constexpr bool is_pair = false;
template <class A, class B> constexpr bool is_pair<std::pair<A, B>> = true;
template <class T> constexpr bool is_variant = false;
template <class... T> constexpr bool is_variant<std::variant<T...>> = true;

template <class T> LiteralValue project_element(const T& value);

struct FieldProjector final {
    TableBuilder& table;

    template <class T> void operator()(const char* name, const T& value) {
        table.set(name, project_element(value));
    }
};

template <class T> LiteralValue project_record(const T& value) {
    TableBuilder table;
    FieldProjector projector{table};
    storage::snapshot_detail::fields(projector, value);
    return table.finish();
}

template <class K> LiteralKey map_key(const K& key) {
    if constexpr (std::same_as<K, std::string>)
        return LiteralKey{key};
    else
        return LiteralKey{static_cast<std::int64_t>(key)};
}

template <class T> LiteralValue project_element(const T& value) {
    if constexpr (std::same_as<T, bool>) {
        return flag(value);
    } else if constexpr (std::same_as<T, std::string>) {
        return str(value);
    } else if constexpr (std::same_as<T, LiteralValue>) {
        return value;
    } else if constexpr (std::same_as<T, std::monostate>) {
        return nil();
    } else if constexpr (is_optional<T>) {
        return value ? project_element(*value) : nil();
    } else if constexpr (is_vector<T> || is_array<T>) {
        TableBuilder table;
        for (std::size_t index = 0; index < value.size(); ++index)
            table.append(project_element(value[index]));
        return table.finish();
    } else if constexpr (is_map<T>) {
        TableBuilder table;
        for (const auto& [key, mapped] : value)
            table.put(map_key(key), project_element(mapped));
        return table.finish();
    } else if constexpr (is_pair<T>) {
        TableBuilder table;
        table.append(project_element(value.first));
        table.append(project_element(value.second));
        return table.finish();
    } else if constexpr (is_variant<T>) {
        return std::visit([](const auto& alternative) { return project_element(alternative); },
                          value);
    } else if constexpr (std::is_enum_v<T> || std::is_integral_v<T> ||
                         std::is_floating_point_v<T>) {
        return LiteralValue{static_cast<double>(value)};
    } else {
        return project_record(value);
    }
}

// --- hand-written projections ----------------------------------------------

LiteralValue project_cell_sequence(const std::vector<SourceCellSelector>& cells) {
    return sequence(cells, [](const SourceCellSelector& cell) {
        TableBuilder entry;
        entry.set("matrixMemberId", num(cell.matrix_member_id));
        entry.set("index", num(cell.index));
        return entry.finish();
    });
}

LiteralValue project_cell_descriptor(const SourceCellDescriptor& cell) {
    TableBuilder entry;
    entry.set("index", num(cell.selector.index));
    entry.set("x", num(cell.x));
    entry.set("z", num(cell.z));
    entry.set("mapHeaderId", num(cell.map_header_id));
    entry.set("altitude", num(cell.altitude));
    entry.set("landDataMemberId", num(cell.land_data_member_id));
    entry.set("areaDataMemberId", num(cell.area_data_member_id));
    if (cell.headerless)
        entry.set("headerless", flag(true));
    if (cell.area_type)
        entry.set("areaType", num(*cell.area_type));
    return entry.finish();
}

LiteralValue project(const SourceInventory& inventory) {
    TableBuilder result;
    result.set("mapIds", number_sequence(inventory.map_ids));
    result.set("cells", project_cell_sequence(inventory.cells));
    result.set("mapCells", sequence(inventory.map_cells, [](const auto& map) {
                   TableBuilder entry;
                   entry.set("mapId", num(map.map_id));
                   entry.set("cells", project_cell_sequence(map.cells));
                   return entry.finish();
               }));
    result.set("messageBankIds", number_sequence(inventory.message_bank_ids));
    result.set("scriptMemberIds", number_sequence(inventory.script_member_ids));
    result.set("scriptGenerationKey", str(inventory.script_generation_key));
    result.set("scriptMarker", str(inventory.script_marker));
    result.set("audioBankIds", number_sequence(inventory.audio_bank_ids));
    result.set("audioSequences", sequence(inventory.audio_sequences, [](const auto& sequence) {
                   TableBuilder entry;
                   entry.set("sequenceId", num(sequence.sequence_id));
                   entry.set("bankId", num(sequence.bank_id));
                   if (sequence.symbol)
                       entry.set("symbol", str(*sequence.symbol));
                   return entry.finish();
               }));
    result.set("excludedMaps", sequence(inventory.excluded_maps, [](const auto& excluded) {
                   TableBuilder entry;
                   entry.set("mapId", num(excluded.map_id));
                   entry.set("reason", str(excluded.reason));
                   return entry.finish();
               }));
    result.set("cellIndex", sequence(inventory.cell_index, [](const auto& matrix) {
                   TableBuilder entry;
                   entry.set("matrixMemberId", num(matrix.matrix_member_id));
                   entry.set("width", num(matrix.width));
                   entry.set("height", num(matrix.height));
                   entry.set("cells", sequence(matrix.cells, project_cell_descriptor));
                   if (!matrix.safari_variants.empty())
                       entry.set("safariVariants",
                                 sequence(matrix.safari_variants, project_cell_descriptor));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const FieldCellResult&) { return nil(); }
LiteralValue project(const MonPortraitVisualResult&) { return nil(); }
LiteralValue project(const std::monostate&) { return nil(); }

LiteralValue project(const MonCatalogResult& catalog) {
    TableBuilder result;
    result.set("species", sequence(catalog.species, [](const MonCatalogSpecies& species) {
                   TableBuilder entry;
                   entry.set("key", str(species.key));
                   entry.set("nativeId", num(species.native_id));
                   entry.set("genderRatio", num(species.gender_ratio));
                   entry.set("formIds", number_sequence(species.form_ids));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project_page_combos(const MonLayoutResult& layout, bool portraits) {
    TableBuilder pages;
    for (const auto& plan : layout.page_plans) {
        if (plan.portraits != portraits)
            continue;
        pages.append(sequence(plan.combos, [portraits](const auto& combo) {
            TableBuilder entry;
            if (portraits) {
                entry.set("archiveId", num(combo.other ? 1 : 0));
                entry.set("characterMemberId", num(combo.character_member_id));
                entry.set("paletteMemberId", num(combo.palette_member_id));
            } else {
                entry.set("naix", num(combo.naix));
                entry.set("palette", num(combo.palette));
            }
            entry.set("selectors", c_string_sequence(combo.selectors));
            return entry.finish();
        }));
    }
    return pages.finish();
}

LiteralValue project(const MonLayoutResult& layout) {
    TableBuilder result;
    result.set("iconPageIds", number_sequence(layout.icon_page_ids));
    result.set("portraitPageIds", number_sequence(layout.portrait_page_ids));
    result.set("iconPageCombos", project_page_combos(layout, false));
    result.set("portraitPageCombos", project_page_combos(layout, true));
    return result.finish();
}

LiteralValue project(const MonIconVisualResult& visual) {
    TableBuilder result;
    result.set("naix", num(visual.naix));
    result.set("palette", num(visual.palette));
    if (!visual.appearance_hash.empty())
        result.set("appearanceHash", str(visual.appearance_hash));
    return result.finish();
}

LiteralValue project(const MonIndexedPortraitResult& indexed) {
    TableBuilder result;
    result.set("archiveId", num(indexed.archive_id));
    result.set("characterMemberId", num(indexed.character_member_id));
    result.set("paletteMemberId", num(indexed.palette_member_id));
    result.set("frames", string_sequence(indexed.frames));
    result.set("palette", sequence(indexed.palette, [](const MonIndexedPortraitColorResult& color) {
                   TableBuilder entry;
                   entry.set("r", num(color.r));
                   entry.set("g", num(color.g));
                   entry.set("b", num(color.b));
                   entry.set("a", num(color.a));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const MonFootprintAtlasResult& atlas) {
    TableBuilder result;
    result.set("path", str(atlas.path));
    result.set("width", num(atlas.width));
    result.set("height", num(atlas.height));
    return result.finish();
}

LiteralValue project(const MonPagePackResult& pack) {
    TableBuilder result;
    result.set("pageId", num(pack.page_id));
    result.set("width", num(pack.width));
    result.set("height", num(pack.height));
    result.set("portraits", flag(static_cast<bool>(pack.portraits)));
    result.set("paletteCount", num(pack.palette_count));
    return result.finish();
}

LiteralValue project_unsupported(const std::vector<ScriptUnsupported>& entries) {
    return sequence(entries, [](const auto& unsupported) {
        TableBuilder entry;
        entry.set("opcode", num(unsupported.opcode));
        entry.set("originalName", str(unsupported.original_name));
        entry.set("sourceOffset", num(unsupported.source_offset));
        return entry.finish();
    });
}

LiteralValue project(const ScriptMemberResult& member) {
    TableBuilder result;
    result.set("memberId", num(member.member_id));
    result.set("generationKey", str(member.generation_key));
    result.set("marker", str(member.marker));
    result.set("resources", sequence(member.resources, [](const auto& resource) {
                   TableBuilder entry;
                   entry.set("scriptIndex", num(resource.script_index));
                   entry.set("resourceId", str(resource.resource_id));
                   return entry.finish();
               }));
    result.set("resourceFacts", sequence(member.resource_facts, [](const auto& facts) {
                   TableBuilder entry;
                   entry.set("scriptIndex", num(facts.script_index));
                   entry.set("resourceId", str(facts.resource_id));
                   entry.set("sourceOffset", num(facts.source_offset));
                   entry.set("instructionCount", num(facts.instruction_count));
                   entry.set("reachableInstructionCount", num(facts.reachable_instruction_count));
                   entry.set("audioSequences", string_sequence(facts.audio_sequences));
                   entry.set("scriptTargets", string_sequence(facts.script_targets));
                   entry.set("assetNeeds", string_sequence(facts.asset_needs));
                   entry.set("unsupported", project_unsupported(facts.unsupported));
                   entry.set("opcodes", sequence(facts.opcodes, [](const auto& opcode) {
                                 TableBuilder opcode_entry;
                                 opcode_entry.set("opcode", num(opcode.opcode));
                                 opcode_entry.set("name", str(opcode.name));
                                 opcode_entry.set("occurrences", num(opcode.occurrences));
                                 opcode_entry.set("unsupportedOccurrences",
                                                  num(opcode.unsupported_occurrences));
                                 return opcode_entry.finish();
                             }));
                   return entry.finish();
               }));
    result.set("sourceOffsets", number_sequence(member.source_offsets));
    result.set("instructionCount", num(member.instruction_count));
    result.set("reachableInstructionCount", num(member.reachable_instruction_count));
    result.set("unsupported", project_unsupported(member.unsupported));
    result.set("audioSequences", string_sequence(member.audio_sequences));
    result.set("scriptTargets", string_sequence(member.script_targets));
    result.set("assetNeeds", string_sequence(member.asset_needs));
    return result.finish();
}

LiteralValue project(const ScriptSummaryResult& summary) {
    TableBuilder result;
    result.set("generationKey", str(summary.generation_key));
    result.set("marker", str(summary.marker));
    result.set("memberIds", number_sequence(summary.member_ids));
    TableBuilder audio;
    for (const ScriptMemberAudio& member : summary.member_audio)
        audio.set(std::to_string(member.member_id), string_sequence(member.sequences));
    result.set("memberAudioSequences", audio.finish());
    return result.finish();
}

LiteralValue project(const G2dCellResult& cell) {
    TableBuilder result;
    result.set("path", str(cell.path));
    result.set("width", num(cell.width));
    result.set("height", num(cell.height));
    result.set("originX", num(cell.origin_x));
    result.set("originY", num(cell.origin_y));
    if (!cell.bytes_sha1.empty())
        result.set("bytesSha1", str(cell.bytes_sha1));
    return result.finish();
}

LiteralValue project(const G2dCellBankResult& bank) {
    TableBuilder result;
    result.set("cells", sequence(bank.cells, [](const G2dCellBankCellResult& cell) {
                   TableBuilder entry;
                   entry.set("path", str(cell.path));
                   entry.set("width", num(cell.width));
                   entry.set("height", num(cell.height));
                   entry.set("originX", num(cell.origin_x));
                   entry.set("originY", num(cell.origin_y));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const G2dArchiveScanResult& scan) {
    TableBuilder result;
    result.set("members", sequence(scan.members, [](const G2dArchiveScanMemberResult& member) {
                   TableBuilder entry;
                   entry.set("id", num(member.id));
                   entry.set("kind", str(member.kind));
                   entry.set("compressed", flag(static_cast<bool>(member.compressed)));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const G2dTilesResult& tiles) {
    TableBuilder result;
    result.set("path", str(tiles.path));
    result.set("width", num(tiles.width));
    result.set("height", num(tiles.height));
    if (!tiles.source_index_path.empty()) {
        result.set("sourceIndexPath", str(tiles.source_index_path));
        result.set("sourceIndexSha1", str(tiles.source_index_sha1));
    }
    if (!tiles.pixels_sha1.empty())
        result.set("pixelsSha1", str(tiles.pixels_sha1));
    return result.finish();
}

template <class Variant> LiteralValue project_source_indices(const std::vector<Variant>& variants) {
    return sequence(variants, [](const Variant& variant) {
        TableBuilder entry;
        entry.set("firstSlot", num(variant.first_slot));
        entry.set("path", str(variant.path));
        entry.set("sha1", str(variant.sha1));
        return entry.finish();
    });
}

LiteralValue project(const G2dAnimationResult& animation) {
    TableBuilder result;
    result.set("playMode", str(animation.play_mode));
    result.set("loopStartFrameIdx", num(animation.loop_start_frame_idx));
    result.set("frames", sequence(animation.frames, [](const auto& frame) {
                   TableBuilder entry;
                   entry.set("path", str(frame.path));
                   entry.set("frameId", num(frame.frame_id));
                   entry.set("width", num(frame.width));
                   entry.set("height", num(frame.height));
                   entry.set("originX", num(frame.origin_x));
                   entry.set("originY", num(frame.origin_y));
                   entry.set("duration", num(frame.duration));
                   entry.set("emptyCell", flag(static_cast<bool>(frame.empty_cell ? 1 : 0)));
                   entry.set("userAttr", num(frame.user_attr));
                   if (!frame.bytes_sha1.empty())
                       entry.set("bytesSha1", str(frame.bytes_sha1));
                   if (!frame.mask_path.empty())
                       entry.set("maskPath", str(frame.mask_path));
                   if (!frame.pixels_sha1.empty()) {
                       entry.set("pixelsSha1", str(frame.pixels_sha1));
                       entry.set("sourceIndices", project_source_indices(frame.source_indices));
                   }
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const G2dAnimationBankResult& bank) {
    TableBuilder result;
    result.set("sequences", sequence(bank.sequences, [](const auto& sequence_result) {
                   TableBuilder entry;
                   entry.set("sequenceId", num(sequence_result.sequence_id));
                   entry.set("playMode", str(sequence_result.play_mode));
                   entry.set("loopStartFrameIdx", num(sequence_result.loop_start_frame_idx));
                   entry.set("frames", sequence(sequence_result.frames, [](const auto& frame) {
                                 TableBuilder frame_entry;
                                 frame_entry.set("path", str(frame.path));
                                 frame_entry.set("frameId", num(frame.frame_id));
                                 frame_entry.set("width", num(frame.width));
                                 frame_entry.set("height", num(frame.height));
                                 frame_entry.set("originX", num(frame.origin_x));
                                 frame_entry.set("originY", num(frame.origin_y));
                                 frame_entry.set("duration", num(frame.duration));
                                 frame_entry.set("emptyCell",
                                                 flag(static_cast<bool>(frame.empty_cell ? 1 : 0)));
                                 frame_entry.set("userAttr", num(frame.user_attr));
                                 if (!frame.pixels_sha1.empty()) {
                                     frame_entry.set("pixelsSha1", str(frame.pixels_sha1));
                                     frame_entry.set("sourceIndices",
                                                     project_source_indices(frame.source_indices));
                                 }
                                 return frame_entry.finish();
                             }));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project_picture_sample(const PictureTrackSampleResult& sample) {
    TableBuilder result;
    result.set("durationTicks", num(sample.duration_ticks));
    result.set("frameIndex", num(sample.frame_index));
    result.set("offsetX", num(sample.offset_x));
    result.set("offsetY", num(sample.offset_y));
    result.set("scaleX", num(static_cast<double>(sample.scale_x)));
    result.set("scaleY", num(static_cast<double>(sample.scale_y)));
    result.set("rotationTurns", num(static_cast<double>(sample.rotation_turns)));
    result.set("visible", flag(static_cast<bool>(sample.visible ? 1 : 0)));
    if (sample.has_blend) {
        TableBuilder target;
        target.set("r", num(sample.blend.r));
        target.set("g", num(sample.blend.g));
        target.set("b", num(sample.blend.b));
        TableBuilder blend;
        blend.set("target", target.finish());
        blend.set("coefficient", num(sample.blend.coefficient));
        result.set("paletteBlend", blend.finish());
    }
    return result.finish();
}

LiteralValue project_picture_script(const PictureScriptResult& script, bool has_headers) {
    TableBuilder result;
    result.set("cryDelay", num(script.cry_delay));
    result.set("steps", sequence(script.steps, [has_headers](const auto& step) {
                   TableBuilder entry;
                   entry.set("next", num(step.next));
                   entry.set("duration", num(step.duration));
                   entry.set("xOffset", num(step.x_offset));
                   if (has_headers)
                       entry.set("auxiliary", num(step.auxiliary));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project_picture_header(const PictureHeaderResult& header) {
    TableBuilder result;
    result.set("programId", num(header.program_id));
    result.set("delay", num(header.delay));
    result.set("cryDelay", num(header.cry_delay));
    result.set("totalTicks", num(header.total_ticks));
    return result.finish();
}

LiteralValue project(const PictureTracksResult& tracks) {
    TableBuilder result;
    result.set("metadataSha1", str(tracks.metadata_sha1));
    result.set("programsUsed", number_sequence(tracks.programs_used));
    result.set("programSha1s", sequence(tracks.program_sha1s, [](const auto& program) {
                   TableBuilder entry;
                   entry.set("programId", num(program.program_id));
                   entry.set("sha1", str(program.sha1));
                   return entry.finish();
               }));
    result.set("tracks", sequence(tracks.tracks, [](const PictureTrackResultEntry& track) {
                   TableBuilder entry;
                   entry.set("key", str(track.key));
                   entry.set("cryDelayTicks", num(track.cry_delay_ticks));
                   TableBuilder placement;
                   placement.set("offsetX", num(track.placement_x));
                   placement.set("offsetY", num(track.placement_y));
                   entry.set("placement", placement.finish());
                   entry.set("terminal", flag(static_cast<bool>(track.terminal ? 1 : 0)));
                   entry.set("loopFrom", num(track.loop_from));
                   entry.set("programId", num(track.program_id));
                   if (track.has_script) {
                       entry.set("frontScript",
                                 project_picture_script(track.front_script, track.has_headers));
                       entry.set("backScript",
                                 project_picture_script(track.back_script, track.has_headers));
                   }
                   if (track.has_headers) {
                       entry.set("frontHeader", project_picture_header(track.front_header));
                       entry.set("backHeader", project_picture_header(track.back_header));
                       entry.set("shadowSize", num(track.shadow_size));
                   }
                   entry.set("samples", sequence(track.samples, project_picture_sample));
                   return entry.finish();
               }));
    if (!tracks.header_programs.empty()) {
        result.set("headerPrograms",
                   sequence(tracks.header_programs, [](const PictureProgramSamplesResult& program) {
                       TableBuilder entry;
                       entry.set("programId", num(program.program_id));
                       entry.set("samples", sequence(program.samples, project_picture_sample));
                       return entry.finish();
                   }));
    }
    return result.finish();
}

LiteralValue project(const ResdatValidateResult& resdat) {
    TableBuilder result;
    result.set("listRecordCounts", number_sequence(resdat.list_record_counts));
    result.set("headerRecordCount", num(resdat.header_record_count));
    return result.finish();
}

LiteralValue project(const G2dPaletteResult& palette) {
    TableBuilder result;
    result.set("entries", sequence(palette.entries, [](const auto& entry_result) {
                   TableBuilder entry;
                   entry.set("bank", num(entry_result.bank));
                   entry.set("index", num(entry_result.index));
                   entry.set("r", num(entry_result.r));
                   entry.set("g", num(entry_result.g));
                   entry.set("b", num(entry_result.b));
                   entry.set("a", num(entry_result.a));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const G2dAnimationMetadataResult& animation_metadata) {
    TableBuilder result;
    result.set(
        "sequences", sequence(animation_metadata.sequences, [](const auto& sequence_result) {
            TableBuilder entry;
            entry.set("sequenceId", num(sequence_result.sequence_id));
            entry.set("playMode", str(sequence_result.play_mode));
            entry.set("loopStartFrameIdx", num(sequence_result.loop_start_frame_idx));
            entry.set(
                "frames", sequence(sequence_result.frames, [](const auto& frame) {
                    TableBuilder frame_entry;
                    frame_entry.set("frameId", num(frame.frame_id));
                    frame_entry.set("cell", num(frame.cell));
                    frame_entry.set("translateX", num(frame.translate_x));
                    frame_entry.set("translateY", num(frame.translate_y));
                    frame_entry.set("duration", num(frame.duration));
                    frame_entry.set("element", project_element(frame.element));
                    frame_entry.set("scaleX", num(static_cast<double>(frame.scale_x)));
                    frame_entry.set("scaleY", num(static_cast<double>(frame.scale_y)));
                    frame_entry.set("rotation", num(static_cast<double>(frame.rotation)));
                    frame_entry.set(
                        "objects", sequence(frame.objects, [](const auto& object) {
                            TableBuilder object_entry;
                            object_entry.set("x", num(object.x));
                            object_entry.set("y", num(object.y));
                            object_entry.set("tile", num(object.tile));
                            object_entry.set("palette", num(object.palette));
                            object_entry.set("width", num(object.width));
                            object_entry.set("height", num(object.height));
                            object_entry.set("flipH", flag(static_cast<bool>(object.flip_h)));
                            object_entry.set("flipV", flag(static_cast<bool>(object.flip_v)));
                            object_entry.set("affine", flag(static_cast<bool>(object.affine)));
                            object_entry.set("disabled", flag(static_cast<bool>(object.disabled)));
                            object_entry.set("mode", num(object.mode));
                            object_entry.set("mosaic", flag(static_cast<bool>(object.mosaic)));
                            object_entry.set("color256", flag(static_cast<bool>(object.color_256)));
                            object_entry.set("priority", num(object.priority));
                            return object_entry.finish();
                        }));
                    return frame_entry.finish();
                }));
            return entry.finish();
        }));
    return result.finish();
}

LiteralValue project(const G2dScreenResult& screen) {
    TableBuilder result;
    result.set("path", str(screen.path));
    result.set("width", num(screen.width));
    result.set("height", num(screen.height));
    if (!screen.indices_path.empty())
        result.set("indicesPath", str(screen.indices_path));
    if (!screen.pixels_sha1.empty())
        result.set("pixelsSha1", str(screen.pixels_sha1));
    if (!screen.bytes_sha1.empty())
        result.set("bytesSha1", str(screen.bytes_sha1));
    if (!screen.source_index_path.empty()) {
        result.set("sourceIndexPath", str(screen.source_index_path));
        result.set("sourceIndexSha1", str(screen.source_index_sha1));
    }
    if (!screen.mask_path.empty()) {
        result.set("maskPath", str(screen.mask_path));
        result.set("maskSha1", str(screen.mask_sha1));
    }
    if (!screen.frames.empty()) {
        result.set("frames", sequence(screen.frames, [](const auto& frame) {
                       TableBuilder entry;
                       entry.set("path", str(frame.path));
                       entry.set("width", num(frame.width));
                       entry.set("height", num(frame.height));
                       entry.set("originX", num(frame.origin_x));
                       entry.set("originY", num(frame.origin_y));
                       entry.set("sourceWidth", num(frame.source_width));
                       entry.set("sourceHeight", num(frame.source_height));
                       return entry.finish();
                   }));
    }
    return result.finish();
}

LiteralValue project(const G2dScreenRendersResult& renders) {
    TableBuilder result;
    result.set("renders",
               sequence(renders.renders, [](const G2dScreenRenderResultEntry& entry_result) {
                   TableBuilder entry;
                   entry.set("key", str(entry_result.key));
                   entry.set("path", str(entry_result.path));
                   entry.set("width", num(entry_result.width));
                   entry.set("height", num(entry_result.height));
                   if (!entry_result.pixels_sha1.empty())
                       entry.set("pixelsSha1", str(entry_result.pixels_sha1));
                   if (!entry_result.source_index_path.empty()) {
                       entry.set("sourceIndexPath", str(entry_result.source_index_path));
                       entry.set("sourceIndexSha1", str(entry_result.source_index_sha1));
                   }
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project_resdat_record(const ResdatResourceRecordResult& record) {
    TableBuilder result;
    result.set("narcId", num(record.narc_id));
    result.set("fileId", num(record.file_id));
    result.set("compressed", flag(static_cast<bool>(record.compressed ? 1 : 0)));
    result.set("sha1", str(record.sha1));
    result.set("objectId", num(record.object_id));
    result.set("vram", num(record.vram));
    result.set("bankCount", num(record.bank_count));
    result.set("decodedSha1", str(record.decoded_sha1));
    return result.finish();
}

LiteralValue project(const ResdatFramesResult& resdat) {
    TableBuilder result;
    result.set("character", project_resdat_record(resdat.character));
    result.set("palette", project_resdat_record(resdat.palette));
    result.set("cell", project_resdat_record(resdat.cell));
    result.set("animation", project_resdat_record(resdat.animation));
    result.set("firstFramePath", str(resdat.first_frame_path));
    result.set("sequences", sequence(resdat.sequences, [](const auto& sequence_result) {
                   TableBuilder entry;
                   entry.set("sequenceId", num(sequence_result.sequence_id));
                   entry.set("playMode", str(sequence_result.play_mode));
                   entry.set("loopStartFrameIdx", num(sequence_result.loop_start_frame_idx));
                   entry.set("frames", sequence(sequence_result.frames, [](const auto& frame) {
                                 TableBuilder frame_entry;
                                 frame_entry.set("path", str(frame.path));
                                 frame_entry.set("frameId", num(frame.frame_id));
                                 frame_entry.set("cell", num(frame.cell));
                                 frame_entry.set("duration", num(frame.duration));
                                 frame_entry.set("element", project_element(frame.element));
                                 frame_entry.set("scaleX", num(static_cast<double>(frame.scale_x)));
                                 frame_entry.set("scaleY", num(static_cast<double>(frame.scale_y)));
                                 frame_entry.set("rotation",
                                                 num(static_cast<double>(frame.rotation)));
                                 frame_entry.set("translateX", num(frame.translate_x));
                                 frame_entry.set("translateY", num(frame.translate_y));
                                 frame_entry.set("width", num(frame.width));
                                 frame_entry.set("height", num(frame.height));
                                 frame_entry.set("originX", num(frame.origin_x));
                                 frame_entry.set("originY", num(frame.origin_y));
                                 return frame_entry.finish();
                             }));
                   return entry.finish();
               }));
    if (!resdat.lists.empty()) {
        result.set("lists", sequence(resdat.lists, [](const auto& list) {
                       return sequence(list, [](const auto& record) {
                           TableBuilder entry;
                           entry.set("objectId", num(record.object_id));
                           entry.set("narcId", num(record.narc_id));
                           entry.set("fileId", num(record.file_id));
                           entry.set("compressed",
                                     flag(static_cast<bool>(record.compressed ? 1 : 0)));
                           entry.set("vram", num(record.vram));
                           entry.set("bankCount", num(record.bank_count));
                           return entry.finish();
                       });
                   }));
    }
    if (!resdat.header_sets.empty()) {
        result.set("headerSets", sequence(resdat.header_sets, [](const auto& row) {
                       TableBuilder entry;
                       entry.set("characterId", num(row.character_id));
                       entry.set("paletteId", num(row.palette_id));
                       entry.set("cellId", num(row.cell_id));
                       entry.set("animationId", num(row.animation_id));
                       return entry.finish();
                   }));
    }
    if (resdat.absolute_palette) {
        TableBuilder palette;
        palette.set("objectId", num(resdat.absolute_palette->object_id));
        palette.set("narcId", num(resdat.absolute_palette->narc_id));
        palette.set("fileId", num(resdat.absolute_palette->file_id));
        palette.set("localBank", num(resdat.absolute_palette->local_bank));
        palette.set("decodedSha1", str(resdat.absolute_palette->decoded_sha1));
        result.set("absolutePalette", palette.finish());
    }
    return result.finish();
}

LiteralValue project(const G3dModelResult& model) {
    TableBuilder result;
    result.set("descriptor", model.descriptor);
    result.set("geometryPaths", string_sequence(model.geometry_paths));
    result.set("texturePaths", string_sequence(model.texture_paths));
    result.set("modelSha1", str(model.model_sha1));
    result.set("modelName", str(model.model_name));
    result.set("clipSha1s", sequence(model.clip_sha1s, [](const auto& hash) {
                   TableBuilder entry;
                   entry.set("memberId", num(hash.member_id));
                   entry.set("sha1", str(hash.sha1));
                   return entry.finish();
               }));
    if (!model.dropped_clips.empty()) {
        result.set("droppedClips", sequence(model.dropped_clips, [](const auto& dropped) {
                       TableBuilder entry;
                       entry.set("id", project_element(dropped.id));
                       entry.set("name", project_element(dropped.name));
                       entry.set("frameCount", num(dropped.frame_count));
                       return entry.finish();
                   }));
    }
    return result.finish();
}

LiteralValue project(const PatternModelResult& pattern) {
    TableBuilder result;
    result.set("descriptor", pattern.descriptor);
    result.set("geometryPaths", string_sequence(pattern.geometry_paths));
    result.set("texturePaths", string_sequence(pattern.texture_paths));
    result.set("modelSha1", str(pattern.model_sha1));
    if (!pattern.texture_pack_sha1.empty())
        result.set("texturePackSha1", str(pattern.texture_pack_sha1));
    if (!pattern.selector_pack_sha1.empty())
        result.set("selectorPackSha1", str(pattern.selector_pack_sha1));
    result.set("clipFrameCount", num(pattern.clip_frame_count));
    return result.finish();
}

LiteralValue project(const BuildingModelResult& building) {
    TableBuilder result;
    result.set("texturePackMemberId", num(building.texture_pack_member_id));
    result.set("texturePackSha1", str(building.texture_pack_sha1));
    result.set("selections", sequence(building.selections, [](const auto& selection) {
                   TableBuilder entry;
                   entry.set("modelMemberId", num(selection.model_member_id));
                   entry.set("identityKey", str(selection.identity_key));
                   entry.set("descriptor", selection.descriptor);
                   entry.set("clipFrameCounts",
                             sequence(selection.clip_frame_counts, [](const auto& clip) {
                                 TableBuilder clip_entry;
                                 clip_entry.set("name", str(clip.name));
                                 clip_entry.set("frameCount", num(clip.frame_count));
                                 return clip_entry.finish();
                             }));
                   entry.set("modelSha1", str(selection.model_sha1));
                   entry.set("animListSha1", str(selection.anim_list_sha1));
                   entry.set("sourceHashes",
                             sequence(selection.source_hashes, [](const auto& hash) {
                                 TableBuilder hash_entry;
                                 hash_entry.set("memberId", num(hash.member_id));
                                 hash_entry.set("sha1", str(hash.sha1));
                                 return hash_entry.finish();
                             }));
                   entry.set("placementIndices", number_sequence(selection.placement_indices));
                   return entry.finish();
               }));
    result.set("geometryPaths", string_sequence(building.geometry_paths));
    result.set("texturePaths", string_sequence(building.texture_paths));
    return result.finish();
}

LiteralValue project(const RasterIndexedHighlightsResult& highlights) {
    TableBuilder result;
    result.set("highlights", sequence(highlights.highlights, [](const auto& highlight) {
                   TableBuilder entry;
                   entry.set("x", num(highlight.x));
                   entry.set("y", num(highlight.y));
                   entry.set("width", num(highlight.width));
                   entry.set("height", num(highlight.height));
                   entry.set("frames", sequence(highlight.frames, [](const auto& frame) {
                                 TableBuilder frame_entry;
                                 frame_entry.set("path", str(frame.path));
                                 frame_entry.set("width", num(frame.width));
                                 frame_entry.set("height", num(frame.height));
                                 return frame_entry.finish();
                             }));
                   return entry.finish();
               }));
    result.set("hitMasks", sequence(highlights.hit_masks, [](const auto& mask) {
                   TableBuilder entry;
                   entry.set("x", num(mask.x));
                   entry.set("y", num(mask.y));
                   entry.set("width", num(mask.width));
                   entry.set("height", num(mask.height));
                   entry.set("rows", string_sequence(mask.rows));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const FollowerInteractionsCatalogResult& result) {
    TableBuilder table;
    table.set("catalog", result.catalog);
    TableBuilder banks;
    for (const auto& [bank_id, digest] : result.name_banks)
        banks.put(static_cast<std::int64_t>(bank_id), str(digest));
    table.set("nameBanks", banks.finish());
    return table.finish();
}

LiteralValue project(const MessageEntriesResult& messages) {
    TableBuilder result;
    result.set("entries", sequence(messages.entries, [](const auto& entry_result) {
                   TableBuilder entry;
                   entry.set("id", num(entry_result.id));
                   entry.set("text", str(entry_result.text));
                   entry.set("tokens", number_sequence(entry_result.tokens));
                   if (entry_result.has_token_records)
                       entry.set("tokenRecords", entry_result.token_records);
                   return entry.finish();
               }));
    if (!messages.bank_sha1.empty()) {
        result.set("bankSha1", str(messages.bank_sha1));
        result.set("bankSize", num(messages.bank_size));
        result.set("bankEntryCount", num(messages.bank_entry_count));
    }
    return result.finish();
}

LiteralValue project(const SourceFactsResult& facts) {
    TableBuilder result;
    result.set("facts", sequence(facts.facts, [](const auto& fact) {
                   TableBuilder entry;
                   entry.set("role", str(fact.role));
                   entry.set("sha1", str(fact.sha1));
                   entry.set("size", num(fact.size));
                   if (fact.file_id)
                       entry.set("fileId", num(*fact.file_id));
                   if (fact.member_count)
                       entry.set("memberCount", num(*fact.member_count));
                   if (fact.values)
                       entry.set("values", number_sequence(*fact.values));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const PhonebookResult& phonebook) {
    TableBuilder result;
    result.set("records", sequence(phonebook.records, [](const auto& record) {
                   TableBuilder entry;
                   entry.set("id", num(record.id));
                   entry.set("entryType", num(record.entry_type));
                   entry.set("trainerClass", num(record.trainer_class));
                   entry.set("trainerId", num(record.trainer_id));
                   entry.set("mapId", num(record.map_id));
                   entry.set("gift", num(record.gift));
                   entry.set("phoneScriptIfLocal", num(record.phone_script_if_local));
                   entry.set("greetingMsgSet", num(record.greeting_msg_set));
                   entry.set("rematchWeekday", num(record.rematch_weekday));
                   entry.set("rematchTimeOfDay", num(record.rematch_time_of_day));
                   entry.set("randomCallGroup", num(record.random_call_group));
                   entry.set("sortWeights", number_sequence(record.sort_weights));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const OverlayWordsResult& overlay) {
    TableBuilder result;
    result.set("words", number_sequence(overlay.words));
    return result.finish();
}

LiteralValue project(const FieldFontResult& font) {
    TableBuilder result;
    result.set("fontId", num(font.font_id));
    result.set("memberId", num(font.member_id));
    result.set("sha1", str(font.sha1));
    result.set("focusIndicatorMemberSha1", str(font.focus_indicator_member_sha1));
    result.set("paletteMemberSha1", str(font.palette_member_sha1));
    result.set("archiveSha1", str(font.archive_sha1));
    result.set("archiveFileId", num(font.archive_file_id));
    result.set("archiveSymbol", str(font.archive_symbol));
    result.set("archiveAlias", str(font.archive_alias));
    result.set("archiveNarcId", num(font.archive_narc_id));
    result.set("archivePath", str(font.archive_path));
    result.set("lineHeight", num(font.line_height));
    result.set("glyphCount", num(font.glyph_count));
    result.set("fallbackCode", num(font.fallback_code));
    result.set("fixedWidth", num(font.fixed_width));
    result.set("fixedHeight", num(font.fixed_height));
    result.set("atlasWidth", num(font.atlas_width));
    result.set("atlasHeight", num(font.atlas_height));
    result.set("atlasBaseHeight", num(font.atlas_base_height));
    result.set("glyphsPerRow", num(font.glyphs_per_row));
    result.set("atlasPath", str(font.atlas_path));
    result.set("maskAtlasPath", str(font.mask_atlas_path));
    result.set("focusIndicatorsPath", str(font.focus_indicators_path));
    result.set("glyphs", sequence(font.glyphs, [](const auto& glyph) {
                   TableBuilder entry;
                   entry.set("code", num(glyph.code));
                   entry.set("x", num(glyph.x));
                   entry.set("y", num(glyph.y));
                   entry.set("width", num(glyph.width));
                   entry.set("height", num(glyph.height));
                   if (glyph.advance)
                       entry.set("advance", num(*glyph.advance));
                   return entry.finish();
               }));
    // The charmap is keyed by glyph text; a repeated text keeps the last code.
    std::map<std::string, double> charmap;
    for (const auto& entry : font.charmap)
        charmap.insert_or_assign(entry.text, static_cast<double>(entry.code));
    TableBuilder charmap_table;
    for (const auto& [text, code] : charmap)
        charmap_table.put(LiteralKey{text}, LiteralValue{code});
    result.set("charmap", charmap_table.finish());
    result.set("palette", sequence(font.palette, [](const auto& color) {
                   TableBuilder entry;
                   entry.set("r", num(color.r));
                   entry.set("g", num(color.g));
                   entry.set("b", num(color.b));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const PokedexResult& pokedex) {
    TableBuilder result;
    result.set("nativeLanguage", str(pokedex.native_language));
    result.set("speciesOrder", string_sequence(pokedex.species_order));
    result.set("regionBounds",
               sequence(pokedex.region_bounds, [](const PokedexRegionBoundsResult& entry_result) {
                   TableBuilder entry;
                   entry.set("region", str(entry_result.region));
                   entry.set("x", num(entry_result.x));
                   entry.set("y", num(entry_result.y));
                   entry.set("width", num(entry_result.width));
                   entry.set("height", num(entry_result.height));
                   return entry.finish();
               }));
    result.set("backYOffset",
               sequence(pokedex.back_y_offset, [](const PokedexBackYOffsetResult& row) {
                   TableBuilder entry;
                   entry.set("key", str(row.key));
                   entry.set("form", num(row.form));
                   entry.set("female", flag(static_cast<bool>(row.female)));
                   entry.set("offset", num(row.offset));
                   return entry.finish();
               }));
    result.set("textBindings", pokedex.text_bindings);
    return result.finish();
}

LiteralValue project_texture_sequence(const FollowerModelTextureSequenceResult& sequence_result) {
    TableBuilder result;
    result.set("playMode", str(sequence_result.play_mode));
    result.set("loopStartFrameIdx", num(sequence_result.loop_start_frame_idx));
    result.set("frames", sequence(sequence_result.frames, [](const auto& frame) {
                   TableBuilder entry;
                   entry.set("path", str(frame.path));
                   entry.set("width", num(frame.width));
                   entry.set("height", num(frame.height));
                   entry.set("originX", num(frame.origin_x));
                   entry.set("originY", num(frame.origin_y));
                   entry.set("duration", num(frame.duration));
                   entry.set("emptyCell", flag(static_cast<bool>(frame.empty_cell ? 1 : 0)));
                   entry.set("bytesSha1", str(frame.bytes_sha1));
                   return entry.finish();
               }));
    return result.finish();
}

LiteralValue project(const FollowerModelTexturesResult& textures) {
    TableBuilder result;
    result.set("entries", sequence(textures.entries, [](const auto& entry_result) {
                   TableBuilder entry;
                   entry.set("key", str(entry_result.key));
                   entry.set("species", num(entry_result.species));
                   entry.set("form", num(entry_result.form));
                   entry.set("gender", project_element(entry_result.gender));
                   entry.set("large", flag(static_cast<bool>(entry_result.large ? 1 : 0)));
                   entry.set("owNormal",
                             sequence(entry_result.ow_normal, project_texture_sequence));
                   entry.set("owShiny", sequence(entry_result.ow_shiny, project_texture_sequence));
                   entry.set("iconNormal", project_texture_sequence(entry_result.icon_normal));
                   entry.set("iconShiny", project_texture_sequence(entry_result.icon_shiny));
                   return entry.finish();
               }));
    return result.finish();
}

// Results whose fields map one-to-one onto Lua keys.
template <class T>
    requires(std::same_as<T, AudioCatalogResult> || std::same_as<T, AudioSummaryResult> ||
             std::same_as<T, RasterComposeResult> || std::same_as<T, RasterMetricsResult> ||
             std::same_as<T, RasterPackResult> || std::same_as<T, SplParticlesResult> ||
             std::same_as<T, PokemonCareCatalogResult> ||
             std::same_as<T, FieldActorVisualsResult> ||
             std::same_as<T, FieldActorLoaderVisualsResult> ||
             std::same_as<T, G2dCatalogResourcesResult> || std::same_as<T, BattleSceneResult> ||
             std::same_as<T, BattleEffectResult>)
LiteralValue project(const T& result) {
    return project_record(result);
}

bool finite(const LiteralValue& value) {
    if (const auto* number = std::get_if<double>(&value.value))
        return std::isfinite(*number);
    if (const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value)) {
        return *table == nullptr ||
               std::all_of((*table)->entries.begin(), (*table)->entries.end(),
                           [](const LiteralEntry& entry) { return finite(entry.value); });
    }
    return true;
}

} // namespace

Result<LiteralValue> project_result(const OperationResult& result) {
    LiteralValue projected =
        std::visit([](const auto& alternative) { return project(alternative); }, result);
    if (!finite(projected))
        return Result<LiteralValue>::failure(
            Error{ErrorCode::invalid_input, "result projection holds a non-finite number"});
    return Result<LiteralValue>::success(std::move(projected));
}

} // namespace portemon::runtime::producer
