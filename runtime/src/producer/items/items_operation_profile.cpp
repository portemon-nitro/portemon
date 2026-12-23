// Items and pokemon-care operation profile validation and identity hashing.
#include "runtime/src/producer/items/items_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_items_configuration(const ItemsOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return !source.bytes->bytes().empty();
        return valid_rom_file_path(source.path);
    };
    const bool icons_valid =
        configuration.item_icons.has_value() == !configuration.icon_graphics.empty() &&
        (!configuration.item_icons ||
         (archive_valid(*configuration.item_icons) && configuration.icon_graphics.size() == 537U &&
          configuration.index.path == "data/generated/item/index.lua" &&
          configuration.icon_manifest.path == "data/generated/item/icons.lua" &&
          configuration.icons.path == "assets/generated/item/icons.g4im" &&
          configuration.marker.path == "data/generated/item/complete")) &&
        (configuration.item_icons.has_value() ||
         (configuration.index.path.empty() && configuration.icon_manifest.path.empty() &&
          configuration.icons.path.empty() && configuration.marker.path.empty()));
    return archive_valid(configuration.item_data) && archive_valid(configuration.messages) &&
           icons_valid &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           !configuration.language.empty() && !configuration.item_keys.empty() &&
           !configuration.type_keys.empty() && configuration.pocket_keys.size() == 8U &&
           configuration.machine_moves.size() == 100U && !configuration.held_bindings.empty() &&
           configuration.pocket_specs.size() == 8U && configuration.data_members.size() == 537U &&
           configuration.item_data_size > 0U && !configuration.glyphs.empty() &&
           !configuration.text_controls.empty() && !configuration.provenance_repo.empty() &&
           configuration.catalog.path == "data/generated/item/catalog.lua" &&
           configuration.provenance.path == "data/generated/item/provenance.lua";
}

bool valid_pokemon_care_configuration(const PokemonCareOperation& configuration) {
    const auto archive_valid = [](const ItemsArchiveSource& source) {
        if (source.literal)
            return true;
        return valid_rom_file_path(source.path);
    };
    return archive_valid(configuration.egg_species) && archive_valid(configuration.egg_moves) &&
           archive_valid(configuration.trades) && archive_valid(configuration.messages) &&
           archive_valid(configuration.tutor_learnsets) && configuration.egg_entry_size > 0U &&
           configuration.egg_first_species > 0U &&
           configuration.egg_first_species <= configuration.egg_last_species &&
           configuration.egg_max_moves > 0U && configuration.trade_count > 0U &&
           configuration.trade_entry_size >= 84U && !configuration.tutor_moves.empty() &&
           !configuration.tutor_npc_names.empty() && configuration.tutor_species_count >= 3U &&
           !configuration.trade_languages.empty() && !configuration.incense_rows.empty() &&
           !configuration.species_keys.empty() && !configuration.move_keys.empty() &&
           !configuration.item_keys.empty() && !configuration.form_members.empty() &&
           !configuration.glyphs.empty() && !configuration.text_controls.empty() &&
           configuration.catalog.path == "data/generated/pokemon-care/catalog.lua";
}

void hash_items_configuration(codec::Sha256& producer_context,
                              const ItemsOperation& configuration) {
    const auto hash_archive = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive(configuration.item_data);
    hash_archive(configuration.messages);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.language);
    const auto hash_keys = [&producer_context](const std::vector<MonCatalogKey>& keys) {
        producer_context.update_u64(keys.size());
        for (const MonCatalogKey& key : keys) {
            producer_context.update_u64(key.native_id);
            producer_context.update_string(key.key);
        }
    };
    hash_keys(configuration.item_keys);
    hash_keys(configuration.type_keys);
    for (std::size_t index = 0; index < 6U; ++index) {
        producer_context.update_u64(configuration.message_bank_ids[index]);
        producer_context.update_u64(configuration.message_counts[index]);
    }
    for (const ItemsPocketKey& row : configuration.pocket_keys) {
        producer_context.update_u64(row.id);
        producer_context.update_string(row.key);
    }
    for (const std::uint32_t value : {configuration.first_tm,
                                      configuration.last_tm,
                                      configuration.first_hm,
                                      configuration.last_hm,
                                      configuration.first_berry,
                                      configuration.last_berry,
                                      configuration.first_mail,
                                      configuration.last_mail,
                                      configuration.hold_friendship_up,
                                      configuration.hold_money_up,
                                      configuration.hold_no_evolve,
                                      configuration.full_restore_id,
                                      configuration.griseous_orb_id,
                                      configuration.first_plate,
                                      configuration.last_plate,
                                      configuration.hp_restore_all,
                                      configuration.hp_restore_half,
                                      configuration.hp_restore_quarter,
                                      configuration.pp_restore_all,
                                      configuration.bitfield_offset,
                                      configuration.prevent_toss_bit,
                                      configuration.selectable_bit,
                                      configuration.field_pocket_shift,
                                      configuration.field_pocket_mask,
                                      configuration.battle_pocket_shift,
                                      configuration.battle_pocket_mask,
                                      configuration.item_data_size,
                                      configuration.hold_effect_offset,
                                      configuration.battle_use_func_offset,
                                      configuration.party_use_offset,
                                      configuration.party_param_offset})
        producer_context.update_u64(value);
    for (const ItemsMachineMove& row : configuration.machine_moves) {
        producer_context.update_u64(row.index);
        producer_context.update_string(row.move);
        producer_context.update_u64(row.native_id);
    }
    for (const std::uint32_t id : configuration.ball_ids)
        producer_context.update_u64(id);
    for (const std::uint32_t id : configuration.johto_ball_ids)
        producer_context.update_u64(id);
    for (const ItemsHeldBinding& row : configuration.held_bindings) {
        producer_context.update_string(row.item_key);
        producer_context.update_string(row.behavior);
        producer_context.update_u64(row.native_id);
    }
    for (const ItemsMood& row : configuration.moods) {
        producer_context.update_string(row.key);
        producer_context.update_u64(static_cast<std::uint64_t>(row.mood));
    }
    for (const std::string& key : configuration.form_change_keys)
        producer_context.update_string(key);
    for (const ItemsPocketSpec& spec : configuration.pocket_specs) {
        producer_context.update_string(spec.key);
        producer_context.update_u64(spec.native_id);
        producer_context.update_u64(spec.capacity);
        producer_context.update_u64(spec.max_quantity);
        producer_context.update_string(spec.ordering);
    }
    for (const ItemsDataMember& row : configuration.data_members) {
        producer_context.update_u64(row.native_id);
        producer_context.update_u64(row.member);
    }
    producer_context.update_string(configuration.charmap_version);
    for (const ItemsGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const ItemsTextControl& control : configuration.text_controls) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_string(configuration.provenance_repo);
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.provenance.path);
    producer_context.update_u64(configuration.item_icons ? 1U : 0U);
    if (configuration.item_icons) {
        hash_archive(*configuration.item_icons);
        for (const ItemsIconGraphic& graphic : configuration.icon_graphics) {
            producer_context.update_u64(graphic.native_id);
            producer_context.update_u64(graphic.ncgr);
            producer_context.update_u64(graphic.nclr);
        }
        producer_context.update_string(configuration.index.path);
        producer_context.update_string(configuration.icon_manifest.path);
        producer_context.update_string(configuration.icons.path);
        producer_context.update_string(configuration.marker.path);
    }
}

void hash_pokemon_care_configuration(codec::Sha256& producer_context,
                                     const PokemonCareOperation& configuration) {
    const auto hash_archive = [&producer_context](const ItemsArchiveSource& source) {
        producer_context.update_u64(source.literal ? 0U : 1U);
        if (source.literal)
            producer_context.update_bytes(source.bytes->bytes());
        else
            producer_context.update_string(source.path);
    };
    hash_archive(configuration.egg_species);
    hash_archive(configuration.egg_moves);
    hash_archive(configuration.trades);
    hash_archive(configuration.messages);
    hash_archive(configuration.tutor_learnsets);
    for (const std::uint32_t value :
         {configuration.egg_entry_size, configuration.egg_first_species,
          configuration.egg_last_species, configuration.egg_moves_member,
          configuration.egg_header_base, configuration.egg_scan_limit, configuration.egg_max_moves,
          configuration.trade_count, configuration.trade_entry_size,
          configuration.trade_messages_member, configuration.trade_ot_name_offset,
          configuration.tutor_entry_size, configuration.tutor_species_count,
          configuration.tutor_first_species, configuration.tutor_last_species,
          configuration.tutor_egg_species, configuration.tutor_bad_egg_species,
          configuration.tutor_last_form_species})
        producer_context.update_u64(value);
    for (const CareTutorMove& row : configuration.tutor_moves) {
        producer_context.update_string(row.move);
        producer_context.update_u64(row.cost);
        producer_context.update_string(row.npc);
    }
    for (const std::string& name : configuration.tutor_npc_names)
        producer_context.update_string(name);
    for (const CareTradeLanguage& row : configuration.trade_languages) {
        producer_context.update_u64(row.id);
        producer_context.update_string(row.name);
    }
    for (const CareIncenseRow& row : configuration.incense_rows) {
        producer_context.update_string(row.baby);
        producer_context.update_string(row.item);
        producer_context.update_string(row.parent);
    }
    const auto hash_keys = [&producer_context](const std::vector<MonCatalogKey>& keys) {
        producer_context.update_u64(keys.size());
        for (const MonCatalogKey& row : keys) {
            producer_context.update_u64(row.native_id);
            producer_context.update_string(row.key);
        }
    };
    hash_keys(configuration.species_keys);
    hash_keys(configuration.move_keys);
    hash_keys(configuration.item_keys);
    for (const CareFormMember& row : configuration.form_members) {
        producer_context.update_u64(row.species_id);
        producer_context.update_u64(row.form);
        producer_context.update_u64(row.member);
    }
    producer_context.update_string(configuration.charmap_version);
    for (const ItemsGlyph& glyph : configuration.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    for (const ItemsTextControl& control : configuration.text_controls) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_string(configuration.catalog.path);
}

} // namespace portemon::runtime::producer::operation_detail
