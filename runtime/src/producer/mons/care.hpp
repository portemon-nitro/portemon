// Checked pokemon-care catalog normalization for hgss.pokemon_care.
// Mirrors romdump/src/digest/mons/PokemonCareCatalogCompiler.lua: the PMS
// egg-species table, the personal egg-move list, the source incense pairs and
// the Frontier move-tutor inventory with per-species compatibility. Native
// species, move and item identities resolve through the supplied catalog
// rows; no offsets, member indexes or bit fields survive into the payload.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::producer::care {

struct CareMemberLists final {
    std::span<const std::byte> egg_species;
    std::span<const std::span<const std::byte>> egg_moves;
    std::span<const std::span<const std::byte>> trades;
    std::span<const std::span<const std::byte>> messages;
    std::span<const std::byte> tutor_learnsets;
};

[[nodiscard]] Result<LiteralValue> assemble_catalog(const PokemonCareOperation& operation,
                                                    const CareMemberLists& members);

} // namespace portemon::runtime::producer::care
