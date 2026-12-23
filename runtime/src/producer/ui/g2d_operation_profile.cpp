// G2D operation profile validation and identity hashing.
#include "runtime/src/producer/ui/g2d_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_g2d_column_frames_configuration(const G2dColumnFramesOperation& configuration) {
    const bool source_valid =
        configuration.overlay_span
            ? (configuration.overlay_span->cpu == "arm9" ||
               configuration.overlay_span->cpu == "arm7") &&
                  configuration.overlay_span->length > 0U &&
                  (configuration.overlay_span->pointer_table_address.has_value() ==
                   configuration.overlay_span->pointer_index.has_value())
            : valid_raster_source(configuration.character);
    return source_valid && configuration.width >= 1U && configuration.width <= 4096U &&
           configuration.height >= 8U && configuration.height % 8U == 0U &&
           configuration.height <= 4096U &&
           configuration.frame_bytes == (configuration.height / 8U) * configuration.width * 2U &&
           configuration.frame_count <= 4096U &&
           valid_generated_file_path(configuration.frames_output.directory + "0" +
                                     configuration.frames_output.suffix);
}

bool valid_g2d_animation_configuration(const G2dAnimationOperation& configuration) {
    std::vector<std::uint32_t> sorted_ids = configuration.frame_ids;
    std::sort(sorted_ids.begin(), sorted_ids.end());
    std::vector<std::uint32_t> sorted_sequences;
    sorted_sequences.reserve(configuration.sequence_palettes.size());
    for (const G2dAnimationSequencePalette& selection : configuration.sequence_palettes)
        sorted_sequences.push_back(selection.sequence_id);
    std::sort(sorted_sequences.begin(), sorted_sequences.end());
    const bool palettes_valid =
        configuration.sequence_palettes.size() <= 4096U &&
        std::adjacent_find(sorted_sequences.begin(), sorted_sequences.end()) ==
            sorted_sequences.end() &&
        std::all_of(configuration.sequence_palettes.begin(), configuration.sequence_palettes.end(),
                    [](const G2dAnimationSequencePalette& selection) {
                        return !selection.palette_override || *selection.palette_override <= 15U;
                    });
    const bool bank_valid =
        configuration.all_sequences
            ? (!configuration.palette_override && configuration.frame_ids.empty() &&
               configuration.frames_output.file.empty() &&
               (configuration.frames_stem ? configuration.frames_sequence_separator.empty()
                                          : !configuration.frames_sequence_separator.empty()) &&
               configuration.frames_sequence_min_digits <= 10U &&
               configuration.frames_sequence_id_base <= 4096U &&
               (!configuration.default_sequence_palette_override ||
                *configuration.default_sequence_palette_override <= 15U) &&
               palettes_valid)
            : (configuration.sequence_palettes.empty() &&
               configuration.frames_sequence_separator.empty() && !configuration.frames_stem &&
               !configuration.default_sequence_palette_override);
    const bool source_index_valid =
        !configuration.source_index ||
        (!configuration.palette_dim && configuration.source_index->palette_base <= 223U &&
         !configuration.source_index->first_slots.empty() &&
         configuration.source_index->first_slots.size() <= 16U &&
         std::all_of(configuration.source_index->first_slots.begin(),
                     configuration.source_index->first_slots.end(),
                     [](std::uint32_t slot) { return slot <= 223U; }) &&
         [&] {
             std::vector<std::uint32_t> slots = configuration.source_index->first_slots;
             std::sort(slots.begin(), slots.end());
             return std::adjacent_find(slots.begin(), slots.end()) == slots.end();
         }() &&
         valid_output_path(configuration.source_index->directory +
                           (configuration.all_sequences ? "0-frame-0-slot-0" : "0-slot-0") +
                           configuration.source_index->suffix));
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) && valid_raster_source(configuration.cells) &&
           valid_raster_source(configuration.animation) &&
           (!configuration.palette_override || *configuration.palette_override <= 15U) &&
           (!configuration.mapping || *configuration.mapping <= 3U) &&
           configuration.frame_ids.size() <= 4096U &&
           std::adjacent_find(sorted_ids.begin(), sorted_ids.end()) == sorted_ids.end() &&
           valid_palette_dim(configuration.palette_dim) && bank_valid && source_index_valid &&
           (configuration.sha1_frames_output.has_value() ||
            configuration.pixels_frames_output.has_value() ||
            configuration.atlas_output.has_value() ||
            (configuration.frames_output.file.empty()
                 ? valid_output_path(configuration.frames_output.directory + "0" +
                                     configuration.frames_output.suffix)
                 : configuration.frame_ids.size() == 1U &&
                       valid_output_path(configuration.frames_output.file))) &&
           (!configuration.sha1_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             valid_sha1_file_output(*configuration.sha1_frames_output))) &&
           (!configuration.pixels_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             valid_pixels_file_output(*configuration.pixels_frames_output))) &&
           (!configuration.atlas_output ||
            (!configuration.all_sequences && !configuration.source_index &&
             configuration.frames_output.directory.empty() &&
             configuration.frames_output.suffix.empty() &&
             configuration.frames_output.file.empty() &&
             valid_output_path(configuration.atlas_output->path))) &&
           (configuration.mask_atlas_output.has_value() == configuration.mask_entry.has_value()) &&
           (!configuration.mask_atlas_output ||
            valid_output_path(configuration.mask_atlas_output->path)) &&
           (!configuration.union_canvas ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.sha1_frames_output && !configuration.pixels_frames_output &&
             !configuration.frames_stem &&
             configuration.empty_cell == G2dEmptyCellPolicy::error)) &&
           (!configuration.mask_frames_output ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.sha1_frames_output && !configuration.pixels_frames_output &&
             !configuration.frames_stem && configuration.frames_output.file.empty() &&
             valid_output_path(configuration.mask_frames_output->directory + "0" +
                               configuration.mask_frames_output->suffix))) &&
           (configuration.empty_cell != G2dEmptyCellPolicy::blank ||
            (!configuration.all_sequences && !configuration.atlas_output &&
             !configuration.mask_atlas_output && !configuration.source_index &&
             !configuration.pixels_frames_output && !configuration.frames_stem &&
             !configuration.project_pixels_sha1 && !configuration.pixels));
}
bool valid_g2d_palette_configuration(const G2dPaletteOperation& configuration) {
    return valid_raster_source(configuration.palette) && !configuration.banks.empty() &&
           configuration.banks.size() <= 64U &&
           std::all_of(configuration.banks.begin(), configuration.banks.end(),
                       [](std::uint32_t bank) { return bank <= 255U; }) &&
           (!configuration.entries ||
            (!configuration.entries->empty() && configuration.entries->size() <= 1024U &&
             std::all_of(configuration.entries->begin(), configuration.entries->end(),
                         [](std::uint32_t entry) { return entry <= 255U; }))) &&
           (!configuration.all_entries ||
            (!configuration.entries && configuration.banks == std::vector<std::uint32_t>{0U}));
}
bool valid_g2d_animation_metadata_configuration(
    const G2dAnimationMetadataOperation& configuration) {
    std::vector<std::uint32_t> sorted_ids = configuration.sequence_ids;
    std::sort(sorted_ids.begin(), sorted_ids.end());
    return valid_raster_source(configuration.animation) &&
           (!configuration.cells || valid_raster_source(*configuration.cells)) &&
           configuration.sequence_ids.size() <= 4096U &&
           std::adjacent_find(sorted_ids.begin(), sorted_ids.end()) == sorted_ids.end();
}
bool valid_g2d_resdat_frames_configuration(const G2dResdatFramesOperation& configuration) {
    std::vector<std::uint32_t> sorted_ids;
    std::vector<std::string> sorted_names;
    for (const ResdatSequenceSelection& selection : configuration.sequences) {
        if (selection.palette_override && *selection.palette_override > 15U)
            return false;
        if (!selection.name.empty()) {
            if (selection.name.size() > 64U || selection.name.front() == '-' ||
                selection.name.back() == '-' || selection.name.find("--") != std::string::npos ||
                !std::all_of(selection.name.begin(), selection.name.end(),
                             [](unsigned char ch) {
                                 return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                                        (ch >= '0' && ch <= '9') || ch == '-' || ch == '_';
                             }) ||
                !valid_output_path(configuration.frames_output.directory + selection.name +
                                   configuration.frames_output.separator + "0" +
                                   configuration.frames_output.suffix))
                return false;
            sorted_names.push_back(selection.name);
        }
        sorted_ids.push_back(selection.sequence_id);
    }
    std::sort(sorted_ids.begin(), sorted_ids.end());
    std::sort(sorted_names.begin(), sorted_names.end());
    return valid_raster_source(configuration.character_list) &&
           valid_raster_source(configuration.palette_list) &&
           valid_raster_source(configuration.cell_list) &&
           valid_raster_source(configuration.animation_list) &&
           valid_raster_source(configuration.header) &&
           valid_raster_source(configuration.archive) &&
           configuration.archive_b.has_value() == configuration.expected_narc_id_b.has_value() &&
           (!configuration.archive_b || valid_raster_source(*configuration.archive_b)) &&
           std::adjacent_find(sorted_names.begin(), sorted_names.end()) == sorted_names.end() &&
           configuration.set_index <= 65536U && !configuration.sequences.empty() &&
           configuration.sequences.size() <= 64U &&
           std::adjacent_find(sorted_ids.begin(), sorted_ids.end()) == sorted_ids.end() &&
           valid_output_path(configuration.frames_output.directory + "0" +
                             configuration.frames_output.separator + "0" +
                             configuration.frames_output.suffix) &&
           (configuration.first_frame_path.empty() ||
            valid_output_path(configuration.first_frame_path)) &&
           (!configuration.union_canvas || configuration.empty_cell == G2dEmptyCellPolicy::error) &&
           (!configuration.absolute_palette ||
            (configuration.absolute_palette->palette_number <= 4096U &&
             std::none_of(configuration.sequences.begin(), configuration.sequences.end(),
                          [](const ResdatSequenceSelection& selection) {
                              return selection.palette_override.has_value();
                          })));
}
bool valid_g2d_picture_tracks_configuration(const PictureTracksOperation& configuration) {
    std::set<std::string> keys;
    bool selections_valid =
        !configuration.selections.empty() && configuration.selections.size() <= 1024U;
    for (const PictureTrackSelection& selection : configuration.selections) {
        selections_valid = selections_valid && !selection.key.empty() &&
                           keys.insert(selection.key).second && selection.species < 494U;
    }
    return selections_valid && !configuration.metadata_path.empty() &&
           !configuration.motion_path.empty() && valid_rom_file_path(configuration.metadata_path) &&
           valid_rom_file_path(configuration.motion_path);
}
bool valid_g2d_resdat_validate_configuration(const ResdatValidateOperation& configuration) {
    return !configuration.lists.empty() && configuration.lists.size() <= 64U &&
           std::all_of(configuration.lists.begin(), configuration.lists.end(),
                       [](const RasterSourceInput& list) { return valid_raster_source(list); }) &&
           valid_raster_source(configuration.header) && configuration.list_words > 0U &&
           configuration.list_words <= 64U && configuration.header_words > 0U &&
           configuration.header_words <= 64U && !configuration.supported_transfer_modes.empty() &&
           configuration.supported_transfer_modes.size() <= 64U;
}
bool valid_g2d_screen_configuration(const G2dScreen& configuration) {
    const auto valid_source = [](const auto& bytes, const auto& path) {
        return bytes != nullptr ? !path.has_value() : path && valid_rom_file_path(path->path);
    };
    const bool edits_valid =
        configuration.edits.size() <= 4096U &&
        std::all_of(configuration.edits.begin(), configuration.edits.end(),
                    [](const G2dScreenEdit& edit) {
                        return (!edit.tile || *edit.tile <= 1023U) &&
                               (!edit.palette || *edit.palette <= 15U) &&
                               (!edit.add_offset || *edit.add_offset <= 65535U) &&
                               (edit.tile || edit.palette || edit.flip_h || edit.flip_v ||
                                edit.source_index || edit.add_offset) &&
                               !(edit.source_index && (edit.tile || edit.palette || edit.flip_h ||
                                                       edit.flip_v || edit.add_offset));
                    });
    const bool region_valid = !configuration.region || (configuration.region->width_tiles > 0U &&
                                                        configuration.region->height_tiles > 0U);
    const bool compose_valid =
        !configuration.compose ||
        (configuration.compose->width_tiles > 0U && configuration.compose->width_tiles <= 512U &&
         configuration.compose->height_tiles > 0U && configuration.compose->height_tiles <= 512U &&
         static_cast<std::uint64_t>(configuration.compose->width_tiles) *
                 configuration.compose->height_tiles <=
             262144U &&
         configuration.compose->overlays.size() <= 64U && !configuration.hardware_blocks &&
         configuration.entry_bytes == 2U &&
         std::all_of(configuration.compose->overlays.begin(), configuration.compose->overlays.end(),
                     [](const G2dScreenOverlay& entry) {
                         return entry.screen != nullptr
                                    ? !entry.screen_path.has_value()
                                    : entry.screen_path &&
                                          valid_rom_file_path(entry.screen_path->path);
                     }) &&
         (!configuration.compose->blank || (!configuration.screen_path && !configuration.screen)));
    const bool renders_valid =
        configuration.renders.empty()
            ? (!configuration.renders_output && !configuration.source_indices_output &&
               !configuration.dedupe_renders && !configuration.overlay_palette_scan)
            : (configuration.renders_output && configuration.renders.size() <= 1024U &&
               !configuration.frames_output && !configuration.compose &&
               configuration.edits.empty() && !configuration.region &&
               configuration.entry_bytes == 2U && !configuration.hardware_blocks &&
               !configuration.gradient_reduce && !configuration.alpha_crop_union &&
               !configuration.palette_dim && !configuration.force_palette_zero &&
               configuration.palette_copies.empty() && configuration.palette_loads.empty() &&
               !configuration.source_index_palette_base && !configuration.source_index_output &&
               !configuration.mask_entry && !configuration.mask_output &&
               !configuration.indices_output && !configuration.sha1_output &&
               !configuration.pixels_output && configuration.output.path.empty() &&
               !configuration.palette_bank && !configuration.project_pixels_sha1 &&
               (!configuration.overlay_palette_scan ||
                (((configuration.overlay_palette_scan->cpu == "arm9" ||
                   configuration.overlay_palette_scan->cpu == "arm7")) &&
                 configuration.overlay_palette_scan->count > 0U &&
                 configuration.overlay_palette_scan->count <= 64U &&
                 configuration.overlay_palette_scan->overlay_id <= 4096U)) &&
               valid_rom_file_path(configuration.renders_output->directory + "key" +
                                   configuration.renders_output->suffix) &&
               (!configuration.source_indices_output ||
                valid_rom_file_path(configuration.source_indices_output->directory + "key" +
                                    configuration.source_indices_output->suffix)));
    bool render_entries_valid = renders_valid;
    if (render_entries_valid && !configuration.renders.empty()) {
        std::set<std::string> render_keys;
        for (const G2dScreenRender& render : configuration.renders) {
            render_entries_valid =
                render_entries_valid && (!render.screen || valid_raster_source(*render.screen)) &&
                (!render.palette_overlay || valid_raster_source(*render.palette_overlay)) &&
                !render.key.empty() && render.key.size() <= 128U &&
                render.key.find('/') == std::string::npos &&
                render.key.find("..") == std::string::npos && render.key.front() != '.' &&
                render_keys.insert(render.key).second && render.edits.size() <= 4096U &&
                (!render.region ||
                 (render.region->width_tiles > 0U && render.region->height_tiles > 0U)) &&
                render.palette_loads.size() <= 64U &&
                std::all_of(render.palette_loads.begin(), render.palette_loads.end(),
                            [](const G2dPaletteLoad& load) {
                                return load.color_count > 0U && load.color_count <= 65536U &&
                                       load.source_color <= 65536U && load.dest_color <= 65536U;
                            }) &&
                valid_palette_copies(render.palette_copies,
                                     configuration.palette_overlay.operator bool() ||
                                         configuration.palette_overlay_path.has_value()) &&
                (!render.bank_palette ||
                 (configuration.overlay_palette_scan &&
                  render.bank_palette->type_index < configuration.overlay_palette_scan->count &&
                  render.bank_palette->bank <= 15U)) &&
                (!render.source_index_palette_base || (configuration.source_indices_output &&
                                                       *render.source_index_palette_base <= 255U));
        }
    }
    return render_entries_valid &&
           (configuration.frames_output ||
            valid_source(configuration.character, configuration.character_path)) &&
           valid_source(configuration.palette, configuration.palette_path) &&
           (valid_source(configuration.screen, configuration.screen_path) ||
            (configuration.compose && configuration.compose->blank && !configuration.screen_path &&
             !configuration.screen)) &&
           edits_valid && region_valid && compose_valid &&
           valid_palette_dim(configuration.palette_dim) &&
           (configuration.entry_bytes == 1U || configuration.entry_bytes == 2U) &&
           (configuration.entry_bytes == 2U ||
            (configuration.edits.empty() && !configuration.region)) &&
           valid_palette_copies(configuration.palette_copies,
                                configuration.palette_overlay.operator bool() ||
                                    configuration.palette_overlay_path.has_value()) &&
           (!configuration.palette_overlay_path ||
            valid_source(configuration.palette_overlay, configuration.palette_overlay_path)) &&
           configuration.palette_loads.size() <= 64U &&
           std::all_of(configuration.palette_loads.begin(), configuration.palette_loads.end(),
                       [](const G2dPaletteLoad& load) {
                           return load.color_count > 0U && load.color_count <= 65536U &&
                                  load.source_color <= 65536U && load.dest_color <= 65536U;
                       }) &&
           (!configuration.indices_output ||
            valid_rom_file_path(configuration.indices_output->path)) &&
           (!configuration.sha1_output || (configuration.output.path.empty() &&
                                           valid_sha1_file_output(*configuration.sha1_output))) &&
           (!configuration.pixels_output ||
            (configuration.output.path.empty() &&
             valid_pixels_file_output(*configuration.pixels_output))) &&
           (!configuration.hardware_blocks ||
            (configuration.entry_bytes == 2U && configuration.edits.empty() &&
             !configuration.region && !configuration.indices_output)) &&
           (!configuration.frames_output ||
            (!configuration.frame_characters.empty() &&
             configuration.frame_characters.size() <= 64U &&
             std::all_of(
                 configuration.frame_characters.begin(), configuration.frame_characters.end(),
                 [](const RasterSourceInput& source) { return valid_raster_source(source); }) &&
             !configuration.character && !configuration.character_path &&
             configuration.output.path.empty() && !configuration.sha1_output &&
             !configuration.pixels_output && !configuration.indices_output &&
             !configuration.compose && configuration.edits.empty() && !configuration.region &&
             configuration.entry_bytes == 2U && !configuration.hardware_blocks &&
             configuration.frames_output->min_digits <= 10U &&
             configuration.frames_output->id_base <= 4096U &&
             valid_output_path(configuration.frames_output->directory +
                               std::to_string(configuration.frames_output->id_base) +
                               configuration.frames_output->suffix))) &&
           (configuration.source_index_palette_base.has_value() ==
                configuration.source_index_output.has_value() &&
            configuration.mask_entry.has_value() == configuration.mask_output.has_value() &&
            (!configuration.source_index_output ||
             (*configuration.source_index_palette_base <= 255U &&
              valid_rom_file_path(configuration.source_index_output->path) &&
              !configuration.frames_output && !configuration.compose &&
              !configuration.gradient_reduce && !configuration.sha1_output &&
              !configuration.pixels_output && !configuration.indices_output &&
              !configuration.mask_output)) &&
            (!configuration.mask_output ||
             (*configuration.mask_entry <= 255U &&
              valid_rom_file_path(configuration.mask_output->path) &&
              !configuration.frames_output && !configuration.compose &&
              !configuration.gradient_reduce && !configuration.sha1_output &&
              !configuration.pixels_output && !configuration.indices_output &&
              !configuration.source_index_output))) &&
           (!configuration.gradient_reduce ||
            (!configuration.frames_output && !configuration.sha1_output &&
             !configuration.pixels_output && !configuration.indices_output)) &&
           (!configuration.alpha_crop_union || configuration.frames_output);
}
bool valid_g2d_cell_configuration(const G2dCellOperation& configuration) {
    const bool recolor_valid = !configuration.palette_recolor ||
                               (configuration.palette_recolor->index <= 65535U &&
                                valid_raster_source(configuration.palette_recolor->palette) &&
                                configuration.palette_recolor->band_base <= 65535U &&
                                configuration.palette_recolor->logical_id <= 65535U);
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) && valid_raster_source(configuration.cells) &&
           recolor_valid &&
           (!configuration.palette_override || *configuration.palette_override <= 15U) &&
           (!configuration.mapping || *configuration.mapping <= 3U) &&
           (!configuration.sha1_output || (configuration.output.path.empty() &&
                                           valid_sha1_file_output(*configuration.sha1_output)));
}
bool valid_g2d_cell_bank_configuration(const G2dCellBankOperation& configuration) {
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) && valid_raster_source(configuration.cells) &&
           (!configuration.palette_override || *configuration.palette_override <= 15U) &&
           (!configuration.mapping || *configuration.mapping <= 3U) &&
           (configuration.cells_output.directory.starts_with("assets/generated/") ||
            configuration.cells_output.directory.starts_with("data/generated/")) &&
           !configuration.cells_output.suffix.empty() &&
           configuration.cells_output.suffix.find('/') == std::string::npos &&
           valid_rom_file_path(configuration.cells_output.directory + "0" +
                               configuration.cells_output.suffix);
}
bool valid_g2d_archive_scan_configuration(const G2dArchiveScanOperation& configuration) {
    return valid_rom_file_path(configuration.archive_path) && configuration.member_count > 0U &&
           configuration.member_count <= 65536U &&
           (!configuration.expected_compressed || !configuration.expected_raw ||
            *configuration.expected_compressed + *configuration.expected_raw ==
                configuration.member_count);
}
bool valid_g2d_tiles_configuration(const G2dTilesOperation& configuration) {
    if (configuration.shadow_unscan) {
        const G2dTilesShadowUnscan& shadow = *configuration.shadow_unscan;
        bool regions_valid = !shadow.regions.empty() && shadow.regions.size() <= 16U;
        for (const G2dTilesRegion& region : shadow.regions) {
            regions_valid =
                regions_valid && region.width > 0U && region.height > 0U &&
                static_cast<std::uint64_t>(region.x) + region.width <= shadow.texture_width &&
                static_cast<std::uint64_t>(region.y) + region.height <= shadow.texture_height &&
                region.width == shadow.regions.front().width;
        }
        return valid_raster_source(configuration.character) &&
               valid_raster_source(configuration.palette) && !configuration.all_tiles &&
               configuration.width_tiles == 0U && configuration.height_tiles == 0U &&
               configuration.entries.empty() && configuration.appends.empty() &&
               !configuration.append_fill && !configuration.source_index_output &&
               !configuration.source_index_palette_base &&
               valid_rom_file_path(configuration.output.path) && regions_valid &&
               shadow.texture_width > 0U && shadow.texture_width <= 1024U &&
               shadow.texture_height > 0U && shadow.texture_height <= 1024U &&
               shadow.texture_row_bytes * 2U == shadow.texture_width &&
               shadow.source_row_bytes > 0U && shadow.source_row_bytes <= 4096U &&
               shadow.source_rows > 0U && shadow.source_rows <= 1024U &&
               shadow.copied_row_bytes > 0U && shadow.copied_row_bytes <= shadow.source_row_bytes &&
               static_cast<std::uint64_t>(shadow.texture_origin_byte_offset) +
                       static_cast<std::uint64_t>(shadow.source_rows - 1U) *
                           shadow.texture_row_bytes +
                       shadow.copied_row_bytes <=
                   static_cast<std::uint64_t>(shadow.texture_row_bytes) * shadow.texture_height;
    }
    if (configuration.all_tiles) {
        return valid_raster_source(configuration.character) &&
               valid_raster_source(configuration.palette) && configuration.width_tiles == 0U &&
               configuration.height_tiles == 0U && configuration.entries.empty() &&
               configuration.palette_bank <= 15U &&
               configuration.source_index_palette_base.has_value() ==
                   configuration.source_index_output.has_value() &&
               (!configuration.source_index_output ||
                (*configuration.source_index_palette_base <= 255U &&
                 valid_rom_file_path(configuration.source_index_output->path))) &&
               configuration.appends.size() <= 16U &&
               std::all_of(
                   configuration.appends.begin(), configuration.appends.end(),
                   [](const G2dTilesAppend& append) {
                       return valid_raster_source(append.source) &&
                              (append.nibble_map.empty() ||
                               (append.nibble_map.size() == 16U &&
                                std::all_of(append.nibble_map.begin(), append.nibble_map.end(),
                                            [](std::uint32_t value) { return value <= 15U; }))) &&
                              (!append.byte_limit ||
                               (*append.byte_limit > 0U && *append.byte_limit <= 1048576U));
                   }) &&
               (!configuration.append_fill || (configuration.append_fill->byte <= 255U &&
                                               configuration.append_fill->bytes >= 1U &&
                                               configuration.append_fill->bytes <= 8192U));
    }
    return valid_raster_source(configuration.character) &&
           valid_raster_source(configuration.palette) && configuration.width_tiles > 0U &&
           configuration.width_tiles <= 512U && configuration.height_tiles > 0U &&
           configuration.height_tiles <= 512U &&
           static_cast<std::uint64_t>(configuration.width_tiles) * configuration.height_tiles <=
               262144U &&
           !configuration.entries.empty() && configuration.entries.size() <= 8192U &&
           configuration.source_index_palette_base.has_value() ==
               configuration.source_index_output.has_value() &&
           (!configuration.source_index_output ||
            (*configuration.source_index_palette_base <= 255U &&
             valid_rom_file_path(configuration.source_index_output->path))) &&
           configuration.appends.size() <= 16U &&
           std::all_of(
               configuration.appends.begin(), configuration.appends.end(),
               [](const G2dTilesAppend& append) {
                   return valid_raster_source(append.source) &&
                          (append.nibble_map.empty() ||
                           (append.nibble_map.size() == 16U &&
                            std::all_of(append.nibble_map.begin(), append.nibble_map.end(),
                                        [](std::uint32_t value) { return value <= 15U; }))) &&
                          (!append.byte_limit ||
                           (*append.byte_limit > 0U && *append.byte_limit <= 1048576U));
               }) &&
           (!configuration.append_fill ||
            (configuration.append_fill->byte <= 255U && configuration.append_fill->bytes >= 1U &&
             configuration.append_fill->bytes <= 8192U)) &&
           std::all_of(configuration.entries.begin(), configuration.entries.end(),
                       [&configuration](const G2dTileEntry& entry) {
                           bool remap_valid = entry.remap.size() <= 256U;
                           std::set<std::uint32_t> seen_values;
                           for (const G2dTileRemap& mapping : entry.remap) {
                               if (mapping.value > 255U || mapping.mapped > 255U ||
                                   !seen_values.insert(mapping.value).second)
                                   remap_valid = false;
                           }
                           return entry.dest_x < configuration.width_tiles &&
                                  entry.dest_y < configuration.height_tiles && entry.bank <= 15U &&
                                  remap_valid;
                       });
}
bool valid_g2d_tile_grid_configuration(const G2dTileGrid& configuration) {
    const auto valid_source = [](const auto& bytes, const auto& path) {
        return bytes != nullptr ? !path.has_value() : path && valid_rom_file_path(path->path);
    };
    const bool recolor_valid = !configuration.palette_recolor ||
                               (configuration.palette_recolor->index <= 65535U &&
                                valid_raster_source(configuration.palette_recolor->palette) &&
                                configuration.palette_recolor->band_base <= 65535U &&
                                configuration.palette_recolor->logical_id <= 65535U);
    return configuration.columns > 0 && configuration.rows > 0 &&
           configuration.palette_bank <= 15U && recolor_valid &&
           (!configuration.first_tile_byte_offset ||
            (configuration.first_tile == 0U &&
             *configuration.first_tile_byte_offset <= 1048576U)) &&
           valid_source(configuration.character, configuration.character_path) &&
           valid_source(configuration.palette, configuration.palette_path);
}

void hash_g2d_screen_configuration(codec::Sha256& producer_context,
                                   const G2dScreen& configuration) {
    const auto hash_source = [&producer_context](const auto& bytes, const auto& path) {
        producer_context.update_u64(bytes ? 0U : 1U);
        if (bytes)
            producer_context.update_bytes(bytes->bytes());
        else {
            producer_context.update_string(path->path);
            producer_context.update_u64(path->member_id ? 1U : 0U);
            if (path->member_id)
                producer_context.update_u64(*path->member_id);
            if (path->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (path->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    if (configuration.frames_output) {
        producer_context.update_u64(77012U);
        producer_context.update_u64(configuration.frame_characters.size());
        for (const RasterSourceInput& source : configuration.frame_characters)
            hash_source(source.bytes, source.rom_source);
        producer_context.update_string(configuration.frames_output->directory);
        producer_context.update_string(configuration.frames_output->suffix);
        producer_context.update_u64(configuration.frames_output->min_digits);
        producer_context.update_u64(configuration.frames_output->id_base);
        producer_context.update_u64(configuration.alpha_crop_union ? 1U : 0U);
    } else {
        hash_source(configuration.character, configuration.character_path);
    }
    hash_source(configuration.palette, configuration.palette_path);
    if (configuration.compose && configuration.compose->blank)
        producer_context.update_u64(77011U);
    else
        hash_source(configuration.screen, configuration.screen_path);
    producer_context.update_u64(configuration.transparent_zero ? 1U : 0U);
    producer_context.update_u64(configuration.backdrop ? 1U : 0U);
    producer_context.update_u64(configuration.palette_bank ? 1U : 0U);
    if (configuration.palette_bank)
        producer_context.update_u64(*configuration.palette_bank);
    producer_context.update_u64(configuration.edits.size());
    for (const G2dScreenEdit& edit : configuration.edits) {
        producer_context.update_u64(edit.index);
        producer_context.update_u64(edit.tile ? 1U : 0U);
        if (edit.tile)
            producer_context.update_u64(*edit.tile);
        producer_context.update_u64(edit.palette ? 1U : 0U);
        if (edit.palette)
            producer_context.update_u64(*edit.palette);
        producer_context.update_u64(edit.flip_h ? 1U : 0U);
        if (edit.flip_h)
            producer_context.update_u64(*edit.flip_h ? 1U : 0U);
        producer_context.update_u64(edit.flip_v ? 1U : 0U);
        if (edit.flip_v)
            producer_context.update_u64(*edit.flip_v ? 1U : 0U);
        producer_context.update_u64(edit.source_index ? 1U : 0U);
        if (edit.source_index)
            producer_context.update_u64(*edit.source_index);
        if (edit.add_offset) {
            producer_context.update_u64(77030U);
            producer_context.update_u64(*edit.add_offset);
        }
    }
    producer_context.update_u64(configuration.region ? 1U : 0U);
    if (configuration.region) {
        producer_context.update_u64(configuration.region->x);
        producer_context.update_u64(configuration.region->y);
        producer_context.update_u64(configuration.region->width_tiles);
        producer_context.update_u64(configuration.region->height_tiles);
    }
    producer_context.update_u64(configuration.palette_dim ? 1U : 0U);
    if (configuration.palette_dim) {
        producer_context.update_u64(configuration.palette_dim->banks.size());
        for (const std::uint32_t bank : configuration.palette_dim->banks)
            producer_context.update_u64(bank);
        producer_context.update_u64(configuration.palette_dim->numerator);
        producer_context.update_u64(configuration.palette_dim->divisor);
    }
    producer_context.update_u64(configuration.force_palette_zero ? 1U : 0U);
    producer_context.update_u64(configuration.entry_bytes);
    producer_context.update_u64(configuration.palette_copies.size());
    for (const PaletteBankCopy& copy : configuration.palette_copies) {
        producer_context.update_u64(copy.dest_bank);
        producer_context.update_u64(copy.source_bank);
        producer_context.update_u64(copy.from_alternate ? 1U : 0U);
    }
    producer_context.update_u64(configuration.palette_loads.size());
    for (const G2dPaletteLoad& load : configuration.palette_loads) {
        producer_context.update_u64(load.source_color);
        producer_context.update_u64(load.color_count);
        producer_context.update_u64(load.dest_color);
        if (load.from_alternate)
            producer_context.update_u64(77101U);
    }
    producer_context.update_string(configuration.indices_output ? configuration.indices_output->path
                                                                : "");
    producer_context.update_u64(configuration.project_pixels_sha1 ? 1U : 0U);
    producer_context.update_string(configuration.output.path);
    if (configuration.sha1_output) {
        producer_context.update_u64(77003U);
        producer_context.update_string(configuration.sha1_output->directory);
        producer_context.update_string(configuration.sha1_output->suffix);
    }
    if (configuration.palette_overlay_path || configuration.palette_overlay) {
        producer_context.update_u64(77006U);
        hash_source(configuration.palette_overlay, configuration.palette_overlay_path);
    }
    if (configuration.pixels_output) {
        producer_context.update_u64(77007U);
        producer_context.update_string(configuration.pixels_output->directory);
        producer_context.update_string(configuration.pixels_output->stem);
        producer_context.update_string(configuration.pixels_output->suffix);
    }
    if (configuration.hardware_blocks)
        producer_context.update_u64(77009U);
    if (configuration.compose) {
        producer_context.update_u64(77010U);
        producer_context.update_u64(configuration.compose->width_tiles);
        producer_context.update_u64(configuration.compose->height_tiles);
        producer_context.update_u64(configuration.compose->blank ? 1U : 0U);
        producer_context.update_u64(configuration.compose->overlays.size());
        for (const G2dScreenOverlay& entry : configuration.compose->overlays) {
            hash_source(entry.screen, entry.screen_path);
            producer_context.update_u64(entry.x);
            producer_context.update_u64(entry.y);
        }
    }
    if (configuration.gradient_reduce)
        producer_context.update_u64(77013U);
    if (configuration.source_index_output) {
        producer_context.update_u64(77014U);
        producer_context.update_u64(*configuration.source_index_palette_base);
        producer_context.update_string(configuration.source_index_output->path);
    }
    if (configuration.mask_output) {
        producer_context.update_u64(77015U);
        producer_context.update_u64(*configuration.mask_entry);
        producer_context.update_string(configuration.mask_output->path);
    }
    if (!configuration.renders.empty()) {
        producer_context.update_u64(77020U);
        producer_context.update_string(configuration.renders_output->directory);
        producer_context.update_string(configuration.renders_output->suffix);
        producer_context.update_u64(configuration.source_indices_output ? 1U : 0U);
        if (configuration.source_indices_output) {
            producer_context.update_string(configuration.source_indices_output->directory);
            producer_context.update_string(configuration.source_indices_output->suffix);
        }
        producer_context.update_u64(configuration.dedupe_renders ? 1U : 0U);
        producer_context.update_u64(configuration.overlay_palette_scan ? 1U : 0U);
        if (configuration.overlay_palette_scan) {
            producer_context.update_string(configuration.overlay_palette_scan->cpu);
            producer_context.update_u64(configuration.overlay_palette_scan->overlay_id);
            producer_context.update_u64(configuration.overlay_palette_scan->count);
        }
        producer_context.update_u64(configuration.renders.size());
        for (const G2dScreenRender& render : configuration.renders) {
            producer_context.update_string(render.key);
            producer_context.update_u64(render.screen ? 1U : 0U);
            if (render.screen)
                hash_source(render.screen->bytes, render.screen->rom_source);
            producer_context.update_u64(render.palette_overlay ? 1U : 0U);
            if (render.palette_overlay)
                hash_source(render.palette_overlay->bytes, render.palette_overlay->rom_source);
            producer_context.update_u64(render.edits.size());
            for (const G2dScreenEdit& edit : render.edits) {
                producer_context.update_u64(edit.index);
                producer_context.update_u64(edit.tile ? 1U : 0U);
                if (edit.tile)
                    producer_context.update_u64(*edit.tile);
                producer_context.update_u64(edit.palette ? 1U : 0U);
                if (edit.palette)
                    producer_context.update_u64(*edit.palette);
                producer_context.update_u64(edit.flip_h ? 1U : 0U);
                producer_context.update_u64(edit.flip_v ? 1U : 0U);
                producer_context.update_u64(edit.source_index ? 1U : 0U);
                if (edit.source_index)
                    producer_context.update_u64(*edit.source_index);
            }
            producer_context.update_u64(render.region ? 1U : 0U);
            if (render.region) {
                producer_context.update_u64(render.region->x);
                producer_context.update_u64(render.region->y);
                producer_context.update_u64(render.region->width_tiles);
                producer_context.update_u64(render.region->height_tiles);
            }
            producer_context.update_u64(render.palette_loads.size());
            for (const G2dPaletteLoad& load : render.palette_loads) {
                producer_context.update_u64(load.source_color);
                producer_context.update_u64(load.color_count);
                producer_context.update_u64(load.dest_color);
                producer_context.update_u64(load.from_alternate ? 1U : 0U);
            }
            producer_context.update_u64(render.palette_copies.size());
            for (const PaletteBankCopy& copy : render.palette_copies) {
                producer_context.update_u64(copy.dest_bank);
                producer_context.update_u64(copy.source_bank);
                producer_context.update_u64(copy.from_alternate ? 1U : 0U);
            }
            producer_context.update_u64(render.bank_palette ? 1U : 0U);
            if (render.bank_palette) {
                producer_context.update_u64(render.bank_palette->type_index);
                producer_context.update_u64(render.bank_palette->bank);
            }
            producer_context.update_u64(render.source_index_palette_base ? 1U : 0U);
            for (const G2dScreenEdit& edit : render.edits) {
                if (edit.add_offset) {
                    producer_context.update_u64(77031U);
                    producer_context.update_u64(edit.index);
                    producer_context.update_u64(*edit.add_offset);
                }
            }
            if (render.source_index_palette_base)
                producer_context.update_u64(*render.source_index_palette_base);
        }
    }
}
void hash_g2d_tile_grid_configuration(codec::Sha256& producer_context,
                                      const G2dTileGrid& configuration) {
    const auto hash_source = [&producer_context](const auto& bytes, const auto& path) {
        producer_context.update_u64(bytes ? 0U : 1U);
        if (bytes)
            producer_context.update_bytes(bytes->bytes());
        else {
            producer_context.update_string(path->path);
            producer_context.update_u64(path->member_id ? 1U : 0U);
            if (path->member_id)
                producer_context.update_u64(*path->member_id);
            if (path->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (path->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_source(configuration.character, configuration.character_path);
    hash_source(configuration.palette, configuration.palette_path);
    producer_context.update_u64(configuration.first_tile);
    producer_context.update_u64(configuration.first_tile_byte_offset ? 1U : 0U);
    if (configuration.first_tile_byte_offset)
        producer_context.update_u64(*configuration.first_tile_byte_offset);
    producer_context.update_u64(configuration.columns);
    producer_context.update_u64(configuration.rows);
    producer_context.update_u64(configuration.palette_bank);
    producer_context.update_u64(configuration.palette_recolor ? 1U : 0U);
    if (configuration.palette_recolor) {
        const auto& recolor = *configuration.palette_recolor;
        producer_context.update_u64(recolor.index);
        producer_context.update_u64(recolor.palette.bytes ? 0U : 1U);
        if (recolor.palette.bytes)
            producer_context.update_bytes(recolor.palette.bytes->bytes());
        else {
            producer_context.update_string(recolor.palette.rom_source->path);
            producer_context.update_u64(recolor.palette.rom_source->member_id ? 1U : 0U);
            if (recolor.palette.rom_source->member_id)
                producer_context.update_u64(*recolor.palette.rom_source->member_id);
            if (recolor.palette.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (recolor.palette.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
        producer_context.update_u64(recolor.band_base);
        producer_context.update_u64(recolor.logical_id);
        producer_context.update_u64(recolor.clamp ? 1U : 0U);
    }
    producer_context.update_string(configuration.output.path);
}
void hash_g2d_cell_configuration(codec::Sha256& producer_context,
                                 const G2dCellOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character);
    hash_raster_source(configuration.palette);
    hash_raster_source(configuration.cells);
    producer_context.update_u64(configuration.cell_id);
    producer_context.update_u64(configuration.palette_override ? 1U : 0U);
    if (configuration.palette_override)
        producer_context.update_u64(*configuration.palette_override);
    producer_context.update_u64(configuration.mapping ? 1U : 0U);
    if (configuration.mapping)
        producer_context.update_u64(*configuration.mapping);
    producer_context.update_u64(
        configuration.empty_cell == G2dEmptyCellPolicy::transparent_pixel ? 1U : 0U);
    producer_context.update_u64(configuration.palette_recolor ? 1U : 0U);
    if (configuration.palette_recolor) {
        const auto& recolor = *configuration.palette_recolor;
        producer_context.update_u64(recolor.index);
        hash_raster_source(recolor.palette);
        producer_context.update_u64(recolor.band_base);
        producer_context.update_u64(recolor.logical_id);
        producer_context.update_u64(recolor.clamp ? 1U : 0U);
    }
    producer_context.update_string(configuration.output.path);
    if (configuration.sha1_output) {
        producer_context.update_u64(77005U);
        producer_context.update_string(configuration.sha1_output->directory);
        producer_context.update_string(configuration.sha1_output->suffix);
    }
}
void hash_g2d_cell_bank_configuration(codec::Sha256& producer_context,
                                      const G2dCellBankOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character);
    hash_raster_source(configuration.palette);
    hash_raster_source(configuration.cells);
    producer_context.update_u64(configuration.palette_override ? 1U : 0U);
    if (configuration.palette_override)
        producer_context.update_u64(*configuration.palette_override);
    producer_context.update_u64(configuration.mapping ? 1U : 0U);
    if (configuration.mapping)
        producer_context.update_u64(*configuration.mapping);
    producer_context.update_string(configuration.cells_output.directory);
    producer_context.update_string(configuration.cells_output.suffix);
    producer_context.update_u64(configuration.cells_output.id_base);
}
void hash_g2d_archive_scan_configuration(codec::Sha256& producer_context,
                                         const G2dArchiveScanOperation& configuration) {
    producer_context.update_string(configuration.archive_path);
    for (const std::uint32_t value :
         {configuration.member_count, configuration.expected_characters,
          configuration.expected_cells, configuration.expected_animations,
          configuration.expected_screens})
        producer_context.update_u64(value);
    producer_context.update_u64(configuration.expected_palettes ? 1U : 0U);
    if (configuration.expected_palettes)
        producer_context.update_u64(*configuration.expected_palettes);
    producer_context.update_u64(configuration.expected_compressed ? 1U : 0U);
    if (configuration.expected_compressed)
        producer_context.update_u64(*configuration.expected_compressed);
    producer_context.update_u64(configuration.expected_raw ? 1U : 0U);
    if (configuration.expected_raw)
        producer_context.update_u64(*configuration.expected_raw);
}
void hash_g2d_tiles_configuration(codec::Sha256& producer_context,
                                  const G2dTilesOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character);
    hash_raster_source(configuration.palette);
    producer_context.update_u64(configuration.width_tiles);
    producer_context.update_u64(configuration.height_tiles);
    producer_context.update_u64(configuration.all_tiles ? 1U : 0U);
    producer_context.update_u64(configuration.palette_bank);
    producer_context.update_u64(configuration.backdrop ? 1U : 0U);
    producer_context.update_u64(configuration.entries.size());
    for (const G2dTileEntry& entry : configuration.entries) {
        producer_context.update_u64(entry.source_index);
        producer_context.update_u64(entry.dest_x);
        producer_context.update_u64(entry.dest_y);
        producer_context.update_u64(entry.bank);
        producer_context.update_u64(entry.flip_h ? 1U : 0U);
        producer_context.update_u64(entry.flip_v ? 1U : 0U);
        producer_context.update_u64(entry.remap.size());
        for (const G2dTileRemap& mapping : entry.remap) {
            producer_context.update_u64(mapping.value);
            producer_context.update_u64(mapping.mapped);
        }
    }
    producer_context.update_string(configuration.output.path);
    if (!configuration.appends.empty()) {
        producer_context.update_u64(configuration.appends.size());
        for (const G2dTilesAppend& append : configuration.appends) {
            hash_raster_source(append.source);
            producer_context.update_u64(append.character_form ? 1U : 0U);
            producer_context.update_u64(append.nibble_map.size());
            for (const std::uint32_t value : append.nibble_map)
                producer_context.update_u64(value);
            producer_context.update_u64(append.byte_limit ? 1U : 0U);
            if (append.byte_limit)
                producer_context.update_u64(*append.byte_limit);
        }
    }
    if (configuration.append_fill) {
        producer_context.update_u64(configuration.append_fill->byte + 1U);
        producer_context.update_u64(configuration.append_fill->bytes);
    }
    if (configuration.source_index_output) {
        producer_context.update_u64(configuration.source_index_output->path.size());
        producer_context.update_string(configuration.source_index_output->path);
        producer_context.update_u64(*configuration.source_index_palette_base);
    }
    if (configuration.source_index_per_tile)
        producer_context.update_u64(77070U);
    if (configuration.project_pixels_sha1)
        producer_context.update_u64(1U);
    if (configuration.shadow_unscan) {
        const G2dTilesShadowUnscan& shadow = *configuration.shadow_unscan;
        producer_context.update_u64(0x5BAD0U);
        producer_context.update_u64(shadow.texture_width);
        producer_context.update_u64(shadow.texture_height);
        producer_context.update_u64(shadow.texture_row_bytes);
        producer_context.update_u64(shadow.source_row_bytes);
        producer_context.update_u64(shadow.source_rows);
        producer_context.update_u64(shadow.copied_row_bytes);
        producer_context.update_u64(shadow.texture_origin_byte_offset);
        producer_context.update_u64(shadow.regions.size());
        for (const G2dTilesRegion& region : shadow.regions) {
            producer_context.update_u64(region.x);
            producer_context.update_u64(region.y);
            producer_context.update_u64(region.width);
            producer_context.update_u64(region.height);
        }
    }
}
void hash_g2d_column_frames_configuration(codec::Sha256& producer_context,
                                          const G2dColumnFramesOperation& configuration) {
    producer_context.update_u64(configuration.overlay_span ? 1U : 0U);
    if (configuration.overlay_span) {
        const OverlaySpanSource& span = *configuration.overlay_span;
        producer_context.update_string(span.cpu);
        producer_context.update_u64(span.overlay_id);
        producer_context.update_u64(span.address);
        producer_context.update_u64(span.length);
        producer_context.update_u64(span.pointer_table_address ? 1U : 0U);
        if (span.pointer_table_address)
            producer_context.update_u64(*span.pointer_table_address);
        producer_context.update_u64(span.pointer_index ? 1U : 0U);
        if (span.pointer_index)
            producer_context.update_u64(*span.pointer_index);
    } else {
        producer_context.update_u64(configuration.character.bytes ? 0U : 1U);
        if (configuration.character.bytes)
            producer_context.update_bytes(configuration.character.bytes->bytes());
        else {
            producer_context.update_string(configuration.character.rom_source->path);
            producer_context.update_u64(configuration.character.rom_source->member_id ? 1U : 0U);
            if (configuration.character.rom_source->member_id)
                producer_context.update_u64(*configuration.character.rom_source->member_id);
            producer_context.update_u64(
                configuration.character.rom_source->lz10_mode == Lz10Mode::strict        ? 1U
                : configuration.character.rom_source->lz10_mode == Lz10Mode::auto_detect ? 2U
                                                                                         : 0U);
        }
    }
    producer_context.update_u64(configuration.width);
    producer_context.update_u64(configuration.height);
    producer_context.update_u64(configuration.frame_bytes);
    producer_context.update_u64(configuration.frame_count);
    for (const std::uint8_t shade : configuration.shades)
        producer_context.update_u64(shade);
    producer_context.update_string(configuration.frames_output.directory);
    producer_context.update_string(configuration.frames_output.suffix);
    producer_context.update_u64(configuration.frames_output.min_digits);
    producer_context.update_u64(configuration.frames_output.id_base);
}

void hash_g2d_animation_configuration(codec::Sha256& producer_context,
                                      const G2dAnimationOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character);
    hash_raster_source(configuration.palette);
    hash_raster_source(configuration.cells);
    hash_raster_source(configuration.animation);
    producer_context.update_u64(configuration.sequence_id);
    producer_context.update_u64(configuration.frame_ids.size());
    for (const std::uint32_t frame_id : configuration.frame_ids)
        producer_context.update_u64(frame_id);
    producer_context.update_u64(configuration.palette_override ? 1U : 0U);
    if (configuration.palette_override)
        producer_context.update_u64(*configuration.palette_override);
    producer_context.update_u64(configuration.mapping ? 1U : 0U);
    if (configuration.mapping)
        producer_context.update_u64(*configuration.mapping);
    producer_context.update_u64(configuration.empty_cell == G2dEmptyCellPolicy::transparent_pixel
                                    ? 1U
                                : configuration.empty_cell == G2dEmptyCellPolicy::blank ? 2U
                                                                                        : 0U);
    producer_context.update_string(configuration.frames_output.directory);
    producer_context.update_string(configuration.frames_output.suffix);
    producer_context.update_u64(configuration.frames_output.min_digits);
    producer_context.update_u64(configuration.frames_output.id_base);
    producer_context.update_string(configuration.frames_output.file);
    producer_context.update_u64(configuration.mask_frames_output ? 1U : 0U);
    if (configuration.mask_frames_output) {
        producer_context.update_string(configuration.mask_frames_output->directory);
        producer_context.update_string(configuration.mask_frames_output->suffix);
        producer_context.update_u64(configuration.mask_frames_output->min_digits);
        producer_context.update_u64(configuration.mask_frames_output->id_base);
    }
    producer_context.update_u64(configuration.palette_dim ? 1U : 0U);
    if (configuration.palette_dim) {
        producer_context.update_u64(configuration.palette_dim->banks.size());
        for (const std::uint32_t bank : configuration.palette_dim->banks)
            producer_context.update_u64(bank);
        producer_context.update_u64(configuration.palette_dim->numerator);
        producer_context.update_u64(configuration.palette_dim->divisor);
    }
    producer_context.update_u64(configuration.all_sequences ? 1U : 0U);
    producer_context.update_u64(configuration.default_sequence_palette_override ? 1U : 0U);
    if (configuration.default_sequence_palette_override)
        producer_context.update_u64(*configuration.default_sequence_palette_override);
    producer_context.update_u64(configuration.sequence_palettes.size());
    for (const G2dAnimationSequencePalette& selection : configuration.sequence_palettes) {
        producer_context.update_u64(selection.sequence_id);
        producer_context.update_u64(selection.palette_override ? 1U : 0U);
        if (selection.palette_override)
            producer_context.update_u64(*selection.palette_override);
    }
    producer_context.update_string(configuration.frames_sequence_separator);
    producer_context.update_u64(configuration.frames_sequence_id_base);
    producer_context.update_u64(configuration.frames_sequence_min_digits);
    producer_context.update_u64(configuration.frames_stem ? 1U : 0U);
    producer_context.update_u64(configuration.source_index ? 1U : 0U);
    if (configuration.source_index) {
        producer_context.update_u64(configuration.source_index->palette_base);
        producer_context.update_u64(configuration.source_index->first_slots.size());
        for (const std::uint32_t slot : configuration.source_index->first_slots)
            producer_context.update_u64(slot);
        producer_context.update_string(configuration.source_index->directory);
        producer_context.update_string(configuration.source_index->suffix);
    }
    producer_context.update_u64(configuration.project_pixels_sha1 ? 1U : 0U);
    producer_context.update_u64(configuration.pixels ? 1U : 0U);
    producer_context.update_u64(configuration.atlas_output ? 1U : 0U);
    if (configuration.atlas_output)
        producer_context.update_string(configuration.atlas_output->path);
    producer_context.update_u64(configuration.mask_atlas_output ? 1U : 0U);
    if (configuration.mask_atlas_output)
        producer_context.update_string(configuration.mask_atlas_output->path);
    producer_context.update_u64(configuration.mask_entry ? 1U : 0U);
    if (configuration.mask_entry)
        producer_context.update_u64(*configuration.mask_entry);
    if (configuration.sha1_frames_output) {
        producer_context.update_u64(77004U);
        producer_context.update_string(configuration.sha1_frames_output->directory);
        producer_context.update_string(configuration.sha1_frames_output->suffix);
    }
    if (configuration.pixels_frames_output) {
        producer_context.update_u64(77008U);
        producer_context.update_string(configuration.pixels_frames_output->directory);
        producer_context.update_string(configuration.pixels_frames_output->stem);
        producer_context.update_string(configuration.pixels_frames_output->suffix);
    }
    if (configuration.union_canvas)
        producer_context.update_u64(77015U);
}
void hash_g2d_resdat_frames_configuration(codec::Sha256& producer_context,
                                          const G2dResdatFramesOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    hash_raster_source(configuration.character_list);
    hash_raster_source(configuration.palette_list);
    hash_raster_source(configuration.cell_list);
    hash_raster_source(configuration.animation_list);
    hash_raster_source(configuration.header);
    hash_raster_source(configuration.archive);
    producer_context.update_u64(configuration.set_index);
    producer_context.update_u64(configuration.expected_narc_id);
    producer_context.update_u64(
        configuration.empty_cell == G2dEmptyCellPolicy::transparent_pixel ? 1U : 0U);
    producer_context.update_u64(configuration.sequences.size());
    for (const ResdatSequenceSelection& selection : configuration.sequences) {
        producer_context.update_u64(selection.sequence_id);
        producer_context.update_u64(selection.palette_override ? 1U : 0U);
        if (selection.palette_override)
            producer_context.update_u64(*selection.palette_override);
    }
    producer_context.update_string(configuration.frames_output.directory);
    producer_context.update_string(configuration.frames_output.separator);
    producer_context.update_string(configuration.frames_output.suffix);
    producer_context.update_u64(configuration.frames_output.min_digits);
    producer_context.update_u64(configuration.frames_output.id_base);
    producer_context.update_string(configuration.first_frame_path);
    const bool named_or_second_archive =
        configuration.archive_b.has_value() ||
        std::any_of(
            configuration.sequences.begin(), configuration.sequences.end(),
            [](const ResdatSequenceSelection& selection) { return !selection.name.empty(); });
    if (named_or_second_archive) {
        producer_context.update_u64(0x5245U);
        producer_context.update_u64(configuration.archive_b ? 1U : 0U);
        if (configuration.archive_b) {
            hash_raster_source(*configuration.archive_b);
            producer_context.update_u64(*configuration.expected_narc_id_b);
        }
        for (const ResdatSequenceSelection& selection : configuration.sequences)
            producer_context.update_string(selection.name);
    }
    if (configuration.project_records || configuration.union_canvas ||
        configuration.absolute_palette) {
        producer_context.update_u64(0x5246U);
        producer_context.update_u64(configuration.project_records ? 1U : 0U);
        producer_context.update_u64(configuration.union_canvas ? 1U : 0U);
        producer_context.update_u64(configuration.absolute_palette ? 1U : 0U);
        if (configuration.absolute_palette) {
            producer_context.update_u64(configuration.absolute_palette->main_engine ? 1U : 0U);
            producer_context.update_u64(configuration.absolute_palette->palette_number);
        }
    }
}
void hash_g2d_palette_configuration(codec::Sha256& producer_context,
                                    const G2dPaletteOperation& configuration) {
    producer_context.update_u64(configuration.palette.bytes ? 0U : 1U);
    if (configuration.palette.bytes)
        producer_context.update_bytes(configuration.palette.bytes->bytes());
    else {
        producer_context.update_string(configuration.palette.rom_source->path);
        producer_context.update_u64(configuration.palette.rom_source->member_id ? 1U : 0U);
        if (configuration.palette.rom_source->member_id)
            producer_context.update_u64(*configuration.palette.rom_source->member_id);
    }
    producer_context.update_u64(configuration.banks.size());
    for (const std::uint32_t bank : configuration.banks)
        producer_context.update_u64(bank);
    producer_context.update_u64(configuration.entries ? 1U : 0U);
    if (configuration.entries) {
        producer_context.update_u64(configuration.entries->size());
        for (const std::uint32_t entry : *configuration.entries)
            producer_context.update_u64(entry);
    }
    producer_context.update_u64(configuration.all_entries ? 1U : 0U);
}
void hash_g2d_animation_metadata_configuration(codec::Sha256& producer_context,
                                               const G2dAnimationMetadataOperation& configuration) {
    producer_context.update_u64(configuration.animation.bytes ? 0U : 1U);
    if (configuration.animation.bytes)
        producer_context.update_bytes(configuration.animation.bytes->bytes());
    else {
        producer_context.update_string(configuration.animation.rom_source->path);
        producer_context.update_u64(configuration.animation.rom_source->member_id ? 1U : 0U);
        if (configuration.animation.rom_source->member_id)
            producer_context.update_u64(*configuration.animation.rom_source->member_id);
    }
    producer_context.update_u64(configuration.cells ? 1U : 0U);
    if (configuration.cells) {
        producer_context.update_u64(configuration.cells->bytes ? 0U : 1U);
        if (configuration.cells->bytes)
            producer_context.update_bytes(configuration.cells->bytes->bytes());
        else {
            producer_context.update_string(configuration.cells->rom_source->path);
            producer_context.update_u64(configuration.cells->rom_source->member_id ? 1U : 0U);
            if (configuration.cells->rom_source->member_id)
                producer_context.update_u64(*configuration.cells->rom_source->member_id);
        }
    }
    producer_context.update_u64(configuration.sequence_ids.size());
    for (const std::uint32_t sequence_id : configuration.sequence_ids)
        producer_context.update_u64(sequence_id);
}
void hash_g2d_picture_tracks_configuration(codec::Sha256& producer_context,
                                           const PictureTracksOperation& configuration) {
    producer_context.update_string(configuration.metadata_path);
    producer_context.update_string(configuration.motion_path);
    producer_context.update_u64(configuration.selections.size());
    for (const PictureTrackSelection& selection : configuration.selections) {
        producer_context.update_string(selection.key);
        producer_context.update_u64(selection.species);
    }
    if (configuration.project_script)
        producer_context.update_u64(1U);
    if (configuration.project_headers)
        producer_context.update_u64(2U);
}
void hash_g2d_resdat_validate_configuration(codec::Sha256& producer_context,
                                            const ResdatValidateOperation& configuration) {
    const auto hash_raster_source = [&producer_context](const RasterSourceInput& input) {
        producer_context.update_u64(input.bytes ? 0U : 1U);
        if (input.bytes)
            producer_context.update_bytes(input.bytes->bytes());
        else {
            producer_context.update_string(input.rom_source->path);
            producer_context.update_u64(input.rom_source->member_id ? 1U : 0U);
            if (input.rom_source->member_id)
                producer_context.update_u64(*input.rom_source->member_id);
            if (input.rom_source->lz10_mode == Lz10Mode::strict)
                producer_context.update_u64(1U);
            else if (input.rom_source->lz10_mode == Lz10Mode::auto_detect)
                producer_context.update_u64(2U);
        }
    };
    producer_context.update_u64(configuration.lists.size());
    for (const RasterSourceInput& list : configuration.lists)
        hash_raster_source(list);
    hash_raster_source(configuration.header);
    producer_context.update_u64(configuration.list_words);
    producer_context.update_u64(configuration.header_words);
    producer_context.update_u64(configuration.sentinel_u32);
    producer_context.update_u64(configuration.supported_transfer_modes.size());
    for (const std::uint32_t mode : configuration.supported_transfer_modes)
        producer_context.update_u64(mode);
}

} // namespace portemon::runtime::producer::operation_detail
