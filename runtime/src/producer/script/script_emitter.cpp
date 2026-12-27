// Script Lua emission: the only producer of generated script-member text.
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/script/script_internal.hpp"

#include <algorithm>
#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

Result<std::string> lua_string_literal(std::string_view value) {
    auto encoded = codec::encode_lua_data(literal_string(std::string(value)));
    if (!encoded)
        return Result<std::string>::failure(encoded.error());
    if (encoded.value().size() < 8U || !encoded.value().starts_with("return ") ||
        encoded.value().back() != '\n')
        return Result<std::string>::failure(
            invalid("Lua string encoder returned malformed output"));
    return Result<std::string>::success(encoded.value().substr(7U, encoded.value().size() - 8U));
}

namespace {

Result<std::string> render_step_value(const LiteralValue& value) {
    if (std::holds_alternative<std::monostate>(value.value))
        return Result<std::string>::success("nil");
    if (const auto* boolean = std::get_if<bool>(&value.value))
        return Result<std::string>::success(*boolean ? "true" : "false");
    if (const auto* number = std::get_if<double>(&value.value)) {
        if (*number == static_cast<double>(static_cast<std::int64_t>(*number)))
            return Result<std::string>::success(std::to_string(static_cast<std::int64_t>(*number)));
        auto encoded = codec::encode_lua_data(value);
        if (!encoded)
            return Result<std::string>::failure(encoded.error());
        return Result<std::string>::success(
            encoded.value().substr(7U, encoded.value().size() - 8U));
    }
    if (const auto* string = std::get_if<std::string>(&value.value))
        return lua_string_literal(*string);
    const auto& owner = std::get<LiteralValue::TableOwner>(value.value);
    if (!owner)
        return Result<std::string>::failure(invalid("script step table owner is empty"));
    if (owner->entries.empty())
        return Result<std::string>::success("{}");
    std::string rendered = "{ ";
    bool first = true;
    for (const LiteralEntry& entry : owner->entries) {
        if (!first)
            rendered += ", ";
        first = false;
        if (const auto* key = std::get_if<std::string>(&entry.key.value)) {
            const bool identifier = !key->empty() &&
                                    ((*key)[0] == '_' || ((*key)[0] >= 'A' && (*key)[0] <= 'Z') ||
                                     ((*key)[0] >= 'a' && (*key)[0] <= 'z')) &&
                                    std::all_of(key->begin(), key->end(), [](char ch) {
                                        return ch == '_' || (ch >= 'A' && ch <= 'Z') ||
                                               (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
                                    });
            if (identifier) {
                rendered += *key;
            } else {
                auto quoted = lua_string_literal(*key);
                if (!quoted)
                    return Result<std::string>::failure(quoted.error());
                rendered += "[" + quoted.value() + "]";
            }
        } else {
            rendered += "[" + std::to_string(std::get<std::int64_t>(entry.key.value)) + "]";
        }
        auto field_value = render_step_value(entry.value);
        if (!field_value)
            return field_value;
        rendered += " = " + field_value.value();
    }
    rendered += " }";
    return Result<std::string>::success(std::move(rendered));
}

} // namespace

Result<std::string> serialize_script_step(const ScriptStep& step) {
    auto op = lua_string_literal(step.op);
    if (!op)
        return Result<std::string>::failure(op.error());
    std::string serialized = "        { op = " + op.value();
    for (const auto& [name, value] : step.fields) {
        auto rendered = render_step_value(value);
        if (!rendered)
            return Result<std::string>::failure(rendered.error());
        serialized += ", " + std::string(name) + " = " + rendered.value();
    }
    if (!step.offsets.empty()) {
        serialized += ", provenance = { offsets = {";
        for (std::size_t index = 0; index < step.offsets.size(); ++index) {
            if (index != 0U)
                serialized += ",";
            serialized +=
                " [" + std::to_string(index + 1U) + "] = " + std::to_string(step.offsets[index]);
        }
        serialized += " }, opcodes = {";
        for (std::size_t index = 0; index < step.opcodes.size(); ++index) {
            if (index != 0U)
                serialized += ",";
            serialized +=
                " [" + std::to_string(index + 1U) + "] = " + std::to_string(step.opcodes[index]);
        }
        serialized += " } }";
    }
    serialized += " },\n";
    return Result<std::string>::success(std::move(serialized));
}

namespace {

Result<std::monostate> append_quoted_list(std::string& bundle,
                                          const std::vector<std::string>& values) {
    for (std::size_t index = 0; index < values.size(); ++index) {
        const auto quoted = lua_string_literal(values[index]);
        if (!quoted)
            return Result<std::monostate>::failure(quoted.error());
        bundle += " [" + std::to_string(index + 1U) + "] = " + quoted.value() + ",";
    }
    return Result<std::monostate>::success();
}

std::string_view coverage_status(std::uint32_t occurrences, std::uint32_t unsupported) {
    return unsupported == 0U ? "supported" : (unsupported == occurrences ? "unsupported" : "mixed");
}

Result<std::monostate>
append_unsupported_entries(std::string& bundle, const std::vector<ScriptUnsupported>& unsupported) {
    for (std::size_t index = 0; index < unsupported.size(); ++index) {
        const ScriptUnsupported& entry = unsupported[index];
        const auto original_name = lua_string_literal(entry.original_name);
        if (!original_name)
            return Result<std::monostate>::failure(original_name.error());
        bundle += " [" + std::to_string(index + 1U) +
                  "] = { command = " + std::to_string(entry.opcode) +
                  ", originalName = " + original_name.value() +
                  ", sourceOffset = " + std::to_string(entry.source_offset) + " },";
    }
    return Result<std::monostate>::success();
}

std::string script_block_prefix(const std::string& resource_id) {
    return "    S.script {\n      api = 1,\n      id = " + resource_id +
           ",\n      metadata = { generated = true },\n";
}

} // namespace

Result<std::string> emit_script_member_file(std::string_view schema,
                                            const ScriptMemberResult& result,
                                            std::string_view steps, std::string_view rom_sha1) {
    const ScriptMemberResourceFacts& facts = result.resource_facts.front();
    const auto resource_id = lua_string_literal(facts.resource_id);
    const auto source_id = lua_string_literal("hgss.scr_seq." + zero_padded(result.member_id, 4) +
                                              "." + zero_padded(facts.script_index, 3));
    if (!resource_id || !source_id)
        return Result<std::string>::failure(!resource_id ? resource_id.error() : source_id.error());
    std::string bundle;
    bundle += "-- Generated script member: every script of one script archive member in\n";
    bundle += "-- source order. Do not edit by hand.\n";
    bundle += "local S = require(\"gen4.script\")\n\nreturn {\n";
    bundle += "  schema = \"" + std::string(schema) + "\",\n";
    bundle += "  scripts = {\n";
    bundle += script_block_prefix(resource_id.value());
    bundle += "      steps = {\n";
    bundle += steps;
    bundle += "      },\n    },\n  },\n";
    bundle += "  direct = {\n    [0] = {\n      audioSequences = {";
    if (const auto appended = append_quoted_list(bundle, result.audio_sequences); !appended)
        return Result<std::string>::failure(appended.error());
    bundle += " },\n";
    bundle += "      scriptTargets = {";
    if (const auto appended = append_quoted_list(bundle, result.script_targets); !appended)
        return Result<std::string>::failure(appended.error());
    bundle += " },\n      assetNeeds = {";
    if (const auto appended = append_quoted_list(bundle, result.asset_needs); !appended)
        return Result<std::string>::failure(appended.error());
    bundle += " },\n    },\n  },\n";
    bundle += "  coverage = {\n    opcodes = {\n";
    for (const ScriptOpcodeCoverage& opcode : facts.opcodes) {
        const auto name = lua_string_literal(opcode.name);
        if (!name)
            return Result<std::string>::failure(name.error());
        bundle += "      [" + std::to_string(opcode.opcode) + "] = { name = " + name.value() +
                  ", occurrences = " + std::to_string(opcode.occurrences) +
                  ", scripts = 1, status = \"" +
                  std::string(coverage_status(opcode.occurrences, opcode.unsupported_occurrences)) +
                  "\", unsupportedOccurrences = " + std::to_string(opcode.unsupported_occurrences) +
                  " },\n";
    }
    bundle += "    },\n";
    bundle += "    scripts = {\n      [1] = { publicId = " + resource_id.value() +
              ", sourceId = " + source_id.value() + ", status = \"" +
              (result.unsupported.empty() ? "complete" : "partial") + "\", unsupported = {";
    if (const auto appended = append_unsupported_entries(bundle, result.unsupported); !appended)
        return Result<std::string>::failure(appended.error());
    bundle += " } },\n    },\n";
    bundle += "    source = { repository = \"portemon\", romSha1 = \"" + std::string(rom_sha1) +
              "\" },\n";
    bundle += "    totals = { members = 1, reachableInstructions = " +
              std::to_string(result.reachable_instruction_count) +
              ", scripts = 1, supportedInstructions = " +
              std::to_string(result.reachable_instruction_count -
                             static_cast<std::uint32_t>(result.unsupported.size())) +
              ", unsupportedInstructions = " + std::to_string(result.unsupported.size()) +
              " },\n  },\n}\n";
    return Result<std::string>::success(std::move(bundle));
}

Result<std::string> emit_script_members_file(std::string_view schema,
                                             const ScriptMemberResult& result,
                                             const std::vector<CompiledScript>& scripts,
                                             std::string_view rom_sha1) {
    struct OpcodeTotals final {
        std::string name;
        std::uint32_t occurrences = 0;
        std::uint32_t unsupported_occurrences = 0;
        std::set<std::uint32_t> scripts;
    };
    std::map<std::uint32_t, OpcodeTotals> opcode_totals;
    for (const CompiledScript& script : scripts) {
        const ScriptMemberResourceFacts& facts = script.result.resource_facts.front();
        for (const ScriptOpcodeCoverage& opcode : facts.opcodes) {
            OpcodeTotals& total = opcode_totals[opcode.opcode];
            if (total.name.empty())
                total.name = opcode.name;
            else if (total.name != opcode.name)
                return Result<std::string>::failure(
                    invalid("script-member opcode identity differs across planned resources"));
            total.occurrences += opcode.occurrences;
            total.unsupported_occurrences += opcode.unsupported_occurrences;
            total.scripts.insert(facts.script_index);
        }
    }
    // Identical step bodies repeat across a member's cloned scripts
    // (hidden-item pickups): emitting each copy inline repeats every
    // literal and overflows the chunk constant table, so byte-identical
    // bodies used more than once hoist into shared locals, exactly as
    // emitted once.
    std::vector<std::string> step_bodies;
    step_bodies.reserve(scripts.size());
    for (const CompiledScript& script : scripts) {
        std::string body = script.steps;
        if (!body.empty() && body.back() == '\n')
            body.pop_back();
        step_bodies.push_back(std::move(body));
    }
    std::map<std::string, std::size_t> group_first;
    std::map<std::string, std::size_t> group_count;
    std::vector<std::string> group_order;
    for (std::size_t index = 0; index < step_bodies.size(); ++index) {
        const std::string& body = step_bodies[index];
        if (body.empty())
            continue;
        if (group_count[body] == 0U) {
            group_first[body] = index;
            group_order.push_back(body);
        }
        ++group_count[body];
    }
    std::string shared_steps;
    std::map<std::string, std::string> group_names;
    for (const std::string& body : group_order) {
        if (group_count[body] < 2U)
            continue;
        const std::size_t first = group_first[body];
        const std::string name =
            "sharedSteps_" +
            std::to_string(scripts[first].result.resource_facts.front().script_index);
        group_names[body] = name;
        shared_steps += "local ";
        shared_steps += name;
        shared_steps += " = {\n";
        shared_steps += body;
        shared_steps += "\n}\n\n";
    }

    std::string bundle;
    bundle += "-- Generated script member: every script of one script archive member in\n";
    bundle += "-- source order. Do not edit by hand.\n";
    bundle += "local S = require(\"gen4.script\")\n\n";
    bundle += shared_steps;
    bundle += "return {\n";
    bundle += "  schema = \"" + std::string(schema) + "\",\n  scripts = {\n";
    // Each script builds inside its own function prototype: inline, a
    // large member's nested tables share the main chunk's constant
    // table and overflow it (member 141's 256 cloned pickups), while a
    // prototype resets the budget per script.
    for (std::size_t index = 0; index < scripts.size(); ++index) {
        const ScriptMemberResourceFacts& facts = scripts[index].result.resource_facts.front();
        const auto resource_id = lua_string_literal(facts.resource_id);
        if (!resource_id)
            return Result<std::string>::failure(resource_id.error());
        std::string block = script_block_prefix(resource_id.value());
        const auto shared_name = group_names.find(step_bodies[index]);
        if (shared_name != group_names.end())
            block += "      steps = " + shared_name->second + ",\n    }";
        else
            block += "      steps = {\n" + scripts[index].steps + "      },\n    }";
        bundle += "(function() return " + block + " end)(),\n";
    }
    bundle += "  },\n  direct = {\n";
    for (const ScriptMemberResourceFacts& facts : result.resource_facts) {
        bundle += "    [" + std::to_string(facts.script_index) + "] = { audioSequences = {";
        if (const auto appended = append_quoted_list(bundle, facts.audio_sequences); !appended)
            return Result<std::string>::failure(appended.error());
        bundle += " }, scriptTargets = {";
        if (const auto appended = append_quoted_list(bundle, facts.script_targets); !appended)
            return Result<std::string>::failure(appended.error());
        bundle += " }, assetNeeds = {";
        if (const auto appended = append_quoted_list(bundle, facts.asset_needs); !appended)
            return Result<std::string>::failure(appended.error());
        bundle += " } },\n";
    }
    bundle += "  },\n  coverage = {\n    opcodes = {\n";
    for (const auto& [opcode, total] : opcode_totals) {
        const auto name = lua_string_literal(total.name);
        if (!name)
            return Result<std::string>::failure(name.error());
        bundle += "      [" + std::to_string(opcode) + "] = { name = " + name.value() +
                  ", occurrences = " + std::to_string(total.occurrences) +
                  ", scripts = " + std::to_string(total.scripts.size()) + ", status = \"" +
                  std::string(coverage_status(total.occurrences, total.unsupported_occurrences)) +
                  "\", unsupportedOccurrences = " + std::to_string(total.unsupported_occurrences) +
                  " },\n";
    }
    bundle += "    },\n    scripts = {\n";
    for (std::size_t index = 0; index < result.resource_facts.size(); ++index) {
        const ScriptMemberResourceFacts& facts = result.resource_facts[index];
        const auto id = lua_string_literal(facts.resource_id);
        if (!id)
            return Result<std::string>::failure(id.error());
        bundle += "      [" + std::to_string(index + 1U) + "] = { publicId = " + id.value() +
                  ", sourceId = \"hgss.scr_seq." + zero_padded(result.member_id, 4U) + "." +
                  zero_padded(facts.script_index, 3U) + "\", status = \"" +
                  (facts.unsupported.empty() ? "complete" : "partial") + "\", unsupported = {";
        if (const auto appended = append_unsupported_entries(bundle, facts.unsupported); !appended)
            return Result<std::string>::failure(appended.error());
        bundle += " } },\n";
    }
    bundle +=
        "    },\n    source = { repository = \"portemon\", romSha1 = \"" + std::string(rom_sha1) +
        "\" },\n    totals = { members = 1, reachableInstructions = " +
        std::to_string(result.reachable_instruction_count) +
        ", scripts = " + std::to_string(result.resources.size()) + ", supportedInstructions = " +
        std::to_string(result.reachable_instruction_count - result.unsupported.size()) +
        ", unsupportedInstructions = " + std::to_string(result.unsupported.size()) +
        " },\n  },\n}\n";
    return Result<std::string>::success(std::move(bundle));
}

} // namespace portemon::runtime::producer::operation_detail
