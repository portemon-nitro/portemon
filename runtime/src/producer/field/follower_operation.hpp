// Follower-interactions operation arm declarations and pure decoders.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

#include <cstdint>
#include <optional>
#include <span>
#include <vector>

namespace portemon::runtime::producer::follower {

struct RuleCriteria final {
    std::uint32_t held_item_class = 0;
    std::uint32_t hp_class = 0;
    std::uint32_t mood_class = 0;
    std::uint32_t friendship_class = 0;
    std::uint32_t status_class = 0;
    std::uint32_t gender_class = 0;
    std::uint32_t nature_class = 0;
    std::uint32_t leaf_class = 0;
    std::uint32_t species_class = 0;
    std::uint32_t special_sprite_class = 0;
    std::uint32_t nearby_object_class = 0;
    std::uint32_t hidden_item_class = 0;
    std::uint32_t weather_class = 0;
    std::uint32_t time_class = 0;
    std::uint32_t facing_class = 0;
    std::uint32_t type_class = 0;
    std::uint32_t pokeathlon_class = 0;
    std::uint32_t level_class = 0;
    std::uint32_t encounter_class = 0;
    std::optional<std::uint32_t> map_id = std::nullopt;
    std::optional<std::uint32_t> metatile_behavior_id = std::nullopt;
};

struct Rule final {
    std::uint32_t interaction_id = 0;
    std::uint32_t percentage = 0;
    std::optional<std::uint32_t> required_flag_id = std::nullopt;
    RuleCriteria criteria;
};

struct ProgramSound final {
    bool cry = false;
    std::uint32_t value = 0;
};

struct ProgramStep final {
    std::optional<std::uint32_t> motion_id = std::nullopt;
    std::optional<std::uint32_t> message_id = std::nullopt;
    std::optional<ProgramSound> sound = std::nullopt;
    std::uint32_t reaction_id = 0;
    std::uint32_t delay_ticks = 0;
};

struct Program final {
    std::vector<ProgramStep> steps;
    std::optional<std::pair<std::uint32_t, std::uint32_t>> continuation = std::nullopt;
    std::int32_t friendship_delta = 0;
    std::int32_t mood_delta = 0;
    std::optional<std::uint32_t> fashion_accessory_id = std::nullopt;
    std::optional<std::uint32_t> shiny_leaf_id = std::nullopt;
};

struct MotionRecord final {
    std::uint32_t facing = 0;
    std::uint32_t ticks = 0;
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;
    bool sound = false;
};

[[nodiscard]] Result<Rule> decode_rule(std::span<const std::byte> bytes,
                                       std::uint32_t expected_size);
[[nodiscard]] Result<Program> decode_program(std::span<const std::byte> bytes,
                                             std::uint32_t expected_size);
[[nodiscard]] Result<std::vector<MotionRecord>> decode_motion(std::span<const std::byte> bytes,
                                                              std::uint32_t expected_size);

struct MemberLists final {
    std::span<const std::vector<std::byte>> rules;
    std::span<const std::vector<std::byte>> programs;
    std::span<const std::vector<std::byte>> motions;
    std::span<const std::vector<std::byte>> species_classes;
    std::span<const std::vector<std::byte>> messages;
};

[[nodiscard]] Result<FollowerInteractionsCatalogResult>
assemble_catalog(const FollowerInteractionsOperation& operation, const MemberLists& members);

} // namespace portemon::runtime::producer::follower

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_follower_interactions(const InputValue& sources,
                                                             const InputValue& parameters,
                                                             const InputValue& outputs);

[[nodiscard]] Result<std::monostate>
validate_follower_interactions_result(const FollowerInteractionsOperation&,
                                      const OperationResult& result);

[[nodiscard]] Result<PreparedArtifact>
execute_follower_interactions(const FollowerInteractionsOperation& operation,
                              OperationExecutionContext context);

[[nodiscard]] bool
valid_follower_interactions_configuration(const FollowerInteractionsOperation& configuration);
void hash_follower_interactions_configuration(codec::Sha256& producer_context,
                                              const FollowerInteractionsOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
