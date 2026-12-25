// Field-list-driven binary codec for committed operation results.
//
// One fields() list per result struct drives both directions. The
// structured bindings name every member, so adding a field to a
// result struct stops the matching fields() overload compiling
// until the field is listed here. Encoding is the working binary
// form of the snapshot redesign: unsigned varints, zigzag signed
// varints, length-prefixed strings with an in-result reference
// table, variant indices, and one shared literal depth limit.
#include "runtime/src/storage/snapshot_result.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <bit>
#include <cmath>
#include <limits>
#include <unordered_map>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
namespace {

using producer::LiteralValue;

template <class T, class U>
concept Is = std::same_as<std::remove_const_t<T>, U>;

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

constexpr std::uint32_t maximum_depth = 128;

void fields(auto&, Is<std::monostate> auto&) {}
void fields(auto& visit, Is<producer::LiteralKey> auto& aggregate) {
    auto& [value] = aggregate;
    visit(value);
}
void fields(auto& visit, Is<producer::LiteralEntry> auto& aggregate) {
    auto& [key, value] = aggregate;
    visit(key), visit(value);
}
void fields(auto& visit, Is<producer::raster::Rect> auto& aggregate) {
    auto& [x, y, width, height] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::raster::Color> auto& aggregate) {
    auto& [r, g, b] = aggregate;
    visit(r), visit(g), visit(b);
}

void fields(auto& visit, Is<producer::AudioBankOperation> auto& aggregate) {
    auto& [sound_path, bank_output, sequences_output, samples_output, sample_metadata_output] =
        aggregate;
    visit(sound_path), visit(bank_output), visit(sequences_output), visit(samples_output);
    visit(sample_metadata_output);
}
void fields(auto& visit, Is<producer::AudioCatalogOperation> auto& aggregate) {
    auto& [sound_path, output] = aggregate;
    visit(sound_path), visit(output);
}
void fields(auto& visit, Is<producer::AudioCatalogResult> auto& aggregate) {
    auto& [marker] = aggregate;
    visit(marker);
}
void fields(auto&, Is<producer::AudioSummaryOperation> auto&) {}
void fields(auto& visit, Is<producer::AudioSummaryResult> auto& aggregate) {
    auto& [marker, covered_bank_ids] = aggregate;
    visit(marker), visit(covered_bank_ids);
}
void fields(auto& visit, Is<producer::BattleDataMoveBinding> auto& aggregate) {
    auto& [native_id, key, behavior, params_native_id] = aggregate;
    visit(native_id), visit(key), visit(behavior), visit(params_native_id);
}
void fields(auto& visit, Is<producer::BattleDataOperation> auto& aggregate) {
    auto& [moves, messages, version_id, language, move_keys, move_bindings, damage_categories,
           type_keys, message_bank_ids, message_counts, charmap_version, glyphs, text_controls,
           catalog, marker] = aggregate;
    visit(moves), visit(messages), visit(version_id), visit(language);
    visit(move_keys), visit(move_bindings), visit(damage_categories), visit(type_keys);
    visit(message_bank_ids), visit(message_counts), visit(charmap_version), visit(glyphs);
    visit(text_controls), visit(catalog), visit(marker);
}
void fields(auto& visit, Is<producer::BattleEffectArchivePath> auto& aggregate) {
    auto& [symbol, path] = aggregate;
    visit(symbol), visit(path);
}
void fields(auto& visit, Is<producer::BattleEffectOperation> auto& aggregate) {
    auto& [archive_paths, version_id, effect_schema, resources] = aggregate;
    visit(archive_paths), visit(version_id), visit(effect_schema), visit(resources);
}
void fields(auto& visit, Is<producer::BattleEffectResult> auto& aggregate) {
    auto& [effect_key, record, payloads, paths] = aggregate;
    visit(effect_key), visit(record), visit(payloads), visit(paths);
}
void fields(auto& visit, Is<producer::BattleEffectSelector> auto& aggregate) {
    auto& [effect_key] = aggregate;
    visit(effect_key);
}
void fields(auto& visit, Is<producer::BattleSceneBackground> auto& aggregate) {
    auto& [key, id, base_char_member, base_palette_members, lower_base_palette_member] = aggregate;
    visit(key), visit(id), visit(base_char_member), visit(base_palette_members);
    visit(lower_base_palette_member);
}
void fields(auto& visit, Is<producer::BattleSceneEncounter> auto& aggregate) {
    auto& [terrain, sets] = aggregate;
    visit(terrain), visit(sets);
}
void fields(auto& visit, Is<producer::BattleSceneEncounterSet> auto& aggregate) {
    auto& [member, emitter_count] = aggregate;
    visit(member), visit(emitter_count);
}
void fields(auto& visit, Is<producer::BattleSceneOperation> auto& aggregate) {
    auto& [lower, scene, particles, lower_archive, scene_archive, particle_archive, scene_schema,
           backgrounds, outdoor_backgrounds, times, terrains, roles, terrain_palette_base,
           hud_palette_base, hud_auxiliary_palette_base, safari_hud_palette_base,
           encounter_particles, encounter_start_ticks, images, source_indices, characters, maps,
           palettes, native_palettes, provenance] = aggregate;
    visit(lower), visit(scene), visit(particles), visit(lower_archive);
    visit(scene_archive), visit(particle_archive), visit(scene_schema), visit(backgrounds);
    visit(outdoor_backgrounds), visit(times), visit(terrains), visit(roles);
    visit(terrain_palette_base), visit(hud_palette_base), visit(hud_auxiliary_palette_base),
        visit(safari_hud_palette_base);
    visit(encounter_particles), visit(encounter_start_ticks), visit(images), visit(source_indices);
    visit(characters), visit(maps), visit(palettes), visit(native_palettes);
    visit(provenance);
}
void fields(auto& visit, Is<producer::BattleSceneResult> auto& aggregate) {
    auto& [scene_key, record, marker, paths] = aggregate;
    visit(scene_key), visit(record), visit(marker), visit(paths);
}
void fields(auto& visit, Is<producer::BattleSceneRoles> auto& aggregate) {
    auto& [lower_palette, lower_obj_palette, cursor_palette, hud_palette, safari_hud_palette,
           backdrop_screen, terrain_cells0, terrain_anim0, terrain_cells1, terrain_anim1] =
        aggregate;
    visit(lower_palette), visit(lower_obj_palette), visit(cursor_palette), visit(hud_palette);
    visit(safari_hud_palette), visit(backdrop_screen), visit(terrain_cells0), visit(terrain_anim0),
        visit(terrain_cells1);
    visit(terrain_anim1);
}
void fields(auto& visit, Is<producer::BattleSceneSelector> auto& aggregate) {
    auto& [scene_key] = aggregate;
    visit(scene_key);
}
void fields(auto& visit, Is<producer::BattleSceneTerrain> auto& aggregate) {
    auto& [key, type0, type1, day, evening, night, player_char, foe_char] = aggregate;
    visit(key), visit(type0), visit(type1), visit(day);
    visit(evening), visit(night), visit(player_char), visit(foe_char);
}
void fields(auto& visit, Is<producer::BuildingClipFrameCountResult> auto& aggregate) {
    auto& [name, frame_count] = aggregate;
    visit(name), visit(frame_count);
}
void fields(auto& visit, Is<producer::BuildingModelOperation> auto& aggregate) {
    auto& [source_paths, map_record, selections, geometry_banks, texture_banks] = aggregate;
    visit(source_paths), visit(map_record), visit(selections), visit(geometry_banks);
    visit(texture_banks);
}
void fields(auto& visit, Is<producer::BuildingModelResult> auto& aggregate) {
    auto& [selections, texture_pack_member_id, texture_pack_sha1, geometry_paths, texture_paths] =
        aggregate;
    visit(selections), visit(texture_pack_member_id), visit(texture_pack_sha1),
        visit(geometry_paths);
    visit(texture_paths);
}
void fields(auto& visit, Is<producer::BuildingModelSelection> auto& aggregate) {
    auto& [model_member_id, placed, descriptor_key, require_loaded] = aggregate;
    visit(model_member_id), visit(placed), visit(descriptor_key), visit(require_loaded);
}
void fields(auto& visit, Is<producer::BuildingSelectionResult> auto& aggregate) {
    auto& [model_member_id, identity_key, descriptor, clip_frame_counts, model_sha1, anim_list_sha1,
           placement_indices, source_hashes] = aggregate;
    visit(model_member_id), visit(identity_key), visit(descriptor), visit(clip_frame_counts);
    visit(model_sha1), visit(anim_list_sha1), visit(placement_indices), visit(source_hashes);
}
void fields(auto& visit, Is<producer::BuildingSourceHashResult> auto& aggregate) {
    auto& [member_id, sha1] = aggregate;
    visit(member_id), visit(sha1);
}
void fields(auto& visit, Is<producer::BundleDefinitionResult> auto& aggregate) {
    auto& [definition_digest] = aggregate;
    visit(definition_digest);
}
void fields(auto& visit, Is<producer::BundleOutput> auto& aggregate) {
    auto& [role, path, id_binding] = aggregate;
    visit(role), visit(path), visit(id_binding);
}
void fields(auto& visit, Is<producer::BundleSelector> auto& aggregate) {
    auto& [stem] = aggregate;
    visit(stem);
}
void fields(auto& visit, Is<producer::CareFormMember> auto& aggregate) {
    auto& [species_id, form, member] = aggregate;
    visit(species_id), visit(form), visit(member);
}
void fields(auto& visit, Is<producer::CareIncenseRow> auto& aggregate) {
    auto& [baby, item, parent] = aggregate;
    visit(baby), visit(item), visit(parent);
}
void fields(auto& visit, Is<producer::CareTradeLanguage> auto& aggregate) {
    auto& [id, name] = aggregate;
    visit(id), visit(name);
}
void fields(auto& visit, Is<producer::CareTutorMove> auto& aggregate) {
    auto& [move, cost, npc] = aggregate;
    visit(move), visit(cost), visit(npc);
}
void fields(auto& visit, Is<producer::EasyChatCandidateSelection> auto& aggregate) {
    auto& [word_id, alternatives] = aggregate;
    visit(word_id), visit(alternatives);
}
void fields(auto& visit, Is<producer::EasyChatDataOperation> auto& aggregate) {
    auto& [version_id, messages_path, cache_format, catalog_schema, provenance_source, glyphs,
           control_names, word_banks, template_banks, template_messages, interface_banks,
           group_label_bank, category_empty, tabs, buttons, prompt_answer, prompt_incomplete,
           prompt_quit, ordinary, greeting_base, greeting_count, trendy_base, trendy_count,
           seen_max_word_id, game_clear_max_word_id, groups, initials, grid_cells, primo_words,
           avatar_choices, avatar_rows, catalog_output, provenance_output, marker_output] =
        aggregate;
    visit(version_id), visit(messages_path), visit(cache_format), visit(catalog_schema);
    visit(provenance_source), visit(glyphs), visit(control_names), visit(word_banks);
    visit(template_banks), visit(template_messages), visit(interface_banks),
        visit(group_label_bank);
    visit(category_empty), visit(tabs), visit(buttons), visit(prompt_answer);
    visit(prompt_incomplete), visit(prompt_quit), visit(ordinary), visit(greeting_base);
    visit(greeting_count), visit(trendy_base), visit(trendy_count), visit(seen_max_word_id);
    visit(game_clear_max_word_id), visit(groups), visit(initials), visit(grid_cells);
    visit(primo_words), visit(avatar_choices), visit(avatar_rows), visit(catalog_output);
    visit(provenance_output), visit(marker_output);
}
void fields(auto& visit, Is<producer::EasyChatGridCellSelection> auto& aggregate) {
    auto& [char_code, x, y, up, down, left, right, below_back, above_back] = aggregate;
    visit(char_code), visit(x), visit(y), visit(up);
    visit(down), visit(left), visit(right), visit(below_back);
    visit(above_back);
}
void fields(auto& visit, Is<producer::EasyChatGroupSelection> auto& aggregate) {
    auto& [key, word_ids] = aggregate;
    visit(key), visit(word_ids);
}
void fields(auto& visit, Is<producer::EasyChatInitialSelection> auto& aggregate) {
    auto& [key, candidates] = aggregate;
    visit(key), visit(candidates);
}
void fields(auto& visit, Is<producer::EasyChatMessageSelection> auto& aggregate) {
    auto& [bank_id, message_id] = aggregate;
    visit(bank_id), visit(message_id);
}
void fields(auto& visit, Is<producer::EasyChatWordBankSelection> auto& aggregate) {
    auto& [message_bank, first_word_id, word_count] = aggregate;
    visit(message_bank), visit(first_word_id), visit(word_count);
}
void fields(auto& visit, Is<producer::EmitBundle> auto& aggregate) {
    auto& [outputs] = aggregate;
    visit(outputs);
}
void fields(auto& visit, Is<producer::EmitBytes> auto& aggregate) {
    auto& [bytes, output] = aggregate;
    visit(bytes), visit(output);
}
void fields(auto& visit, Is<producer::EmitLuaData> auto& aggregate) {
    auto& [value, output] = aggregate;
    visit(value), visit(output);
}
void fields(auto& visit, Is<producer::EncounterLayout> auto& aggregate) {
    auto& [member_size, land_slots, surf_slots, rock_slots, rod_slots, radio_slots, offsets] =
        aggregate;
    visit(member_size), visit(land_slots), visit(surf_slots), visit(rock_slots);
    visit(rod_slots), visit(radio_slots), visit(offsets);
}
void fields(auto& visit, Is<producer::EncounterLayoutOffsets> auto& aggregate) {
    auto& [walk_rate, surf_rate, rock_rate, old_rate, good_rate, super_rate, land_levels, morning,
           day, night, radio_hoenn, radio_sinnoh, surf, rock, old_rod, good_rod, super_rod,
           land_swarm, surf_swarm, night_fish, fish_swarm] = aggregate;
    visit(walk_rate), visit(surf_rate), visit(rock_rate), visit(old_rate);
    visit(good_rate), visit(super_rate), visit(land_levels), visit(morning);
    visit(day), visit(night), visit(radio_hoenn), visit(radio_sinnoh);
    visit(surf), visit(rock), visit(old_rod), visit(good_rod);
    visit(super_rod), visit(land_swarm), visit(surf_swarm), visit(night_fish);
    visit(fish_swarm);
}
void fields(auto& visit, Is<producer::EncounterReplacementSlots> auto& aggregate) {
    auto& [radio_first, radio_second, land_swarm, surf_swarm, night_fish_good_rod,
           night_fish_super_rod, fish_swarm_old_rod, fish_swarm_good_rod, fish_swarm_super_rod] =
        aggregate;
    visit(radio_first), visit(radio_second), visit(land_swarm), visit(surf_swarm);
    visit(night_fish_good_rod), visit(night_fish_super_rod), visit(fish_swarm_old_rod),
        visit(fish_swarm_good_rod);
    visit(fish_swarm_super_rod);
}
void fields(auto& visit, Is<producer::EncounterRoamerSlot> auto& aggregate) {
    auto& [slot, key, species, level, region_min, region_count] = aggregate;
    visit(slot), visit(key), visit(species), visit(level);
    visit(region_min), visit(region_count);
}
void fields(auto& visit, Is<producer::EncounterRoamers> auto& aggregate) {
    auto& [routes, adjacency, slots] = aggregate;
    visit(routes), visit(adjacency), visit(slots);
}
void fields(auto& visit, Is<producer::EncounterSafariObject> auto& aggregate) {
    auto& [width, height, object_type, placement_requires_surf, model_key, female_model_key] =
        aggregate;
    visit(width), visit(height), visit(object_type), visit(placement_requires_surf);
    visit(model_key), visit(female_model_key);
}
void fields(auto& visit, Is<producer::EncounterSlotWeights> auto& aggregate) {
    auto& [land, surf, rod, rock] = aggregate;
    visit(land), visit(surf), visit(rod), visit(rock);
}
void fields(auto& visit, Is<producer::EncountersOperation> auto& aggregate) {
    auto& [encounters, bug_contest_encounters, bug_contest_trainers, safari, pokeathlon,
           safari_objects, version_id, layout, slot_weights, replacement_slots, species_keys,
           roamers, catalog, marker] = aggregate;
    visit(encounters), visit(bug_contest_encounters), visit(bug_contest_trainers), visit(safari);
    visit(pokeathlon), visit(safari_objects), visit(version_id), visit(layout);
    visit(slot_weights), visit(replacement_slots), visit(species_keys), visit(roamers);
    visit(catalog), visit(marker);
}
void fields(auto& visit, Is<producer::FieldActorApricornPair> auto& aggregate) {
    auto& [key, sprite_id] = aggregate;
    visit(key), visit(sprite_id);
}
void fields(auto& visit, Is<producer::FieldActorArchiveFact> auto& aggregate) {
    auto& [symbol, alias, narc_id, file_id, path, sha1] = aggregate;
    visit(symbol), visit(alias), visit(narc_id), visit(file_id);
    visit(path), visit(sha1);
}
void fields(auto& visit, Is<producer::FieldActorArchiveInfo> auto& aggregate) {
    auto& [symbol, alias, narc_id] = aggregate;
    visit(symbol), visit(alias), visit(narc_id);
}
void fields(auto& visit, Is<producer::FieldActorAvatar> auto& aggregate) {
    auto& [id, gender, states] = aggregate;
    visit(id), visit(gender), visit(states);
}
void fields(auto& visit, Is<producer::FieldActorAvatarState> auto& aggregate) {
    auto& [state, sprite_id] = aggregate;
    visit(state), visit(sprite_id);
}
void fields(auto& visit, Is<producer::FieldActorFacingShift> auto& aggregate) {
    auto& [direction, x, z] = aggregate;
    visit(direction), visit(x), visit(z);
}
void fields(auto& visit, Is<producer::FieldActorFollowerFact> auto& aggregate) {
    auto& [visual_id, sprite_id, kind, all_directions_idle_walk, all_directions_shiny_idle,
           distinct_idle_walk_frames] = aggregate;
    visit(visual_id), visit(sprite_id), visit(kind), visit(all_directions_idle_walk);
    visit(all_directions_shiny_idle), visit(distinct_idle_walk_frames);
}
void fields(auto& visit, Is<producer::FieldActorGestureBinding> auto& aggregate) {
    auto& [range_index, name, offset_x, offset_y, offset_z] = aggregate;
    visit(range_index), visit(name), visit(offset_x), visit(offset_y);
    visit(offset_z);
}
void fields(auto& visit, Is<producer::FieldActorGestureGroup> auto& aggregate) {
    auto& [key, gestures] = aggregate;
    visit(key), visit(gestures);
}
void fields(auto& visit, Is<producer::FieldActorIdleMode> auto& aggregate) {
    auto& [family, mode] = aggregate;
    visit(family), visit(mode);
}
void fields(auto& visit, Is<producer::FieldActorLoaderSubject> auto& aggregate) {
    auto& [key, sprite_id] = aggregate;
    visit(key), visit(sprite_id);
}
void fields(auto& visit, Is<producer::FieldActorLoaderSubjectFact> auto& aggregate) {
    auto& [key, path, sprite_id, kind, frame_width, frame_height, frame_count, east_walk,
           atlas_sha1] = aggregate;
    visit(key), visit(path), visit(sprite_id), visit(kind);
    visit(frame_width), visit(frame_height), visit(frame_count), visit(east_walk);
    visit(atlas_sha1);
}
void fields(auto& visit, Is<producer::FieldActorLoaderVisualsOperation> auto& aggregate) {
    auto& [overlay_cpu, overlay_id, models_path, statics_path, models_info, statics_info,
           graphics_address, expected_record_count, expected_terminator_offset, descriptors_address,
           descriptor_count, model_keys_address, timeline_keys_address, effect_flags_address,
           effect_flags_count, static_descriptor, static_table_address, static_table_count,
           reflection_member_id, direction_order, pivot_x, pivot_y, model_offset_x, model_offset_y,
           model_offset_z, follower_display_offset, billboard_mode, mirror_east_west,
           source_units_per_tile, large_model_key, idle_modes, legend_bird_keys, gesture_groups,
           facing_shifts_large, facing_shifts_standard, subjects, atlases_output] = aggregate;
    visit(overlay_cpu), visit(overlay_id), visit(models_path), visit(statics_path);
    visit(models_info), visit(statics_info), visit(graphics_address), visit(expected_record_count);
    visit(expected_terminator_offset), visit(descriptors_address), visit(descriptor_count),
        visit(model_keys_address);
    visit(timeline_keys_address), visit(effect_flags_address), visit(effect_flags_count),
        visit(static_descriptor);
    visit(static_table_address), visit(static_table_count), visit(reflection_member_id),
        visit(direction_order);
    visit(pivot_x), visit(pivot_y), visit(model_offset_x), visit(model_offset_y);
    visit(model_offset_z), visit(follower_display_offset), visit(billboard_mode),
        visit(mirror_east_west);
    visit(source_units_per_tile), visit(large_model_key), visit(idle_modes),
        visit(legend_bird_keys);
    visit(gesture_groups), visit(facing_shifts_large), visit(facing_shifts_standard),
        visit(subjects);
    visit(atlases_output);
}
void fields(auto& visit, Is<producer::FieldActorLoaderVisualsResult> auto& aggregate) {
    auto& [subjects, atlas_paths, overlay_span_sha1, effect_flags_sha1, archive, static_archive] =
        aggregate;
    visit(subjects), visit(atlas_paths), visit(overlay_span_sha1), visit(effect_flags_sha1);
    visit(archive), visit(static_archive);
}
void fields(auto& visit, Is<producer::FieldActorVisualsOperation> auto& aggregate) {
    auto& [overlay_cpu, overlay_id, models_path, statics_path, follower_params_path,
           zone_events_path, models_info, statics_info, follower_params_info, graphics_address,
           expected_record_count, expected_terminator_offset, descriptors_address, descriptor_count,
           model_keys_address, timeline_keys_address, effect_flags_address, effect_flags_count,
           static_descriptor, static_table_address, static_table_count, reflection_member_id,
           large_reflection_member_id, no_visual_sprite_id, variable_first, variable_last,
           manifest_schema, provenance_repo, cache_format, map_catalog_version, visual_schema,
           index_schema, provenance_schema, rom_version_id, direction_order, pivot_x, pivot_y,
           model_offset_x, model_offset_y, model_offset_z, billboard_mode, mirror_east_west,
           source_units_per_tile, follower_display_offset, avatar_sprite_ids,
           ripe_apricorn_sprite_ids, apricorn_selection_sprite_ids, map_event_member_ids,
           param_indexes, follower_sprite_base, follower_visual_base, idle_modes, legend_bird_keys,
           gesture_groups, facing_shifts_large, facing_shifts_standard, large_model_key, avatars,
           apricorn_depleted_tree_sprite_id, apricorn_tree_pairs, apricorn_fruit_pairs,
           variable_base, visuals_output, atlases_output] = aggregate;
    visit(overlay_cpu), visit(overlay_id), visit(models_path), visit(statics_path);
    visit(follower_params_path), visit(zone_events_path), visit(models_info), visit(statics_info);
    visit(follower_params_info), visit(graphics_address), visit(expected_record_count),
        visit(expected_terminator_offset);
    visit(descriptors_address), visit(descriptor_count), visit(model_keys_address),
        visit(timeline_keys_address);
    visit(effect_flags_address), visit(effect_flags_count), visit(static_descriptor),
        visit(static_table_address);
    visit(static_table_count), visit(reflection_member_id), visit(large_reflection_member_id),
        visit(no_visual_sprite_id);
    visit(variable_first), visit(variable_last), visit(manifest_schema), visit(provenance_repo);
    visit(cache_format), visit(map_catalog_version), visit(visual_schema), visit(index_schema);
    visit(provenance_schema), visit(rom_version_id), visit(direction_order), visit(pivot_x);
    visit(pivot_y), visit(model_offset_x), visit(model_offset_y), visit(model_offset_z);
    visit(billboard_mode), visit(mirror_east_west), visit(source_units_per_tile),
        visit(follower_display_offset);
    visit(avatar_sprite_ids), visit(ripe_apricorn_sprite_ids), visit(apricorn_selection_sprite_ids),
        visit(map_event_member_ids);
    visit(param_indexes), visit(follower_sprite_base), visit(follower_visual_base),
        visit(idle_modes);
    visit(legend_bird_keys), visit(gesture_groups), visit(facing_shifts_large),
        visit(facing_shifts_standard);
    visit(large_model_key), visit(avatars), visit(apricorn_depleted_tree_sprite_id),
        visit(apricorn_tree_pairs);
    visit(apricorn_fruit_pairs), visit(variable_base), visit(visuals_output), visit(atlases_output);
}
void fields(auto& visit, Is<producer::FieldActorVisualsResult> auto& aggregate) {
    auto& [index, provenance, overlay_cpu, overlay_id, ram_address, table_offset, span_bytes,
           overlay_span_sha1, effect_flags_sha1, archive, static_archive, follower_params,
           actor_sprite_ids, follower_visual_ids, param_indexes, follower_facts, visual_paths,
           atlas_paths] = aggregate;
    visit(index), visit(provenance), visit(overlay_cpu), visit(overlay_id);
    visit(ram_address), visit(table_offset), visit(span_bytes), visit(overlay_span_sha1);
    visit(effect_flags_sha1), visit(archive), visit(static_archive), visit(follower_params);
    visit(actor_sprite_ids), visit(follower_visual_ids), visit(param_indexes),
        visit(follower_facts);
    visit(visual_paths), visit(atlas_paths);
}
void fields(auto& visit, Is<producer::FieldCameraOperation> auto& aggregate) {
    auto& [cpu, overlay_id, pointer_file_offsets, record_count, record_size,
           expected_table_ram_address, profiles, provenance, marker] = aggregate;
    visit(cpu), visit(overlay_id), visit(pointer_file_offsets), visit(record_count);
    visit(record_size), visit(expected_table_ram_address), visit(profiles), visit(provenance);
    visit(marker);
}
void fields(auto& visit, Is<producer::FieldCellAlphaUsage> auto& aggregate) {
    auto& [has_zero, has_partial, has_opaque] = aggregate;
    visit(has_zero), visit(has_partial), visit(has_opaque);
}
void fields(auto& visit, Is<producer::FieldCellAnimationChannel> auto& aggregate) {
    auto& [source] = aggregate;
    visit(source);
}
void fields(auto& visit, Is<producer::FieldCellAnimationChannelCurve> auto& aggregate) {
    auto& [rate, limit, storage, keys] = aggregate;
    visit(rate), visit(limit), visit(storage), visit(keys);
}
void fields(auto& visit, Is<producer::FieldCellAnimationChannels> auto& aggregate) {
    auto& [trans_s, trans_t, rot, scale_s, scale_t] = aggregate;
    visit(trans_s), visit(trans_t), visit(rot), visit(scale_s);
    visit(scale_t);
}
void fields(auto& visit, Is<producer::FieldCellAnimationTarget> auto& aggregate) {
    auto& [name, index, channels] = aggregate;
    visit(name), visit(index), visit(channels);
}
void fields(auto& visit, Is<producer::FieldCellAnimationTrack> auto& aggregate) {
    auto& [target, target_index] = aggregate;
    visit(target), visit(target_index);
}
void fields(auto& visit, Is<producer::FieldCellBatch> auto& aggregate) {
    auto& [geometry, material, node, transform_mode, base_transform, alpha_class, cull_mode,
           polygon_mode, polygon_id, translucent_depth_write, depth_equal, polygon_alpha,
           light_mask, fog_enabled, far_clip_enabled, one_dot_enabled] = aggregate;
    visit(geometry), visit(material), visit(node), visit(transform_mode);
    visit(base_transform), visit(alpha_class), visit(cull_mode), visit(polygon_mode);
    visit(polygon_id), visit(translucent_depth_write), visit(depth_equal), visit(polygon_alpha);
    visit(light_mask), visit(fog_enabled), visit(far_clip_enabled), visit(one_dot_enabled);
}
void fields(auto& visit, Is<producer::FieldCellBuildingInstance> auto& aggregate) {
    auto& [placement_index, model_key, transform, semantic_role] = aggregate;
    visit(placement_index), visit(model_key), visit(transform), visit(semantic_role);
}
void fields(auto& visit, Is<producer::FieldCellCalibration> auto& aggregate) {
    auto& [model_extent_tiles_x, model_extent_tiles_z, pos_scale] = aggregate;
    visit(model_extent_tiles_x), visit(model_extent_tiles_z), visit(pos_scale);
}
void fields(auto& visit, Is<producer::FieldCellCollisionReference> auto& aggregate) {
    auto& [width, height, file] = aggregate;
    visit(width), visit(height), visit(file);
}
void fields(auto& visit, Is<producer::FieldCellColor> auto& aggregate) {
    auto& [r, g, b, a] = aggregate;
    visit(r), visit(g), visit(b), visit(a);
}
void fields(auto& visit, Is<producer::FieldCellFlip> auto& aggregate) {
    auto& [x, y] = aggregate;
    visit(x), visit(y);
}
void fields(auto& visit, Is<producer::FieldCellGeometryReference> auto& aggregate) {
    auto& [file, draw_index] = aggregate;
    visit(file), visit(draw_index);
}
void fields(auto& visit, Is<producer::FieldCellIndexOperation> auto& aggregate) {
    auto& [map_matrices_path, map_catalog, output] = aggregate;
    visit(map_matrices_path), visit(map_catalog), visit(output);
}
void fields(auto& visit, Is<producer::FieldCellMaterial> auto& aggregate) {
    auto& [id, name, texture, wrap, flip, diffuse, colors, texture_format, alpha_usage, tex_width,
           tex_height, tex_mtx_mode, srt, texture_swap] = aggregate;
    visit(id), visit(name), visit(texture), visit(wrap);
    visit(flip), visit(diffuse), visit(colors), visit(texture_format);
    visit(alpha_usage), visit(tex_width), visit(tex_height), visit(tex_mtx_mode);
    visit(srt), visit(texture_swap);
}
void fields(auto& visit, Is<producer::FieldCellOperation> auto& aggregate) {
    auto& [source_paths, map_catalog, starter_lab, terminal_model_members, cell, collision, terrain,
           dependencies, marker, model_directory, model_suffix, texture_bank_directory,
           texture_bank_suffix, model_descriptor_directory, model_descriptor_suffix] = aggregate;
    visit(source_paths), visit(map_catalog), visit(starter_lab), visit(terminal_model_members);
    visit(cell), visit(collision), visit(terrain), visit(dependencies);
    visit(marker), visit(model_directory), visit(model_suffix), visit(texture_bank_directory);
    visit(texture_bank_suffix), visit(model_descriptor_directory), visit(model_descriptor_suffix);
}
void fields(auto& visit, Is<producer::FieldCellOrigin> auto& aggregate) {
    auto& [x, y, z] = aggregate;
    visit(x), visit(y), visit(z);
}
void fields(auto& visit, Is<producer::FieldCellResult> auto& aggregate) {
    auto& [schema, matrix_member_id, index, x, z, map_header_id, headerless, origin, altitude,
           land_data_member_id, area_data_member_id, batches, materials, collision, terrain,
           building_instances, terrain_animations, calibration, model_key_of] = aggregate;
    visit(schema), visit(matrix_member_id), visit(index), visit(x);
    visit(z), visit(map_header_id), visit(headerless), visit(origin);
    visit(altitude), visit(land_data_member_id), visit(area_data_member_id), visit(batches);
    visit(materials), visit(collision), visit(terrain), visit(building_instances);
    visit(terrain_animations), visit(calibration), visit(model_key_of);
}
void fields(auto& visit, Is<producer::FieldCellSrt> auto& aggregate) {
    auto& [trans_s, trans_t, scale_s, scale_t, rot, scale_one, trans_one, rot_one] = aggregate;
    visit(trans_s), visit(trans_t), visit(scale_s), visit(scale_t);
    visit(rot), visit(scale_one), visit(trans_one), visit(rot_one);
}
void fields(auto& visit, Is<producer::FieldCellSrtRotation> auto& aggregate) {
    auto& [sin, cos] = aggregate;
    visit(sin), visit(cos);
}
void fields(auto& visit, Is<producer::FieldCellTerrainAnimations> auto& aggregate) {
    auto& [texture_srt] = aggregate;
    visit(texture_srt);
}
void fields(auto& visit, Is<producer::FieldCellTerrainReference> auto& aggregate) {
    auto& [schema, file] = aggregate;
    visit(schema), visit(file);
}
void fields(auto& visit, Is<producer::FieldCellTextureReference> auto& aggregate) {
    auto& [file, texture_name, palette_name] = aggregate;
    visit(file), visit(texture_name), visit(palette_name);
}
void fields(auto& visit, Is<producer::FieldCellTextureSrtClip> auto& aggregate) {
    auto& [id, name, category, kind, frame_count, tracks, semantic_names, targets] = aggregate;
    visit(id), visit(name), visit(category), visit(kind);
    visit(frame_count), visit(tracks), visit(semantic_names), visit(targets);
}
void fields(auto& visit, Is<producer::FieldCellTextureSwap> auto& aggregate) {
    auto& [name, steps] = aggregate;
    visit(name), visit(steps);
}
void fields(auto& visit, Is<producer::FieldCellTextureSwapStep> auto& aggregate) {
    auto& [texture, duration_ticks] = aggregate;
    visit(texture), visit(duration_ticks);
}
void fields(auto& visit, Is<producer::FieldCellWrap> auto& aggregate) {
    auto& [x, y] = aggregate;
    visit(x), visit(y);
}
void fields(auto& visit, Is<producer::FieldEmotesOperation> auto& aggregate) {
    auto& [field_static_models_path, exclamation_member_id, model, marker, geometry, textures] =
        aggregate;
    visit(field_static_models_path), visit(exclamation_member_id), visit(model), visit(marker);
    visit(geometry), visit(textures);
}
void fields(auto& visit, Is<producer::FieldFontCharmapResult> auto& aggregate) {
    auto& [text, code] = aggregate;
    visit(text), visit(code);
}
void fields(auto& visit, Is<producer::FieldFontGlyph> auto& aggregate) {
    auto& [code, text] = aggregate;
    visit(code), visit(text);
}
void fields(auto& visit, Is<producer::FieldFontGlyphResult> auto& aggregate) {
    auto& [code, x, y, width, height, advance] = aggregate;
    visit(code), visit(x), visit(y), visit(width);
    visit(height), visit(advance);
}
void fields(auto& visit, Is<producer::FieldFontOperation> auto& aggregate) {
    auto& [archive_path, archive_symbol, archive_alias, archive_narc_id, font_id, member_id,
           focus_indicator_member_id, palette_member_id, atlas_glyphs_per_row, focus_frame_width,
           focus_frame_height, focus_frame_count, color_variant_count, foreground_palette_index,
           shadow_palette_index, focus_palette_slots, glyphs, atlas, mask_atlas, focus_indicators] =
        aggregate;
    visit(archive_path), visit(archive_symbol), visit(archive_alias), visit(archive_narc_id);
    visit(font_id), visit(member_id), visit(focus_indicator_member_id), visit(palette_member_id);
    visit(atlas_glyphs_per_row), visit(focus_frame_width), visit(focus_frame_height),
        visit(focus_frame_count);
    visit(color_variant_count), visit(foreground_palette_index), visit(shadow_palette_index),
        visit(focus_palette_slots);
    visit(glyphs), visit(atlas), visit(mask_atlas), visit(focus_indicators);
}
void fields(auto& visit, Is<producer::FieldFontPaletteResult> auto& aggregate) {
    auto& [r, g, b] = aggregate;
    visit(r), visit(g), visit(b);
}
void fields(auto& visit, Is<producer::FieldFontResult> auto& aggregate) {
    auto& [font_id, member_id, sha1, focus_indicator_member_sha1, palette_member_sha1, archive_sha1,
           archive_file_id, archive_symbol, archive_alias, archive_narc_id, archive_path,
           line_height, glyph_count, fallback_code, fixed_width, fixed_height, atlas_width,
           atlas_height, atlas_base_height, glyphs_per_row, atlas_path, mask_atlas_path,
           focus_indicators_path, glyphs, charmap, palette] = aggregate;
    visit(font_id), visit(member_id), visit(sha1), visit(focus_indicator_member_sha1);
    visit(palette_member_sha1), visit(archive_sha1), visit(archive_file_id), visit(archive_symbol);
    visit(archive_alias), visit(archive_narc_id), visit(archive_path), visit(line_height);
    visit(glyph_count), visit(fallback_code), visit(fixed_width), visit(fixed_height);
    visit(atlas_width), visit(atlas_height), visit(atlas_base_height), visit(glyphs_per_row);
    visit(atlas_path), visit(mask_atlas_path), visit(focus_indicators_path), visit(glyphs);
    visit(charmap), visit(palette);
}
void fields(auto& visit, Is<producer::FieldMessageBankOperation> auto& aggregate) {
    auto& [archive_path, charmap_version, glyphs, control_names, bank_output] = aggregate;
    visit(archive_path), visit(charmap_version), visit(glyphs), visit(control_names);
    visit(bank_output);
}
void fields(auto& visit, Is<producer::FieldMessageControlName> auto& aggregate) {
    auto& [code, name] = aggregate;
    visit(code), visit(name);
}
void fields(auto& visit, Is<producer::FieldMessageGlyph> auto& aggregate) {
    auto& [code, text] = aggregate;
    visit(code), visit(text);
}
void fields(auto& visit, Is<producer::FieldWeatherDate> auto& aggregate) {
    auto& [month, day] = aggregate;
    visit(month), visit(day);
}
void fields(auto& visit, Is<producer::FieldWeatherOperation> auto& aggregate) {
    auto& [diamond_dust_dates, mt_silver_summit_map_id, lake_of_rage_map_id, defog_flag_id,
           flash_flag_id, catalog, provenance, marker] = aggregate;
    visit(diamond_dust_dates), visit(mt_silver_summit_map_id), visit(lake_of_rage_map_id),
        visit(defog_flag_id);
    visit(flash_flag_id), visit(catalog), visit(provenance), visit(marker);
}
void fields(auto& visit, Is<producer::FileOutput> auto& aggregate) {
    auto& [path] = aggregate;
    visit(path);
}
void fields(auto& visit, Is<producer::FollowerInteractionsCatalogResult> auto& aggregate) {
    auto& [catalog, name_banks] = aggregate;
    visit(catalog), visit(name_banks);
}
void fields(auto& visit, Is<producer::FollowerModelTextureEntryResult> auto& aggregate) {
    auto& [key, species, form, gender, large, ow_normal, ow_shiny, icon_normal, icon_shiny] =
        aggregate;
    visit(key), visit(species), visit(form), visit(gender), visit(large);
    visit(ow_normal), visit(ow_shiny), visit(icon_normal), visit(icon_shiny);
}
void fields(auto& visit, Is<producer::FollowerModelTextureFrameResult> auto& aggregate) {
    auto& [path, width, height, origin_x, origin_y, duration, empty_cell, bytes_sha1] = aggregate;
    visit(path), visit(width), visit(height), visit(origin_x), visit(origin_y);
    visit(duration), visit(empty_cell), visit(bytes_sha1);
}
void fields(auto& visit, Is<producer::FollowerModelTextureSelection> auto& aggregate) {
    auto& [key, species, form, gender, model_member, param_member] = aggregate;
    visit(key), visit(species), visit(form), visit(gender);
    visit(model_member), visit(param_member);
}
void fields(auto& visit, Is<producer::FollowerModelTextureSequenceResult> auto& aggregate) {
    auto& [play_mode, loop_start_frame_idx, frames] = aggregate;
    visit(play_mode), visit(loop_start_frame_idx), visit(frames);
}
void fields(auto& visit, Is<producer::FollowerModelTexturesOperation> auto& aggregate) {
    auto& [models_path, params_path, ow_small_cells, ow_small_anim, ow_large_cells, ow_large_anim,
           icon_small_cells, icon_small_anim, icon_large_cells, icon_large_anim, entries,
           frames_output] = aggregate;
    visit(models_path), visit(params_path), visit(ow_small_cells), visit(ow_small_anim);
    visit(ow_large_cells), visit(ow_large_anim), visit(icon_small_cells), visit(icon_small_anim);
    visit(icon_large_cells), visit(icon_large_anim), visit(entries), visit(frames_output);
}
void fields(auto& visit, Is<producer::FollowerModelTexturesResult> auto& aggregate) {
    auto& [entries] = aggregate;
    visit(entries);
}
void fields(auto& visit, Is<producer::FollowerInteractionsOperation> auto& aggregate) {
    auto& [rules, programs, motions, species_classes, messages, version_id, schema, charmap_version,
           rule_size, common_rule_count, section_rule_count, map_section_count, program_size,
           program_count, motion_size, motion_count, species_class_size, species_class_count,
           max_species, accessory_count, plain_accessory_bank, article_accessory_bank,
           location_bank, origin_location_bank, section_ids, reactions, glyphs, control_names] =
        aggregate;
    visit(rules), visit(programs), visit(motions), visit(species_classes);
    visit(messages), visit(version_id), visit(schema), visit(charmap_version);
    visit(rule_size), visit(common_rule_count), visit(section_rule_count), visit(map_section_count);
    visit(program_size), visit(program_count), visit(motion_size), visit(motion_count);
    visit(species_class_size), visit(species_class_count), visit(max_species),
        visit(accessory_count);
    visit(plain_accessory_bank), visit(article_accessory_bank), visit(location_bank),
        visit(origin_location_bank);
    visit(section_ids), visit(reactions), visit(glyphs), visit(control_names);
}
void fields(auto& visit, Is<producer::FollowerReactionDefinition> auto& aggregate) {
    auto& [definition, resource_key] = aggregate;
    visit(definition), visit(resource_key);
}
void fields(auto& visit, Is<producer::G2dAnimationBankResult> auto& aggregate) {
    auto& [sequences] = aggregate;
    visit(sequences);
}
void fields(auto& visit, Is<producer::G2dAnimationBankSequenceResult> auto& aggregate) {
    auto& [sequence_id, play_mode, loop_start_frame_idx, frames] = aggregate;
    visit(sequence_id), visit(play_mode), visit(loop_start_frame_idx), visit(frames);
}
void fields(auto& visit, Is<producer::G2dAnimationFrameResult> auto& aggregate) {
    auto& [path, frame_id, width, height, origin_x, origin_y, duration, empty_cell, pixels_sha1,
           bytes_sha1, mask_path, source_indices, user_attr] = aggregate;
    visit(path), visit(frame_id), visit(width), visit(height);
    visit(origin_x), visit(origin_y), visit(duration), visit(empty_cell);
    visit(pixels_sha1), visit(bytes_sha1), visit(mask_path), visit(source_indices);
    visit(user_attr);
}
void fields(auto& visit, Is<producer::G2dAnimationMetadataFrameResult> auto& aggregate) {
    auto& [frame_id, cell, translate_x, translate_y, duration, element, scale_x, scale_y, rotation,
           objects] = aggregate;
    visit(frame_id), visit(cell), visit(translate_x), visit(translate_y);
    visit(duration), visit(element), visit(scale_x), visit(scale_y);
    visit(rotation), visit(objects);
}
void fields(auto& visit, Is<producer::G2dAnimationMetadataObjectResult> auto& aggregate) {
    auto& [x, y, tile, palette, width, height, flip_h, flip_v, affine, disabled, mode, mosaic,
           color_256, priority] = aggregate;
    visit(x), visit(y), visit(tile), visit(palette);
    visit(width), visit(height), visit(flip_h), visit(flip_v);
    visit(affine), visit(disabled), visit(mode), visit(mosaic);
    visit(color_256), visit(priority);
}
void fields(auto& visit, Is<producer::G2dAnimationMetadataOperation> auto& aggregate) {
    auto& [animation, cells, sequence_ids] = aggregate;
    visit(animation), visit(cells), visit(sequence_ids);
}
void fields(auto& visit, Is<producer::G2dAnimationMetadataResult> auto& aggregate) {
    auto& [sequences] = aggregate;
    visit(sequences);
}
void fields(auto& visit, Is<producer::G2dAnimationMetadataSequenceResult> auto& aggregate) {
    auto& [sequence_id, play_mode, loop_start_frame_idx, frames] = aggregate;
    visit(sequence_id), visit(play_mode), visit(loop_start_frame_idx), visit(frames);
}
void fields(auto& visit, Is<producer::G2dAnimationOperation> auto& aggregate) {
    auto& [character, palette, cells, animation, sequence_id, frame_ids, palette_override, mapping,
           empty_cell, frames_output, mask_frames_output, palette_dim, all_sequences, frames_stem,
           source_index, default_sequence_palette_override, sequence_palettes,
           frames_sequence_separator, frames_sequence_id_base, frames_sequence_min_digits,
           project_pixels_sha1, pixels, atlas_output, mask_atlas_output, mask_entry,
           sha1_frames_output, pixels_frames_output, union_canvas] = aggregate;
    visit(character), visit(palette), visit(cells), visit(animation);
    visit(sequence_id), visit(frame_ids), visit(palette_override), visit(mapping);
    visit(empty_cell), visit(frames_output), visit(mask_frames_output), visit(palette_dim);
    visit(all_sequences), visit(frames_stem), visit(source_index),
        visit(default_sequence_palette_override);
    visit(sequence_palettes), visit(frames_sequence_separator), visit(frames_sequence_id_base),
        visit(frames_sequence_min_digits);
    visit(project_pixels_sha1), visit(pixels), visit(atlas_output), visit(mask_atlas_output);
    visit(mask_entry), visit(sha1_frames_output), visit(pixels_frames_output), visit(union_canvas);
}
void fields(auto& visit, Is<producer::G2dAnimationResult> auto& aggregate) {
    auto& [play_mode, loop_start_frame_idx, frames] = aggregate;
    visit(play_mode), visit(loop_start_frame_idx), visit(frames);
}
void fields(auto& visit, Is<producer::G2dAnimationSequencePalette> auto& aggregate) {
    auto& [sequence_id, palette_override] = aggregate;
    visit(sequence_id), visit(palette_override);
}
void fields(auto& visit, Is<producer::G2dAnimationSourceIndex> auto& aggregate) {
    auto& [palette_base, first_slots, directory, suffix] = aggregate;
    visit(palette_base), visit(first_slots), visit(directory), visit(suffix);
}
void fields(auto& visit, Is<producer::G2dAnimationSourceIndexResult> auto& aggregate) {
    auto& [first_slot, path, sha1] = aggregate;
    visit(first_slot), visit(path), visit(sha1);
}
void fields(auto& visit, Is<producer::G2dArchiveScanMemberResult> auto& aggregate) {
    auto& [id, kind, compressed] = aggregate;
    visit(id), visit(kind), visit(compressed);
}
void fields(auto& visit, Is<producer::G2dArchiveScanOperation> auto& aggregate) {
    auto& [archive_path, member_count, expected_characters, expected_palettes, expected_cells,
           expected_animations, expected_screens, expected_compressed, expected_raw] = aggregate;
    visit(archive_path), visit(member_count), visit(expected_characters), visit(expected_palettes);
    visit(expected_cells), visit(expected_animations), visit(expected_screens),
        visit(expected_compressed);
    visit(expected_raw);
}
void fields(auto& visit, Is<producer::G2dArchiveScanResult> auto& aggregate) {
    auto& [members] = aggregate;
    visit(members);
}
void fields(auto& visit, Is<producer::G2dCatalogResourceEntryResult> auto& aggregate) {
    auto& [key, kind, content_identity, format, geometry, payload] = aggregate;
    visit(key), visit(kind), visit(content_identity), visit(format);
    visit(geometry), visit(payload);
}
void fields(auto& visit, Is<producer::G2dCatalogResourceOperation> auto& aggregate) {
    auto& [resource, kind, normalize_depth, selections, resources_output, resource_key] = aggregate;
    visit(resource), visit(kind), visit(normalize_depth), visit(selections);
    visit(resources_output), visit(resource_key);
}
void fields(auto& visit, Is<producer::G2dCatalogResourceResult> auto& aggregate) {
    auto& [kind, content_identity, format, geometry, payload] = aggregate;
    visit(kind), visit(content_identity), visit(format), visit(geometry);
    visit(payload);
}
void fields(auto& visit, Is<producer::G2dCatalogResourcesResult> auto& aggregate) {
    auto& [resources] = aggregate;
    visit(resources);
}
void fields(auto& visit, Is<producer::G2dCatalogSelection> auto& aggregate) {
    auto& [key, kind, member_id, normalize_depth, normalize_sibling_key, publish_content_key] =
        aggregate;
    visit(key), visit(kind), visit(member_id), visit(normalize_depth);
    visit(normalize_sibling_key), visit(publish_content_key);
}
void fields(auto& visit, Is<producer::G2dCellBankCellResult> auto& aggregate) {
    auto& [path, width, height, origin_x, origin_y] = aggregate;
    visit(path), visit(width), visit(height), visit(origin_x);
    visit(origin_y);
}
void fields(auto& visit, Is<producer::G2dCellBankOperation> auto& aggregate) {
    auto& [character, palette, cells, palette_override, mapping, cells_output] = aggregate;
    visit(character), visit(palette), visit(cells), visit(palette_override);
    visit(mapping), visit(cells_output);
}
void fields(auto& visit, Is<producer::G2dCellBankResult> auto& aggregate) {
    auto& [cells] = aggregate;
    visit(cells);
}
void fields(auto& visit, Is<producer::G2dCellOperation> auto& aggregate) {
    auto& [character, palette, cells, cell_id, palette_override, mapping, empty_cell,
           palette_recolor, output, sha1_output] = aggregate;
    visit(character), visit(palette), visit(cells), visit(cell_id);
    visit(palette_override), visit(mapping), visit(empty_cell), visit(palette_recolor);
    visit(output), visit(sha1_output);
}
void fields(auto& visit, Is<producer::G2dCellResult> auto& aggregate) {
    auto& [path, width, height, origin_x, origin_y, bytes_sha1] = aggregate;
    visit(path), visit(width), visit(height), visit(origin_x);
    visit(origin_y), visit(bytes_sha1);
}
void fields(auto& visit, Is<producer::G2dColumnFramesOperation> auto& aggregate) {
    auto& [character, overlay_span, width, height, frame_bytes, frame_count, shades,
           frames_output] = aggregate;
    visit(character), visit(overlay_span), visit(width), visit(height);
    visit(frame_bytes), visit(frame_count), visit(shades), visit(frames_output);
}
void fields(auto& visit, Is<producer::G2dOverlayPaletteScan> auto& aggregate) {
    auto& [cpu, overlay_id, count] = aggregate;
    visit(cpu), visit(overlay_id), visit(count);
}
void fields(auto& visit, Is<producer::G2dPaletteEntryResult> auto& aggregate) {
    auto& [bank, index, r, g, b, a] = aggregate;
    visit(bank), visit(index), visit(r), visit(g);
    visit(b), visit(a);
}
void fields(auto& visit, Is<producer::G2dPaletteLoad> auto& aggregate) {
    auto& [source_color, color_count, dest_color, from_alternate] = aggregate;
    visit(source_color), visit(color_count), visit(dest_color), visit(from_alternate);
}
void fields(auto& visit, Is<producer::G2dPaletteOperation> auto& aggregate) {
    auto& [palette, banks, entries, all_entries] = aggregate;
    visit(palette), visit(banks), visit(entries), visit(all_entries);
}
void fields(auto& visit, Is<producer::G2dPaletteResult> auto& aggregate) {
    auto& [entries] = aggregate;
    visit(entries);
}
void fields(auto& visit, Is<producer::G2dResdatFramesOperation> auto& aggregate) {
    auto& [character_list, palette_list, cell_list, animation_list, header, archive, archive_b,
           set_index, expected_narc_id, expected_narc_id_b, sequences, empty_cell, frames_output,
           first_frame_path, project_records, union_canvas, absolute_palette] = aggregate;
    visit(character_list), visit(palette_list), visit(cell_list), visit(animation_list);
    visit(header), visit(archive), visit(archive_b), visit(set_index);
    visit(expected_narc_id), visit(expected_narc_id_b), visit(sequences), visit(empty_cell);
    visit(frames_output), visit(first_frame_path), visit(project_records), visit(union_canvas);
    visit(absolute_palette);
}
void fields(auto& visit, Is<producer::G2dScreen> auto& aggregate) {
    auto& [character, palette, screen, palette_overlay, edits, palette_copies, palette_loads,
           frame_characters, renders, output, palette_dim, indices_output, source_index_output,
           mask_output, compose, overlay_palette_scan, character_path, palette_path, screen_path,
           palette_overlay_path, sha1_output, renders_output, source_indices_output, pixels_output,
           frames_output, entry_bytes, source_index_palette_base, mask_entry, region,
           transparent_zero, backdrop, force_palette_zero, project_pixels_sha1, hardware_blocks,
           alpha_crop_union, gradient_reduce, dedupe_renders, palette_bank] = aggregate;
    visit(character), visit(palette), visit(screen), visit(palette_overlay);
    visit(edits), visit(palette_copies), visit(palette_loads), visit(frame_characters);
    visit(renders), visit(output), visit(palette_dim), visit(indices_output);
    visit(source_index_output), visit(mask_output), visit(compose), visit(overlay_palette_scan);
    visit(character_path), visit(palette_path), visit(screen_path), visit(palette_overlay_path);
    visit(sha1_output), visit(renders_output), visit(source_indices_output), visit(pixels_output);
    visit(frames_output), visit(entry_bytes), visit(source_index_palette_base), visit(mask_entry);
    visit(region), visit(transparent_zero), visit(backdrop), visit(force_palette_zero);
    visit(project_pixels_sha1), visit(hardware_blocks), visit(alpha_crop_union),
        visit(gradient_reduce);
    visit(dedupe_renders), visit(palette_bank);
}
void fields(auto& visit, Is<producer::G2dScreenBankPalette> auto& aggregate) {
    auto& [type_index, bank] = aggregate;
    visit(type_index), visit(bank);
}
void fields(auto& visit, Is<producer::G2dScreenCompose> auto& aggregate) {
    auto& [width_tiles, height_tiles, blank, overlays] = aggregate;
    visit(width_tiles), visit(height_tiles), visit(blank), visit(overlays);
}
void fields(auto& visit, Is<producer::G2dScreenEdit> auto& aggregate) {
    auto& [index, tile, palette, flip_h, flip_v, source_index, add_offset] = aggregate;
    visit(index), visit(tile), visit(palette), visit(flip_h);
    visit(flip_v), visit(source_index), visit(add_offset);
}
void fields(auto& visit, Is<producer::G2dScreenFrameResult> auto& aggregate) {
    auto& [path, width, height, origin_x, origin_y, source_width, source_height] = aggregate;
    visit(path), visit(width), visit(height), visit(origin_x);
    visit(origin_y), visit(source_width), visit(source_height);
}
void fields(auto& visit, Is<producer::G2dScreenOverlay> auto& aggregate) {
    auto& [screen, screen_path, x, y] = aggregate;
    visit(screen), visit(screen_path), visit(x), visit(y);
}
void fields(auto& visit, Is<producer::G2dScreenRegion> auto& aggregate) {
    auto& [x, y, width_tiles, height_tiles] = aggregate;
    visit(x), visit(y), visit(width_tiles), visit(height_tiles);
}
void fields(auto& visit, Is<producer::G2dScreenRender> auto& aggregate) {
    auto& [key, screen, palette_overlay, edits, region, palette_loads, palette_copies, bank_palette,
           source_index_palette_base] = aggregate;
    visit(key), visit(screen), visit(palette_overlay), visit(edits);
    visit(region), visit(palette_loads), visit(palette_copies), visit(bank_palette);
    visit(source_index_palette_base);
}
void fields(auto& visit, Is<producer::G2dScreenRenderResultEntry> auto& aggregate) {
    auto& [key, path, width, height, source_index_path, source_index_sha1, pixels_sha1] = aggregate;
    visit(key), visit(path), visit(width), visit(height);
    visit(source_index_path), visit(source_index_sha1), visit(pixels_sha1);
}
void fields(auto& visit, Is<producer::G2dScreenRendersResult> auto& aggregate) {
    auto& [renders] = aggregate;
    visit(renders);
}
void fields(auto& visit, Is<producer::G2dScreenResult> auto& aggregate) {
    auto& [path, width, height, indices_path, frames, pixels_sha1, bytes_sha1, source_index_path,
           source_index_sha1, mask_path, mask_sha1] = aggregate;
    visit(path), visit(width), visit(height), visit(indices_path);
    visit(frames), visit(pixels_sha1), visit(bytes_sha1), visit(source_index_path);
    visit(source_index_sha1), visit(mask_path), visit(mask_sha1);
}
void fields(auto& visit, Is<producer::G2dSourceReference> auto& aggregate) {
    auto& [path, member_id, lz10_mode] = aggregate;
    visit(path), visit(member_id), visit(lz10_mode);
}
void fields(auto& visit, Is<producer::G2dTileEntry> auto& aggregate) {
    auto& [source_index, dest_x, dest_y, bank, flip_h, flip_v, remap] = aggregate;
    visit(source_index), visit(dest_x), visit(dest_y), visit(bank);
    visit(flip_h), visit(flip_v), visit(remap);
}
void fields(auto& visit, Is<producer::G2dTileGrid> auto& aggregate) {
    auto& [character, palette, first_tile, columns, rows, palette_bank, output, character_path,
           palette_path, palette_recolor, first_tile_byte_offset] = aggregate;
    visit(character), visit(palette), visit(first_tile), visit(columns);
    visit(rows), visit(palette_bank), visit(output), visit(character_path);
    visit(palette_path), visit(palette_recolor), visit(first_tile_byte_offset);
}
void fields(auto& visit, Is<producer::G2dTileRemap> auto& aggregate) {
    auto& [value, mapped] = aggregate;
    visit(value), visit(mapped);
}
void fields(auto& visit, Is<producer::G2dTilesAppend> auto& aggregate) {
    auto& [source, character_form, nibble_map, byte_limit] = aggregate;
    visit(source), visit(character_form), visit(nibble_map), visit(byte_limit);
}
void fields(auto& visit, Is<producer::G2dTilesFill> auto& aggregate) {
    auto& [byte, bytes] = aggregate;
    visit(byte), visit(bytes);
}
void fields(auto& visit, Is<producer::G2dTilesOperation> auto& aggregate) {
    auto& [character, palette, width_tiles, height_tiles, entries, source_index_palette_base,
           source_index_output, source_index_per_tile, project_pixels_sha1, appends, append_fill,
           all_tiles, palette_bank, backdrop, shadow_unscan, output] = aggregate;
    visit(character), visit(palette), visit(width_tiles), visit(height_tiles);
    visit(entries), visit(source_index_palette_base), visit(source_index_output),
        visit(source_index_per_tile);
    visit(project_pixels_sha1), visit(appends), visit(append_fill), visit(all_tiles);
    visit(palette_bank), visit(backdrop), visit(shadow_unscan), visit(output);
}
void fields(auto& visit, Is<producer::G2dTilesRegion> auto& aggregate) {
    auto& [x, y, width, height] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::G2dTilesResult> auto& aggregate) {
    auto& [path, width, height, source_index_path, source_index_sha1, pixels_sha1] = aggregate;
    visit(path), visit(width), visit(height), visit(source_index_path);
    visit(source_index_sha1), visit(pixels_sha1);
}
void fields(auto& visit, Is<producer::G2dTilesShadowUnscan> auto& aggregate) {
    auto& [texture_width, texture_height, texture_row_bytes, source_row_bytes, source_rows,
           copied_row_bytes, texture_origin_byte_offset, regions] = aggregate;
    visit(texture_width), visit(texture_height), visit(texture_row_bytes), visit(source_row_bytes);
    visit(source_rows), visit(copied_row_bytes), visit(texture_origin_byte_offset), visit(regions);
}
void fields(auto& visit, Is<producer::G3dModelClip> auto& aggregate) {
    auto& [id, semantic_name, source, member_id, name, strip_source, drop_empty, name_from_source,
           full_source, source_type, no_semantic_names] = aggregate;
    visit(id), visit(semantic_name), visit(source), visit(member_id);
    visit(name), visit(strip_source), visit(drop_empty), visit(name_from_source);
    visit(full_source), visit(source_type), visit(no_semantic_names);
}
void fields(auto& visit, Is<producer::G3dModelClipHash> auto& aggregate) {
    auto& [member_id, sha1] = aggregate;
    visit(member_id), visit(sha1);
}
void fields(auto& visit, Is<producer::G3dModelDroppedClip> auto& aggregate) {
    auto& [id, name, frame_count] = aggregate;
    visit(id), visit(name), visit(frame_count);
}
void fields(auto& visit, Is<producer::G3dModelOperation> auto& aggregate) {
    auto& [model, key, archive_alias, member_id, clips, static_model, compressed, geometry_banks,
           texture_banks] = aggregate;
    visit(model), visit(key), visit(archive_alias), visit(member_id);
    visit(clips), visit(static_model), visit(compressed), visit(geometry_banks);
    visit(texture_banks);
}
void fields(auto& visit, Is<producer::G3dModelResult> auto& aggregate) {
    auto& [descriptor, geometry_paths, texture_paths, dropped_clips, model_sha1, model_name,
           clip_sha1s] = aggregate;
    visit(descriptor), visit(geometry_paths), visit(texture_paths), visit(dropped_clips);
    visit(model_sha1), visit(model_name), visit(clip_sha1s);
}
void fields(auto& visit, Is<producer::IdOutput> auto& aggregate) {
    auto& [directory, suffix, min_digits, id_base, file] = aggregate;
    visit(directory), visit(suffix), visit(min_digits), visit(id_base);
    visit(file);
}
void fields(auto& visit, Is<producer::ItemsArchiveSource> auto& aggregate) {
    auto& [bytes, path, literal] = aggregate;
    visit(bytes), visit(path), visit(literal);
}
void fields(auto& visit, Is<producer::ItemsDataMember> auto& aggregate) {
    auto& [native_id, member] = aggregate;
    visit(native_id), visit(member);
}
void fields(auto& visit, Is<producer::ItemsGlyph> auto& aggregate) {
    auto& [code, text] = aggregate;
    visit(code), visit(text);
}
void fields(auto& visit, Is<producer::ItemsHeldBinding> auto& aggregate) {
    auto& [item_key, behavior, native_id] = aggregate;
    visit(item_key), visit(behavior), visit(native_id);
}
void fields(auto& visit, Is<producer::ItemsIconGraphic> auto& aggregate) {
    auto& [native_id, ncgr, nclr] = aggregate;
    visit(native_id), visit(ncgr), visit(nclr);
}
void fields(auto& visit, Is<producer::ItemsMachineMove> auto& aggregate) {
    auto& [index, move, native_id] = aggregate;
    visit(index), visit(move), visit(native_id);
}
void fields(auto& visit, Is<producer::ItemsMood> auto& aggregate) {
    auto& [key, mood] = aggregate;
    visit(key), visit(mood);
}
void fields(auto& visit, Is<producer::ItemsDirectFlute> auto& aggregate) {
    auto& [key, flute] = aggregate;
    visit(key), visit(flute);
}
void fields(auto& visit, Is<producer::ItemsOperation> auto& aggregate) {
    auto& [item_data, messages, item_icons, version_id, language, item_keys, type_keys,
           message_bank_ids, message_counts, pocket_keys, first_tm, last_tm, first_hm, last_hm,
           first_berry, last_berry, first_mail, last_mail, hold_friendship_up, hold_money_up,
           hold_no_evolve, full_restore_id, griseous_orb_id, first_plate, last_plate, machine_moves,
           ball_ids, johto_ball_ids, held_bindings, moods, direct_use_repel_keys, direct_use_flutes,
           direct_use_honey_keys, icon_representatives, form_change_keys, pocket_specs,
           data_members, hp_restore_all, hp_restore_half, hp_restore_quarter, pp_restore_all,
           bitfield_offset, prevent_toss_bit, selectable_bit, field_pocket_shift, field_pocket_mask,
           battle_pocket_shift, battle_pocket_mask, item_data_size, hold_effect_offset,
           field_use_func_offset, battle_use_func_offset, party_use_offset, party_param_offset,
           charmap_version, glyphs, text_controls, provenance_repo, icon_graphics, catalog,
           provenance, index, icon_manifest, icons, marker] = aggregate;
    visit(item_data), visit(messages), visit(item_icons), visit(version_id);
    visit(language), visit(item_keys), visit(type_keys), visit(message_bank_ids);
    visit(message_counts), visit(pocket_keys), visit(first_tm), visit(last_tm);
    visit(first_hm), visit(last_hm), visit(first_berry), visit(last_berry);
    visit(first_mail), visit(last_mail), visit(hold_friendship_up), visit(hold_money_up);
    visit(hold_no_evolve), visit(full_restore_id), visit(griseous_orb_id), visit(first_plate);
    visit(last_plate), visit(machine_moves), visit(ball_ids), visit(johto_ball_ids);
    visit(held_bindings), visit(moods), visit(direct_use_repel_keys), visit(direct_use_flutes);
    visit(direct_use_honey_keys), visit(icon_representatives), visit(form_change_keys),
        visit(pocket_specs);
    visit(data_members), visit(hp_restore_all), visit(hp_restore_half), visit(hp_restore_quarter);
    visit(pp_restore_all), visit(bitfield_offset), visit(prevent_toss_bit), visit(selectable_bit);
    visit(field_pocket_shift), visit(field_pocket_mask), visit(battle_pocket_shift),
        visit(battle_pocket_mask);
    visit(item_data_size), visit(hold_effect_offset), visit(field_use_func_offset),
        visit(battle_use_func_offset), visit(party_use_offset);
    visit(party_param_offset), visit(charmap_version), visit(glyphs), visit(text_controls);
    visit(provenance_repo), visit(icon_graphics), visit(catalog), visit(provenance);
    visit(index), visit(icon_manifest), visit(icons), visit(marker);
}
void fields(auto& visit, Is<producer::ItemsPocketKey> auto& aggregate) {
    auto& [id, key] = aggregate;
    visit(id), visit(key);
}
void fields(auto& visit, Is<producer::ItemsPocketSpec> auto& aggregate) {
    auto& [key, native_id, capacity, max_quantity, ordering] = aggregate;
    visit(key), visit(native_id), visit(capacity), visit(max_quantity);
    visit(ordering);
}
void fields(auto& visit, Is<producer::ItemsTextControl> auto& aggregate) {
    auto& [code, name] = aggregate;
    visit(code), visit(name);
}
void fields(auto& visit, Is<producer::MapCatalogRecord> auto& aggregate) {
    auto& [id, symbol, map_code, wild_encounter_member_id, area_data_member_id, move_model_bank,
           world_map_x, world_map_y, matrix_member_id, scripts_member_id, script_header_member_id,
           message_member_id, day_music, night_music, event_member_id, map_section,
           map_section_native_id, area_icon, mom_call_intro_param, region, weather, map_type,
           camera_type, follow_mode, battle_background, bike_allowed, running_allowed_unused,
           escape_rope_allowed, fly_allowed, outgoing_calls, incoming_calls, radio_signal] =
        aggregate;
    visit(id), visit(symbol), visit(map_code), visit(wild_encounter_member_id);
    visit(area_data_member_id), visit(move_model_bank), visit(world_map_x), visit(world_map_y);
    visit(matrix_member_id), visit(scripts_member_id), visit(script_header_member_id),
        visit(message_member_id);
    visit(day_music), visit(night_music), visit(event_member_id), visit(map_section);
    visit(map_section_native_id), visit(area_icon), visit(mom_call_intro_param), visit(region);
    visit(weather), visit(map_type), visit(camera_type), visit(follow_mode);
    visit(battle_background), visit(bike_allowed), visit(running_allowed_unused),
        visit(escape_rope_allowed);
    visit(fly_allowed), visit(outgoing_calls), visit(incoming_calls), visit(radio_signal);
}
void fields(auto& visit, Is<producer::MapDataApricorn> auto& aggregate) {
    auto& [tree_by_index, tree_sprite_id_by_key, depleted_tree_sprite_id] = aggregate;
    visit(tree_by_index), visit(tree_sprite_id_by_key), visit(depleted_tree_sprite_id);
}
void fields(auto& visit, Is<producer::MapDataApricornSprite> auto& aggregate) {
    auto& [key, sprite_id] = aggregate;
    visit(key), visit(sprite_id);
}
void fields(auto& visit, Is<producer::MapDataApricornTree> auto& aggregate) {
    auto& [index, key] = aggregate;
    visit(index), visit(key);
}
void fields(auto& visit, Is<producer::MapDataArchiveIdentity> auto& aggregate) {
    auto& [symbol, alias, narc_id] = aggregate;
    visit(symbol), visit(alias), visit(narc_id);
}
void fields(auto& visit, Is<producer::MapDataAudio> auto& aggregate) {
    auto& [flag_music_overrides, traversal_overrides, soundplates, bgm_duck_targets] = aggregate;
    visit(flag_music_overrides), visit(traversal_overrides), visit(soundplates),
        visit(bgm_duck_targets);
}
void fields(auto& visit, Is<producer::MapDataFieldMovePolicy> auto& aggregate) {
    auto& [alph_flash_room, alph_escape_rope_room, ice_path_b2f, union_colosseum, entry_flypoints] =
        aggregate;
    visit(alph_flash_room), visit(alph_escape_rope_room), visit(ice_path_b2f),
        visit(union_colosseum);
    visit(entry_flypoints);
}
void fields(auto& visit, Is<producer::MapDataFlagOverride> auto& aggregate) {
    auto& [map, flag_id, sequence] = aggregate;
    visit(map), visit(flag_id), visit(sequence);
}
void fields(auto& visit, Is<producer::MapDataFlypoint> auto& aggregate) {
    auto& [symbol, index] = aggregate;
    visit(symbol), visit(index);
}
void fields(auto& visit, Is<producer::MapDataObstacleKind> auto& aggregate) {
    auto& [sprite_id, kind] = aggregate;
    visit(sprite_id), visit(kind);
}
void fields(auto& visit, Is<producer::MapDataOperation> auto& aggregate) {
    auto& [source_paths, archives, map_catalog, trainer_ranges, trainer_sight_types,
           transition_environments, battle_backgrounds, field_move_policy, obstacle_kinds, apricorn,
           movement_types, std_scripts, mon_species_keys, audio, rock_smash_tables,
           headbutt_slot_weights, field, dependencies, marker] = aggregate;
    visit(source_paths), visit(archives), visit(map_catalog), visit(trainer_ranges);
    visit(trainer_sight_types), visit(transition_environments), visit(battle_backgrounds),
        visit(field_move_policy);
    visit(obstacle_kinds), visit(apricorn), visit(movement_types), visit(std_scripts);
    visit(mon_species_keys), visit(audio), visit(rock_smash_tables), visit(headbutt_slot_weights);
    visit(field), visit(dependencies), visit(marker);
}
void fields(auto& visit, Is<producer::MapDataRockSmashTable> auto& aggregate) {
    auto& [table_type, items] = aggregate;
    visit(table_type), visit(items);
}
void fields(auto& visit, Is<producer::MapDataSightType> auto& aggregate) {
    auto& [id, value] = aggregate;
    visit(id), visit(value);
}
void fields(auto& visit, Is<producer::MapDataSoundDisable> auto& aggregate) {
    auto& [flag_id, map] = aggregate;
    visit(flag_id), visit(map);
}
void fields(auto& visit, Is<producer::MapDataSoundplate> auto& aggregate) {
    auto& [sound_id, sequence, use_field_music_bank, ambient_levels, disable_when] = aggregate;
    visit(sound_id), visit(sequence), visit(use_field_music_bank), visit(ambient_levels);
    visit(disable_when);
}
void fields(auto& visit, Is<producer::MapDataSpeciesKey> auto& aggregate) {
    auto& [id, key] = aggregate;
    visit(id), visit(key);
}
void fields(auto& visit, Is<producer::MapDataStdScriptGroup> auto& aggregate) {
    auto& [threshold, member] = aggregate;
    visit(threshold), visit(member);
}
void fields(auto& visit, Is<producer::MapDataStdScriptName> auto& aggregate) {
    auto& [id, value] = aggregate;
    visit(id), visit(value);
}
void fields(auto& visit, Is<producer::MapDataStdScripts> auto& aggregate) {
    auto& [names, groups] = aggregate;
    visit(names), visit(groups);
}
void fields(auto& visit, Is<producer::MapDataTrainerRange> auto& aggregate) {
    auto& [range_start, partner] = aggregate;
    visit(range_start), visit(partner);
}
void fields(auto& visit, Is<producer::MapDataTransitionEnvironment> auto& aggregate) {
    auto& [map_type, environment] = aggregate;
    visit(map_type), visit(environment);
}
void fields(auto& visit, Is<producer::MapDataTraversalOverride> auto& aggregate) {
    auto& [traversal, sequence, unless_flag_id] = aggregate;
    visit(traversal), visit(sequence), visit(unless_flag_id);
}
void fields(auto& visit, Is<producer::MapDirectoryOutput> auto& aggregate) {
    auto& [directory, suffix, min_digits] = aggregate;
    visit(directory), visit(suffix), visit(min_digits);
}
void fields(auto& visit, Is<producer::MapOperation> auto& aggregate) {
    auto& [area_data_path, light_profile_path, map_catalog, map_directory, starter_lab] = aggregate;
    visit(area_data_path), visit(light_profile_path), visit(map_catalog), visit(map_directory);
    visit(starter_lab);
}
void fields(auto& visit, Is<producer::MessageEntriesOperation> auto& aggregate) {
    auto& [archive, asset_ref, bank_id, message_ids, bank_mode, resources_output, resource_key,
           charmap_version, glyphs, control_names] = aggregate;
    visit(archive), visit(asset_ref), visit(bank_id), visit(message_ids);
    visit(bank_mode), visit(resources_output), visit(resource_key), visit(charmap_version);
    visit(glyphs), visit(control_names);
}
void fields(auto& visit, Is<producer::MessageEntriesResult> auto& aggregate) {
    auto& [entries, bank_sha1, bank_size, bank_entry_count] = aggregate;
    visit(entries), visit(bank_sha1), visit(bank_size), visit(bank_entry_count);
}
void fields(auto& visit, Is<producer::MessageEntryResult> auto& aggregate) {
    auto& [id, text, tokens, has_token_records, token_records] = aggregate;
    visit(id), visit(text), visit(tokens), visit(has_token_records);
    visit(token_records);
}
void fields(auto& visit, Is<producer::MonCatalogConfig> auto& aggregate) {
    auto& [language, species, moves, abilities, items, types, damage_categories, egg_groups,
           growth_curves, evolution_methods, machine_moves, forms, weight_member_id,
           message_bank_ids, message_counts, move_bindings, charmap_version, glyphs,
           text_controls] = aggregate;
    visit(language), visit(species), visit(moves), visit(abilities);
    visit(items), visit(types), visit(damage_categories), visit(egg_groups);
    visit(growth_curves), visit(evolution_methods), visit(machine_moves), visit(forms);
    visit(weight_member_id), visit(message_bank_ids), visit(message_counts), visit(move_bindings);
    visit(charmap_version), visit(glyphs), visit(text_controls);
}
void fields(auto& visit, Is<producer::MonCatalogForm> auto& aggregate) {
    auto& [species_id, species_key, form, personal_member, performance_member, icon_selector,
           male_portrait_selector, male_portrait_source, female_portrait_selector,
           female_portrait_source, follower_member, follower_visual_id, female_follower_member,
           female_follower_visual_id] = aggregate;
    visit(species_id), visit(species_key), visit(form), visit(personal_member);
    visit(performance_member), visit(icon_selector), visit(male_portrait_selector),
        visit(male_portrait_source);
    visit(female_portrait_selector), visit(female_portrait_source), visit(follower_member),
        visit(follower_visual_id);
    visit(female_follower_member), visit(female_follower_visual_id);
}
void fields(auto& visit, Is<producer::MonCatalogGlyph> auto& aggregate) {
    auto& [code, text] = aggregate;
    visit(code), visit(text);
}
void fields(auto& visit, Is<producer::MonCatalogKey> auto& aggregate) {
    auto& [native_id, key] = aggregate;
    visit(native_id), visit(key);
}
void fields(auto& visit, Is<producer::MonCatalogMoveBinding> auto& aggregate) {
    auto& [native_id, key, behavior] = aggregate;
    visit(native_id), visit(key), visit(behavior);
}
void fields(auto& visit, Is<producer::MonCatalogOperation> auto& aggregate) {
    auto& [source_paths, version_id, config, catalog, marker] = aggregate;
    visit(source_paths), visit(version_id), visit(config), visit(catalog);
    visit(marker);
}
void fields(auto& visit, Is<producer::MonCatalogResult> auto& aggregate) {
    auto& [version_id, language, catalog_digest, species] = aggregate;
    visit(version_id), visit(language), visit(catalog_digest), visit(species);
}
void fields(auto& visit, Is<producer::MonCatalogSpecies> auto& aggregate) {
    auto& [key, native_id, gender_ratio, form_ids] = aggregate;
    visit(key), visit(native_id), visit(gender_ratio), visit(form_ids);
}
void fields(auto& visit, Is<producer::MonCatalogTextControl> auto& aggregate) {
    auto& [code, name] = aggregate;
    visit(code), visit(name);
}
void fields(auto& visit, Is<producer::MonFootprintAtlasOperation> auto& aggregate) {
    auto& [footprints_path, cols, member_base, output] = aggregate;
    visit(footprints_path), visit(cols), visit(member_base), visit(output);
}
void fields(auto& visit, Is<producer::MonFootprintAtlasResult> auto& aggregate) {
    auto& [path, width, height] = aggregate;
    visit(path), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::MonIconVisualOperation> auto& aggregate) {
    auto& [icon_archive_path, frames, pixels] = aggregate;
    visit(icon_archive_path), visit(frames), visit(pixels);
}
void fields(auto& visit, Is<producer::MonIconVisualResult> auto& aggregate) {
    auto& [naix, palette, frame_pixels] = aggregate;
    visit(naix), visit(palette), visit(frame_pixels);
}
void fields(auto& visit, Is<producer::MonIndexedPortraitColorResult> auto& aggregate) {
    auto& [r, g, b, a] = aggregate;
    visit(r), visit(g), visit(b), visit(a);
}
void fields(auto& visit, Is<producer::MonIndexedPortraitOperation> auto& aggregate) {
    auto& [archive_paths] = aggregate;
    visit(archive_paths);
}
void fields(auto& visit, Is<producer::MonIndexedPortraitResult> auto& aggregate) {
    auto& [archive_id, character_member_id, palette_member_id, frames, palette] = aggregate;
    visit(archive_id), visit(character_member_id), visit(palette_member_id), visit(frames);
    visit(palette);
}
void fields(auto& visit, Is<producer::MonLayoutConfig> auto& aggregate) {
    auto& [language, icons, portraits, icon_representatives, portrait_representatives, icon_page,
           portrait_page, visuals_per_page, spinda_spot_rows, spinda_second_frame_x_offset] =
        aggregate;
    visit(language), visit(icons), visit(portraits), visit(icon_representatives);
    visit(portrait_representatives), visit(icon_page), visit(portrait_page),
        visit(visuals_per_page);
    visit(spinda_spot_rows), visit(spinda_second_frame_x_offset);
}
void fields(auto& visit, Is<producer::MonLayoutGeometry> auto& aggregate) {
    auto& [width, height, cell] = aggregate;
    visit(width), visit(height), visit(cell);
}
void fields(auto& visit, Is<producer::MonLayoutIconSelection> auto& aggregate) {
    auto& [selector, naix, palette] = aggregate;
    visit(selector), visit(naix), visit(palette);
}
void fields(auto& visit, Is<producer::MonLayoutOperation> auto& aggregate) {
    auto& [source_paths, version_id, config, icons, portraits, marker, source_index, icon_pages,
           portrait_pages] = aggregate;
    visit(source_paths), visit(version_id), visit(config), visit(icons);
    visit(portraits), visit(marker), visit(source_index), visit(icon_pages);
    visit(portrait_pages);
}
void fields(auto& visit, Is<producer::MonLayoutPagePlan> auto& aggregate) {
    auto& [page_id, width, height, cell, portraits, combos, representatives] = aggregate;
    visit(page_id), visit(width), visit(height), visit(cell);
    visit(portraits), visit(combos), visit(representatives);
}
void fields(auto& visit, Is<producer::MonLayoutPagePlan::Combo> auto& aggregate) {
    auto& [naix, palette, other, character_member_id, palette_member_id, selectors] = aggregate;
    visit(naix), visit(palette), visit(other), visit(character_member_id);
    visit(palette_member_id), visit(selectors);
}
void fields(auto& visit, Is<producer::MonLayoutPagePlan::Representative> auto& aggregate) {
    auto& [selector, x, y, width, height] = aggregate;
    visit(selector), visit(x), visit(y), visit(width);
    visit(height);
}
void fields(auto& visit, Is<producer::MonLayoutPortraitSelection> auto& aggregate) {
    auto& [selector, species_id, form, facing, gender, shiny, probe_other, probe_member_id, other,
           character_member_id, palette_member_id] = aggregate;
    visit(selector), visit(species_id), visit(form), visit(facing);
    visit(gender), visit(shiny), visit(probe_other), visit(probe_member_id);
    visit(other), visit(character_member_id), visit(palette_member_id);
}
void fields(auto& visit, Is<producer::MonLayoutResult> auto& aggregate) {
    auto& [version_id, marker, icon_manifest_digest, portrait_manifest_digest, icon_page_ids,
           portrait_page_ids, page_plans, icon_page_markers, portrait_page_markers] = aggregate;
    visit(version_id), visit(marker), visit(icon_manifest_digest), visit(portrait_manifest_digest);
    visit(icon_page_ids), visit(portrait_page_ids), visit(page_plans), visit(icon_page_markers);
    visit(portrait_page_markers);
}
void fields(auto& visit, Is<producer::MonPagePackOperation> auto& aggregate) {
    auto& [portraits, images, indices, palettes] = aggregate;
    visit(portraits), visit(images), visit(indices), visit(palettes);
}
void fields(auto& visit, Is<producer::MonPagePackResult> auto& aggregate) {
    auto& [page_id, width, height, portraits, palette_count] = aggregate;
    visit(page_id), visit(width), visit(height), visit(portraits);
    visit(palette_count);
}
void fields(auto& visit, Is<producer::MonPortraitVisualOperation> auto& aggregate) {
    auto& [archive_paths, frames, indices, palettes] = aggregate;
    visit(archive_paths), visit(frames), visit(indices), visit(palettes);
}
void fields(auto& visit, Is<producer::MonPortraitVisualResult> auto& aggregate) {
    auto& [archive_id, character_member_id, palette_member_id] = aggregate;
    visit(archive_id), visit(character_member_id), visit(palette_member_id);
}
void fields(auto& visit, Is<producer::OverlaySpanSource> auto& aggregate) {
    auto& [cpu, overlay_id, address, length, pointer_table_address, pointer_index] = aggregate;
    visit(cpu), visit(overlay_id), visit(address), visit(length);
    visit(pointer_table_address), visit(pointer_index);
}
void fields(auto& visit, Is<producer::OverlayWordsOperation> auto& aggregate) {
    auto& [cpu, overlay_id, address, count, pointer_table_address, pointer_index] = aggregate;
    visit(cpu), visit(overlay_id), visit(address), visit(count);
    visit(pointer_table_address), visit(pointer_index);
}
void fields(auto& visit, Is<producer::OverlayWordsResult> auto& aggregate) {
    auto& [words] = aggregate;
    visit(words);
}
void fields(auto& visit, Is<producer::PaletteBandRecolor> auto& aggregate) {
    auto& [index, palette, band_base, logical_id, clamp] = aggregate;
    visit(index), visit(palette), visit(band_base), visit(logical_id);
    visit(clamp);
}
void fields(auto& visit, Is<producer::PaletteBankCopy> auto& aggregate) {
    auto& [dest_bank, source_bank, from_alternate] = aggregate;
    visit(dest_bank), visit(source_bank), visit(from_alternate);
}
void fields(auto& visit, Is<producer::PaletteDim> auto& aggregate) {
    auto& [banks, numerator, divisor] = aggregate;
    visit(banks), visit(numerator), visit(divisor);
}
void fields(auto& visit, Is<producer::PatternModelOperation> auto& aggregate) {
    auto& [model, pattern, base_pattern, texture_pack, selector_pack, key, archive_alias, member_id,
           num_frame_mode, num_frame, hold_frame, play_speeds, sequence_end, material_index,
           clip_id, clip_name, clip_source_type, clip_source_format, clip_source_archive,
           geometry_banks, texture_banks] = aggregate;
    visit(model), visit(pattern), visit(base_pattern), visit(texture_pack);
    visit(selector_pack), visit(key), visit(archive_alias), visit(member_id);
    visit(num_frame_mode), visit(num_frame), visit(hold_frame), visit(play_speeds);
    visit(sequence_end), visit(material_index), visit(clip_id), visit(clip_name);
    visit(clip_source_type), visit(clip_source_format), visit(clip_source_archive),
        visit(geometry_banks);
    visit(texture_banks);
}
void fields(auto& visit, Is<producer::PatternModelResult> auto& aggregate) {
    auto& [descriptor, geometry_paths, texture_paths, model_sha1, texture_pack_sha1,
           selector_pack_sha1, clip_frame_count] = aggregate;
    visit(descriptor), visit(geometry_paths), visit(texture_paths), visit(model_sha1);
    visit(texture_pack_sha1), visit(selector_pack_sha1), visit(clip_frame_count);
}
void fields(auto& visit, Is<producer::PhonebookOperation> auto& aggregate) {
    auto& [source, record_bytes] = aggregate;
    visit(source), visit(record_bytes);
}
void fields(auto& visit, Is<producer::PhonebookRecordResult> auto& aggregate) {
    auto& [id, entry_type, trainer_class, trainer_id, map_id, gift, phone_script_if_local,
           greeting_msg_set, rematch_weekday, rematch_time_of_day, random_call_group,
           sort_weights] = aggregate;
    visit(id), visit(entry_type), visit(trainer_class), visit(trainer_id);
    visit(map_id), visit(gift), visit(phone_script_if_local), visit(greeting_msg_set);
    visit(rematch_weekday), visit(rematch_time_of_day), visit(random_call_group),
        visit(sort_weights);
}
void fields(auto& visit, Is<producer::PhonebookResult> auto& aggregate) {
    auto& [records] = aggregate;
    visit(records);
}
void fields(auto& visit, Is<producer::PictureHeaderResult> auto& aggregate) {
    auto& [program_id, delay, cry_delay, total_ticks] = aggregate;
    visit(program_id), visit(delay), visit(cry_delay), visit(total_ticks);
}
void fields(auto& visit, Is<producer::PictureProgramHashResult> auto& aggregate) {
    auto& [program_id, sha1] = aggregate;
    visit(program_id), visit(sha1);
}
void fields(auto& visit, Is<producer::PictureProgramSamplesResult> auto& aggregate) {
    auto& [program_id, samples] = aggregate;
    visit(program_id), visit(samples);
}
void fields(auto& visit, Is<producer::PictureScriptResult> auto& aggregate) {
    auto& [cry_delay, steps] = aggregate;
    visit(cry_delay), visit(steps);
}
void fields(auto& visit, Is<producer::PictureScriptStepResult> auto& aggregate) {
    auto& [next, duration, x_offset, auxiliary] = aggregate;
    visit(next), visit(duration), visit(x_offset), visit(auxiliary);
}
void fields(auto& visit, Is<producer::PictureTrackBlendResult> auto& aggregate) {
    auto& [r, g, b, coefficient] = aggregate;
    visit(r), visit(g), visit(b), visit(coefficient);
}
void fields(auto& visit, Is<producer::PictureTrackResultEntry> auto& aggregate) {
    auto& [key, has_script, front_script, back_script, front_header, back_header, cry_delay_ticks,
           placement_x, placement_y, samples, program_id, terminal, loop_from, has_headers,
           shadow_size] = aggregate;
    visit(key), visit(has_script), visit(front_script), visit(back_script);
    visit(front_header), visit(back_header), visit(cry_delay_ticks), visit(placement_x);
    visit(placement_y), visit(samples), visit(program_id), visit(terminal);
    visit(loop_from), visit(has_headers), visit(shadow_size);
}
void fields(auto& visit, Is<producer::PictureTrackSampleResult> auto& aggregate) {
    auto& [duration_ticks, frame_index, offset_x, offset_y, scale_x, scale_y, rotation_turns,
           visible, has_blend, blend] = aggregate;
    visit(duration_ticks), visit(frame_index), visit(offset_x), visit(offset_y);
    visit(scale_x), visit(scale_y), visit(rotation_turns), visit(visible);
    visit(has_blend), visit(blend);
}
void fields(auto& visit, Is<producer::PictureTrackSelection> auto& aggregate) {
    auto& [key, species] = aggregate;
    visit(key), visit(species);
}
void fields(auto& visit, Is<producer::PictureTracksOperation> auto& aggregate) {
    auto& [metadata_path, motion_path, selections, project_script, project_headers] = aggregate;
    visit(metadata_path), visit(motion_path), visit(selections), visit(project_script);
    visit(project_headers);
}
void fields(auto& visit, Is<producer::PictureTracksResult> auto& aggregate) {
    auto& [tracks, programs_used, metadata_sha1, program_sha1s, header_programs] = aggregate;
    visit(tracks), visit(programs_used), visit(metadata_sha1), visit(program_sha1s);
    visit(header_programs);
}
void fields(auto& visit, Is<producer::PixelsFileOutput> auto& aggregate) {
    auto& [directory, stem, suffix] = aggregate;
    visit(directory), visit(stem), visit(suffix);
}
void fields(auto& visit, Is<producer::PokedexAltHeightFamilySelection> auto& aggregate) {
    auto& [key, base, forms, half_facing, double_facing, stride] = aggregate;
    visit(key), visit(base), visit(forms), visit(half_facing);
    visit(double_facing), visit(stride);
}
void fields(auto& visit, Is<producer::PokedexAreaRecordSelection> auto& aggregate) {
    auto& [bank_id, message_id, shape, offset_x, offset_y] = aggregate;
    visit(bank_id), visit(message_id), visit(shape), visit(offset_x);
    visit(offset_y);
}
void fields(auto& visit, Is<producer::PokedexAutomaticPolicySelection> auto& aggregate) {
    auto& [key, count] = aggregate;
    visit(key), visit(count);
}
void fields(auto& visit, Is<producer::PokedexBackYOffsetResult> auto& aggregate) {
    auto& [key, form, female, offset] = aggregate;
    visit(key), visit(form), visit(female), visit(offset);
}
void fields(auto& visit, Is<producer::PokedexDataOperation> auto& aggregate) {
    auto& [version_id, language, cache_format, catalog_schema, provenance_source,
           measures_base_path, measures_origin_path, slider_path, habitat_path, johto_inverse_path,
           portrait_y_path, portrait_y_alt_path, measures_member_count, slider_member_count,
           habitat_member_count, inverse_member_count, portrait_y_member_count,
           portrait_y_alt_member_count, species_keys, species_slots, slider_rows, johto_count,
           letter_order, type_order, shape_order, habitat_bases, mask_unknown, mask_johto,
           mask_kanto, completion_exclusions_national, completion_exclusions_johto,
           ordered_policies, automatic_families, personality_families, pichu_variants,
           alt_height_families, area_outdoor, area_dungeon, area_fallback_x, area_fallback_y,
           area_fallback_width, area_fallback_height, text_bindings, search_text, entry_text,
           form_names, catalog_output, provenance_output, marker_output] = aggregate;
    visit(version_id), visit(language), visit(cache_format), visit(catalog_schema);
    visit(provenance_source), visit(measures_base_path), visit(measures_origin_path),
        visit(slider_path);
    visit(habitat_path), visit(johto_inverse_path), visit(portrait_y_path),
        visit(portrait_y_alt_path);
    visit(measures_member_count), visit(slider_member_count), visit(habitat_member_count),
        visit(inverse_member_count);
    visit(portrait_y_member_count), visit(portrait_y_alt_member_count), visit(species_keys),
        visit(species_slots);
    visit(slider_rows), visit(johto_count), visit(letter_order), visit(type_order);
    visit(shape_order), visit(habitat_bases), visit(mask_unknown), visit(mask_johto);
    visit(mask_kanto), visit(completion_exclusions_national), visit(completion_exclusions_johto),
        visit(ordered_policies);
    visit(automatic_families), visit(personality_families), visit(pichu_variants),
        visit(alt_height_families);
    visit(area_outdoor), visit(area_dungeon), visit(area_fallback_x), visit(area_fallback_y);
    visit(area_fallback_width), visit(area_fallback_height), visit(text_bindings),
        visit(search_text);
    visit(entry_text), visit(form_names), visit(catalog_output), visit(provenance_output);
    visit(marker_output);
}
void fields(auto& visit, Is<producer::PokedexOrderedPolicySelection> auto& aggregate) {
    auto& [key, capacity, remember_caught_variants, gendered] = aggregate;
    visit(key), visit(capacity), visit(remember_caught_variants), visit(gendered);
}
void fields(auto& visit, Is<producer::PokedexPichuVariantSelection> auto& aggregate) {
    auto& [id, form, gender] = aggregate;
    visit(id), visit(form), visit(gender);
}
void fields(auto& visit, Is<producer::PokedexRegionBoundsResult> auto& aggregate) {
    auto& [region, x, y, width, height] = aggregate;
    visit(region), visit(x), visit(y), visit(width);
    visit(height);
}
void fields(auto& visit, Is<producer::PokedexResult> auto& aggregate) {
    auto& [native_language, species_order, region_bounds, back_y_offset, text_bindings] = aggregate;
    visit(native_language), visit(species_order), visit(region_bounds), visit(back_y_offset);
    visit(text_bindings);
}
void fields(auto& visit, Is<producer::PokemonCareCatalogResult> auto& aggregate) {
    auto& [catalog] = aggregate;
    visit(catalog);
}
void fields(auto& visit, Is<producer::PokemonCareOperation> auto& aggregate) {
    auto& [egg_species, egg_moves, trades, messages, tutor_learnsets, egg_entry_size,
           egg_first_species, egg_last_species, egg_moves_member, egg_header_base, egg_scan_limit,
           egg_max_moves, trade_count, trade_entry_size, trade_messages_member,
           trade_ot_name_offset, tutor_moves, tutor_npc_names, tutor_entry_size,
           tutor_species_count, tutor_first_species, tutor_last_species, tutor_egg_species,
           tutor_bad_egg_species, tutor_last_form_species, trade_languages, incense_rows,
           species_keys, move_keys, item_keys, form_members, ditto, manaphy, phione,
           egg_gender_male, charmap_version, glyphs, text_controls, catalog] = aggregate;
    visit(egg_species), visit(egg_moves), visit(trades), visit(messages);
    visit(tutor_learnsets), visit(egg_entry_size), visit(egg_first_species),
        visit(egg_last_species);
    visit(egg_moves_member), visit(egg_header_base), visit(egg_scan_limit), visit(egg_max_moves);
    visit(trade_count), visit(trade_entry_size), visit(trade_messages_member),
        visit(trade_ot_name_offset);
    visit(tutor_moves), visit(tutor_npc_names), visit(tutor_entry_size), visit(tutor_species_count);
    visit(tutor_first_species), visit(tutor_last_species), visit(tutor_egg_species),
        visit(tutor_bad_egg_species);
    visit(tutor_last_form_species), visit(trade_languages), visit(incense_rows),
        visit(species_keys);
    visit(move_keys), visit(item_keys), visit(form_members), visit(ditto);
    visit(manaphy), visit(phione), visit(egg_gender_male), visit(charmap_version);
    visit(glyphs), visit(text_controls), visit(catalog);
}
void fields(auto& visit, Is<producer::RasterAnimationLayer> auto& aggregate) {
    auto& [character, palette, cell, animation, sequence_id, frame_id, palette_override, mapping,
           state_palette, palette_copies] = aggregate;
    visit(character), visit(palette), visit(cell), visit(animation);
    visit(sequence_id), visit(frame_id), visit(palette_override), visit(mapping);
    visit(state_palette), visit(palette_copies);
}
void fields(auto& visit, Is<producer::RasterAssetRef> auto& aggregate) {
    auto& [family, selector, path] = aggregate;
    visit(family), visit(selector), visit(path);
}
void fields(auto& visit, Is<producer::RasterCellLayer> auto& aggregate) {
    auto& [character, palette, cell, cell_id, palette_bank] = aggregate;
    visit(character), visit(palette), visit(cell), visit(cell_id);
    visit(palette_bank);
}
void fields(auto& visit, Is<producer::RasterComposeOperation> auto& aggregate) {
    auto& [width, height, layers, output] = aggregate;
    visit(width), visit(height), visit(layers), visit(output);
}
void fields(auto& visit, Is<producer::RasterComposeResult> auto& aggregate) {
    auto& [path, width, height] = aggregate;
    visit(path), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::RasterCrop> auto& aggregate) {
    auto& [x, y, width, height] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::RasterCropToFrame> auto& aggregate) {
    auto& [asset, frame_id, x, y] = aggregate;
    visit(asset), visit(frame_id), visit(x), visit(y);
}
void fields(auto& visit, Is<producer::RasterFlatten> auto& aggregate) {
    auto& [inset_left, inset_top, inset_right, inset_bottom, sample_x, sample_y] = aggregate;
    visit(inset_left), visit(inset_top), visit(inset_right), visit(inset_bottom);
    visit(sample_x), visit(sample_y);
}
void fields(auto& visit, Is<producer::RasterHighlightControl> auto& aggregate) {
    auto& [x, y, width, height] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::RasterHighlightFrameResult> auto& aggregate) {
    auto& [path, position, level, width, height] = aggregate;
    visit(path), visit(position), visit(level), visit(width);
    visit(height);
}
void fields(auto& visit, Is<producer::RasterHighlightSetResult> auto& aggregate) {
    auto& [x, y, width, height, frames] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
    visit(frames);
}
void fields(auto& visit, Is<producer::RasterHitMaskResult> auto& aggregate) {
    auto& [x, y, width, height, rows] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
    visit(rows);
}
void fields(auto& visit, Is<producer::RasterImageSize> auto& aggregate) {
    auto& [width, height] = aggregate;
    visit(width), visit(height);
}
void fields(auto& visit, Is<producer::RasterIndexedHighlightsOperation> auto& aggregate) {
    auto& [character, palette, base_screen, overlay_screen, palette_copies, entry_base, entry_count,
           level_max, blend_ev_a, blend_ev_b, blend_divisor, touch_reject_index, controls,
           frames_directory, frames_separator, frames_suffix, frames_min_digits, frames_id_base] =
        aggregate;
    visit(character), visit(palette), visit(base_screen), visit(overlay_screen);
    visit(palette_copies), visit(entry_base), visit(entry_count), visit(level_max);
    visit(blend_ev_a), visit(blend_ev_b), visit(blend_divisor), visit(touch_reject_index);
    visit(controls), visit(frames_directory), visit(frames_separator), visit(frames_suffix);
    visit(frames_min_digits), visit(frames_id_base);
}
void fields(auto& visit, Is<producer::RasterIndexedHighlightsResult> auto& aggregate) {
    auto& [highlights, hit_masks] = aggregate;
    visit(highlights), visit(hit_masks);
}
void fields(auto& visit, Is<producer::RasterInkLayer> auto& aggregate) {
    auto& [rows, ink, shadow, trim] = aggregate;
    visit(rows), visit(ink), visit(shadow), visit(trim);
}
void fields(auto& visit, Is<producer::RasterKey> auto& aggregate) {
    auto& [palette_color, sample_x, sample_y, from_sample] = aggregate;
    visit(palette_color), visit(sample_x), visit(sample_y), visit(from_sample);
}
void fields(auto& visit, Is<producer::RasterKeyColor> auto& aggregate) {
    auto& [palette, bank, index] = aggregate;
    visit(palette), visit(bank), visit(index);
}
void fields(auto& visit, Is<producer::RasterLayer> auto& aggregate) {
    auto& [asset_ref, screen, cell, tiles, solid, animation, ink, crop, crop_to, key, stamp,
           flatten, offset, composition, blend_a, blend_b, blend_divisor, with_origin] = aggregate;
    visit(asset_ref), visit(screen), visit(cell), visit(tiles);
    visit(solid), visit(animation), visit(ink), visit(crop);
    visit(crop_to), visit(key), visit(stamp), visit(flatten);
    visit(offset), visit(composition), visit(blend_a), visit(blend_b);
    visit(blend_divisor), visit(with_origin);
}
void fields(auto& visit, Is<producer::RasterMetricsOperation> auto& aggregate) {
    auto& [images, opaque_bounds, bottom_edge_colors] = aggregate;
    visit(images), visit(opaque_bounds), visit(bottom_edge_colors);
}
void fields(auto& visit, Is<producer::RasterMetricsResult> auto& aggregate) {
    auto& [image_sizes, opaque_bounds, bottom_edge_colors] = aggregate;
    visit(image_sizes), visit(opaque_bounds), visit(bottom_edge_colors);
}
void fields(auto& visit, Is<producer::RasterOffset> auto& aggregate) {
    auto& [x, y] = aggregate;
    visit(x), visit(y);
}
void fields(auto& visit, Is<producer::RasterPackFrameResult> auto& aggregate) {
    auto& [x, y, width, height] = aggregate;
    visit(x), visit(y), visit(width), visit(height);
}
void fields(auto& visit, Is<producer::RasterPackOperation> auto& aggregate) {
    auto& [width, images, output] = aggregate;
    visit(width), visit(images), visit(output);
}
void fields(auto& visit, Is<producer::RasterPackResult> auto& aggregate) {
    auto& [path, width, height, frames] = aggregate;
    visit(path), visit(width), visit(height), visit(frames);
}
void fields(auto& visit, Is<producer::RasterScreenLayer> auto& aggregate) {
    auto& [character, palette, screen, transparent_zero, backdrop, palette_bank, edits,
           palette_copies] = aggregate;
    visit(character), visit(palette), visit(screen), visit(transparent_zero);
    visit(backdrop), visit(palette_bank), visit(edits), visit(palette_copies);
}
void fields(auto& visit, Is<producer::RasterSolidLayer> auto& aggregate) {
    auto& [palette, width, height, bank, index] = aggregate;
    visit(palette), visit(width), visit(height), visit(bank);
    visit(index);
}
void fields(auto& visit, Is<producer::RasterSourceInput> auto& aggregate) {
    auto& [bytes, rom_source] = aggregate;
    visit(bytes), visit(rom_source);
}
void fields(auto& visit, Is<producer::RasterStamp> auto& aggregate) {
    auto& [rows, interior, fill, bevels] = aggregate;
    visit(rows), visit(interior), visit(fill), visit(bevels);
}
void fields(auto& visit, Is<producer::RasterTilesLayer> auto& aggregate) {
    auto& [character, palette, first_tile, columns, rows, palette_bank] = aggregate;
    visit(character), visit(palette), visit(first_tile), visit(columns);
    visit(rows), visit(palette_bank);
}
void fields(auto& visit, Is<producer::ResdatAbsolutePaletteResult> auto& aggregate) {
    auto& [object_id, narc_id, file_id, local_bank, decoded_sha1] = aggregate;
    visit(object_id), visit(narc_id), visit(file_id), visit(local_bank);
    visit(decoded_sha1);
}
void fields(auto& visit, Is<producer::ResdatAbsolutePaletteSelection> auto& aggregate) {
    auto& [main_engine, palette_number] = aggregate;
    visit(main_engine), visit(palette_number);
}
void fields(auto& visit, Is<producer::ResdatFrameResult> auto& aggregate) {
    auto& [path, sequence_id, frame_id, cell, duration, element, scale_x, scale_y, rotation,
           translate_x, translate_y, width, height, origin_x, origin_y] = aggregate;
    visit(path), visit(sequence_id), visit(frame_id), visit(cell);
    visit(duration), visit(element), visit(scale_x), visit(scale_y);
    visit(rotation), visit(translate_x), visit(translate_y), visit(width);
    visit(height), visit(origin_x), visit(origin_y);
}
void fields(auto& visit, Is<producer::ResdatFramesOutput> auto& aggregate) {
    auto& [directory, separator, suffix, min_digits, id_base] = aggregate;
    visit(directory), visit(separator), visit(suffix), visit(min_digits);
    visit(id_base);
}
void fields(auto& visit, Is<producer::ResdatFramesResult> auto& aggregate) {
    auto& [character, palette, cell, animation, sequences, first_frame_path, lists, header_sets,
           absolute_palette] = aggregate;
    visit(character), visit(palette), visit(cell), visit(animation);
    visit(sequences), visit(first_frame_path), visit(lists), visit(header_sets);
    visit(absolute_palette);
}
void fields(auto& visit, Is<producer::ResdatHeaderSetProjection> auto& aggregate) {
    auto& [character_id, palette_id, cell_id, animation_id] = aggregate;
    visit(character_id), visit(palette_id), visit(cell_id), visit(animation_id);
}
void fields(auto& visit, Is<producer::ResdatRecordProjection> auto& aggregate) {
    auto& [object_id, narc_id, file_id, compressed, vram, bank_count] = aggregate;
    visit(object_id), visit(narc_id), visit(file_id), visit(compressed);
    visit(vram), visit(bank_count);
}
void fields(auto& visit, Is<producer::ResdatResourceRecordResult> auto& aggregate) {
    auto& [narc_id, file_id, compressed, sha1, object_id, vram, bank_count, decoded_sha1] =
        aggregate;
    visit(narc_id), visit(file_id), visit(compressed), visit(sha1);
    visit(object_id), visit(vram), visit(bank_count), visit(decoded_sha1);
}
void fields(auto& visit, Is<producer::ResdatSequenceResult> auto& aggregate) {
    auto& [sequence_id, play_mode, loop_start_frame_idx, frames] = aggregate;
    visit(sequence_id), visit(play_mode), visit(loop_start_frame_idx), visit(frames);
}
void fields(auto& visit, Is<producer::ResdatSequenceSelection> auto& aggregate) {
    auto& [sequence_id, palette_override, name] = aggregate;
    visit(sequence_id), visit(palette_override), visit(name);
}
void fields(auto& visit, Is<producer::ResdatValidateOperation> auto& aggregate) {
    auto& [lists, header, list_words, header_words, sentinel_u32, supported_transfer_modes] =
        aggregate;
    visit(lists), visit(header), visit(list_words), visit(header_words);
    visit(sentinel_u32), visit(supported_transfer_modes);
}
void fields(auto& visit, Is<producer::ResdatValidateResult> auto& aggregate) {
    auto& [list_record_counts, header_record_count] = aggregate;
    visit(list_record_counts), visit(header_record_count);
}
void fields(auto& visit, Is<producer::ScriptCommandRecord> auto& aggregate) {
    auto& [opcode, name, widths, classification, variants, feature, disposition, deferred_reason,
           deferred_note] = aggregate;
    visit(opcode), visit(name), visit(widths), visit(classification);
    visit(variants), visit(feature), visit(disposition), visit(deferred_reason);
    visit(deferred_note);
}
void fields(auto& visit, Is<producer::ScriptCommandVariant> auto& aggregate) {
    auto& [extra_widths, equal, not_equal, min, max, values, has_values] = aggregate;
    visit(extra_widths), visit(equal), visit(not_equal), visit(min);
    visit(max), visit(values), visit(has_values);
}
void fields(auto& visit, Is<producer::ScriptEventKey> auto& aggregate) {
    auto& [variable, magic] = aggregate;
    visit(variable), visit(magic);
}
void fields(auto& visit, Is<producer::ScriptMemberOperation> auto& aggregate) {
    auto& [scripts_path, command_catalog, movement_catalog, production_needs, std_script_names,
           variable_names, spawn_names, badge_keys, ribbon_fields, event_keys, member_banks,
           bundle] = aggregate;
    visit(scripts_path), visit(command_catalog), visit(movement_catalog), visit(production_needs);
    visit(std_script_names), visit(variable_names), visit(spawn_names), visit(badge_keys),
        visit(ribbon_fields);
    visit(event_keys), visit(member_banks), visit(bundle);
}
void fields(auto& visit, Is<producer::ScriptMemberResourceFacts> auto& aggregate) {
    auto& [script_index, resource_id, source_offset, instruction_count, reachable_instruction_count,
           audio_sequences, script_targets, asset_needs, unsupported, opcodes] = aggregate;
    visit(script_index), visit(resource_id), visit(source_offset), visit(instruction_count);
    visit(reachable_instruction_count), visit(audio_sequences), visit(script_targets),
        visit(asset_needs);
    visit(unsupported), visit(opcodes);
}
void fields(auto& visit, Is<producer::ScriptMemberResult> auto& aggregate) {
    auto& [member_id, generation_key, marker, resources, source_offsets, resource_facts,
           audio_sequences, script_targets, asset_needs, instruction_count,
           reachable_instruction_count, unsupported] = aggregate;
    visit(member_id), visit(generation_key), visit(marker), visit(resources);
    visit(source_offsets), visit(resource_facts), visit(audio_sequences), visit(script_targets);
    visit(asset_needs), visit(instruction_count), visit(reachable_instruction_count),
        visit(unsupported);
}
void fields(auto& visit, Is<producer::ScriptMovementRecord> auto& aggregate) {
    auto& [code, name, args] = aggregate;
    visit(code), visit(name), visit(args);
}
void fields(auto& visit, Is<producer::ScriptOpcodeCoverage> auto& aggregate) {
    auto& [opcode, name, occurrences, unsupported_occurrences] = aggregate;
    visit(opcode), visit(name), visit(occurrences), visit(unsupported_occurrences);
}
void fields(auto& visit, Is<producer::ScriptProductionNeed> auto& aggregate) {
    auto& [operation, asset_keys] = aggregate;
    visit(operation), visit(asset_keys);
}
void fields(auto& visit, Is<producer::ScriptRibbonField> auto& aggregate) {
    auto& [bit_group, bit] = aggregate;
    visit(bit_group), visit(bit);
}
void fields(auto& visit, Is<producer::ScriptSummaryOperation> auto& aggregate) {
    auto& [index, coverage] = aggregate;
    visit(index), visit(coverage);
}
void fields(auto& visit, Is<producer::ScriptSummaryResult> auto& aggregate) {
    auto& [generation_key, marker, member_ids] = aggregate;
    visit(generation_key), visit(marker), visit(member_ids);
}
void fields(auto& visit, Is<producer::ScriptUnsupported> auto& aggregate) {
    auto& [opcode, original_name, source_offset] = aggregate;
    visit(opcode), visit(original_name), visit(source_offset);
}
void fields(auto& visit, Is<producer::SelectorIdOutput> auto& aggregate) {
    auto& [directory, suffix, id_base] = aggregate;
    visit(directory), visit(suffix), visit(id_base);
}
void fields(auto& visit, Is<producer::Sha1FileOutput> auto& aggregate) {
    auto& [directory, suffix] = aggregate;
    visit(directory), visit(suffix);
}
void fields(auto& visit, Is<producer::SourceAudioSequence> auto& aggregate) {
    auto& [sequence_id, symbol, bank_id] = aggregate;
    visit(sequence_id), visit(symbol), visit(bank_id);
}
void fields(auto& visit, Is<producer::SourceCellDescriptor> auto& aggregate) {
    auto& [selector, x, z, map_header_id, altitude, land_data_member_id, area_data_member_id,
           headerless, area_type] = aggregate;
    visit(selector), visit(x), visit(z), visit(map_header_id);
    visit(altitude), visit(land_data_member_id), visit(area_data_member_id), visit(headerless);
    visit(area_type);
}
void fields(auto& visit, Is<producer::SourceCellMatrix> auto& aggregate) {
    auto& [matrix_member_id, width, height, cells, safari_variants] = aggregate;
    visit(matrix_member_id), visit(width), visit(height), visit(cells);
    visit(safari_variants);
}
void fields(auto& visit, Is<producer::SourceCellSelector> auto& aggregate) {
    auto& [matrix_member_id, index] = aggregate;
    visit(matrix_member_id), visit(index);
}
void fields(auto& visit, Is<producer::SourceExcludedMap> auto& aggregate) {
    auto& [map_id, reason] = aggregate;
    visit(map_id), visit(reason);
}
void fields(auto& visit, Is<producer::SourceFactResult> auto& aggregate) {
    auto& [role, sha1, size, file_id, member_count, values] = aggregate;
    visit(role), visit(sha1), visit(size), visit(file_id);
    visit(member_count), visit(values);
}
void fields(auto& visit, Is<producer::SourceFactSelection> auto& aggregate) {
    auto& [role, source, values, optional_values] = aggregate;
    visit(role), visit(source), visit(values), visit(optional_values);
}
void fields(auto& visit, Is<producer::SourceFactsOperation> auto& aggregate) {
    auto& [selections, max_value_bytes, trainer_table_values] = aggregate;
    visit(selections), visit(max_value_bytes), visit(trainer_table_values);
}
void fields(auto& visit, Is<producer::SourceFactsResult> auto& aggregate) {
    auto& [facts] = aggregate;
    visit(facts);
}
void fields(auto& visit, Is<producer::SourceInventory> auto& aggregate) {
    auto& [map_ids, message_bank_ids, map_data_ids, cells, cell_index, map_cells, script_member_ids,
           script_members, skipped_script_member_ids, script_generation_key, script_marker,
           script_member_schema, audio_bank_ids, audio_sequences, excluded_maps] = aggregate;
    visit(map_ids), visit(message_bank_ids), visit(map_data_ids), visit(cells);
    visit(cell_index), visit(map_cells), visit(script_member_ids), visit(script_members);
    visit(skipped_script_member_ids), visit(script_generation_key), visit(script_marker),
        visit(script_member_schema);
    visit(audio_bank_ids), visit(audio_sequences), visit(excluded_maps);
}
void fields(auto& visit, Is<producer::SourceMapCells> auto& aggregate) {
    auto& [map_id, cells] = aggregate;
    visit(map_id), visit(cells);
}
void fields(auto& visit, Is<producer::SourceMapRecord> auto& aggregate) {
    auto& [id, symbol, map_code, matrix_member_id, area_data_member_id, map_section,
           map_section_native_id, follow_mode, mom_call_intro_param, outgoing_calls,
           incoming_calls] = aggregate;
    visit(id), visit(symbol), visit(map_code), visit(matrix_member_id);
    visit(area_data_member_id), visit(map_section), visit(map_section_native_id),
        visit(follow_mode);
    visit(mom_call_intro_param), visit(outgoing_calls), visit(incoming_calls);
}
void fields(auto& visit, Is<producer::SourcePlan> auto& aggregate) {
    auto& [map_matrices_path, scripts_path, sound_path, map_catalog, message_bank_ids, map_data_ids,
           std_script_names, std_script_groups, script_member_banks, sequence_symbols,
           script_config] = aggregate;
    visit(map_matrices_path), visit(scripts_path), visit(sound_path), visit(map_catalog);
    visit(message_bank_ids), visit(map_data_ids), visit(std_script_names), visit(std_script_groups);
    visit(script_member_banks), visit(sequence_symbols), visit(script_config);
}
void fields(auto& visit, Is<producer::SourceScriptBank> auto& aggregate) {
    auto& [member_id, bank_id] = aggregate;
    visit(member_id), visit(bank_id);
}
void fields(auto& visit, Is<producer::SourceScriptConfig> auto& aggregate) {
    auto& [cache_format, index_schema, member_schema, command_catalog, std_catalog, member_banks,
           archive_symbol, archive_alias, archive_narc_id] = aggregate;
    visit(cache_format), visit(index_schema), visit(member_schema), visit(command_catalog);
    visit(std_catalog), visit(member_banks), visit(archive_symbol), visit(archive_alias);
    visit(archive_narc_id);
}
void fields(auto& visit, Is<producer::SourceScriptGroup> auto& aggregate) {
    auto& [threshold, member] = aggregate;
    visit(threshold), visit(member);
}
void fields(auto& visit, Is<producer::SourceScriptMember> auto& aggregate) {
    auto& [member_id, resources] = aggregate;
    visit(member_id), visit(resources);
}
void fields(auto& visit, Is<producer::SourceScriptName> auto& aggregate) {
    auto& [id, value] = aggregate;
    visit(id), visit(value);
}
void fields(auto& visit, Is<producer::SourceScriptResource> auto& aggregate) {
    auto& [script_index, resource_id] = aggregate;
    visit(script_index), visit(resource_id);
}
void fields(auto& visit, Is<producer::SourceSequenceSymbol> auto& aggregate) {
    auto& [sequence_id, symbol] = aggregate;
    visit(sequence_id), visit(symbol);
}
void fields(auto& visit, Is<producer::SplParticlesOperation> auto& aggregate) {
    auto& [source, textures, emitter_count, staged_shape, embed_pixels] = aggregate;
    visit(source), visit(textures), visit(emitter_count), visit(staged_shape);
    visit(embed_pixels);
}
void fields(auto& visit, Is<producer::SplParticlesResult> auto& aggregate) {
    auto& [emitters, textures, texture_paths, texture_sha1s] = aggregate;
    visit(emitters), visit(textures), visit(texture_paths), visit(texture_sha1s);
}
void fields(auto& visit, Is<producer::StarterLabSelection> auto& aggregate) {
    auto& [symbol, model_member_id, positions] = aggregate;
    visit(symbol), visit(model_member_id), visit(positions);
}
void fields(auto& visit, Is<producer::TrainersEncounterMusic> auto& aggregate) {
    auto& [default_johto, default_kanto, entries] = aggregate;
    visit(default_johto), visit(default_kanto), visit(entries);
}
void fields(auto& visit, Is<producer::TrainersEncounterMusicEntry> auto& aggregate) {
    auto& [trainer_class, johto, kanto] = aggregate;
    visit(trainer_class), visit(johto), visit(kanto);
}
void fields(auto& visit, Is<producer::TrainersLayout> auto& aggregate) {
    auto& [record_size, member_sizes, species_mask, form_shift, rival_class, ai_doubles_bit,
           member_alignment] = aggregate;
    visit(record_size), visit(member_sizes), visit(species_mask), visit(form_shift);
    visit(rival_class), visit(ai_doubles_bit), visit(member_alignment);
}
void fields(auto& visit, Is<producer::TrainersOperation> auto& aggregate) {
    auto& [trainer_data, trainer_parties, field_offsets, field_pairs, messages, version_id, layout,
           prize_rates, encounter_music, movement_types, trainer_names_bank, field_message_member,
           field_offset_size, field_pair_size, field_message_bank, item_keys, species_keys,
           move_keys, charmap_version, glyphs, text_controls, catalog, marker] = aggregate;
    visit(trainer_data), visit(trainer_parties), visit(field_offsets), visit(field_pairs);
    visit(messages), visit(version_id), visit(layout), visit(prize_rates);
    visit(encounter_music), visit(movement_types), visit(trainer_names_bank),
        visit(field_message_member);
    visit(field_offset_size), visit(field_pair_size), visit(field_message_bank), visit(item_keys);
    visit(species_keys), visit(move_keys), visit(charmap_version), visit(glyphs);
    visit(text_controls), visit(catalog), visit(marker);
}
void fields(auto& visit, Is<producer::TrainersPrizeRate> auto& aggregate) {
    auto& [trainer_class, rate] = aggregate;
    visit(trainer_class), visit(rate);
}
void fields(auto& visit, Is<producer::WorldCatalogOperation> auto& aggregate) {
    auto& [map_matrices_path, map_catalog, output] = aggregate;
    visit(map_matrices_path), visit(map_catalog), visit(output);
}

class Writer final {
  public:
    std::vector<std::byte> bytes;

    template <class T> [[nodiscard]] bool put(const T& value) {
        if constexpr (std::same_as<T, bool>) {
            byte(value ? 1U : 0U);
        } else if constexpr (std::is_enum_v<T>) {
            using Underlying = std::underlying_type_t<T>;
            if constexpr (std::is_signed_v<Underlying>) {
                const auto wide = static_cast<std::int64_t>(value);
                varint((static_cast<std::uint64_t>(wide) << 1U) ^
                       static_cast<std::uint64_t>(wide >> 63));
            } else {
                varint(static_cast<std::uint64_t>(value));
            }
        } else if constexpr (std::unsigned_integral<T>) {
            varint(static_cast<std::uint64_t>(value));
        } else if constexpr (std::signed_integral<T>) {
            const auto wide = static_cast<std::int64_t>(value);
            varint((static_cast<std::uint64_t>(wide) << 1U) ^
                   static_cast<std::uint64_t>(wide >> 63));
        } else if constexpr (std::same_as<T, double>) {
            number(value);
        } else if constexpr (std::same_as<T, float>) {
            number(static_cast<double>(value));
        } else if constexpr (std::same_as<T, std::string>) {
            string(value);
        } else if constexpr (is_optional<T>) {
            byte(value ? 1U : 0U);
            return !value || put(*value);
        } else if constexpr (is_vector<T>) {
            varint(static_cast<std::uint64_t>(value.size()));
            if constexpr (std::same_as<typename T::value_type, bool>) {
                for (const bool item : value)
                    if (!put(item))
                        return false;
            } else {
                for (const auto& item : value)
                    if (!put(item))
                        return false;
            }
        } else if constexpr (is_array<T>) {
            for (const auto& item : value)
                if (!put(item))
                    return false;
        } else if constexpr (is_map<T>) {
            varint(static_cast<std::uint64_t>(value.size()));
            for (const auto& [key, mapped] : value) {
                if (!put(key) || !put(mapped))
                    return false;
            }
        } else if constexpr (is_pair<T>) {
            return put(value.first) && put(value.second);
        } else if constexpr (is_variant<T>) {
            varint(static_cast<std::uint64_t>(value.index()));
            return std::visit([&](const auto& item) { return put(item); }, value);
        } else if constexpr (std::same_as<T, LiteralValue>) {
            return put(value.value);
        } else if constexpr (std::same_as<T, LiteralValue::TableOwner>) {
            if (value == nullptr || depth_ >= maximum_depth)
                return false;
            ++depth_;
            const bool ok = put(value->entries);
            --depth_;
            return ok;
        } else {
            bool ok = true;
            auto visit = [&](const auto& field) { ok = ok && put(field); };
            fields(visit, value);
            return ok;
        }
        return true;
    }

  private:
    std::unordered_map<std::string, std::uint64_t> strings_;
    std::uint32_t depth_ = 0;

    void byte(unsigned value) { bytes.push_back(static_cast<std::byte>(value)); }
    void varint(std::uint64_t value) {
        for (; value > 127U; value >>= 7U)
            byte(static_cast<unsigned>(value & 127U) | 128U);
        byte(static_cast<unsigned>(value));
    }
    void string(const std::string& value) {
        const auto [known, fresh] = strings_.try_emplace(value, strings_.size() + 1);
        varint(fresh ? 0U : known->second);
        if (fresh) {
            varint(static_cast<std::uint64_t>(value.size()));
            const auto raw = std::as_bytes(std::span(value));
            bytes.insert(bytes.end(), raw.begin(), raw.end());
        }
    }
    void number(double value) {
        if (value >= 0 && value < 1e15 && !std::signbit(value) && value == std::floor(value)) {
            byte(1U);
            varint(static_cast<std::uint64_t>(value));
            return;
        }
        byte(0U);
        const auto bits = std::bit_cast<std::uint64_t>(value);
        for (unsigned shift = 0; shift < 64U; shift += 8U)
            byte(static_cast<unsigned>((bits >> shift) & 255U));
    }
};

class Reader final {
  public:
    explicit Reader(std::span<const std::byte> bytes) : bytes_(bytes) {}
    [[nodiscard]] bool done() const { return bytes_.empty(); }
    [[nodiscard]] std::size_t remaining() const noexcept { return bytes_.size(); }

    template <class T> [[nodiscard]] bool take(T& value) {
        std::uint64_t raw = 0;
        if constexpr (std::same_as<T, bool>) {
            std::uint8_t flag = 0;
            return byte(flag) && flag <= 1U && ((value = flag == 1U), true);
        } else if constexpr (std::is_enum_v<T>) {
            using Underlying = std::underlying_type_t<T>;
            if constexpr (std::is_signed_v<Underlying>) {
                if (!varint(raw))
                    return false;
                const auto wide = static_cast<std::int64_t>((raw >> 1U) ^ (~(raw & 1U) + 1U));
                return std::in_range<Underlying>(wide) &&
                       ((value = static_cast<T>(static_cast<Underlying>(wide))), true);
            }
            return varint(raw) && std::in_range<Underlying>(raw) &&
                   ((value = static_cast<T>(static_cast<Underlying>(raw))), true);
        } else if constexpr (std::unsigned_integral<T>) {
            return varint(raw) && std::in_range<T>(raw) && ((value = static_cast<T>(raw)), true);
        } else if constexpr (std::signed_integral<T>) {
            if (!varint(raw))
                return false;
            const auto wide = static_cast<std::int64_t>((raw >> 1U) ^ (~(raw & 1U) + 1U));
            return std::in_range<T>(wide) && ((value = static_cast<T>(wide)), true);
        } else if constexpr (std::same_as<T, double>) {
            return number(value);
        } else if constexpr (std::same_as<T, float>) {
            double wide = 0;
            return number(wide) &&
                   ((value = static_cast<float>(wide)), static_cast<double>(value) == wide);
        } else if constexpr (std::same_as<T, std::string>) {
            return string(value);
        } else if constexpr (is_optional<T>) {
            bool present = false;
            return take(present) && (!present || take(value.emplace()));
        } else if constexpr (is_vector<T>) {
            if (!varint(raw) || raw > bytes_.size())
                return false;
            value.clear();
            if constexpr (std::same_as<typename T::value_type, bool>) {
                for (std::uint64_t index = 0; index < raw; ++index) {
                    bool item = false;
                    if (!take(item))
                        return false;
                    value.push_back(item);
                }
            } else {
                value.reserve(static_cast<std::size_t>(raw));
                for (std::uint64_t index = 0; index < raw; ++index)
                    if (!take(value.emplace_back()))
                        return false;
            }
            return true;
        } else if constexpr (is_array<T>) {
            for (auto& item : value)
                if (!take(item))
                    return false;
            return true;
        } else if constexpr (is_map<T>) {
            if (!varint(raw) || raw > bytes_.size())
                return false;
            value.clear();
            for (std::uint64_t index = 0; index < raw; ++index) {
                typename T::mapped_type mapped{};
                typename T::key_type key{};
                if (!take(key) || !take(mapped))
                    return false;
                value.emplace(std::move(key), std::move(mapped));
            }
            return true;
        } else if constexpr (is_pair<T>) {
            return take(value.first) && take(value.second);
        } else if constexpr (is_variant<T>) {
            return varint(raw) &&
                   alternative(value, raw, std::make_index_sequence<std::variant_size_v<T>>{});
        } else if constexpr (std::same_as<T, LiteralValue>) {
            return take(value.value);
        } else if constexpr (std::same_as<T, LiteralValue::TableOwner>) {
            if (depth_ >= maximum_depth)
                return false;
            auto table = std::make_shared<LiteralValue::Table>();
            ++depth_;
            const bool ok = take(table->entries);
            --depth_;
            value = std::move(table);
            return ok;
        } else {
            bool ok = true;
            auto visit = [&](auto& field) { ok = ok && take(field); };
            fields(visit, value);
            return ok;
        }
    }

  private:
    std::span<const std::byte> bytes_;
    std::vector<std::string> strings_;
    std::uint32_t depth_ = 0;

    [[nodiscard]] bool byte(std::uint8_t& value) {
        if (bytes_.empty())
            return false;
        value = std::to_integer<std::uint8_t>(bytes_.front());
        bytes_ = bytes_.subspan(1);
        return true;
    }
    [[nodiscard]] bool varint(std::uint64_t& value) {
        value = 0;
        for (unsigned shift = 0; shift < 64U; shift += 7U) {
            std::uint8_t part = 0;
            if (!byte(part) || (shift == 63U && part > 1U))
                return false;
            value |= static_cast<std::uint64_t>(part & 127U) << shift;
            if (part < 128U)
                return true;
        }
        return false;
    }
    [[nodiscard]] bool string(std::string& value) {
        std::uint64_t reference = 0;
        if (!varint(reference))
            return false;
        if (reference != 0) {
            if (reference > strings_.size())
                return false;
            value = strings_[static_cast<std::size_t>(reference - 1)];
            return true;
        }
        std::uint64_t size = 0;
        if (!varint(size) || size > bytes_.size())
            return false;
        value.assign(reinterpret_cast<const char*>(bytes_.data()), static_cast<std::size_t>(size));
        bytes_ = bytes_.subspan(static_cast<std::size_t>(size));
        strings_.push_back(value);
        return true;
    }
    [[nodiscard]] bool number(double& value) {
        std::uint8_t form = 0;
        std::uint64_t bits = 0;
        if (!byte(form) || form > 1U)
            return false;
        if (form == 1U)
            return varint(bits) && bits < 1'000'000'000'000'000U &&
                   ((value = static_cast<double>(bits)), true);
        for (unsigned shift = 0; shift < 64U; shift += 8U) {
            std::uint8_t part = 0;
            if (!byte(part))
                return false;
            bits |= static_cast<std::uint64_t>(part) << shift;
        }
        value = std::bit_cast<double>(bits);
        return true;
    }
    template <class V, std::size_t... Index>
    [[nodiscard]] bool alternative(V& value, std::uint64_t chosen, std::index_sequence<Index...>) {
        bool ok = false;
        static_cast<void>(
            ((chosen == Index && ((ok = take(value.template emplace<Index>())), true)) || ...));
        return ok;
    }
};

Error malformed() { return Error{ErrorCode::codec, "snapshot result block is invalid"}; }

std::span<const std::byte> packed_span(const EncodedResultBlock& block) noexcept {
    if (block.owner == nullptr || block.offset > block.owner->size() ||
        block.packed_size > block.owner->size() - block.offset)
        return {};
    return block.owner->bytes().subspan(static_cast<std::size_t>(block.offset),
                                        static_cast<std::size_t>(block.packed_size));
}

Result<std::vector<std::byte>> inflate_block(std::span<const std::byte> packed,
                                             std::uint64_t expected_size) {
    if (expected_size > std::numeric_limits<std::size_t>::max())
        return Result<std::vector<std::byte>>::failure(malformed());
    try {
        auto inflated = codec::inflate_exact(packed, static_cast<std::size_t>(expected_size));
        if (!inflated)
            return Result<std::vector<std::byte>>::failure(inflated.error());
        return Result<std::vector<std::byte>>::success(std::move(inflated).value());
    } catch (const std::bad_alloc&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "snapshot result block is too large to inflate"});
    } catch (const std::length_error&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "snapshot result block is too large to inflate"});
    }
}

} // namespace

Result<std::vector<std::byte>> encode_operation_result(const producer::OperationResult& result) {
    Writer writer;
    if (!writer.put(result))
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::codec, "snapshot result cannot be encoded"});
    return Result<std::vector<std::byte>>::success(std::move(writer.bytes));
}

Result<producer::OperationResult> decode_operation_result(std::span<const std::byte> bytes) {
    Reader reader{bytes};
    producer::OperationResult result;
    if (!reader.take(result) || !reader.done())
        return Result<producer::OperationResult>::failure(malformed());
    return Result<producer::OperationResult>::success(std::move(result));
}

Result<EncodedResultBlock> encode_result_block(const producer::OperationResult& result) {
    auto encoded = encode_operation_result(result);
    if (!encoded)
        return Result<EncodedResultBlock>::failure(encoded.error());
    const std::vector<std::byte>& plain = encoded.value();
    auto compressed = codec::try_deflate_smaller(plain, plain.size());
    if (!compressed)
        return Result<EncodedResultBlock>::failure(compressed.error());
    const std::span<const std::byte> packed = compressed.value()
                                                  ? std::span<const std::byte>(*compressed.value())
                                                  : std::span<const std::byte>(plain);
    const std::uint32_t method = compressed.value() ? 8U : 0U;
    auto created = BufferBuilder::create(packed.size());
    if (!created)
        return Result<EncodedResultBlock>::failure(created.error());
    auto builder = std::move(created).value();
    if (auto appended = builder.append(packed); !appended)
        return Result<EncodedResultBlock>::failure(appended.error());
    auto sealed = std::move(builder).seal();
    if (!sealed)
        return Result<EncodedResultBlock>::failure(sealed.error());
    EncodedResultBlock block;
    block.owner = std::move(sealed).value();
    block.offset = 0;
    block.packed_size = packed.size();
    block.size = plain.size();
    block.packed_crc32 = codec::crc32(packed);
    block.method = method;
    block.type_index = static_cast<std::uint32_t>(result.index());
    return Result<EncodedResultBlock>::success(std::move(block));
}

Result<producer::OperationResult> decode_result_block(const EncodedResultBlock& block) {
    const auto packed = packed_span(block);
    if (packed.size() != block.packed_size || codec::crc32(packed) != block.packed_crc32)
        return Result<producer::OperationResult>::failure(malformed());
    std::vector<std::byte> plain;
    if (block.method == 8U) {
        auto inflated = inflate_block(packed, block.size);
        if (!inflated)
            return Result<producer::OperationResult>::failure(inflated.error());
        plain = std::move(inflated).value();
    } else if (block.method == 0U) {
        if (block.size != block.packed_size)
            return Result<producer::OperationResult>::failure(malformed());
        plain.assign(packed.begin(), packed.end());
    } else {
        return Result<producer::OperationResult>::failure(malformed());
    }
    auto decoded = decode_operation_result(plain);
    if (!decoded)
        return decoded;
    if (static_cast<std::uint32_t>(decoded.value().index()) != block.type_index)
        return Result<producer::OperationResult>::failure(malformed());
    return decoded;
}

} // namespace portemon::runtime::storage::snapshot_detail
