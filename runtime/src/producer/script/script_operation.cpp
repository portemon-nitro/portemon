// Script member compilation orchestration and script-member/summary execution.
#include "runtime/src/producer/script/script_operation.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/script/script_internal.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

Result<CompiledScript> finalize_compiled_script(const ScriptMemberOperation& operation,
                                                ScriptMemberResult result,
                                                const DecodedScript& decoded,
                                                LoweredScript lowered) {
    const std::vector<ScriptInstruction>& instructions = decoded.instructions;
    // Coverage and asset needs derive from the emitted steps: unsupported
    // attribution counts exactly the instructions whose lowering produced
    // an unsupported step, and every emitted op is looked up once in the
    // recipe production-needs table.
    std::map<std::uint32_t, std::uint32_t> unsupported_occurrences;
    for (std::size_t index = 0; index < instructions.size(); ++index) {
        if (!lowered.emitted_unsupported[index] || !decoded.reachable[index])
            continue;
        const ScriptInstruction& instruction = instructions[index];
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), instruction.opcode,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        result.unsupported.push_back({instruction.opcode, spec->name, instruction.offset});
        ++unsupported_occurrences[instruction.opcode];
    }
    for (std::size_t cursor = 0;;) {
        const std::size_t step = lowered.steps.find("{ op = \"", cursor);
        if (step == std::string::npos)
            break;
        const std::size_t name_begin = step + 8U;
        const std::size_t name_end = lowered.steps.find('"', name_begin);
        if (name_end == std::string::npos)
            break;
        const std::string_view emitted_op{lowered.steps.data() + name_begin, name_end - name_begin};
        const auto need = std::lower_bound(
            operation.production_needs.begin(), operation.production_needs.end(), emitted_op,
            [](const ScriptProductionNeed& candidate, std::string_view value) {
                return candidate.operation < value;
            });
        if (need != operation.production_needs.end() && need->operation == emitted_op)
            result.asset_needs.insert(result.asset_needs.end(), need->asset_keys.begin(),
                                      need->asset_keys.end());
        cursor = name_end + 1U;
    }
    result.asset_needs.insert(result.asset_needs.end(), lowered.step_asset_needs.begin(),
                              lowered.step_asset_needs.end());
    std::sort(result.asset_needs.begin(), result.asset_needs.end());
    result.asset_needs.erase(std::unique(result.asset_needs.begin(), result.asset_needs.end()),
                             result.asset_needs.end());
    std::map<std::uint32_t, std::uint32_t> opcode_occurrences;
    for (const ScriptInstruction& instruction : instructions)
        ++opcode_occurrences[instruction.opcode];
    std::sort(result.unsupported.begin(), result.unsupported.end(),
              [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                  return left.source_offset < right.source_offset;
              });
    ScriptMemberResourceFacts resource_facts{result.resources.front().script_index,
                                             result.resources.front().resource_id,
                                             result.source_offsets.front(),
                                             result.instruction_count,
                                             result.reachable_instruction_count,
                                             result.audio_sequences,
                                             result.script_targets,
                                             result.asset_needs,
                                             result.unsupported,
                                             {}};
    for (const auto& [command, occurrences] : opcode_occurrences) {
        const auto spec = std::lower_bound(
            operation.command_catalog.begin(), operation.command_catalog.end(), command,
            [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        resource_facts.opcodes.push_back(
            {command, spec->name, occurrences, unsupported_occurrences[command]});
    }
    result.resource_facts.push_back(std::move(resource_facts));
    return Result<CompiledScript>::success(
        CompiledScript{std::move(result), std::move(lowered.steps)});
}

Result<CompiledScript> compile_script_member_single(const SourceInventory& inventory,
                                                    const SourceScriptResource& planned_resource,
                                                    const ScriptMemberOperation& operation,
                                                    std::uint32_t member_id,
                                                    std::size_t member_script_count,
                                                    std::span<const std::byte> bytes) {
    auto decoded = decode_script_member_instructions(inventory, planned_resource, operation,
                                                     member_id, member_script_count, bytes);
    if (!decoded)
        return Result<CompiledScript>::failure(decoded.error());
    auto lowered = lower_script_member_steps(operation, member_id, decoded.value());
    if (!lowered)
        return Result<CompiledScript>::failure(lowered.error());
    const std::uint32_t reachable_count = static_cast<std::uint32_t>(
        std::count(decoded.value().reachable.begin(), decoded.value().reachable.end(), true));
    ScriptMemberResult result{member_id,
                              inventory.script_generation_key,
                              inventory.script_generation_key +
                                  ":member:" + std::to_string(member_id),
                              {planned_resource},
                              {decoded.value().source_offset},
                              {},
                              decoded.value().audio_sequences,
                              decoded.value().script_targets,
                              {},
                              static_cast<std::uint32_t>(decoded.value().instructions.size()),
                              reachable_count,
                              {}};
    return finalize_compiled_script(operation, std::move(result), decoded.value(),
                                    std::move(lowered.value()));
}

Result<std::pair<ScriptMemberResult, std::string>>
compile_script_member(const SourceInventory& inventory, const ScriptMemberOperation& operation,
                      std::uint32_t member_id, const rom::SourceOwner& source,
                      const std::shared_ptr<storage::ByteAccounting>& accounting,
                      const std::shared_ptr<const std::atomic<bool>>& cancelled) {
    const auto planned =
        std::lower_bound(inventory.script_members.begin(), inventory.script_members.end(),
                         member_id, [](const SourceScriptMember& candidate, std::uint32_t value) {
                             return candidate.member_id < value;
                         });
    if (planned == inventory.script_members.end() || planned->member_id != member_id ||
        planned->resources.empty())
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(
            invalid("script-member selector has no planned resources"));
    auto decoded_member =
        rom::read_narc_member(source, operation.scripts_path, member_id, accounting);
    if (!decoded_member)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(decoded_member.error());
    const std::span<const std::byte> member_bytes = decoded_member.value()->bytes();
    if (planned->resources.size() == 1U) {
        auto one = compile_script_member_single(inventory, planned->resources.front(), operation,
                                                member_id, planned->resources.size(), member_bytes);
        if (!one)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(one.error());
        auto bundle = emit_script_member_file(inventory.script_member_schema, one.value().result,
                                              one.value().steps, source->sha1());
        if (!bundle)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(bundle.error());
        return Result<std::pair<ScriptMemberResult, std::string>>::success(
            {std::move(one.value().result), std::move(bundle.value())});
    }

    ScriptMemberResult result{member_id,
                              inventory.script_generation_key,
                              inventory.script_generation_key +
                                  ":member:" + std::to_string(member_id),
                              planned->resources,
                              {},
                              {},
                              {},
                              {},
                              {},
                              0U,
                              0U,
                              {}};
    std::vector<CompiledScript> scripts;
    for (const SourceScriptResource& resource : planned->resources) {
        if (cancelled != nullptr && cancelled->load(std::memory_order_acquire))
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                Error{ErrorCode::cancelled, "script-member compilation was cancelled"});
        auto one = compile_script_member_single(inventory, resource, operation, member_id,
                                                planned->resources.size(), member_bytes);
        if (!one)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(one.error());
        ScriptMemberResult& member = one.value().result;
        if (member.resource_facts.size() != 1U || member.resources.size() != 1U ||
            member.resources.front() != resource)
            return Result<std::pair<ScriptMemberResult, std::string>>::failure(
                invalid("script-member compiler returned mismatched source-slot facts"));
        result.source_offsets.push_back(member.source_offsets.front());
        result.instruction_count += member.instruction_count;
        result.reachable_instruction_count += member.reachable_instruction_count;
        result.unsupported.insert(result.unsupported.end(), member.unsupported.begin(),
                                  member.unsupported.end());
        result.audio_sequences.insert(result.audio_sequences.end(), member.audio_sequences.begin(),
                                      member.audio_sequences.end());
        result.script_targets.insert(result.script_targets.end(), member.script_targets.begin(),
                                     member.script_targets.end());
        result.asset_needs.insert(result.asset_needs.end(), member.asset_needs.begin(),
                                  member.asset_needs.end());
        result.resource_facts.push_back(member.resource_facts.front());
        scripts.push_back(std::move(one.value()));
    }
    const auto canonicalize = [](std::vector<std::string>& values) {
        std::sort(values.begin(), values.end());
        values.erase(std::unique(values.begin(), values.end()), values.end());
    };
    canonicalize(result.audio_sequences);
    canonicalize(result.script_targets);
    canonicalize(result.asset_needs);
    std::sort(result.unsupported.begin(), result.unsupported.end(),
              [](const ScriptUnsupported& left, const ScriptUnsupported& right) {
                  return left.source_offset < right.source_offset;
              });
    auto bundle =
        emit_script_members_file(inventory.script_member_schema, result, scripts, source->sha1());
    if (!bundle)
        return Result<std::pair<ScriptMemberResult, std::string>>::failure(bundle.error());
    return Result<std::pair<ScriptMemberResult, std::string>>::success(
        {std::move(result), std::move(bundle.value())});
}

struct ResourceClosure final {
    std::set<std::string> audio;
    std::set<std::string> assets;
    std::vector<std::string> targets;
};

struct SummaryAccumulation final {
    std::vector<JobRef> expected{{"source-plan", ""}};
    // Index records by resource id, so the published order is the sorted id order.
    std::map<std::string, LiteralValue> resources;
    std::vector<std::uint32_t> script_ids;
    // Direct facts and, after `close_summary_targets`, the transitive closure
    // of every planned script, keyed by resource id.
    std::map<std::string, ResourceClosure> by_resource;
    std::uint32_t reachable_instruction_count = 0;
    std::uint32_t unsupported_instruction_count = 0;
};
Result<std::monostate>
collect_summary_dependencies(const OperationExecutionContext& context,
                             const SourceInventory*& inventory,
                             std::map<std::uint32_t, const DependencyArtifact*>& members) {
    std::size_t source_plan_count = 0;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (!dependency.result)
            return Result<std::monostate>::failure(
                invalid("script-summary dependency result is missing"));
        if (dependency.job.family == "source-plan") {
            ++source_plan_count;
            if (!dependency.job.selector.empty())
                return Result<std::monostate>::failure(
                    invalid("script-summary source-plan context.selector is invalid"));
            inventory = std::get_if<SourceInventory>(dependency.result.get());
            if (inventory == nullptr)
                return Result<std::monostate>::failure(
                    invalid("script-summary source-plan result is invalid"));
        } else if (dependency.job.family == "script-member") {
            std::uint32_t member_id = 0;
            constexpr std::string_view prefix{"script-member:"};
            const std::string_view key = dependency.job.selector;
            const std::string_view id =
                key.starts_with(prefix) ? key.substr(prefix.size()) : std::string_view{};
            const auto parsed = std::from_chars(id.data(), id.data() + id.size(), member_id);
            const auto* result = std::get_if<ScriptMemberResult>(dependency.result.get());
            if (!key.starts_with(prefix) || parsed.ec != std::errc{} ||
                parsed.ptr != id.data() + id.size() || result == nullptr ||
                result->member_id != member_id || !members.emplace(member_id, &dependency).second)
                return Result<std::monostate>::failure(
                    invalid("script-summary member dependency is invalid"));
        } else {
            return Result<std::monostate>::failure(
                invalid("script-summary has an unexpected dependency"));
        }
    }
    if (source_plan_count != 1U || inventory == nullptr)
        return Result<std::monostate>::failure(
            invalid("script-summary requires exactly one source-plan result"));
    return Result<std::monostate>::success();
}

Result<std::monostate>
index_summary_resources(const SourceInventory* inventory,
                        std::map<std::string, std::uint32_t>& resource_members) {
    std::set<std::string> selected_script_resources;
    for (const SourceScriptMember& planned : inventory->script_members) {
        for (const SourceScriptResource& resource : planned.resources) {
            if (!selected_script_resources.insert(resource.resource_id).second)
                return Result<std::monostate>::failure(
                    invalid("script-summary source plan repeats a resource identity"));
            resource_members.emplace(resource.resource_id, planned.member_id);
        }
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
collect_summary_member_facts(const SourceInventory* inventory,
                             const std::map<std::uint32_t, const DependencyArtifact*>& members,
                             const std::map<std::string, std::uint32_t>& resource_members,
                             SummaryAccumulation& accumulation) {
    auto& expected = accumulation.expected;
    auto& resources = accumulation.resources;
    auto& script_ids = accumulation.script_ids;
    auto& by_resource = accumulation.by_resource;
    auto& reachable_instruction_count = accumulation.reachable_instruction_count;
    auto& unsupported_instruction_count = accumulation.unsupported_instruction_count;
    (void)expected;
    for (const SourceScriptMember& planned : inventory->script_members) {
        const auto found = members.find(planned.member_id);
        if (found == members.end())
            return Result<std::monostate>::failure(
                invalid("script-summary selected member is missing"));
        const auto* compiled = std::get_if<ScriptMemberResult>(found->second->result.get());
        if (compiled == nullptr || compiled->generation_key != inventory->script_generation_key ||
            compiled->marker !=
                inventory->script_generation_key + ":member:" + std::to_string(planned.member_id) ||
            compiled->resources != planned.resources ||
            compiled->source_offsets.size() != planned.resources.size() ||
            compiled->resource_facts.size() != planned.resources.size() ||
            compiled->instruction_count < compiled->resources.size())
            return Result<std::monostate>::failure(
                invalid("script-summary member facts do not match the source plan"));
        for (std::size_t slot = 0; slot < planned.resources.size(); ++slot) {
            const ScriptMemberResourceFacts& facts = compiled->resource_facts[slot];
            if (facts.resource_id != planned.resources[slot].resource_id)
                return Result<std::monostate>::failure(
                    invalid("script-summary member facts do not match the source plan"));
            for (const std::string& target : facts.script_targets) {
                if (resource_members.find(target) == resource_members.end())
                    return Result<std::monostate>::failure(
                        invalid("script-summary member target is not source selected"));
            }
            ResourceClosure& closure = by_resource[facts.resource_id];
            closure.audio.insert(facts.audio_sequences.begin(), facts.audio_sequences.end());
            closure.assets.insert(facts.asset_needs.begin(), facts.asset_needs.end());
            closure.targets = facts.script_targets;
        }
        const DependencyArtifact& member_artifact = *found->second;
        if (member_artifact.outputs.size() != 1U ||
            member_artifact.outputs.front().path !=
                std::string(script_generations_directory) + inventory->script_generation_key + "/" +
                    zero_padded(planned.member_id, 4U) + ".lua" ||
            !member_artifact.outputs.front().blob.materialize())
            return Result<std::monostate>::failure(
                invalid("script-summary member output is missing or corrupt"));
        expected.push_back({"script-member", "script-member:" + std::to_string(planned.member_id)});
        for (const SourceScriptResource& resource : planned.resources) {
            resources.emplace(
                resource.resource_id,
                literal_record({{"id", literal_string(resource.resource_id)},
                                {"member", literal_number(planned.member_id)},
                                {"scriptIndex", literal_number(resource.script_index)}}));
            script_ids.push_back(planned.member_id);
        }
        reachable_instruction_count += compiled->reachable_instruction_count;
        unsupported_instruction_count += static_cast<std::uint32_t>(compiled->unsupported.size());
    }
    return Result<std::monostate>::success();
}

// Each script's audio and asset needs grow by those of the scripts it jumps
// to until nothing changes, so cycles converge.
void close_summary_targets(SummaryAccumulation& accumulation) {
    auto& by_resource = accumulation.by_resource;
    bool closure_changed = true;
    while (closure_changed) {
        closure_changed = false;
        for (auto& [resource_id, closure] : by_resource) {
            for (const std::string& target : closure.targets) {
                const ResourceClosure& reached = by_resource.at(target);
                for (const std::string& sequence : reached.audio)
                    closure_changed |= closure.audio.insert(sequence).second;
                for (const std::string& asset : reached.assets)
                    closure_changed |= closure.assets.insert(asset).second;
            }
        }
    }
}

// A member publishes the union of its scripts' closures.
void build_summary_closures(const SourceInventory* inventory, SummaryAccumulation& accumulation,
                            std::vector<std::pair<std::string, LiteralValue>>& audio_closure,
                            std::vector<std::pair<std::string, LiteralValue>>& asset_closure,
                            std::vector<ScriptMemberAudio>& member_audio) {
    for (const SourceScriptMember& planned : inventory->script_members) {
        std::set<std::string> member_audio_set;
        std::set<std::string> member_asset_set;
        for (const SourceScriptResource& resource : planned.resources) {
            const ResourceClosure& closure = accumulation.by_resource.at(resource.resource_id);
            member_audio_set.insert(closure.audio.begin(), closure.audio.end());
            member_asset_set.insert(closure.assets.begin(), closure.assets.end());
        }
        std::vector<LiteralValue> audio;
        std::vector<LiteralValue> assets;
        audio.reserve(member_audio_set.size());
        assets.reserve(member_asset_set.size());
        for (const std::string& sequence : member_audio_set)
            audio.push_back(literal_string(sequence));
        for (const std::string& asset : member_asset_set)
            assets.push_back(literal_string(asset));
        const std::string member_key = std::to_string(planned.member_id);
        member_audio.push_back(ScriptMemberAudio{
            planned.member_id, {member_audio_set.begin(), member_audio_set.end()}});
        audio_closure.emplace_back(member_key, literal_array(std::move(audio)));
        asset_closure.emplace_back(member_key, literal_array(std::move(assets)));
    }
}

} // namespace

Result<PreparedArtifact> execute_script_member(const ScriptMemberOperation& script_operation,
                                               OperationExecutionContext context) {
    const auto* selected = std::get_if<ScriptMemberSelector>(&context.selector);
    if (selected == nullptr || !context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("script-member requires its context.selector and verified ROM"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (dependency.job.family == "source-plan" && dependency.job.selector.empty() &&
            dependency.result) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("script-member has ambiguous source-plan dependencies"));
            inventory = std::get_if<SourceInventory>(dependency.result.get());
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("script-member requires the source-plan dependency result"));
    if (!std::binary_search(inventory->script_member_ids.begin(),
                            inventory->script_member_ids.end(), selected->member_id) ||
        script_operation.scripts_path.empty())
        return Result<PreparedArtifact>::failure(
            invalid("script-member context.selector or source path is not source selected"));
    auto compiled =
        compile_script_member(*inventory, script_operation, selected->member_id,
                              context.source_owner, context.accounting, context.cancelled);
    if (!compiled)
        return Result<PreparedArtifact>::failure(compiled.error());
    const std::string path = script_operation.bundle.directory + inventory->script_generation_key +
                             "/" + zero_padded(selected->member_id, 4U) +
                             script_operation.bundle.suffix;
    OperationResult result{std::move(compiled.value().first)};
    auto logical = make_buffer(compiled.value().second, context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<std::string> paths{path};
    auto paths_valid = validate_operation_result_paths(result, paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(result)});
}

Result<PreparedArtifact> execute_script_summary(const ScriptSummaryOperation& script_summary,
                                                OperationExecutionContext context) {
    const SourceInventory* inventory = nullptr;
    std::map<std::uint32_t, const DependencyArtifact*> members;
    if (const auto collected = collect_summary_dependencies(context, inventory, members);
        !collected)
        return Result<PreparedArtifact>::failure(collected.error());
    if (members.size() != inventory->script_member_ids.size())
        return Result<PreparedArtifact>::failure(
            invalid("script-summary member coverage is incomplete"));
    std::map<std::string, std::uint32_t> resource_members;
    if (const auto indexed = index_summary_resources(inventory, resource_members); !indexed)
        return Result<PreparedArtifact>::failure(indexed.error());
    SummaryAccumulation accumulation;
    if (const auto facts =
            collect_summary_member_facts(inventory, members, resource_members, accumulation);
        !facts)
        return Result<PreparedArtifact>::failure(facts.error());
    close_summary_targets(accumulation);
    std::vector<std::pair<std::string, LiteralValue>> audio_closure;
    std::vector<std::pair<std::string, LiteralValue>> asset_closure;
    std::vector<ScriptMemberAudio> member_audio;
    build_summary_closures(inventory, accumulation, audio_closure, asset_closure, member_audio);
    auto& expected = accumulation.expected;
    auto& resources = accumulation.resources;
    auto& script_ids = accumulation.script_ids;
    auto& reachable_instruction_count = accumulation.reachable_instruction_count;
    auto& unsupported_instruction_count = accumulation.unsupported_instruction_count;
    if (context.depends.size() != expected.size() ||
        std::any_of(expected.begin(), expected.end(), [&](const JobRef& ref) {
            return std::find(context.depends.begin(), context.depends.end(), ref) ==
                   context.depends.end();
        }))
        return Result<PreparedArtifact>::failure(
            invalid("script-summary dependency roster is incomplete"));
    std::vector<LiteralValue> resource_records;
    resource_records.reserve(resources.size());
    for (auto& [resource_id, record] : resources)
        resource_records.push_back(std::move(record));
    LiteralValue index = literal_record(
        {{"schema", literal_string(std::string(schema_ids::script_index_schema))},
         {"version", literal_string(std::string(context.version_id))},
         {"generation", literal_string(inventory->script_generation_key)},
         {"marker", literal_string(inventory->script_marker)},
         {"memberCount",
          literal_number(static_cast<std::uint32_t>(inventory->script_member_ids.size() +
                                                    inventory->skipped_script_member_ids.size()))},
         {"scriptMemberCount",
          literal_number(static_cast<std::uint32_t>(inventory->script_member_ids.size()))},
         {"skippedMemberCount",
          literal_number(static_cast<std::uint32_t>(inventory->skipped_script_member_ids.size()))},
         {"scriptCount", literal_number(static_cast<std::uint32_t>(resources.size()))},
         {"resourceCount", literal_number(static_cast<std::uint32_t>(resources.size()))},
         {"resources", literal_array(std::move(resource_records))},
         {"memberAudioSequences", literal_record(std::move(audio_closure))},
         {"memberAssetNeeds", literal_record(std::move(asset_closure))}});
    auto encoded_index = codec::encode_lua_data(index);
    const std::string_view marker = inventory->script_marker;
    const std::size_t first_separator = marker.find(':');
    const std::size_t last_separator = marker.rfind(':');
    if (first_separator == std::string_view::npos || last_separator == first_separator ||
        last_separator - first_separator - 1U != 40U)
        return Result<PreparedArtifact>::failure(
            invalid("script-summary source-plan marker has no ROM identity"));
    const std::string rom_sha1(
        marker.substr(first_separator + 1U, last_separator - first_separator - 1U));
    std::string coverage =
        "# HGSS script coverage\n\nSource: portemon@" + rom_sha1 +
        "\n\n| Metric | Count |\n|---|---:|\n| Members | " +
        std::to_string(inventory->script_member_ids.size()) + " |\n| Scripts | " +
        std::to_string(script_ids.size()) + " |\n| Reachable instructions | " +
        std::to_string(reachable_instruction_count) + " |\n| Supported instructions | " +
        std::to_string(reachable_instruction_count - unsupported_instruction_count) +
        " |\n| Unsupported instructions | " + std::to_string(unsupported_instruction_count) +
        " |\n";
    if (!encoded_index)
        return Result<PreparedArtifact>::failure(encoded_index.error());
    const std::string path = script_summary.index.path;
    const std::string coverage_path = script_summary.coverage.path;
    std::vector<std::string> paths{path, coverage_path};
    ScriptSummaryResult result{inventory->script_generation_key, inventory->script_marker,
                               inventory->script_member_ids, std::move(member_audio)};
    OperationResult operation_result{std::move(result)};
    auto paths_valid = validate_operation_result_paths(operation_result, paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    for (const auto& [output_path, bytes] : std::array<std::pair<std::string, std::string>, 2>{
             std::pair{path, std::move(encoded_index).value()},
             std::pair{coverage_path, std::move(coverage)}}) {
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        outputs.push_back({output_path, std::move(packed).value()});
    }
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

} // namespace portemon::runtime::producer::operation_detail
