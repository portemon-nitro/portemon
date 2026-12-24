// Battle-effect profile validation.
#include "runtime/src/producer/battle/effect_operation.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_battle_effect_configuration(const BattleEffectOperation& configuration) {
    if (configuration.archive_paths.empty() || configuration.archive_paths.size() > 32U ||
        configuration.version_id.empty() || configuration.effect_schema.empty() ||
        !valid_generated_file_path(configuration.resources.directory + "0" +
                                   configuration.resources.suffix))
        return false;
    for (std::size_t index = 0; index < configuration.archive_paths.size(); ++index) {
        const BattleEffectArchivePath& entry = configuration.archive_paths[index];
        if (entry.symbol.empty() || !valid_rom_file_path(entry.path))
            return false;
        if (index > 0U && configuration.archive_paths[index - 1U].symbol >= entry.symbol)
            return false;
    }
    return true;
}

} // namespace portemon::runtime::producer::operation_detail
