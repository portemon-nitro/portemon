// UI data operation profile validation and identity hashing.
#include "runtime/src/producer/ui/ui_data_operation.hpp"

#include "runtime/src/codec/hash.hpp"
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
           configuration.area_outdoor.size() == 70U && configuration.area_dungeon.size() == 26U &&
           valid_output_path(configuration.catalog_output.path) &&
           valid_output_path(configuration.provenance_output.path) &&
           valid_output_path(configuration.marker_output.path) && paths_distinct;
}
bool valid_mon_footprint_atlas_configuration(const MonFootprintAtlasOperation& configuration) {
    return valid_rom_file_path(configuration.footprints_path) && configuration.cols > 0U &&
           configuration.cols <= 4096U && valid_output_path(configuration.output.path);
}
void hash_message_bank_configuration(codec::Sha256& producer_context,
                                     const FieldMessageBankOperation& configuration) {
    producer_context.update_string(configuration.archive_path);
    producer_context.update_string(configuration.charmap_version);
    for (const FieldMessageGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const FieldMessageControlName& control : configuration.control_names) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    std::visit(
        [&producer_context](const auto& output) {
            using Output = std::decay_t<decltype(output)>;
            if constexpr (std::is_same_v<Output, FileOutput>) {
                producer_context.update_u64(0U);
                producer_context.update_string(output.path);
            } else {
                producer_context.update_u64(1U);
                producer_context.update_string(output.directory);
                producer_context.update_string(output.suffix);
                producer_context.update_u64(output.min_digits);
            }
        },
        configuration.bank_output);
}
void hash_message_entries_configuration(codec::Sha256& producer_context,
                                        const MessageEntriesOperation& configuration) {
    producer_context.update_u64(configuration.archive ? 1U : 0U);
    if (configuration.archive) {
        producer_context.update_u64(configuration.archive->bytes ? 0U : 1U);
        if (configuration.archive->bytes)
            producer_context.update_bytes(configuration.archive->bytes->bytes());
        else {
            producer_context.update_string(configuration.archive->rom_source->path);
            producer_context.update_u64(configuration.archive->rom_source->member_id ? 1U : 0U);
            if (configuration.archive->rom_source->member_id)
                producer_context.update_u64(*configuration.archive->rom_source->member_id);
        }
    }
    producer_context.update_u64(configuration.asset_ref ? 1U : 0U);
    if (configuration.asset_ref) {
        producer_context.update_string(configuration.asset_ref->family);
        producer_context.update_string(configuration.asset_ref->selector);
        producer_context.update_string(configuration.asset_ref->path);
    }
    producer_context.update_u64(configuration.bank_id ? 1U : 0U);
    if (configuration.bank_id)
        producer_context.update_u64(*configuration.bank_id);
    producer_context.update_u64(configuration.message_ids.size());
    for (const std::uint32_t message_id : configuration.message_ids)
        producer_context.update_u64(message_id);
    if (configuration.bank_mode)
        producer_context.update_u64(1U);
    if (configuration.resources_output) {
        producer_context.update_u64(77050U);
        producer_context.update_string(configuration.resources_output->directory);
        producer_context.update_string(configuration.resources_output->suffix);
        producer_context.update_string(*configuration.resource_key);
    }
    producer_context.update_string(configuration.charmap_version);
    for (const FieldMessageGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const FieldMessageControlName& control : configuration.control_names) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
}
void hash_field_font_configuration(codec::Sha256& producer_context,
                                   const FieldFontOperation& configuration) {
    producer_context.update_string(configuration.archive_path);
    producer_context.update_string(configuration.archive_symbol);
    producer_context.update_string(configuration.archive_alias);
    producer_context.update_u64(configuration.archive_narc_id);
    producer_context.update_u64(configuration.font_id);
    producer_context.update_u64(configuration.member_id);
    producer_context.update_u64(configuration.focus_indicator_member_id);
    producer_context.update_u64(configuration.palette_member_id);
    producer_context.update_u64(configuration.atlas_glyphs_per_row);
    producer_context.update_u64(configuration.focus_frame_width);
    producer_context.update_u64(configuration.focus_frame_height);
    producer_context.update_u64(configuration.focus_frame_count);
    producer_context.update_u64(configuration.color_variant_count);
    producer_context.update_u64(configuration.foreground_palette_index);
    producer_context.update_u64(configuration.shadow_palette_index);
    for (const std::uint32_t slot : configuration.focus_palette_slots)
        producer_context.update_u64(slot);
    for (const FieldFontGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    producer_context.update_string(configuration.atlas.path);
    producer_context.update_string(configuration.mask_atlas.path);
    producer_context.update_string(configuration.focus_indicators.path);
}
void hash_source_facts_configuration(codec::Sha256& producer_context,
                                     const SourceFactsOperation& configuration) {
    if (configuration.trainer_table_values)
        producer_context.update_u64(0x7A1E5U);
    producer_context.update_u64(configuration.max_value_bytes);
    producer_context.update_u64(configuration.selections.size());
    for (const SourceFactSelection& selection : configuration.selections) {
        producer_context.update_string(selection.role);
        producer_context.update_u64(selection.values ? 1U : 0U);
        if (selection.optional_values)
            producer_context.update_u64(77060U);
        producer_context.update_u64(selection.source.bytes ? 0U : 1U);
        if (selection.source.bytes)
            producer_context.update_bytes(selection.source.bytes->bytes());
        else {
            producer_context.update_string(selection.source.rom_source->path);
            producer_context.update_u64(selection.source.rom_source->member_id ? 1U : 0U);
            if (selection.source.rom_source->member_id)
                producer_context.update_u64(*selection.source.rom_source->member_id);
        }
    }
}
void hash_overlay_words_configuration(codec::Sha256& producer_context,
                                      const OverlayWordsOperation& configuration) {
    producer_context.update_string(configuration.cpu);
    producer_context.update_u64(configuration.overlay_id);
    producer_context.update_u64(configuration.address);
    producer_context.update_u64(configuration.count);
    producer_context.update_u64(configuration.pointer_table_address ? 1U : 0U);
    if (configuration.pointer_table_address)
        producer_context.update_u64(*configuration.pointer_table_address);
    if (configuration.pointer_index)
        producer_context.update_u64(*configuration.pointer_index);
}
void hash_phonebook_configuration(codec::Sha256& producer_context,
                                  const PhonebookOperation& configuration) {
    producer_context.update_u64(configuration.source.bytes ? 0U : 1U);
    if (configuration.source.bytes)
        producer_context.update_bytes(configuration.source.bytes->bytes());
    else {
        producer_context.update_string(configuration.source.rom_source->path);
        producer_context.update_u64(configuration.source.rom_source->member_id ? 1U : 0U);
        if (configuration.source.rom_source->member_id)
            producer_context.update_u64(*configuration.source.rom_source->member_id);
    }
    producer_context.update_u64(configuration.record_bytes);
}
void hash_easy_chat_data_configuration(codec::Sha256& producer_context,
                                       const EasyChatDataOperation& configuration) {
    producer_context.update_string(configuration.messages_path);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.cache_format);
    producer_context.update_string(configuration.catalog_schema);
    hash_literal(producer_context, configuration.provenance_source);
    producer_context.update_u64(configuration.glyphs.size());
    for (const auto& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    producer_context.update_u64(configuration.control_names.size());
    for (const auto& control : configuration.control_names) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_u64(configuration.word_banks.size());
    for (const auto& bank : configuration.word_banks) {
        producer_context.update_u64(bank.message_bank);
        producer_context.update_u64(bank.first_word_id);
        producer_context.update_u64(bank.word_count);
    }
    producer_context.update_u64(configuration.template_banks.size());
    for (const std::uint32_t bank_id : configuration.template_banks)
        producer_context.update_u64(bank_id);
    producer_context.update_u64(configuration.template_messages);
    producer_context.update_u64(configuration.interface_banks.size());
    for (const std::uint32_t bank_id : configuration.interface_banks)
        producer_context.update_u64(bank_id);
    producer_context.update_u64(configuration.group_label_bank);
    const auto hash_selection = [&producer_context](const EasyChatMessageSelection& selection) {
        producer_context.update_u64(selection.bank_id);
        producer_context.update_u64(selection.message_id);
    };
    hash_selection(configuration.category_empty);
    producer_context.update_u64(configuration.tabs.size());
    for (const auto& selection : configuration.tabs)
        hash_selection(selection);
    producer_context.update_u64(configuration.buttons.size());
    for (const auto& selection : configuration.buttons)
        hash_selection(selection);
    hash_selection(configuration.prompt_answer);
    hash_selection(configuration.prompt_incomplete);
    hash_selection(configuration.prompt_quit);
    hash_selection(configuration.ordinary);
    for (const std::uint32_t value :
         {configuration.greeting_base, configuration.greeting_count, configuration.trendy_base,
          configuration.trendy_count, configuration.seen_max_word_id,
          configuration.game_clear_max_word_id})
        producer_context.update_u64(value);
    producer_context.update_u64(configuration.groups.size());
    for (const auto& group : configuration.groups) {
        producer_context.update_string(group.key);
        producer_context.update_u64(group.word_ids.size());
        for (const std::uint32_t word_id : group.word_ids)
            producer_context.update_u64(word_id);
    }
    producer_context.update_u64(configuration.initials.size());
    for (const auto& initial : configuration.initials) {
        producer_context.update_string(initial.key);
        producer_context.update_u64(initial.candidates.size());
        for (const auto& candidate : initial.candidates) {
            producer_context.update_u64(candidate.word_id ? 1U : 0U);
            if (candidate.word_id) {
                producer_context.update_u64(*candidate.word_id);
            } else {
                producer_context.update_u64(candidate.alternatives.size());
                for (const std::uint32_t word_id : candidate.alternatives)
                    producer_context.update_u64(word_id);
            }
        }
    }
    producer_context.update_u64(configuration.grid_cells.size());
    for (const auto& cell : configuration.grid_cells) {
        for (const std::uint32_t value : {cell.char_code, cell.x, cell.y, cell.up, cell.down,
                                          cell.left, cell.right, cell.below_back, cell.above_back})
            producer_context.update_u64(value);
    }
    producer_context.update_u64(configuration.primo_words.size());
    for (const std::uint32_t word_id : configuration.primo_words)
        producer_context.update_u64(word_id);
    producer_context.update_u64(configuration.avatar_choices.size());
    for (const auto& row : configuration.avatar_choices) {
        producer_context.update_u64(row.size());
        for (const std::uint32_t value : row)
            producer_context.update_u64(value);
    }
    producer_context.update_u64(configuration.avatar_rows.size());
    for (const auto& [sprite_id, class_id] : configuration.avatar_rows) {
        producer_context.update_u64(sprite_id);
        producer_context.update_u64(class_id);
    }
    producer_context.update_string(configuration.catalog_output.path);
    producer_context.update_string(configuration.provenance_output.path);
    producer_context.update_string(configuration.marker_output.path);
}
void hash_pokedex_data_configuration(codec::Sha256& producer_context,
                                     const PokedexDataOperation& configuration) {
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.language);
    producer_context.update_string(configuration.cache_format);
    producer_context.update_string(configuration.catalog_schema);
    hash_literal(producer_context, configuration.provenance_source);
    producer_context.update_string(configuration.measures_base_path);
    producer_context.update_string(configuration.measures_origin_path);
    producer_context.update_string(configuration.slider_path);
    producer_context.update_string(configuration.habitat_path);
    producer_context.update_string(configuration.johto_inverse_path);
    producer_context.update_string(configuration.portrait_y_path);
    producer_context.update_string(configuration.portrait_y_alt_path);
    for (const std::uint32_t value :
         {configuration.measures_member_count, configuration.slider_member_count,
          configuration.habitat_member_count, configuration.inverse_member_count,
          configuration.portrait_y_member_count, configuration.portrait_y_alt_member_count,
          configuration.species_slots, configuration.slider_rows, configuration.johto_count,
          configuration.mask_unknown, configuration.mask_johto, configuration.mask_kanto,
          configuration.area_fallback_x, configuration.area_fallback_y,
          configuration.area_fallback_width, configuration.area_fallback_height})
        producer_context.update_u64(value);
    producer_context.update_u64(configuration.species_keys.size());
    for (const std::string& key : configuration.species_keys)
        producer_context.update_string(key);
    const auto hash_strings = [&producer_context](const std::vector<std::string>& values) {
        producer_context.update_u64(values.size());
        for (const std::string& value : values)
            producer_context.update_string(value);
    };
    hash_strings(configuration.letter_order);
    hash_strings(configuration.type_order);
    hash_strings(configuration.shape_order);
    producer_context.update_u64(configuration.habitat_bases.size());
    for (const std::uint32_t value : configuration.habitat_bases)
        producer_context.update_u64(value);
    hash_strings(configuration.completion_exclusions_national);
    hash_strings(configuration.completion_exclusions_johto);
    producer_context.update_u64(configuration.ordered_policies.size());
    for (const auto& policy : configuration.ordered_policies) {
        producer_context.update_string(policy.key);
        producer_context.update_u64(policy.capacity);
        producer_context.update_u64(policy.remember_caught_variants ? 1U : 0U);
        producer_context.update_u64(policy.gendered ? 1U : 0U);
    }
    producer_context.update_u64(configuration.automatic_families.size());
    for (const auto& policy : configuration.automatic_families) {
        producer_context.update_string(policy.key);
        producer_context.update_u64(policy.count);
    }
    hash_strings(configuration.personality_families);
    producer_context.update_u64(configuration.pichu_variants.size());
    for (const auto& variant : configuration.pichu_variants) {
        producer_context.update_u64(variant.id);
        producer_context.update_u64(variant.form);
        producer_context.update_string(variant.gender);
    }
    producer_context.update_u64(configuration.alt_height_families.size());
    for (const auto& family : configuration.alt_height_families) {
        producer_context.update_string(family.key);
        producer_context.update_u64(family.base);
        producer_context.update_u64(family.forms);
        producer_context.update_u64(family.half_facing ? 1U : 0U);
        producer_context.update_u64(family.double_facing ? 1U : 0U);
        producer_context.update_u64(family.stride);
    }
    producer_context.update_u64(configuration.area_outdoor.size());
    for (const auto& record : configuration.area_outdoor) {
        producer_context.update_u64(record.bank_id);
        producer_context.update_u64(record.message_id);
    }
    producer_context.update_u64(configuration.area_dungeon.size());
    for (const auto& record : configuration.area_dungeon) {
        producer_context.update_u64(record.bank_id);
        producer_context.update_u64(record.message_id);
        producer_context.update_u64(record.shape);
        producer_context.update_u64(record.offset_x);
        producer_context.update_u64(record.offset_y);
    }
    hash_literal(producer_context, configuration.text_bindings);
    hash_literal(producer_context, configuration.search_text);
    hash_literal(producer_context, configuration.entry_text);
    hash_literal(producer_context, configuration.form_names);
    producer_context.update_string(configuration.catalog_output.path);
    producer_context.update_string(configuration.provenance_output.path);
    producer_context.update_string(configuration.marker_output.path);
}
void hash_mon_footprint_atlas_configuration(codec::Sha256& producer_context,
                                            const MonFootprintAtlasOperation& configuration) {
    producer_context.update_string(configuration.footprints_path);
    producer_context.update_u64(configuration.cols);
    producer_context.update_u64(configuration.member_base);
    producer_context.update_string(configuration.output.path);
}

} // namespace portemon::runtime::producer::operation_detail
