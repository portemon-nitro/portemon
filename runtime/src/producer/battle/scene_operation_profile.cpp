// Battle-scene profile validation.
#include "runtime/src/producer/battle/scene_operation.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_battle_scene_configuration(const BattleSceneOperation& configuration) {
    const auto valid_source = [](const RasterSourceInput& source) {
        return valid_raster_source(source);
    };
    if (!valid_source(configuration.lower) || !valid_source(configuration.scene) ||
        !valid_source(configuration.particles) || configuration.lower_archive.empty() ||
        configuration.scene_archive.empty() || configuration.particle_archive.empty() ||
        configuration.scene_schema.empty() || configuration.backgrounds.empty() ||
        configuration.terrains.empty() || configuration.times.size() != 3U ||
        configuration.encounter_particles.empty() || configuration.encounter_start_ticks.empty())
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

} // namespace portemon::runtime::producer::operation_detail
