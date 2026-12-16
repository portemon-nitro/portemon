// Field-actor visuals profile validation and hashing arms.
#include "runtime/src/producer/field/actors_operation.hpp"

#include "runtime/src/codec/hash.hpp"

#include <bit>
#include <set>

namespace portemon::runtime::producer::operation_detail {
namespace {

bool strictly_ascending(const std::vector<std::uint32_t>& values) {
    for (std::size_t index = 1; index < values.size(); ++index)
        if (values[index - 1U] >= values[index])
            return false;
    return true;
}

} // namespace

bool valid_field_actor_visuals_configuration(const FieldActorVisualsOperation& configuration) {
    const auto archive_valid = [](const FieldActorArchiveInfo& info) {
        return !info.symbol.empty() && !info.alias.empty();
    };
    return (configuration.overlay_cpu == "arm9" || configuration.overlay_cpu == "arm7") &&
           valid_rom_file_path(configuration.models_path) &&
           valid_rom_file_path(configuration.statics_path) &&
           valid_rom_file_path(configuration.follower_params_path) &&
           valid_rom_file_path(configuration.zone_events_path) &&
           archive_valid(configuration.models_info) && archive_valid(configuration.statics_info) &&
           archive_valid(configuration.follower_params_info) &&
           !configuration.cache_format.empty() && !configuration.map_catalog_version.empty() &&
           !configuration.visual_schema.empty() && !configuration.index_schema.empty() &&
           !configuration.provenance_schema.empty() && !configuration.provenance_repo.empty() &&
           (configuration.rom_version_id == "heartgold" ||
            configuration.rom_version_id == "soulsilver") &&
           configuration.graphics_address != 0U && configuration.expected_record_count > 0U &&
           configuration.expected_record_count <= 4096U && configuration.descriptor_count > 0U &&
           configuration.descriptor_count <= 256U && configuration.effect_flags_count > 0U &&
           configuration.static_table_count <= 4096U &&
           configuration.variable_first <= configuration.variable_last &&
           configuration.direction_order.size() == 4U && !configuration.billboard_mode.empty() &&
           configuration.source_units_per_tile > 0U && !configuration.idle_modes.empty() &&
           !configuration.gesture_groups.empty() && !configuration.legend_bird_keys.empty() &&
           configuration.facing_shifts_large.size() == 4U &&
           configuration.facing_shifts_standard.size() == 4U && !configuration.avatars.empty() &&
           !configuration.apricorn_tree_pairs.empty() &&
           !configuration.apricorn_fruit_pairs.empty() && !configuration.param_indexes.empty() &&
           strictly_ascending(configuration.param_indexes) &&
           !configuration.map_event_member_ids.empty() &&
           valid_generated_file_path(configuration.visuals_output.directory + "0" +
                                     configuration.visuals_output.suffix) &&
           valid_generated_file_path(configuration.atlases_output.directory + "0" +
                                     configuration.atlases_output.suffix);
}

void hash_field_actor_visuals_configuration(codec::Sha256& producer_context,
                                            const FieldActorVisualsOperation& configuration) {
    const auto hash_archive_info = [&producer_context](const FieldActorArchiveInfo& info) {
        producer_context.update_string(info.symbol);
        producer_context.update_string(info.alias);
        producer_context.update_u64(info.narc_id);
    };
    const auto hash_u32_list = [&producer_context](const std::vector<std::uint32_t>& values) {
        producer_context.update_u64(values.size());
        for (const std::uint32_t value : values)
            producer_context.update_u64(value);
    };
    const auto hash_double = [&producer_context](double value) {
        producer_context.update_u64(static_cast<std::uint64_t>(std::bit_cast<std::int64_t>(value)));
    };
    producer_context.update_string(configuration.overlay_cpu);
    producer_context.update_u64(configuration.overlay_id);
    producer_context.update_string(configuration.models_path);
    producer_context.update_string(configuration.statics_path);
    producer_context.update_string(configuration.follower_params_path);
    producer_context.update_string(configuration.zone_events_path);
    hash_archive_info(configuration.models_info);
    hash_archive_info(configuration.statics_info);
    hash_archive_info(configuration.follower_params_info);
    for (const std::uint32_t value : {configuration.graphics_address,
                                      configuration.expected_record_count,
                                      configuration.expected_terminator_offset,
                                      configuration.descriptors_address,
                                      configuration.descriptor_count,
                                      configuration.model_keys_address,
                                      configuration.timeline_keys_address,
                                      configuration.effect_flags_address,
                                      configuration.effect_flags_count,
                                      configuration.static_descriptor,
                                      configuration.static_table_address,
                                      configuration.static_table_count,
                                      configuration.reflection_member_id,
                                      configuration.large_reflection_member_id,
                                      configuration.no_visual_sprite_id,
                                      configuration.variable_first,
                                      configuration.variable_last,
                                      configuration.manifest_schema,
                                      configuration.large_model_key,
                                      configuration.follower_sprite_base,
                                      configuration.follower_visual_base,
                                      configuration.apricorn_depleted_tree_sprite_id,
                                      configuration.variable_base,
                                      configuration.source_units_per_tile})
        producer_context.update_u64(value);
    producer_context.update_string(configuration.provenance_repo);
    producer_context.update_string(configuration.cache_format);
    producer_context.update_string(configuration.map_catalog_version);
    producer_context.update_string(configuration.visual_schema);
    producer_context.update_string(configuration.index_schema);
    producer_context.update_string(configuration.provenance_schema);
    producer_context.update_string(configuration.rom_version_id);
    producer_context.update_u64(configuration.direction_order.size());
    for (const std::string& direction : configuration.direction_order)
        producer_context.update_string(direction);
    hash_double(configuration.pivot_x);
    hash_double(configuration.pivot_y);
    hash_double(configuration.model_offset_x);
    hash_double(configuration.model_offset_y);
    hash_double(configuration.model_offset_z);
    hash_double(configuration.follower_display_offset);
    producer_context.update_string(configuration.billboard_mode);
    producer_context.update_u64(configuration.mirror_east_west ? 1U : 0U);
    hash_u32_list(configuration.avatar_sprite_ids);
    hash_u32_list(configuration.ripe_apricorn_sprite_ids);
    hash_u32_list(configuration.apricorn_selection_sprite_ids);
    hash_u32_list(configuration.map_event_member_ids);
    hash_u32_list(configuration.param_indexes);
    producer_context.update_u64(configuration.idle_modes.size());
    for (const FieldActorIdleMode& mode : configuration.idle_modes) {
        producer_context.update_u64(mode.family);
        producer_context.update_string(mode.mode);
    }
    producer_context.update_u64(configuration.legend_bird_keys.size());
    for (const std::string& key : configuration.legend_bird_keys)
        producer_context.update_string(key);
    producer_context.update_u64(configuration.gesture_groups.size());
    for (const FieldActorGestureGroup& group : configuration.gesture_groups) {
        producer_context.update_string(group.key);
        producer_context.update_u64(group.gestures.size());
        for (const FieldActorGestureBinding& binding : group.gestures) {
            producer_context.update_u64(binding.range_index);
            producer_context.update_string(binding.name);
            hash_double(binding.offset_x);
            hash_double(binding.offset_y);
            hash_double(binding.offset_z);
        }
    }
    const auto hash_shifts = [&producer_context](const std::vector<FieldActorFacingShift>& shifts) {
        producer_context.update_u64(shifts.size());
        for (const FieldActorFacingShift& shift : shifts) {
            producer_context.update_string(shift.direction);
            producer_context.update_u64(
                static_cast<std::uint64_t>(static_cast<std::int64_t>(shift.x)));
            producer_context.update_u64(
                static_cast<std::uint64_t>(static_cast<std::int64_t>(shift.z)));
        }
    };
    hash_shifts(configuration.facing_shifts_large);
    hash_shifts(configuration.facing_shifts_standard);
    producer_context.update_u64(configuration.avatars.size());
    for (const FieldActorAvatar& avatar : configuration.avatars) {
        producer_context.update_string(avatar.id);
        producer_context.update_u64(avatar.gender);
        producer_context.update_u64(avatar.states.size());
        for (const FieldActorAvatarState& state : avatar.states) {
            producer_context.update_string(state.state);
            producer_context.update_u64(state.sprite_id);
        }
    }
    const auto hash_pairs = [&producer_context](const std::vector<FieldActorApricornPair>& pairs) {
        producer_context.update_u64(pairs.size());
        for (const FieldActorApricornPair& pair : pairs) {
            producer_context.update_string(pair.key);
            producer_context.update_u64(pair.sprite_id);
        }
    };
    hash_pairs(configuration.apricorn_tree_pairs);
    hash_pairs(configuration.apricorn_fruit_pairs);
    producer_context.update_string(configuration.visuals_output.directory);
    producer_context.update_string(configuration.visuals_output.suffix);
    producer_context.update_u64(configuration.visuals_output.min_digits);
    producer_context.update_string(configuration.atlases_output.directory);
    producer_context.update_string(configuration.atlases_output.suffix);
    producer_context.update_u64(configuration.atlases_output.min_digits);
}

bool valid_field_actor_loader_visuals_configuration(
    const FieldActorLoaderVisualsOperation& configuration) {
    const auto archive_valid = [](const FieldActorArchiveInfo& info) {
        return !info.symbol.empty() && !info.alias.empty();
    };
    if (!configuration.subjects.empty()) {
        std::set<std::string> keys;
        for (const FieldActorLoaderSubject& subject : configuration.subjects) {
            if (!keys.insert(subject.key).second)
                return false;
        }
    }
    return (configuration.overlay_cpu == "arm9" || configuration.overlay_cpu == "arm7") &&
           valid_rom_file_path(configuration.models_path) &&
           valid_rom_file_path(configuration.statics_path) &&
           archive_valid(configuration.models_info) && archive_valid(configuration.statics_info) &&
           configuration.graphics_address != 0U && configuration.expected_record_count > 0U &&
           configuration.expected_record_count <= 4096U && configuration.descriptor_count > 0U &&
           configuration.descriptor_count <= 256U && configuration.effect_flags_count > 0U &&
           configuration.static_table_count <= 4096U &&
           configuration.direction_order.size() == 4U && !configuration.billboard_mode.empty() &&
           configuration.source_units_per_tile > 0U && !configuration.idle_modes.empty() &&
           configuration.facing_shifts_large.size() == 4U &&
           configuration.facing_shifts_standard.size() == 4U && !configuration.subjects.empty() &&
           valid_generated_file_path(configuration.atlases_output.directory + "key" +
                                     configuration.atlases_output.suffix);
}

void hash_field_actor_loader_visuals_configuration(
    codec::Sha256& producer_context, const FieldActorLoaderVisualsOperation& configuration) {
    const auto hash_archive_info = [&producer_context](const FieldActorArchiveInfo& info) {
        producer_context.update_string(info.symbol);
        producer_context.update_string(info.alias);
        producer_context.update_u64(info.narc_id);
    };
    const auto hash_double = [&producer_context](double value) {
        producer_context.update_u64(static_cast<std::uint64_t>(std::bit_cast<std::int64_t>(value)));
    };
    producer_context.update_string(configuration.overlay_cpu);
    producer_context.update_u64(configuration.overlay_id);
    producer_context.update_string(configuration.models_path);
    producer_context.update_string(configuration.statics_path);
    hash_archive_info(configuration.models_info);
    hash_archive_info(configuration.statics_info);
    for (const std::uint32_t value :
         {configuration.graphics_address, configuration.expected_record_count,
          configuration.expected_terminator_offset, configuration.descriptors_address,
          configuration.descriptor_count, configuration.model_keys_address,
          configuration.timeline_keys_address, configuration.effect_flags_address,
          configuration.effect_flags_count, configuration.static_descriptor,
          configuration.static_table_address, configuration.static_table_count,
          configuration.reflection_member_id, configuration.large_model_key,
          configuration.source_units_per_tile})
        producer_context.update_u64(value);
    producer_context.update_u64(configuration.direction_order.size());
    for (const std::string& direction : configuration.direction_order)
        producer_context.update_string(direction);
    hash_double(configuration.pivot_x);
    hash_double(configuration.pivot_y);
    hash_double(configuration.model_offset_x);
    hash_double(configuration.model_offset_y);
    hash_double(configuration.model_offset_z);
    hash_double(configuration.follower_display_offset);
    producer_context.update_string(configuration.billboard_mode);
    producer_context.update_u64(configuration.mirror_east_west ? 1U : 0U);
    producer_context.update_u64(configuration.idle_modes.size());
    for (const FieldActorIdleMode& mode : configuration.idle_modes) {
        producer_context.update_u64(mode.family);
        producer_context.update_string(mode.mode);
    }
    producer_context.update_u64(configuration.legend_bird_keys.size());
    for (const std::string& key : configuration.legend_bird_keys)
        producer_context.update_string(key);
    producer_context.update_u64(configuration.gesture_groups.size());
    for (const FieldActorGestureGroup& group : configuration.gesture_groups) {
        producer_context.update_string(group.key);
        producer_context.update_u64(group.gestures.size());
        for (const FieldActorGestureBinding& binding : group.gestures) {
            producer_context.update_u64(binding.range_index);
            producer_context.update_string(binding.name);
            hash_double(binding.offset_x);
            hash_double(binding.offset_y);
            hash_double(binding.offset_z);
        }
    }
    const auto hash_shifts = [&producer_context](const std::vector<FieldActorFacingShift>& shifts) {
        producer_context.update_u64(shifts.size());
        for (const FieldActorFacingShift& shift : shifts) {
            producer_context.update_string(shift.direction);
            producer_context.update_u64(
                static_cast<std::uint64_t>(static_cast<std::int64_t>(shift.x)));
            producer_context.update_u64(
                static_cast<std::uint64_t>(static_cast<std::int64_t>(shift.z)));
        }
    };
    hash_shifts(configuration.facing_shifts_large);
    hash_shifts(configuration.facing_shifts_standard);
    producer_context.update_u64(configuration.subjects.size());
    for (const FieldActorLoaderSubject& subject : configuration.subjects) {
        producer_context.update_string(subject.key);
        producer_context.update_u64(subject.sprite_id);
    }
    producer_context.update_string(configuration.atlases_output.directory);
    producer_context.update_string(configuration.atlases_output.suffix);
}

} // namespace portemon::runtime::producer::operation_detail
