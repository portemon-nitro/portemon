// Shared helpers and resolver/lowering interfaces for the closed
// battle-effect compile. Instructions and source selections travel as
// literal tables mirroring the Lua oracle shapes exactly.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace portemon::runtime::producer::operation_detail::effect_detail {

using Literal = LiteralValue;

// Lua-passed animation source tables (the decoded effectSources
// parameter of hgss.battle_effect), keyed BAS.*/BPS.*/MON./SNDSEQ./UP.*.
[[nodiscard]] const Literal* source_table(const Literal& sources, const char* name);

[[nodiscard]] const Literal* lit_get(const Literal& table, const char* name);
[[nodiscard]] const Literal* lit_idx(const Literal& table, std::int64_t index);
[[nodiscard]] bool lit_is_table(const Literal& value);
[[nodiscard]] std::optional<std::string> lit_string(const Literal* value);
[[nodiscard]] std::optional<double> lit_number(const Literal* value);
[[nodiscard]] std::optional<std::int64_t> lit_int(const Literal* value);
[[nodiscard]] std::size_t lit_array_size(const Literal& value);
[[nodiscard]] std::size_t lit_entry_count(const Literal& value);
[[nodiscard]] Literal lit_set(const Literal& table, const char* name, Literal value);
[[nodiscard]] std::int32_t signed16_of(std::uint32_t value);
[[nodiscard]] std::int32_t signed32_of(std::uint32_t value);
[[nodiscard]] std::int32_t signed8_of(std::uint32_t value);

struct Resolution final {
    bool resolved = false;
    Literal value;
    std::string reason;
};

[[nodiscard]] Resolution resolve_selection(const Literal& sources, const std::string& role,
                                           const std::vector<std::uint32_t>& operands);
[[nodiscard]] Resolution resolve_callback_plan(const Literal& sources,
                                               const std::vector<std::uint32_t>& operands);
[[nodiscard]] Resolution resolve_particle_action(const Literal& sources, std::uint32_t opcode,
                                                 const std::vector<std::uint32_t>& operands);
[[nodiscard]] Resolution
resolve_configured_sprite(const Literal& sources, std::int64_t selector,
                          const std::vector<std::uint32_t>& parameter_words);
[[nodiscard]] std::optional<std::string> handler_label(const Literal& sources,
                                                       std::uint32_t opcode);
[[nodiscard]] const Literal* source_input(const Literal& sources, std::uint32_t opcode);
[[nodiscard]] bool is_source_noop(std::uint32_t opcode);
// True for the character slots that install as raw BG3 tile planes instead of
// uploaded textures.
[[nodiscard]] bool is_tile_plane_slot(const std::string& role, const std::string& slot);
[[nodiscard]] std::optional<std::string> resolve_task_kind(const Literal& sources,
                                                           std::int64_t selector);
[[nodiscard]] std::optional<std::string> resolve_update_kind(const Literal& sources,
                                                             std::int64_t selector);
[[nodiscard]] std::string resolve_sprite_effect_mode(const Literal& sources,
                                                     std::uint32_t selector);
[[nodiscard]] std::optional<std::string> resolve_particle_resource(const Literal& sources,
                                                                   std::uint32_t member_id);
[[nodiscard]] const Literal* resolve_particle_source(const Literal& sources,
                                                     const std::string& resource_key);
[[nodiscard]] std::optional<std::string> resolve_battler_position(const Literal& sources,
                                                                  std::uint32_t index);

struct EffectRoute final {
    std::string kind;
    std::uint32_t move_id = 0;
    std::uint32_t animation_category = 0;
    std::string archive_symbol;
    std::uint32_t member_id = 0;
};

[[nodiscard]] std::optional<EffectRoute> resolve_route(const Literal& sources,
                                                       const std::string& effect_key);
[[nodiscard]] bool effect_key_shape_valid(const std::string& effect_key);

struct LoweredProgram final {
    std::vector<Literal> instructions;
    std::vector<std::uint32_t> source_offsets;
    std::vector<std::string> task_kinds;
};

using SourceResolver =
    std::function<Resolution(const std::string&, const std::vector<std::uint32_t>&)>;

// The closed stream lowering (BattleAnimationCompiler.compile over the
// resolved source-input callback).
[[nodiscard]] Result<LoweredProgram> lower_stream(const Literal& sources, const std::string& key,
                                                  const std::vector<std::byte>& stream,
                                                  const SourceResolver& resolve_source_input);

} // namespace portemon::runtime::producer::operation_detail::effect_detail
