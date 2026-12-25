// UI data operation profile validation.
#include "runtime/src/producer/ui/ui_data_operation.hpp"

#include "runtime/src/producer/profile.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_message_bank_configuration(const FieldMessageBankOperation& configuration) {
    const bool glyphs_valid =
        !configuration.glyphs.empty() &&
        std::is_sorted(configuration.glyphs.begin(), configuration.glyphs.end(),
                       [](const FieldMessageGlyph& left, const FieldMessageGlyph& right) {
                           return left.code < right.code;
                       }) &&
        std::adjacent_find(configuration.glyphs.begin(), configuration.glyphs.end(),
                           [](const FieldMessageGlyph& left, const FieldMessageGlyph& right) {
                               return left.code == right.code;
                           }) == configuration.glyphs.end() &&
        std::all_of(configuration.glyphs.begin(), configuration.glyphs.end(),
                    [](const FieldMessageGlyph& glyph) {
                        return glyph.code < 0xe000U && !glyph.text.empty();
                    });
    const bool controls_valid =
        !configuration.control_names.empty() &&
        std::is_sorted(
            configuration.control_names.begin(), configuration.control_names.end(),
            [](const FieldMessageControlName& left, const FieldMessageControlName& right) {
                return left.code < right.code;
            }) &&
        std::adjacent_find(
            configuration.control_names.begin(), configuration.control_names.end(),
            [](const FieldMessageControlName& left, const FieldMessageControlName& right) {
                return left.code == right.code;
            }) == configuration.control_names.end() &&
        std::all_of(configuration.control_names.begin(), configuration.control_names.end(),
                    [](const FieldMessageControlName& entry) { return !entry.name.empty(); });
    const bool output_valid = std::visit(
        [](const auto& output) {
            using Output = std::decay_t<decltype(output)>;
            if constexpr (std::is_same_v<Output, FileOutput>)
                return valid_profile_generated_file_path(output.path);
            else
                return output.min_digits <= 10U &&
                       valid_profile_generated_file_path(output.directory + "0" + output.suffix);
        },
        configuration.bank_output);
    return valid_rom_file_path(configuration.archive_path) &&
           !configuration.charmap_version.empty() && glyphs_valid && controls_valid && output_valid;
}
bool valid_message_entries_configuration(const MessageEntriesOperation& configuration) {
    const bool glyphs_valid =
        !configuration.glyphs.empty() &&
        std::is_sorted(configuration.glyphs.begin(), configuration.glyphs.end(),
                       [](const FieldMessageGlyph& left, const FieldMessageGlyph& right) {
                           return left.code < right.code;
                       }) &&
        std::adjacent_find(configuration.glyphs.begin(), configuration.glyphs.end(),
                           [](const FieldMessageGlyph& left, const FieldMessageGlyph& right) {
                               return left.code == right.code;
                           }) == configuration.glyphs.end() &&
        std::all_of(configuration.glyphs.begin(), configuration.glyphs.end(),
                    [](const FieldMessageGlyph& glyph) {
                        return glyph.code < 0xe000U && !glyph.text.empty();
                    });
    const bool controls_valid =
        !configuration.control_names.empty() &&
        std::is_sorted(
            configuration.control_names.begin(), configuration.control_names.end(),
            [](const FieldMessageControlName& left, const FieldMessageControlName& right) {
                return left.code < right.code;
            }) &&
        std::adjacent_find(
            configuration.control_names.begin(), configuration.control_names.end(),
            [](const FieldMessageControlName& left, const FieldMessageControlName& right) {
                return left.code == right.code;
            }) == configuration.control_names.end() &&
        std::all_of(configuration.control_names.begin(), configuration.control_names.end(),
                    [](const FieldMessageControlName& control) { return !control.name.empty(); });
    const bool archive_valid = configuration.archive && valid_raster_source(*configuration.archive);
    const bool member_selected = archive_valid && configuration.archive->rom_source &&
                                 configuration.archive->rom_source->member_id.has_value();
    const bool bank_valid = member_selected           ? !configuration.bank_id.has_value()
                            : configuration.asset_ref ? !configuration.bank_id.has_value()
                                                      : configuration.bank_id.has_value();
    std::vector<std::uint32_t> sorted_ids = configuration.message_ids;
    std::sort(sorted_ids.begin(), sorted_ids.end());
    const bool publishing_valid =
        (!configuration.resources_output ||
         ((configuration.resources_output->directory.starts_with("assets/generated/") ||
           configuration.resources_output->directory.starts_with("data/generated/")) &&
          configuration.resources_output->directory.ends_with('/') &&
          !configuration.resources_output->suffix.empty() &&
          configuration.resources_output->suffix.front() == '.' &&
          configuration.resources_output->suffix.find('/') == std::string::npos &&
          valid_generated_file_path(configuration.resources_output->directory + "key" +
                                    configuration.resources_output->suffix) &&
          configuration.bank_mode && configuration.resource_key.has_value() &&
          !configuration.resource_key->empty())) &&
        (configuration.resource_key.has_value() == configuration.resources_output.has_value());
    return publishing_valid && glyphs_valid && controls_valid &&
           !configuration.charmap_version.empty() &&
           (configuration.message_ids.empty() || configuration.message_ids.size() <= 4096U) &&
           std::adjacent_find(sorted_ids.begin(), sorted_ids.end()) == sorted_ids.end() &&
           bank_valid &&
           (!configuration.bank_mode ||
            (archive_valid && !configuration.asset_ref && configuration.message_ids.empty())) &&
           ((archive_valid && !configuration.asset_ref) ||
            (!configuration.archive && configuration.asset_ref &&
             !configuration.asset_ref->family.empty() &&
             valid_output_path(configuration.asset_ref->path)));
}
bool valid_field_font_configuration(const FieldFontOperation& configuration) {
    const bool glyphs_valid =
        !configuration.glyphs.empty() &&
        std::is_sorted(configuration.glyphs.begin(), configuration.glyphs.end(),
                       [](const FieldFontGlyph& left, const FieldFontGlyph& right) {
                           return left.code < right.code;
                       }) &&
        std::adjacent_find(configuration.glyphs.begin(), configuration.glyphs.end(),
                           [](const FieldFontGlyph& left, const FieldFontGlyph& right) {
                               return left.code == right.code;
                           }) == configuration.glyphs.end() &&
        std::all_of(configuration.glyphs.begin(), configuration.glyphs.end(),
                    [](const FieldFontGlyph& glyph) {
                        return glyph.code < 0xe000U && !glyph.text.empty();
                    });
    std::set<std::uint32_t> seen_slots;
    const bool slots_valid =
        !configuration.focus_palette_slots.empty() &&
        std::all_of(configuration.focus_palette_slots.begin(),
                    configuration.focus_palette_slots.end(), [&seen_slots](std::uint32_t slot) {
                        return slot >= 1U && slot <= 15U && seen_slots.insert(slot).second;
                    });
    const bool outputs_valid =
        valid_profile_generated_file_path(configuration.atlas.path) &&
        valid_profile_generated_file_path(configuration.mask_atlas.path) &&
        valid_profile_generated_file_path(configuration.focus_indicators.path) &&
        configuration.atlas.path != configuration.mask_atlas.path &&
        configuration.atlas.path != configuration.focus_indicators.path &&
        configuration.mask_atlas.path != configuration.focus_indicators.path;
    return valid_rom_file_path(configuration.archive_path) &&
           !configuration.archive_symbol.empty() && configuration.archive_alias == "font" &&
           configuration.atlas_glyphs_per_row > 0U &&
           configuration.atlas_glyphs_per_row <= 0x1000U && configuration.focus_frame_width > 0U &&
           configuration.focus_frame_width % 8U == 0U && configuration.focus_frame_height > 0U &&
           configuration.focus_frame_height % 8U == 0U && configuration.focus_frame_count > 0U &&
           configuration.color_variant_count > 0U &&
           configuration.foreground_palette_index < 256U &&
           configuration.shadow_palette_index < 256U && glyphs_valid && slots_valid &&
           outputs_valid;
}
bool valid_source_facts_configuration(const SourceFactsOperation& configuration) {
    const std::uint32_t cap_bound = configuration.trainer_table_values ? 65536U : 4096U;
    if (configuration.selections.empty() || configuration.selections.size() > 128U ||
        configuration.max_value_bytes > cap_bound ||
        (configuration.trainer_table_values && configuration.max_value_bytes == 0U))
        return false;
    std::set<std::string> roles;
    for (const SourceFactSelection& selection : configuration.selections) {
        if (selection.role.empty() || !roles.insert(selection.role).second ||
            !valid_raster_source(selection.source) ||
            (selection.values && configuration.max_value_bytes == 0U) ||
            (selection.optional_values && !selection.values))
            return false;
    }
    return true;
}
bool valid_overlay_words_configuration(const OverlayWordsOperation& configuration) {
    return (configuration.cpu == "arm9" || configuration.cpu == "arm7") &&
           configuration.count > 0U && configuration.count <= 4096U &&
           configuration.pointer_table_address.has_value() ==
               configuration.pointer_index.has_value();
}
bool valid_phonebook_configuration(const PhonebookOperation& configuration) {
    return valid_raster_source(configuration.source) && configuration.record_bytes >= 20U &&
           configuration.record_bytes <= 4096U;
}
bool valid_easy_chat_data_configuration(const EasyChatDataOperation& configuration) {
    const auto ascending_codes = [](const auto& rows) {
        return std::adjacent_find(rows.begin(), rows.end(),
                                  [](const auto& left, const auto& right) {
                                      return left.code >= right.code;
                                  }) == rows.end();
    };
    std::set<std::uint32_t> bank_ids;
    bool banks_valid = true;
    for (const auto& bank : configuration.word_banks)
        banks_valid = banks_valid && bank.word_count > 0U && bank.word_count <= 4096U &&
                      bank_ids.insert(bank.message_bank).second;
    for (const std::uint32_t bank_id : configuration.template_banks)
        banks_valid = banks_valid && bank_ids.insert(bank_id).second;
    for (const std::uint32_t bank_id : configuration.interface_banks)
        banks_valid = banks_valid && bank_ids.insert(bank_id).second;
    const auto words_valid = [](const std::vector<std::uint32_t>& ids) {
        return std::all_of(ids.begin(), ids.end(), [](std::uint32_t id) { return id <= 0xffffU; });
    };
    return valid_rom_file_path(configuration.messages_path) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.cache_format.empty() && !configuration.catalog_schema.empty() &&
           !configuration.glyphs.empty() && ascending_codes(configuration.glyphs) &&
           !configuration.control_names.empty() && ascending_codes(configuration.control_names) &&
           !configuration.word_banks.empty() && configuration.word_banks.size() <= 64U &&
           banks_valid && !configuration.template_banks.empty() &&
           configuration.template_banks.size() <= 64U && configuration.template_messages > 0U &&
           configuration.template_messages <= 4096U && !configuration.interface_banks.empty() &&
           configuration.interface_banks.size() <= 64U &&
           std::find(configuration.interface_banks.begin(), configuration.interface_banks.end(),
                     configuration.group_label_bank) != configuration.interface_banks.end() &&
           configuration.tabs.size() == 2U && configuration.buttons.size() == 3U &&
           configuration.greeting_count > 0U && configuration.greeting_count <= 4096U &&
           configuration.trendy_count > 0U && configuration.trendy_count <= 4096U &&
           configuration.seen_max_word_id <= configuration.game_clear_max_word_id &&
           !configuration.groups.empty() && configuration.groups.size() <= 4096U &&
           std::all_of(configuration.groups.begin(), configuration.groups.end(),
                       [&](const EasyChatGroupSelection& group) {
                           return !group.key.empty() && !group.word_ids.empty() &&
                                  group.word_ids.size() <= 65536U && words_valid(group.word_ids);
                       }) &&
           !configuration.initials.empty() && configuration.initials.size() <= 4096U &&
           configuration.grid_cells.size() == configuration.initials.size() &&
           std::all_of(configuration.initials.begin(), configuration.initials.end(),
                       [&](const EasyChatInitialSelection& initial) {
                           return !initial.key.empty() && !initial.candidates.empty() &&
                                  std::all_of(
                                      initial.candidates.begin(), initial.candidates.end(),
                                      [&words_valid](const EasyChatCandidateSelection& candidate) {
                                          return candidate.word_id
                                                     ? *candidate.word_id <= 0xffffU
                                                     : !candidate.alternatives.empty() &&
                                                           words_valid(candidate.alternatives);
                                      });
                       }) &&
           std::all_of(configuration.grid_cells.begin(), configuration.grid_cells.end(),
                       [](const EasyChatGridCellSelection& cell) {
                           return cell.char_code > 0U && cell.char_code <= 0xffffU;
                       }) &&
           !configuration.primo_words.empty() && !configuration.avatar_choices.empty() &&
           std::all_of(configuration.avatar_choices.begin(), configuration.avatar_choices.end(),
                       [](const std::vector<std::uint32_t>& row) { return !row.empty(); }) &&
           !configuration.avatar_rows.empty() &&
           valid_output_path(configuration.catalog_output.path) &&
           valid_output_path(configuration.provenance_output.path) &&
           valid_output_path(configuration.marker_output.path) &&
           configuration.catalog_output.path != configuration.provenance_output.path &&
           configuration.catalog_output.path != configuration.marker_output.path &&
           configuration.provenance_output.path != configuration.marker_output.path;
}
bool valid_pokedex_data_configuration(const PokedexDataOperation& configuration) {
    const auto paths_distinct =
        configuration.catalog_output.path != configuration.provenance_output.path &&
        configuration.catalog_output.path != configuration.marker_output.path &&
        configuration.provenance_output.path != configuration.marker_output.path;
    return valid_rom_file_path(configuration.measures_base_path) &&
           valid_rom_file_path(configuration.measures_origin_path) &&
           valid_rom_file_path(configuration.slider_path) &&
           valid_rom_file_path(configuration.habitat_path) &&
           valid_rom_file_path(configuration.johto_inverse_path) &&
           valid_rom_file_path(configuration.portrait_y_path) &&
           valid_rom_file_path(configuration.portrait_y_alt_path) &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.language.empty() && !configuration.cache_format.empty() &&
           !configuration.catalog_schema.empty() && configuration.measures_member_count > 0U &&
           configuration.slider_member_count > 0U && configuration.habitat_member_count > 0U &&
           configuration.inverse_member_count > 0U && configuration.portrait_y_member_count > 0U &&
           configuration.portrait_y_alt_member_count > 0U &&
           configuration.species_keys.size() == configuration.species_slots &&
           configuration.species_slots > 0U && configuration.species_slots <= 4096U &&
           configuration.slider_rows > 0U && configuration.slider_rows <= 4096U &&
           configuration.johto_count > 0U &&
           configuration.johto_count <= configuration.species_slots &&
           !configuration.letter_order.empty() && configuration.letter_order.size() <= 256U &&
           !configuration.type_order.empty() && configuration.type_order.size() <= 256U &&
           !configuration.shape_order.empty() && configuration.shape_order.size() <= 256U &&
           configuration.habitat_bases.size() == 8U &&
           configuration.ordered_policies.size() <= 4096U &&
           std::all_of(configuration.ordered_policies.begin(), configuration.ordered_policies.end(),
                       [](const PokedexOrderedPolicySelection& policy) {
                           return !policy.key.empty() && policy.capacity > 0U &&
                                  policy.capacity <= 4096U;
                       }) &&
           configuration.automatic_families.size() <= 4096U &&
           std::all_of(configuration.automatic_families.begin(),
                       configuration.automatic_families.end(),
                       [](const PokedexAutomaticPolicySelection& policy) {
                           return !policy.key.empty() && policy.count > 0U && policy.count <= 4096U;
                       }) &&
           configuration.personality_families.size() <= 4096U &&
           configuration.pichu_variants.size() <= 4096U &&
           std::all_of(configuration.pichu_variants.begin(), configuration.pichu_variants.end(),
                       [](const PokedexPichuVariantSelection& variant) {
                           return variant.gender == "male" || variant.gender == "female";
                       }) &&
           configuration.alt_height_families.size() <= 4096U &&
           std::all_of(
               configuration.alt_height_families.begin(), configuration.alt_height_families.end(),
               [](const PokedexAltHeightFamilySelection& family) { return !family.key.empty(); }) &&
           configuration.area_outdoor.size() == 68U && configuration.area_dungeon.size() == 25U &&
           !configuration.shape_option_order.empty() &&
           configuration.shape_option_order.size() <= 256U &&
           configuration.area_order.size() ==
               configuration.area_outdoor.size() + configuration.area_dungeon.size() &&
           valid_output_path(configuration.catalog_output.path) &&
           valid_output_path(configuration.provenance_output.path) &&
           valid_output_path(configuration.marker_output.path) && paths_distinct;
}
bool valid_mon_footprint_atlas_configuration(const MonFootprintAtlasOperation& configuration) {
    return valid_rom_file_path(configuration.footprints_path) && configuration.cols > 0U &&
           configuration.cols <= 4096U && valid_output_path(configuration.output.path);
}
} // namespace portemon::runtime::producer::operation_detail
