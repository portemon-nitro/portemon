// Mon operation profile validation and identity hashing.
#include "runtime/src/producer/mons/mons_operation.hpp"

#include "runtime/src/codec/hash.hpp"

#include <limits>
#include <set>

namespace portemon::runtime::producer::operation_detail {

bool valid_mon_catalog_configuration(const MonCatalogOperation& configuration) {
    const bool sources_valid =
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    valid_rom_file_path) &&
        std::set<std::string>(configuration.source_paths.begin(), configuration.source_paths.end())
                .size() == configuration.source_paths.size();
    return sources_valid &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.config.language == "english" &&
           configuration.catalog.path == "data/generated/mon/catalog.lua" &&
           configuration.marker.path == "data/generated/mon/catalog.complete";
}

bool valid_mon_layout_configuration(const MonLayoutOperation& configuration) {
    const bool sources_valid =
        std::all_of(configuration.source_paths.begin(), configuration.source_paths.end(),
                    valid_rom_file_path) &&
        std::set<std::string>(configuration.source_paths.begin(), configuration.source_paths.end())
                .size() == configuration.source_paths.size();
    return sources_valid &&
           (configuration.version_id == "heartgold" || configuration.version_id == "soulsilver") &&
           configuration.config.language == "english" &&
           configuration.icons.path == "data/generated/mon/icons.lua" &&
           configuration.portraits.path == "data/generated/mon/portraits.lua" &&
           configuration.marker.path == "data/generated/mon/layout.complete" &&
           configuration.source_index.path == "data/generated/producer/mon-layout/index.lua" &&
           configuration.icon_pages.directory == "data/generated/producer/mon-layout/icons/" &&
           configuration.icon_pages.suffix == ".lua" &&
           configuration.portrait_pages.directory ==
               "data/generated/producer/mon-layout/portraits/" &&
           configuration.portrait_pages.suffix == ".lua";
}

bool valid_mon_icon_visual_configuration(const MonIconVisualOperation& configuration) {
    return valid_rom_file_path(configuration.icon_archive_path) &&
           valid_generated_file_path(configuration.frames.directory + "0" +
                                     configuration.frames.suffix) &&
           configuration.frames.suffix == ".g4im";
}

bool valid_mon_portrait_visual_configuration(const MonPortraitVisualOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]) &&
           configuration.frames.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.frames.suffix == ".g4im" &&
           configuration.indices.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.indices.suffix == ".r8" &&
           configuration.palettes.directory == "assets/generated/mon/portrait-visuals/" &&
           configuration.palettes.suffix == ".rgb555";
}

bool valid_mon_indexed_portrait_configuration(const MonIndexedPortraitOperation& configuration) {
    return valid_rom_file_path(configuration.archive_paths[0]) &&
           valid_rom_file_path(configuration.archive_paths[1]);
}

bool valid_mon_page_pack_configuration(const MonPagePackOperation& configuration) {
    if (configuration.portraits)
        return configuration.images.directory == "assets/generated/mon/portraits/" &&
               configuration.images.suffix == ".g4im" &&
               configuration.indices.directory == "assets/generated/mon/portraits/" &&
               configuration.indices.suffix == ".indices.r8" &&
               configuration.palettes.directory == "assets/generated/mon/portraits/" &&
               configuration.palettes.suffix == ".palettes.rgb555";
    return configuration.images.directory == "assets/generated/mon/icons/" &&
           configuration.images.suffix == ".g4im";
}

void hash_mon_catalog_configuration(codec::Sha256& producer_context,
                                    const MonCatalogOperation& configuration) {
    for (const std::string& path : configuration.source_paths)
        producer_context.update_string(path);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.config.language);
    const auto hash_keys = [&producer_context](const std::vector<MonCatalogKey>& keys) {
        producer_context.update_u64(keys.size());
        for (const MonCatalogKey& key : keys) {
            producer_context.update_u64(key.native_id);
            producer_context.update_string(key.key);
        }
    };
    hash_keys(configuration.config.species);
    hash_keys(configuration.config.moves);
    hash_keys(configuration.config.abilities);
    hash_keys(configuration.config.items);
    hash_keys(configuration.config.types);
    hash_keys(configuration.config.damage_categories);
    hash_keys(configuration.config.egg_groups);
    hash_keys(configuration.config.growth_curves);
    hash_keys(configuration.config.evolution_methods);
    hash_keys(configuration.config.machine_moves);
    producer_context.update_u64(configuration.config.weight_member_id);
    for (std::size_t index = 0; index < configuration.config.message_bank_ids.size(); ++index) {
        producer_context.update_u64(configuration.config.message_bank_ids[index]);
        producer_context.update_u64(configuration.config.message_counts[index]);
    }
    producer_context.update_u64(configuration.config.move_bindings.size());
    for (const MonCatalogMoveBinding& binding : configuration.config.move_bindings) {
        producer_context.update_u64(binding.native_id);
        producer_context.update_string(binding.key);
        producer_context.update_string(binding.behavior);
    }
    producer_context.update_string(configuration.config.charmap_version);
    producer_context.update_u64(configuration.config.glyphs.size());
    for (const MonCatalogGlyph& glyph : configuration.config.glyphs) {
        producer_context.update_u64(glyph.code);
        producer_context.update_string(glyph.text);
    }
    producer_context.update_u64(configuration.config.text_controls.size());
    for (const MonCatalogTextControl& control : configuration.config.text_controls) {
        producer_context.update_u64(control.code);
        producer_context.update_string(control.name);
    }
    producer_context.update_u64(configuration.config.forms.size());
    for (const MonCatalogForm& form : configuration.config.forms) {
        producer_context.update_u64(form.species_id);
        producer_context.update_string(form.species_key);
        producer_context.update_u64(form.form);
        producer_context.update_u64(form.personal_member);
        producer_context.update_u64(
            form.performance_member.value_or(std::numeric_limits<std::uint32_t>::max()));
        producer_context.update_string(form.icon_selector);
        producer_context.update_string(form.male_portrait_selector);
        producer_context.update_u64(form.male_portrait_source->first ? 1U : 0U);
        producer_context.update_u64(form.male_portrait_source->second);
        producer_context.update_string(form.female_portrait_selector);
        producer_context.update_u64(form.female_portrait_source->first ? 1U : 0U);
        producer_context.update_u64(form.female_portrait_source->second);
        for (const auto value : {form.follower_member, form.follower_visual_id,
                                 form.female_follower_member, form.female_follower_visual_id})
            producer_context.update_u64(value.value_or(std::numeric_limits<std::uint32_t>::max()));
    }
    producer_context.update_string(configuration.catalog.path);
    producer_context.update_string(configuration.marker.path);
}

void hash_mon_layout_configuration(codec::Sha256& producer_context,
                                   const MonLayoutOperation& configuration) {
    for (const std::string& path : configuration.source_paths)
        producer_context.update_string(path);
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.config.language);
    producer_context.update_u64(configuration.config.icons.size());
    for (const auto& icon : configuration.config.icons) {
        producer_context.update_string(icon.selector);
        producer_context.update_u64(icon.naix);
        producer_context.update_u64(icon.palette);
    }
    producer_context.update_u64(configuration.config.portraits.size());
    for (const auto& portrait : configuration.config.portraits) {
        producer_context.update_string(portrait.selector);
        producer_context.update_u64(portrait.species_id);
        producer_context.update_u64(portrait.form);
        producer_context.update_u64(portrait.facing);
        producer_context.update_string(portrait.gender);
        producer_context.update_u64(portrait.shiny ? 1U : 0U);
        producer_context.update_u64(portrait.probe_other ? 1U : 0U);
        producer_context.update_u64(portrait.probe_member_id);
        producer_context.update_u64(portrait.other ? 1U : 0U);
        producer_context.update_u64(portrait.character_member_id);
        producer_context.update_u64(portrait.palette_member_id);
    }
    for (const auto* selectors : {&configuration.config.icon_representatives,
                                  &configuration.config.portrait_representatives}) {
        producer_context.update_u64(selectors->size());
        for (const std::string& selector : *selectors)
            producer_context.update_string(selector);
    }
    for (const auto& geometry :
         {configuration.config.icon_page, configuration.config.portrait_page}) {
        producer_context.update_u64(geometry.width);
        producer_context.update_u64(geometry.height);
        producer_context.update_u64(geometry.cell);
    }
    producer_context.update_u64(configuration.config.visuals_per_page);
    producer_context.update_u64(configuration.config.spinda_spot_rows.size());
    for (const auto& group : configuration.config.spinda_spot_rows) {
        producer_context.update_u64(group.size());
        for (const auto& row : group)
            for (const std::uint32_t value : row)
                producer_context.update_u64(value);
    }
    producer_context.update_u64(static_cast<std::uint64_t>(
        static_cast<std::int64_t>(configuration.config.spinda_second_frame_x_offset)));
    for (const FileOutput* output : {&configuration.icons, &configuration.portraits,
                                     &configuration.marker, &configuration.source_index})
        producer_context.update_string(output->path);
    for (const SelectorIdOutput* output :
         {&configuration.icon_pages, &configuration.portrait_pages}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
    }
}

void hash_mon_icon_visual_configuration(codec::Sha256& producer_context,
                                        const MonIconVisualOperation& configuration) {
    producer_context.update_string(configuration.icon_archive_path);
    producer_context.update_string(configuration.frames.directory);
    producer_context.update_string(configuration.frames.suffix);
    producer_context.update_u64(configuration.pixels ? 1U : 0U);
}

void hash_mon_portrait_visual_configuration(codec::Sha256& producer_context,
                                            const MonPortraitVisualOperation& configuration) {
    for (const std::string& path : configuration.archive_paths)
        producer_context.update_string(path);
    for (const SelectorIdOutput* output :
         {&configuration.frames, &configuration.indices, &configuration.palettes}) {
        producer_context.update_string(output->directory);
        producer_context.update_string(output->suffix);
    }
}

void hash_mon_indexed_portrait_configuration(codec::Sha256& producer_context,
                                             const MonIndexedPortraitOperation& configuration) {
    for (const std::string& path : configuration.archive_paths)
        producer_context.update_string(path);
}

void hash_mon_page_pack_configuration(codec::Sha256& producer_context,
                                      const MonPagePackOperation& configuration) {
    producer_context.update_u64(configuration.portraits ? 1U : 0U);
    producer_context.update_string(configuration.images.directory);
    producer_context.update_string(configuration.images.suffix);
    if (configuration.portraits) {
        producer_context.update_string(configuration.indices.directory);
        producer_context.update_string(configuration.indices.suffix);
        producer_context.update_string(configuration.palettes.directory);
        producer_context.update_string(configuration.palettes.suffix);
    }
}

} // namespace portemon::runtime::producer::operation_detail
