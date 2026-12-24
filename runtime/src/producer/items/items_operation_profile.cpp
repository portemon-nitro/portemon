// Items and pokemon-care operation profile validation.
#include "runtime/src/producer/items/items_operation.hpp"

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

} // namespace portemon::runtime::producer::operation_detail
