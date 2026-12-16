// Script snapshot result encode/decode pairs.
#include "runtime/src/storage/snapshot_result.hpp"

#include <algorithm>
#include <limits>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
using Json = nlohmann::json;

Result<producer::ScriptMemberResult> decode_script_member(const Json& value) {
    if (!exact_fields(value,
                      {"type", "memberId", "generationKey", "marker", "resources", "sourceOffsets",
                       "resourceFacts", "audioSequences", "scriptTargets", "assetNeeds",
                       "instructionCount", "reachableInstructionCount", "unsupported"}) ||
        !value.at("generationKey").is_string() || !value.at("marker").is_string() ||
        !value.at("resources").is_array() || !value.at("sourceOffsets").is_array() ||
        !value.at("resourceFacts").is_array() || !value.at("audioSequences").is_array() ||
        !value.at("scriptTargets").is_array() || !value.at("assetNeeds").is_array() ||
        !value.at("unsupported").is_array())
        return Result<producer::ScriptMemberResult>::failure(
            malformed("snapshot script-member result is invalid"));
    std::uint64_t member_id = 0;
    if (!exact_unsigned(value.at("memberId"), std::numeric_limits<std::uint32_t>::max(), member_id))
        return Result<producer::ScriptMemberResult>::failure(
            malformed("snapshot script-member identity is invalid"));
    producer::ScriptMemberResult result{static_cast<std::uint32_t>(member_id),
                                        value.at("generationKey").get<std::string>(),
                                        value.at("marker").get<std::string>(),
                                        {},
                                        {},
                                        {},
                                        {},
                                        {},
                                        {},
                                        0U,
                                        0U,
                                        {}};
    const auto read_ids = [](const Json& values, std::vector<std::uint32_t>& output) {
        for (const Json& entry : values) {
            std::uint64_t id = 0;
            if (!exact_unsigned(entry, std::numeric_limits<std::uint32_t>::max(), id))
                return false;
            output.push_back(static_cast<std::uint32_t>(id));
        }
        return true;
    };
    const auto read_strings = [](const Json& values, std::vector<std::string>& output) {
        for (const Json& entry : values) {
            if (!entry.is_string())
                return false;
            output.push_back(entry.get<std::string>());
        }
        return true;
    };
    for (const Json& resource : value.at("resources")) {
        if (!exact_fields(resource, {"scriptIndex", "resourceId"}) ||
            !resource.at("resourceId").is_string())
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member resource is invalid"));
        std::uint64_t script_index = 0;
        if (!exact_unsigned(resource.at("scriptIndex"), std::numeric_limits<std::uint32_t>::max(),
                            script_index))
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member resource index is invalid"));
        result.resources.push_back({static_cast<std::uint32_t>(script_index),
                                    resource.at("resourceId").get<std::string>()});
    }
    std::uint64_t instruction_count = 0;
    std::uint64_t reachable_instruction_count = 0;
    if (!read_ids(value.at("sourceOffsets"), result.source_offsets) ||
        !read_strings(value.at("audioSequences"), result.audio_sequences) ||
        !read_strings(value.at("scriptTargets"), result.script_targets) ||
        !read_strings(value.at("assetNeeds"), result.asset_needs) ||
        !exact_unsigned(value.at("instructionCount"), std::numeric_limits<std::uint32_t>::max(),
                        instruction_count) ||
        !exact_unsigned(value.at("reachableInstructionCount"),
                        std::numeric_limits<std::uint32_t>::max(), reachable_instruction_count) ||
        result.generation_key.size() != 40U || result.marker.empty() ||
        !std::all_of(result.generation_key.begin(), result.generation_key.end(),
                     [](unsigned char character) {
                         return (character >= '0' && character <= '9') ||
                                (character >= 'a' && character <= 'f');
                     }) ||
        result.marker != result.generation_key + ":member:" + std::to_string(result.member_id) ||
        result.resources.empty() || result.resources.size() != result.source_offsets.size() ||
        result.resources.size() != value.at("resourceFacts").size())
        return Result<producer::ScriptMemberResult>::failure(
            malformed("snapshot script-member facts are malformed"));
    result.instruction_count = static_cast<std::uint32_t>(instruction_count);
    result.reachable_instruction_count = static_cast<std::uint32_t>(reachable_instruction_count);
    for (const Json& facts : value.at("resourceFacts")) {
        if (!exact_fields(facts, {"scriptIndex", "resourceId", "sourceOffset", "instructionCount",
                                  "reachableInstructionCount", "audioSequences", "scriptTargets",
                                  "assetNeeds", "unsupported", "opcodes"}) ||
            !facts.at("resourceId").is_string() || !facts.at("audioSequences").is_array() ||
            !facts.at("scriptTargets").is_array() || !facts.at("assetNeeds").is_array() ||
            !facts.at("unsupported").is_array() || !facts.at("opcodes").is_array())
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member resource facts are invalid"));
        std::uint64_t script_index = 0;
        std::uint64_t source_offset = 0;
        std::uint64_t resource_instruction_count = 0;
        std::uint64_t resource_reachable_count = 0;
        if (!exact_unsigned(facts.at("scriptIndex"), std::numeric_limits<std::uint32_t>::max(),
                            script_index) ||
            !exact_unsigned(facts.at("sourceOffset"), std::numeric_limits<std::uint32_t>::max(),
                            source_offset) ||
            !exact_unsigned(facts.at("instructionCount"), std::numeric_limits<std::uint32_t>::max(),
                            resource_instruction_count) ||
            !exact_unsigned(facts.at("reachableInstructionCount"),
                            std::numeric_limits<std::uint32_t>::max(), resource_reachable_count))
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member resource identity is invalid"));
        producer::ScriptMemberResourceFacts resource{
            static_cast<std::uint32_t>(script_index),
            facts.at("resourceId").get<std::string>(),
            static_cast<std::uint32_t>(source_offset),
            static_cast<std::uint32_t>(resource_instruction_count),
            static_cast<std::uint32_t>(resource_reachable_count),
            {},
            {},
            {},
            {},
            {}};
        if (!read_strings(facts.at("audioSequences"), resource.audio_sequences) ||
            !read_strings(facts.at("scriptTargets"), resource.script_targets) ||
            !read_strings(facts.at("assetNeeds"), resource.asset_needs))
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member direct facts are invalid"));
        for (const Json& unsupported : facts.at("unsupported")) {
            std::uint64_t opcode = 0;
            std::uint64_t offset = 0;
            if (!exact_fields(unsupported, {"opcode", "originalName", "sourceOffset"}) ||
                !exact_unsigned(unsupported.at("opcode"), std::numeric_limits<std::uint32_t>::max(),
                                opcode) ||
                !unsupported.at("originalName").is_string() ||
                !exact_unsigned(unsupported.at("sourceOffset"),
                                std::numeric_limits<std::uint32_t>::max(), offset))
                return Result<producer::ScriptMemberResult>::failure(
                    malformed("snapshot script-member resource provenance is invalid"));
            resource.unsupported.push_back({static_cast<std::uint32_t>(opcode),
                                            unsupported.at("originalName").get<std::string>(),
                                            static_cast<std::uint32_t>(offset)});
        }
        for (const Json& opcode : facts.at("opcodes")) {
            std::uint64_t id = 0;
            std::uint64_t occurrences = 0;
            std::uint64_t unsupported_occurrences = 0;
            if (!exact_fields(opcode,
                              {"opcode", "name", "occurrences", "unsupportedOccurrences"}) ||
                !exact_unsigned(opcode.at("opcode"), std::numeric_limits<std::uint32_t>::max(),
                                id) ||
                !opcode.at("name").is_string() ||
                !exact_unsigned(opcode.at("occurrences"), std::numeric_limits<std::uint32_t>::max(),
                                occurrences) ||
                !exact_unsigned(opcode.at("unsupportedOccurrences"),
                                std::numeric_limits<std::uint32_t>::max(), unsupported_occurrences))
                return Result<producer::ScriptMemberResult>::failure(
                    malformed("snapshot script-member opcode facts are invalid"));
            resource.opcodes.push_back({static_cast<std::uint32_t>(id),
                                        opcode.at("name").get<std::string>(),
                                        static_cast<std::uint32_t>(occurrences),
                                        static_cast<std::uint32_t>(unsupported_occurrences)});
        }
        result.resource_facts.push_back(std::move(resource));
    }
    for (const Json& unsupported : value.at("unsupported")) {
        std::uint64_t opcode = 0;
        std::uint64_t source_offset = 0;
        if (!exact_fields(unsupported, {"opcode", "originalName", "sourceOffset"}) ||
            !exact_unsigned(unsupported.at("opcode"), std::numeric_limits<std::uint32_t>::max(),
                            opcode) ||
            !unsupported.at("originalName").is_string() ||
            !exact_unsigned(unsupported.at("sourceOffset"),
                            std::numeric_limits<std::uint32_t>::max(), source_offset))
            return Result<producer::ScriptMemberResult>::failure(
                malformed("snapshot script-member unsupported provenance is invalid"));
        result.unsupported.push_back({static_cast<std::uint32_t>(opcode),
                                      unsupported.at("originalName").get<std::string>(),
                                      static_cast<std::uint32_t>(source_offset)});
    }
    return Result<producer::ScriptMemberResult>::success(std::move(result));
}
Result<producer::ScriptSummaryResult> decode_script_summary(const Json& value) {
    if (!exact_fields(value, {"type", "generationKey", "marker", "memberIds"}) ||
        !value.at("generationKey").is_string() || !value.at("marker").is_string() ||
        !value.at("memberIds").is_array())
        return Result<producer::ScriptSummaryResult>::failure(
            malformed("snapshot script-summary result is invalid"));
    producer::ScriptSummaryResult result{
        value.at("generationKey").get<std::string>(), value.at("marker").get<std::string>(), {}};
    for (const Json& entry : value.at("memberIds")) {
        std::uint64_t id = 0;
        if (!exact_unsigned(entry, std::numeric_limits<std::uint32_t>::max(), id))
            return Result<producer::ScriptSummaryResult>::failure(
                malformed("snapshot script-summary member ID is invalid"));
        result.member_ids.push_back(static_cast<std::uint32_t>(id));
    }
    if (result.generation_key.size() != 40U || result.marker.empty() ||
        !std::all_of(result.generation_key.begin(), result.generation_key.end(),
                     [](unsigned char character) {
                         return (character >= '0' && character <= '9') ||
                                (character >= 'a' && character <= 'f');
                     }) ||
        !result.marker.ends_with(":" + result.generation_key) || result.member_ids.empty() ||
        !std::is_sorted(result.member_ids.begin(), result.member_ids.end()) ||
        std::adjacent_find(result.member_ids.begin(), result.member_ids.end()) !=
            result.member_ids.end())
        return Result<producer::ScriptSummaryResult>::failure(
            malformed("snapshot script-summary roster is invalid"));
    return Result<producer::ScriptSummaryResult>::success(std::move(result));
}
Json json_script_member(const producer::ScriptMemberResult& member) {
    Json resources = Json::array();
    for (const auto& resource : member.resources)
        resources.push_back(
            Json{{"scriptIndex", resource.script_index}, {"resourceId", resource.resource_id}});
    Json resource_facts = Json::array();
    for (const auto& facts : member.resource_facts) {
        Json unsupported = Json::array();
        for (const auto& entry : facts.unsupported)
            unsupported.push_back(Json{{"opcode", entry.opcode},
                                       {"originalName", entry.original_name},
                                       {"sourceOffset", entry.source_offset}});
        Json opcodes = Json::array();
        for (const auto& opcode : facts.opcodes)
            opcodes.push_back(Json{{"opcode", opcode.opcode},
                                   {"name", opcode.name},
                                   {"occurrences", opcode.occurrences},
                                   {"unsupportedOccurrences", opcode.unsupported_occurrences}});
        resource_facts.push_back(
            Json{{"scriptIndex", facts.script_index},
                 {"resourceId", facts.resource_id},
                 {"sourceOffset", facts.source_offset},
                 {"instructionCount", facts.instruction_count},
                 {"reachableInstructionCount", facts.reachable_instruction_count},
                 {"audioSequences", facts.audio_sequences},
                 {"scriptTargets", facts.script_targets},
                 {"assetNeeds", facts.asset_needs},
                 {"unsupported", std::move(unsupported)},
                 {"opcodes", std::move(opcodes)}});
    }
    return Json{{"type", "script_member"},
                {"memberId", member.member_id},
                {"generationKey", member.generation_key},
                {"marker", member.marker},
                {"resources", std::move(resources)},
                {"sourceOffsets", member.source_offsets},
                {"resourceFacts", std::move(resource_facts)},
                {"audioSequences", member.audio_sequences},
                {"scriptTargets", member.script_targets},
                {"assetNeeds", member.asset_needs},
                {"instructionCount", member.instruction_count},
                {"reachableInstructionCount", member.reachable_instruction_count},
                {"unsupported", [&] {
                     Json entries = Json::array();
                     for (const auto& entry : member.unsupported)
                         entries.push_back(Json{{"opcode", entry.opcode},
                                                {"originalName", entry.original_name},
                                                {"sourceOffset", entry.source_offset}});
                     return entries;
                 }()}};
}
Json json_script_summary(const producer::ScriptSummaryResult& script_summary) {
    return Json{{"type", "script_summary"},
                {"generationKey", script_summary.generation_key},
                {"marker", script_summary.marker},
                {"memberIds", script_summary.member_ids}};
}

} // namespace portemon::runtime::storage::snapshot_detail
