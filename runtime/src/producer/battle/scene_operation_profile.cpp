// Battle-scene profile validation and hashing arms.
#include "runtime/src/producer/battle/scene_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {
namespace {

void hash_raster_source(codec::Sha256& producer_context, const RasterSourceInput& source) {
    producer_context.update_u64(source.bytes ? 0U : 1U);
    if (source.bytes)
        producer_context.update_bytes(source.bytes->bytes());
    else {
        producer_context.update_string(source.rom_source->path);
        producer_context.update_u64(source.rom_source->member_id ? 1U : 0U);
        if (source.rom_source->member_id)
            producer_context.update_u64(*source.rom_source->member_id);
        producer_context.update_u64(static_cast<std::uint64_t>(source.rom_source->lz10_mode));
    }
}

void hash_key_output(codec::Sha256& producer_context, const SelectorIdOutput& output) {
    producer_context.update_string(output.directory);
    producer_context.update_string(output.suffix);
    producer_context.update_u64(output.id_base);
}

} // namespace

bool valid_battle_scene_configuration(const BattleSceneOperation& configuration) {
    const auto valid_source = [](const RasterSourceInput& source) {
        return valid_raster_source(source);
    };
    if (!valid_source(configuration.lower) || !valid_source(configuration.scene) ||
        !valid_source(configuration.particles) || configuration.lower_archive != "NARC_a_0_0_7" ||
        configuration.scene_archive != "NARC_a_0_0_8" ||
        configuration.particle_archive != "NARC_a_0_2_9" || configuration.scene_schema.empty() ||
        configuration.backgrounds.empty() || configuration.terrains.empty() ||
        configuration.times.size() != 3U || configuration.encounter_particles.empty() ||
        configuration.encounter_start_ticks.empty())
        return false;
    for (const BattleSceneBackground& background : configuration.backgrounds) {
        if (background.key.empty() || background.base_palette_members.size() != 3U)
            return false;
    }
    for (const BattleSceneEncounter& encounter : configuration.encounter_particles) {
        if (encounter.terrain.empty() || encounter.sets.empty() ||
            encounter.sets.size() != configuration.encounter_start_ticks.size())
            return false;
        for (const BattleSceneEncounterSet& set : encounter.sets)
            if (set.emitter_count == 0U)
                return false;
    }
    return true;
}

void hash_battle_scene_configuration(codec::Sha256& producer_context,
                                     const BattleSceneOperation& configuration) {
    hash_raster_source(producer_context, configuration.lower);
    hash_raster_source(producer_context, configuration.scene);
    hash_raster_source(producer_context, configuration.particles);
    producer_context.update_string(configuration.lower_archive);
    producer_context.update_string(configuration.scene_archive);
    producer_context.update_string(configuration.particle_archive);
    producer_context.update_string(configuration.scene_schema);
    producer_context.update_u64(configuration.backgrounds.size());
    for (const BattleSceneBackground& background : configuration.backgrounds) {
        producer_context.update_string(background.key);
        producer_context.update_u64(background.id);
        producer_context.update_u64(background.base_char_member);
        producer_context.update_u64(background.base_palette_members.size());
        for (const std::uint32_t member : background.base_palette_members)
            producer_context.update_u64(member);
        producer_context.update_u64(background.lower_base_palette_member);
    }
    producer_context.update_u64(configuration.outdoor_backgrounds);
    producer_context.update_u64(configuration.times.size());
    for (const std::string& time : configuration.times)
        producer_context.update_string(time);
    producer_context.update_u64(configuration.terrains.size());
    for (const BattleSceneTerrain& terrain : configuration.terrains) {
        producer_context.update_string(terrain.key);
        producer_context.update_u64(terrain.type0);
        producer_context.update_u64(terrain.type1);
        producer_context.update_u64(terrain.day);
        producer_context.update_u64(terrain.evening);
        producer_context.update_u64(terrain.night);
        producer_context.update_u64(terrain.player_char);
        producer_context.update_u64(terrain.foe_char);
    }
    producer_context.update_u64(configuration.roles.lower_palette);
    producer_context.update_u64(configuration.roles.lower_obj_palette);
    producer_context.update_u64(configuration.roles.cursor_palette);
    producer_context.update_u64(configuration.roles.hud_palette);
    producer_context.update_u64(configuration.roles.backdrop_screen);
    producer_context.update_u64(configuration.roles.terrain_cells0);
    producer_context.update_u64(configuration.roles.terrain_anim0);
    producer_context.update_u64(configuration.roles.terrain_cells1);
    producer_context.update_u64(configuration.roles.terrain_anim1);
    producer_context.update_u64(configuration.terrain_palette_base);
    producer_context.update_u64(configuration.hud_palette_base);
    producer_context.update_u64(configuration.hud_auxiliary_palette_base);
    producer_context.update_u64(configuration.safari_hud_palette_base);
    producer_context.update_u64(configuration.encounter_particles.size());
    for (const BattleSceneEncounter& encounter : configuration.encounter_particles) {
        producer_context.update_string(encounter.terrain);
        producer_context.update_u64(encounter.sets.size());
        for (const BattleSceneEncounterSet& set : encounter.sets) {
            producer_context.update_u64(set.member);
            producer_context.update_u64(set.emitter_count);
        }
    }
    producer_context.update_u64(configuration.encounter_start_ticks.size());
    for (const std::uint32_t tick : configuration.encounter_start_ticks)
        producer_context.update_u64(tick);
    hash_key_output(producer_context, configuration.images);
    hash_key_output(producer_context, configuration.source_indices);
    hash_key_output(producer_context, configuration.characters);
    hash_key_output(producer_context, configuration.maps);
    hash_key_output(producer_context, configuration.palettes);
    hash_key_output(producer_context, configuration.native_palettes);
    hash_key_output(producer_context, configuration.provenance);
}

} // namespace portemon::runtime::producer::operation_detail
