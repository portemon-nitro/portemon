// Follower-interactions catalog normalization for hgss.follower_interactions.
#include "runtime/src/producer/field/follower_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/rom/source.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <optional>
#include <set>
#include <utility>

namespace portemon::runtime::producer::follower {
namespace {

using operation_detail::literal_array;
using operation_detail::literal_boolean;
using operation_detail::literal_number;
using operation_detail::literal_numeric_map;
using operation_detail::literal_record;
using operation_detail::literal_string;
using operation_detail::u16;

Error invalid(std::string context) { return Error{ErrorCode::invalid_input, std::move(context)}; }

std::uint8_t byte_at(std::span<const std::byte> bytes, std::size_t offset) {
    return static_cast<std::uint8_t>(bytes[offset]);
}

std::int32_t signed_byte(std::uint8_t value) {
    return value >= 128U ? static_cast<std::int32_t>(value) - 256 : value;
}

constexpr std::uint32_t k_sound_effect_end = 2378U;

LiteralValue rule_literal(const Rule& rule) {
    std::vector<std::pair<std::string, LiteralValue>> criteria{
        {"hpClass", literal_number(rule.criteria.hp_class)},
        {"moodClass", literal_number(rule.criteria.mood_class)},
        {"friendshipClass", literal_number(rule.criteria.friendship_class)},
        {"natureClass", literal_number(rule.criteria.nature_class)},
        {"genderClass", literal_number(rule.criteria.gender_class)},
        {"statusClass", literal_number(rule.criteria.status_class)},
        {"heldItemClass", literal_number(rule.criteria.held_item_class)},
        {"typeClass", literal_number(rule.criteria.type_class)},
        {"pokeathlonClass", literal_number(rule.criteria.pokeathlon_class)},
        {"encounterClass", literal_number(rule.criteria.encounter_class)},
        {"speciesClass", literal_number(rule.criteria.species_class)},
        {"leafClass", literal_number(rule.criteria.leaf_class)},
        {"weatherClass", literal_number(rule.criteria.weather_class)},
        {"facingClass", literal_number(rule.criteria.facing_class)},
        {"nearbyObjectClass", literal_number(rule.criteria.nearby_object_class)},
        {"timeClass", literal_number(rule.criteria.time_class)},
        {"levelClass", literal_number(rule.criteria.level_class)},
        {"specialSpriteClass", literal_number(rule.criteria.special_sprite_class)},
        {"hiddenItemClass", literal_number(rule.criteria.hidden_item_class)},
    };
    if (rule.criteria.map_id)
        criteria.push_back({"mapId", literal_number(*rule.criteria.map_id)});
    if (rule.criteria.metatile_behavior_id)
        criteria.push_back(
            {"metatileBehaviorId", literal_number(*rule.criteria.metatile_behavior_id)});
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"interactionId", literal_number(rule.interaction_id)},
        {"percentage", literal_number(rule.percentage)},
    };
    if (rule.required_flag_id)
        fields.push_back({"requiredFlagId", literal_number(*rule.required_flag_id)});
    fields.push_back({"criteria", literal_record(std::move(criteria))});
    return literal_record(std::move(fields));
}

LiteralValue program_literal(const Program& program) {
    std::vector<LiteralValue> steps;
    steps.reserve(program.steps.size());
    for (const ProgramStep& step : program.steps) {
        std::vector<std::pair<std::string, LiteralValue>> fields;
        if (step.motion_id)
            fields.push_back({"motionId", literal_number(*step.motion_id)});
        if (step.message_id)
            fields.push_back({"messageId", literal_number(*step.message_id)});
        if (step.sound) {
            if (step.sound->cry)
                fields.push_back(
                    {"sound", literal_record({{"kind", literal_string("cry")},
                                              {"pattern", literal_number(step.sound->value)}})});
            else
                fields.push_back(
                    {"sound", literal_record({{"kind", literal_string("effect")},
                                              {"id", literal_number(step.sound->value)}})});
        }
        fields.push_back({"reactionId", literal_number(step.reaction_id)});
        fields.push_back({"delayTicks", literal_number(step.delay_ticks)});
        steps.push_back(literal_record(std::move(fields)));
    }
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"steps", literal_array(std::move(steps))},
    };
    if (program.continuation)
        fields.push_back(
            {"continuation",
             literal_record(
                 {{"choice0InteractionId", literal_number(program.continuation->first)},
                  {"choice1InteractionId", literal_number(program.continuation->second)}})});
    fields.push_back({"friendshipDelta", literal_number(program.friendship_delta)});
    fields.push_back({"moodDelta", literal_number(program.mood_delta)});
    if (program.fashion_accessory_id)
        fields.push_back({"fashionAccessoryId", literal_number(*program.fashion_accessory_id)});
    if (program.shiny_leaf_id)
        fields.push_back({"shinyLeafId", literal_number(*program.shiny_leaf_id)});
    return literal_record(std::move(fields));
}

LiteralValue motion_literal(const std::vector<MotionRecord>& records) {
    std::vector<LiteralValue> rows;
    rows.reserve(records.size());
    for (const MotionRecord& record : records)
        rows.push_back(literal_record({{"facing", literal_number(record.facing)},
                                       {"ticks", literal_number(record.ticks)},
                                       {"x", literal_number(record.x)},
                                       {"y", literal_number(record.y)},
                                       {"z", literal_number(record.z)},
                                       {"sound", literal_boolean(record.sound)}}));
    return literal_array(std::move(rows));
}

} // namespace

Result<Rule> decode_rule(std::span<const std::byte> bytes, std::uint32_t expected_size) {
    if (bytes.size() != expected_size || expected_size < 20U)
        return Result<Rule>::failure(invalid("follower-interaction rule has an unexpected size"));
    const std::uint16_t selector = u16(bytes, 0x0AU);
    const std::uint16_t required_flag_id = u16(bytes, 0x12U);
    const std::uint16_t map_id_value = u16(bytes, 0x0CU);
    const std::uint16_t metatile_behavior_id = u16(bytes, 0x0EU);
    Rule rule;
    rule.interaction_id = selector / 64U;
    rule.percentage = byte_at(bytes, 0x11U);
    if (required_flag_id != 0U)
        rule.required_flag_id = required_flag_id;
    RuleCriteria& criteria = rule.criteria;
    criteria.hp_class = byte_at(bytes, 0U);
    criteria.mood_class = byte_at(bytes, 1U) % 16U;
    criteria.friendship_class = byte_at(bytes, 1U) / 16U;
    criteria.nature_class = byte_at(bytes, 2U) % 8U;
    criteria.gender_class = (byte_at(bytes, 2U) / 8U) % 4U;
    criteria.status_class = byte_at(bytes, 2U) / 32U;
    criteria.held_item_class = byte_at(bytes, 3U) % 32U;
    criteria.type_class = byte_at(bytes, 4U) % 32U;
    criteria.pokeathlon_class = byte_at(bytes, 4U) / 32U;
    criteria.encounter_class = byte_at(bytes, 5U);
    criteria.species_class = byte_at(bytes, 6U);
    criteria.leaf_class = byte_at(bytes, 7U);
    criteria.weather_class = byte_at(bytes, 8U) % 8U;
    criteria.facing_class = byte_at(bytes, 9U) / 32U;
    criteria.nearby_object_class = selector % 8U;
    criteria.time_class = (selector / 8U) % 8U;
    criteria.level_class = (byte_at(bytes, 0x10U) / 2U) % 4U;
    criteria.special_sprite_class = (byte_at(bytes, 0x10U) / 8U) % 4U;
    criteria.hidden_item_class = byte_at(bytes, 0x10U) / 32U;
    if (map_id_value != 0U)
        criteria.map_id = map_id_value - 1U;
    if (metatile_behavior_id != 0U)
        criteria.metatile_behavior_id = metatile_behavior_id;
    return Result<Rule>::success(rule);
}

Result<Program> decode_program(std::span<const std::byte> bytes, std::uint32_t expected_size) {
    if (bytes.size() != expected_size || expected_size < 52U)
        return Result<Program>::failure(
            invalid("follower-interaction program has an unexpected size"));
    Program program;
    for (std::uint32_t index = 0U; index < 5U; ++index) {
        const std::size_t offset = static_cast<std::size_t>(index) * 8U;
        const std::uint16_t motion_id = u16(bytes, offset);
        if (motion_id == 0xFFFFU)
            break;
        ProgramStep step;
        if (motion_id != 0U)
            step.motion_id = motion_id;
        const std::uint32_t reaction_id = byte_at(bytes, offset + 6U);
        if (reaction_id > 14U)
            return Result<Program>::failure(
                invalid("follower-interaction program reaction selector is out of range"));
        const std::uint16_t raw_message_id = u16(bytes, offset + 2U);
        if (raw_message_id != 0U)
            step.message_id = raw_message_id - 1U;
        const std::uint32_t raw_sound = u16(bytes, offset + 4U);
        if (raw_sound > 0U && raw_sound <= k_sound_effect_end)
            step.sound = ProgramSound{false, raw_sound};
        else if (raw_sound == k_sound_effect_end + 1U)
            step.sound = ProgramSound{true, 0U};
        else if (raw_sound > k_sound_effect_end + 1U)
            step.sound = ProgramSound{true, 11U};
        step.reaction_id = reaction_id;
        step.delay_ticks = byte_at(bytes, offset + 7U);
        program.steps.push_back(step);
    }
    if (byte_at(bytes, 0x28U) != 0U) {
        const std::uint32_t choice0 = u16(bytes, 0x2CU);
        const std::uint32_t choice1 = u16(bytes, 0x2EU);
        if (choice0 > 1023U || choice1 > 1023U)
            return Result<Program>::failure(
                invalid("follower-interaction program continuation is outside the archive"));
        program.continuation = std::pair<std::uint32_t, std::uint32_t>{choice0, choice1};
    }
    const std::uint32_t accessory = byte_at(bytes, 0x32U);
    const std::uint32_t leaf = byte_at(bytes, 0x33U);
    if (accessory > 100U || leaf > 5U)
        return Result<Program>::failure(
            invalid("follower-interaction program reward selector is out of range"));
    program.friendship_delta = signed_byte(byte_at(bytes, 0x30U));
    program.mood_delta = signed_byte(byte_at(bytes, 0x31U));
    if (accessory > 0U)
        program.fashion_accessory_id = accessory - 1U;
    if (leaf > 0U)
        program.shiny_leaf_id = leaf;
    return Result<Program>::success(std::move(program));
}

Result<std::vector<MotionRecord>> decode_motion(std::span<const std::byte> bytes,
                                                std::uint32_t expected_size) {
    if (bytes.size() != expected_size || expected_size < 80U)
        return Result<std::vector<MotionRecord>>::failure(
            invalid("follower-interaction motion has an unexpected size"));
    std::vector<MotionRecord> records;
    for (std::uint32_t index = 0U; index < 10U; ++index) {
        const std::size_t offset = static_cast<std::size_t>(index) * 8U;
        const std::uint8_t facing = byte_at(bytes, offset);
        if (facing == 0xFFU)
            break;
        MotionRecord record;
        record.facing = facing;
        record.ticks = byte_at(bytes, offset + 1U);
        record.x = signed_byte(byte_at(bytes, offset + 2U)) / 16.0;
        record.y = signed_byte(byte_at(bytes, offset + 3U)) / 16.0;
        record.z = signed_byte(byte_at(bytes, offset + 4U)) / 16.0;
        record.sound = byte_at(bytes, offset + 5U) != 0U;
        records.push_back(record);
    }
    return Result<std::vector<MotionRecord>>::success(std::move(records));
}

Result<FollowerInteractionsCatalogResult>
assemble_catalog(const FollowerInteractionsOperation& operation, const MemberLists& members) {
    const auto fail = [](const char* message) {
        return Result<FollowerInteractionsCatalogResult>::failure(invalid(message));
    };
    if (members.rules.size() != static_cast<std::size_t>(operation.map_section_count) + 1U ||
        members.programs.size() != operation.program_count ||
        members.motions.size() != operation.motion_count ||
        members.species_classes.size() != operation.species_class_count)
        return fail("follower-interaction archive member count is unexpected");

    // Rules: common rows split at row 12; each section splices first ++
    // section rows ++ tail, dropping inactive (interaction 0) rows.
    if (members.rules[0].size() !=
        static_cast<std::size_t>(operation.common_rule_count) * operation.rule_size)
        return fail("common follower-interaction rules have an unexpected size");
    std::vector<Rule> common_first;
    std::vector<Rule> common_tail;
    for (std::uint32_t row = 0U; row < operation.common_rule_count; ++row) {
        const std::size_t offset = static_cast<std::size_t>(row) * operation.rule_size;
        auto decoded = decode_rule(
            std::span<const std::byte>(members.rules[0]).subspan(offset, operation.rule_size),
            operation.rule_size);
        if (!decoded)
            return Result<FollowerInteractionsCatalogResult>::failure(decoded.error());
        if (decoded.value().interaction_id != 0U) {
            if (row < 12U)
                common_first.push_back(std::move(decoded).value());
            else
                common_tail.push_back(std::move(decoded).value());
        }
    }
    std::vector<std::pair<std::uint32_t, LiteralValue>> rules_by_section;
    std::set<std::uint32_t> interaction_ids;
    std::vector<std::uint32_t> queue;
    const auto enqueue = [&interaction_ids, &queue](std::uint32_t interaction_id) {
        if (interaction_ids.insert(interaction_id).second)
            queue.push_back(interaction_id);
    };
    for (std::uint32_t section_id = 0U; section_id < operation.map_section_count; ++section_id) {
        const std::vector<std::byte>& member = members.rules[section_id + 1U];
        if (member.size() !=
            static_cast<std::size_t>(operation.section_rule_count) * operation.rule_size)
            return fail("section follower-interaction rules have an unexpected size");
        std::vector<LiteralValue> ordered;
        ordered.reserve(common_first.size());
        for (const Rule& rule : common_first)
            ordered.push_back(rule_literal(rule));
        for (std::uint32_t row = 0U; row < operation.section_rule_count; ++row) {
            const std::size_t offset = static_cast<std::size_t>(row) * operation.rule_size;
            auto decoded =
                decode_rule(std::span<const std::byte>(member).subspan(offset, operation.rule_size),
                            operation.rule_size);
            if (!decoded)
                return Result<FollowerInteractionsCatalogResult>::failure(decoded.error());
            if (decoded.value().interaction_id != 0U)
                ordered.push_back(rule_literal(decoded.value()));
        }
        for (const Rule& rule : common_tail)
            ordered.push_back(rule_literal(rule));
        for (const Rule& rule : common_first)
            enqueue(rule.interaction_id);
        for (std::uint32_t row = 0U; row < operation.section_rule_count; ++row) {
            const std::size_t offset = static_cast<std::size_t>(row) * operation.rule_size;
            const std::uint16_t selector = u16(member, offset + 0x0AU);
            if (selector / 64U != 0U)
                enqueue(selector / 64U);
        }
        for (const Rule& rule : common_tail)
            enqueue(rule.interaction_id);
        rules_by_section.push_back({section_id, literal_array(std::move(ordered))});
    }

    // Programs by continuation closure, motions seeded with every member.
    std::map<std::uint32_t, Program> programs;
    std::set<std::uint32_t> motion_ids;
    for (std::uint32_t motion_id = 1U; motion_id <= operation.motion_count; ++motion_id)
        motion_ids.insert(motion_id);
    for (std::size_t queue_index = 0U; queue_index < queue.size(); ++queue_index) {
        const std::uint32_t interaction_id = queue[queue_index];
        if (interaction_id == 0U || interaction_id > operation.program_count)
            return fail("follower-interaction program reference is outside the archive");
        auto decoded =
            decode_program(members.programs[interaction_id - 1U], operation.program_size);
        if (!decoded)
            return Result<FollowerInteractionsCatalogResult>::failure(decoded.error());
        Program program = std::move(decoded).value();
        for (const ProgramStep& step : program.steps) {
            if (step.motion_id)
                motion_ids.insert(*step.motion_id);
        }
        if (program.continuation) {
            if (program.continuation->first != 0U)
                enqueue(program.continuation->first);
            if (program.continuation->second != 0U)
                enqueue(program.continuation->second);
        }
        programs.emplace(interaction_id, std::move(program));
    }
    std::vector<std::pair<std::uint32_t, LiteralValue>> program_rows;
    program_rows.reserve(programs.size());
    for (const auto& [interaction_id, program] : programs)
        program_rows.push_back({interaction_id, program_literal(program)});

    std::vector<std::pair<std::uint32_t, LiteralValue>> motion_rows;
    for (const std::uint32_t motion_id : motion_ids) {
        if (motion_id > operation.motion_count)
            return fail("follower-interaction program references a missing motion");
        auto decoded = decode_motion(members.motions[motion_id - 1U], operation.motion_size);
        if (!decoded)
            return Result<FollowerInteractionsCatalogResult>::failure(decoded.error());
        motion_rows.push_back({motion_id, motion_literal(decoded.value())});
    }

    std::vector<std::pair<std::uint32_t, LiteralValue>> reaction_rows;
    reaction_rows.reserve(operation.reactions.size());
    for (std::size_t index = 0U; index < operation.reactions.size(); ++index)
        reaction_rows.push_back(
            {static_cast<std::uint32_t>(index + 1U),
             literal_record(
                 {{"definition", literal_string(operation.reactions[index].definition)},
                  {"resourceKey", literal_string(operation.reactions[index].resource_key)}})});

    if (members.species_classes[0].size() != operation.species_class_size ||
        operation.max_species > operation.species_class_size)
        return fail("follower-interaction species classes have an unexpected size");
    std::vector<std::pair<std::uint32_t, LiteralValue>> species_rows;
    for (std::uint32_t species_id = 1U; species_id <= operation.max_species; ++species_id)
        species_rows.push_back(
            {species_id, literal_number(byte_at(members.species_classes[0], species_id - 1U))});

    // Names: fashion banks plus location banks for the selected sections.
    std::map<std::uint32_t, std::vector<std::string>> banks;
    std::map<std::uint32_t, std::string> bank_hashes;
    const auto bank_texts = [&](std::uint32_t bank_id) -> Result<const std::vector<std::string>*> {
        const auto cached = banks.find(bank_id);
        if (cached != banks.end())
            return Result<const std::vector<std::string>*>::success(&cached->second);
        if (bank_id >= members.messages.size())
            return Result<const std::vector<std::string>*>::failure(
                invalid("follower-interaction name bank is missing"));
        const std::vector<std::byte>& member = members.messages[bank_id];
        std::vector<messages::Glyph> glyphs;
        glyphs.reserve(operation.glyphs.size());
        for (const FieldMessageGlyph& glyph : operation.glyphs)
            glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
        std::vector<messages::TextControl> controls;
        controls.reserve(operation.control_names.size());
        for (const FieldMessageControlName& control : operation.control_names)
            controls.push_back(messages::TextControl{control.code, control.name});
        auto texts = messages::decode_text_bank(member, glyphs, controls);
        if (!texts)
            return Result<const std::vector<std::string>*>::failure(texts.error());
        bank_hashes.emplace(bank_id, codec::sha1_hex(member));
        const auto found = banks.emplace(bank_id, std::move(texts).value()).first;
        return Result<const std::vector<std::string>*>::success(&found->second);
    };
    const auto name_at = [&](std::uint32_t bank_id, std::uint32_t message_id, std::string& output) {
        auto texts = bank_texts(bank_id);
        if (!texts)
            return Result<std::monostate>::failure(texts.error());
        if (message_id >= texts.value()->size() || texts.value()->at(message_id).empty())
            return Result<std::monostate>::failure(
                invalid("follower-interaction display name is missing"));
        output = texts.value()->at(message_id);
        return Result<std::monostate>::success();
    };
    std::vector<std::pair<std::uint32_t, LiteralValue>> fashion_rows;
    for (std::uint32_t accessory_id = 0U; accessory_id < operation.accessory_count;
         ++accessory_id) {
        std::string name;
        std::string name_with_article;
        auto plain = name_at(operation.plain_accessory_bank, accessory_id, name);
        if (!plain)
            return Result<FollowerInteractionsCatalogResult>::failure(plain.error());
        auto article = name_at(operation.article_accessory_bank, accessory_id, name_with_article);
        if (!article)
            return Result<FollowerInteractionsCatalogResult>::failure(article.error());
        fashion_rows.push_back(
            {accessory_id,
             literal_record({{"name", literal_string(std::move(name))},
                             {"nameWithArticle", literal_string(std::move(name_with_article))}})});
    }
    std::vector<std::pair<std::uint32_t, LiteralValue>> location_rows;
    for (const std::uint32_t section_id : operation.section_ids) {
        const std::uint32_t bank_id =
            section_id == 0U ? operation.origin_location_bank : operation.location_bank;
        const std::uint32_t message_id = section_id == 0U ? 0U : section_id;
        std::string name;
        auto decoded = name_at(bank_id, message_id, name);
        if (!decoded)
            return Result<FollowerInteractionsCatalogResult>::failure(decoded.error());
        location_rows.push_back({section_id, literal_string(std::move(name))});
    }

    FollowerInteractionsCatalogResult result;
    result.catalog = literal_record({
        {"schema", literal_string(operation.schema)},
        {"version", literal_string(operation.version_id)},
        {"rulesByMapSection", literal_numeric_map(std::move(rules_by_section))},
        {"programs", literal_numeric_map(std::move(program_rows))},
        {"motions", literal_numeric_map(std::move(motion_rows))},
        {"reactions", literal_numeric_map(std::move(reaction_rows))},
        {"speciesClassBySpeciesId", literal_numeric_map(std::move(species_rows))},
        {"locationNames", literal_numeric_map(std::move(location_rows))},
        {"fashionNames", literal_numeric_map(std::move(fashion_rows))},
    });
    for (const auto& [bank_id, digest] : bank_hashes)
        result.name_banks.push_back({bank_id, digest});
    return Result<FollowerInteractionsCatalogResult>::success(std::move(result));
}

} // namespace portemon::runtime::producer::follower

namespace portemon::runtime::producer::operation_detail {
namespace {

Result<FollowerInteractionsCatalogResult>
assemble_from_context(const FollowerInteractionsOperation& operation,
                      const OperationExecutionContext& context) {
    if (context.source_owner == nullptr)
        return Result<FollowerInteractionsCatalogResult>::failure(
            invalid("follower-interactions catalog requires a verified ROM"));
    const auto resolve_archive =
        [&context](const ItemsArchiveSource& source) -> Result<storage::ImmutableBuffer> {
        if (source.literal)
            return Result<storage::ImmutableBuffer>::success(source.bytes);
        auto buffer = rom::read_file(context.source_owner, source.path, context.accounting);
        if (!buffer)
            return Result<storage::ImmutableBuffer>::failure(buffer.error());
        return buffer;
    };
    auto rules_buffer = resolve_archive(operation.rules);
    auto programs_buffer = resolve_archive(operation.programs);
    auto motions_buffer = resolve_archive(operation.motions);
    auto species_buffer = resolve_archive(operation.species_classes);
    auto messages_buffer = resolve_archive(operation.messages);
    if (!rules_buffer || !programs_buffer || !motions_buffer || !species_buffer || !messages_buffer)
        return Result<FollowerInteractionsCatalogResult>::failure(
            invalid("follower-interactions source is missing"));
    auto rules_members = parse_narc_members(rules_buffer.value()->bytes());
    auto program_members = parse_narc_members(programs_buffer.value()->bytes());
    auto motion_members = parse_narc_members(motions_buffer.value()->bytes());
    auto species_members = parse_narc_members(species_buffer.value()->bytes());
    auto message_members = parse_narc_members(messages_buffer.value()->bytes());
    if (!rules_members || !program_members || !motion_members || !species_members ||
        !message_members)
        return Result<FollowerInteractionsCatalogResult>::failure(
            invalid("follower-interactions archive is malformed"));
    follower::MemberLists members{
        std::span<const std::vector<std::byte>>(rules_members.value().data(),
                                                rules_members.value().size()),
        std::span<const std::vector<std::byte>>(program_members.value().data(),
                                                program_members.value().size()),
        std::span<const std::vector<std::byte>>(motion_members.value().data(),
                                                motion_members.value().size()),
        std::span<const std::vector<std::byte>>(species_members.value().data(),
                                                species_members.value().size()),
        std::span<const std::vector<std::byte>>(message_members.value().data(),
                                                message_members.value().size())};
    return follower::assemble_catalog(operation, members);
}

} // namespace

Result<Operation> decode_follower_interactions(const InputValue& sources,
                                               const InputValue& parameters,
                                               const InputValue& outputs) {
    constexpr std::array<std::string_view, 5> source_names{"rules", "programs", "motions",
                                                           "speciesClasses", "messages"};
    constexpr std::array<std::string_view, 21> parameter_names{"versionId",
                                                               "schema",
                                                               "ruleSize",
                                                               "commonRuleCount",
                                                               "sectionRuleCount",
                                                               "mapSectionCount",
                                                               "programSize",
                                                               "programCount",
                                                               "motionSize",
                                                               "motionCount",
                                                               "speciesClassSize",
                                                               "speciesClassCount",
                                                               "maxSpecies",
                                                               "accessoryCount",
                                                               "plainAccessoryBank",
                                                               "articleAccessoryBank",
                                                               "locationBank",
                                                               "originLocationBank",
                                                               "sectionIds",
                                                               "reactionDefinitions",
                                                               "charmap"};
    if (!exact_fields(sources, source_names) || !exact_fields(parameters, parameter_names) ||
        !exact_fields(outputs, {}))
        return Result<Operation>::failure(invalid("follower-interactions profile is invalid"));
    FollowerInteractionsOperation operation{};
    if (!input_archive_source(field(sources.as_table(), "rules"), operation.rules) ||
        !input_archive_source(field(sources.as_table(), "programs"), operation.programs) ||
        !input_archive_source(field(sources.as_table(), "motions"), operation.motions) ||
        !input_archive_source(field(sources.as_table(), "speciesClasses"),
                              operation.species_classes) ||
        !input_archive_source(field(sources.as_table(), "messages"), operation.messages))
        return Result<Operation>::failure(invalid("follower-interactions sources are invalid"));
    const auto& parameter_table = parameters.as_table();
    const auto read_u32 = [&parameter_table](std::string_view name, std::uint32_t& output) {
        return input_u32(field(parameter_table, name), output);
    };
    if (!input_string(field(parameter_table, "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver") ||
        !input_string(field(parameter_table, "schema"), operation.schema) ||
        operation.schema.empty() || !read_u32("ruleSize", operation.rule_size) ||
        operation.rule_size < 20U || operation.rule_size > 1024U ||
        !read_u32("commonRuleCount", operation.common_rule_count) ||
        operation.common_rule_count == 0U || operation.common_rule_count > 4096U ||
        !read_u32("sectionRuleCount", operation.section_rule_count) ||
        operation.section_rule_count == 0U || operation.section_rule_count > 4096U ||
        !read_u32("mapSectionCount", operation.map_section_count) ||
        operation.map_section_count == 0U || operation.map_section_count > 65536U ||
        !read_u32("programSize", operation.program_size) || operation.program_size < 52U ||
        operation.program_size > 4096U || !read_u32("programCount", operation.program_count) ||
        operation.program_count == 0U || operation.program_count > 1048576U ||
        !read_u32("motionSize", operation.motion_size) || operation.motion_size < 80U ||
        operation.motion_size > 4096U || !read_u32("motionCount", operation.motion_count) ||
        operation.motion_count == 0U || operation.motion_count > 1048576U ||
        !read_u32("speciesClassSize", operation.species_class_size) ||
        operation.species_class_size == 0U || operation.species_class_size > 1048576U ||
        !read_u32("speciesClassCount", operation.species_class_count) ||
        operation.species_class_count == 0U || operation.species_class_count > 4096U ||
        !read_u32("maxSpecies", operation.max_species) || operation.max_species == 0U ||
        operation.max_species > operation.species_class_size ||
        !read_u32("accessoryCount", operation.accessory_count) || operation.accessory_count == 0U ||
        operation.accessory_count > 100U ||
        !read_u32("plainAccessoryBank", operation.plain_accessory_bank) ||
        !read_u32("articleAccessoryBank", operation.article_accessory_bank) ||
        !read_u32("locationBank", operation.location_bank) ||
        !read_u32("originLocationBank", operation.origin_location_bank))
        return Result<Operation>::failure(invalid("follower-interactions layout is invalid"));
    if (!input_u32_array(field(parameter_table, "sectionIds"), operation.section_ids))
        return Result<Operation>::failure(invalid("follower-interactions sections are invalid"));
    for (std::size_t index = 0U; index < operation.section_ids.size(); ++index) {
        if (operation.section_ids[index] > 0xFFFFU ||
            (index > 0U && operation.section_ids[index - 1U] >= operation.section_ids[index]))
            return Result<Operation>::failure(
                invalid("follower-interactions sections are invalid"));
    }
    const InputValue* reactions = field(parameter_table, "reactionDefinitions");
    std::vector<const InputValue*> reaction_rows;
    if (reactions == nullptr || !input_array(reactions, reaction_rows) || reaction_rows.empty())
        return Result<Operation>::failure(invalid("follower-interactions reactions are invalid"));
    for (const InputValue* row : reaction_rows) {
        FollowerReactionDefinition definition{};
        if (row == nullptr || !exact_fields(*row, {"definition", "resourceKey"}) ||
            !input_string(field(row->as_table(), "definition"), definition.definition) ||
            definition.definition.empty() ||
            !input_string(field(row->as_table(), "resourceKey"), definition.resource_key) ||
            definition.resource_key.empty())
            return Result<Operation>::failure(invalid("follower-interactions reaction is invalid"));
        operation.reactions.push_back(std::move(definition));
    }
    const InputValue* charmap = field(parameter_table, "charmap");
    if (charmap == nullptr || !exact_fields(*charmap, {"version", "glyphs", "controlNames"}) ||
        !input_string(field(charmap->as_table(), "version"), operation.charmap_version) ||
        operation.charmap_version.empty())
        return Result<Operation>::failure(invalid("follower-interactions charmap is invalid"));
    std::vector<const InputValue*> glyph_rows;
    if (!input_array(field(charmap->as_table(), "glyphs"), glyph_rows) || glyph_rows.empty())
        return Result<Operation>::failure(
            invalid("follower-interactions charmap glyphs are invalid"));
    for (const InputValue* value : glyph_rows) {
        std::uint32_t code = 0;
        FieldMessageGlyph glyph{};
        if (value == nullptr || !exact_fields(*value, {"code", "text"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code >= 0xe000U ||
            !input_string(field(value->as_table(), "text"), glyph.text) || glyph.text.empty() ||
            (!operation.glyphs.empty() && operation.glyphs.back().code >= code))
            return Result<Operation>::failure(
                invalid("follower-interactions charmap glyph is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        operation.glyphs.push_back(std::move(glyph));
    }
    std::vector<const InputValue*> control_rows;
    if (!input_array(field(charmap->as_table(), "controlNames"), control_rows) ||
        control_rows.empty())
        return Result<Operation>::failure(
            invalid("follower-interactions charmap controls are invalid"));
    for (const InputValue* value : control_rows) {
        std::uint32_t code = 0;
        FieldMessageControlName control{};
        if (value == nullptr || !exact_fields(*value, {"code", "name"}) ||
            !input_u32(field(value->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(value->as_table(), "name"), control.name) || control.name.empty() ||
            (!operation.control_names.empty() && operation.control_names.back().code >= code))
            return Result<Operation>::failure(
                invalid("follower-interactions charmap control is invalid"));
        control.code = static_cast<std::uint16_t>(code);
        operation.control_names.push_back(std::move(control));
    }
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<std::monostate> validate_follower_interactions_result(const FollowerInteractionsOperation&,
                                                             const OperationResult& result) {
    const auto* follower_result = std::get_if<FollowerInteractionsCatalogResult>(&result);
    bool valid = follower_result != nullptr;
    if (valid) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&follower_result->catalog.value);
        valid = table != nullptr && *table != nullptr && !(*table)->entries.empty();
    }
    if (valid) {
        const auto is_hex_sha1 = [](const std::string& digest) {
            return digest.size() == 40U &&
                   std::all_of(digest.begin(), digest.end(), [](unsigned char character) {
                       return (character >= '0' && character <= '9') ||
                              (character >= 'a' && character <= 'f');
                   });
        };
        for (std::size_t index = 0U; index < follower_result->name_banks.size() && valid; ++index) {
            valid = is_hex_sha1(follower_result->name_banks[index].second) &&
                    (index == 0U || follower_result->name_banks[index - 1U].first <
                                        follower_result->name_banks[index].first);
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(
            invalid("follower-interactions catalog result is invalid"));
    return Result<std::monostate>::success();
}

Result<PreparedArtifact>
execute_follower_interactions(const FollowerInteractionsOperation& operation,
                              OperationExecutionContext context) {
    auto catalog = assemble_from_context(operation, context);
    if (!catalog)
        return Result<PreparedArtifact>::failure(catalog.error());
    OperationResult result{FollowerInteractionsCatalogResult{std::move(catalog).value()}};
    auto valid_result = validate_operation_result(context.operation, context.selector, result);
    if (!valid_result)
        return Result<PreparedArtifact>::failure(valid_result.error());
    const std::vector<std::string> output_paths;
    auto valid_paths = validate_operation_result_paths(result, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(result)});
}

} // namespace portemon::runtime::producer::operation_detail
