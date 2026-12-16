// Checked Easy Chat semantic data catalog assembly for the closed
// hgss.easy_chat_data operation. Mirrors the data scope of
// romdump/src/digest/ui/EasyChatCompiler.lua compileData: dictionary
// word banks, template banks and interface banks decode through the
// shared message mechanics, token records reconstruct from the
// normalized word streams, species eligibility joins the supplied
// native-id map, and the catalog/provenance/marker LiteralValues stay
// deep-equal to the Lua oracle. Presentation assets and manifests are
// not this owner's concern.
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

namespace portemon::runtime::producer::easy_chat_data {

struct Artifacts final {
    // Catalog record without marker/provenance/dependencyHash fields.
    LiteralValue catalog;
    // Provenance record including dependencyHash.
    LiteralValue provenance;
    std::string marker;
};

[[nodiscard]] Result<Artifacts>
assemble_catalog(const EasyChatDataOperation& operation,
                 std::span<const std::vector<std::byte>> members, std::string_view archive_sha1,
                 const std::map<std::uint32_t, std::string>& species_by_native_id,
                 std::string_view rom_sha1);

} // namespace portemon::runtime::producer::easy_chat_data
