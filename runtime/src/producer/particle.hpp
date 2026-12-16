// Normalized SPL particle compiler for producer operations.
// Mirrors romdump/src/digest/particle/SplEmitterCompiler.lua: one SPL
// member becomes per-emitter emission records plus staged texture art.
// Texture pixels decode through the shared Nitro GX texel owner; any
// emitter feature outside the observed set fails with emitter context
// instead of silently dropping an effect.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::particle {

struct CompiledParticles final {
    LiteralValue emitters;
    LiteralValue textures;
    // Staged texture raster bytes by cache path (canonical G4IM).
    std::vector<std::pair<std::string, std::string>> files;
};

// Compile one SPL member into normalized emitter records plus staged
// texture art. `texture_path` names the output path of a staged texture
// image by texture id; `emitter_count` is the required retail emitter
// count. The returned literal values carry the exact generated-record
// shape the Lua oracle stages.
[[nodiscard]] Result<CompiledParticles>
compile(std::span<const std::byte> member, std::uint32_t emitter_count,
        const std::function<std::string(std::uint32_t)>& texture_path);

// Staged-shape variant: texture records carry the predecessor
// SplEmitterCompiler staged fields (format + texel/palette source hash)
// beside the staged image, matching the hatch presentation oracle.
[[nodiscard]] Result<CompiledParticles>
compile_staged(std::span<const std::byte> member, std::uint32_t emitter_count,
               const std::function<std::string(std::uint32_t)>& texture_path);

// Embedded-pixel variant backing transition resource payloads: texture
// records carry format, source hash, and raw RGBA pixels instead of staged
// image paths, matching SplEmitterCompiler embedPixels mode. No emitter
// count is required.
[[nodiscard]] Result<CompiledParticles> compile_embedded(std::span<const std::byte> member);

} // namespace portemon::runtime::producer::particle
