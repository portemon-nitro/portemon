// Battle-effect profile validation and hashing arms.
#include "runtime/src/producer/battle/effect_operation.hpp"

#include "runtime/src/codec/hash.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_battle_effect_configuration(const BattleEffectOperation& configuration) {
    if (configuration.archive_paths.empty() || configuration.archive_paths.size() > 32U ||
        (configuration.version_id != "heartgold" && configuration.version_id != "soulsilver") ||
        configuration.effect_schema.empty() ||
        configuration.resources.directory != "data/generated/battle/resources/" ||
        configuration.resources.suffix != ".lua")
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

void hash_battle_effect_configuration(codec::Sha256& producer_context,
                                      const BattleEffectOperation& configuration) {
    producer_context.update_u64(configuration.archive_paths.size());
    for (const BattleEffectArchivePath& entry : configuration.archive_paths) {
        producer_context.update_string(entry.symbol);
        producer_context.update_string(entry.path);
    }
    producer_context.update_string(configuration.version_id);
    producer_context.update_string(configuration.effect_schema);
    producer_context.update_string(configuration.resources.directory);
    producer_context.update_string(configuration.resources.suffix);
    producer_context.update_u64(configuration.resources.id_base);
}

} // namespace portemon::runtime::producer::operation_detail
