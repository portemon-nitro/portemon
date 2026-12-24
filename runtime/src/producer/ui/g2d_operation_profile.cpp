// G2D operation profile validation.
#include "runtime/src/producer/ui/g2d_operation.hpp"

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

} // namespace portemon::runtime::producer::operation_detail
