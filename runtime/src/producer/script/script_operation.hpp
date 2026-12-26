// Script member/summary and source-plan operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

#include <string_view>

namespace portemon::runtime::producer::operation_detail {

// Generated script output paths: the single spelling shared by decoding,
// validation, summary emission, and profile checks.
inline constexpr std::string_view script_generations_directory =
    "data/generated/script/generations/";
inline constexpr std::string_view script_index_path = "data/generated/script/active/index.lua";
inline constexpr std::string_view script_coverage_path = "data/generated/script/active/coverage.md";

[[nodiscard]] Result<Operation> decode_source_plan(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_script_member(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_script_summary(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs);

[[nodiscard]] Result<OperationSelector> validate_script_member_selector(const InputValue& selector);
[[nodiscard]] Result<std::monostate> validate_source_plan_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_script_summary_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_script_member_selected_result(const OperationSelector& selector,
                                       const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_script_summary_result_paths(const OperationResult&,
                                     const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_script_member(const ScriptMemberOperation& script_operation,
                      OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact>
execute_script_summary(const ScriptSummaryOperation& script_summary,
                       OperationExecutionContext context);

[[nodiscard]] Result<PreparedArtifact> execute_source_plan(const SourcePlan& source_plan,
                                                           OperationExecutionContext context);

[[nodiscard]] bool valid_source_plan_configuration(const SourcePlan& configuration);
[[nodiscard]] bool valid_script_member_configuration(const ScriptMemberOperation& configuration);
[[nodiscard]] bool valid_script_summary_configuration(const ScriptSummaryOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
