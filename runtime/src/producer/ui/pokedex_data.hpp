// Checked Pokedex semantic data catalog assembly for the closed
// hgss.pokedex_data operation. Mirrors the data scope of
// romdump/src/digest/ui/PokedexCatalogCompiler.lua: dex source tables
// (measures, orders, slider, habitats, inverse, portrait heights)
// decode and normalize through the supplied selections, species and
// form joins read the typed mon-catalog facts, and the catalog,
// provenance, marker and compact Pokedex projection stay deep-equal
// to the Lua oracle. Presentation pages and images are not this
// owner's concern.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <map>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::producer::pokedex_data {

struct SpeciesFacts final {
    std::uint32_t native_id = 0;
    std::uint8_t gender_ratio = 0;
    std::vector<std::uint32_t> form_ids;
};

struct ArchiveInput final {
    std::string path;
    std::string sha1;
    std::uint32_t member_count = 0;
};

struct Archives final {
    std::span<const std::vector<std::byte>> measures_base;
    std::span<const std::vector<std::byte>> measures_origin;
    std::span<const std::vector<std::byte>> slider;
    std::span<const std::vector<std::byte>> habitat;
    std::span<const std::vector<std::byte>> johto_inverse;
    std::span<const std::vector<std::byte>> portrait_y;
    std::span<const std::vector<std::byte>> portrait_y_alt;
};

struct Artifacts final {
    LiteralValue catalog;
    LiteralValue provenance;
    std::string marker;
    PokedexResult projection;
};

[[nodiscard]] Result<Artifacts> assemble_catalog(const PokedexDataOperation& operation,
                                                 const Archives& archives,
                                                 const std::vector<ArchiveInput>& inputs,
                                                 const std::map<std::string, SpeciesFacts>& species,
                                                 std::string_view rom_sha1);

} // namespace portemon::runtime::producer::pokedex_data
