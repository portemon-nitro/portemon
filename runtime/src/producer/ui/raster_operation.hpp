// Raster compose/metrics/pack/indexed-highlights operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_raster_compose(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_raster_metrics(const InputValue& sources,
                                                      const InputValue& parameters,
                                                      const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_raster_pack(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_raster_indexed_highlights(const InputValue& sources,
                                                                 const InputValue& parameters,
                                                                 const InputValue& outputs);

[[nodiscard]] Result<std::monostate>
validate_raster_compose_result(const RasterComposeOperation& compose_operation,
                               const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_raster_metrics_result(const RasterMetricsOperation& metrics_operation,
                               const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_raster_pack_result(const RasterPackOperation& pack_operation,
                            const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_raster_indexed_highlights_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_raster_indexed_highlights_result_paths(const OperationResult& result,
                                                const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_raster_compose_result_paths(const OperationResult& result,
                                     const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_raster_pack_result_paths(const OperationResult& result,
                                  const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_raster_metrics_result_paths(const OperationResult& result,
                                     const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact>
execute_raster_compose(const RasterComposeOperation& raster_compose,
                       OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_raster_metrics(const RasterMetricsOperation& raster_metrics,
                       OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_raster_indexed_highlights(const RasterIndexedHighlightsOperation& highlights_op,
                                  OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_raster_pack(const RasterPackOperation& raster_pack,
                                                           OperationExecutionContext context);

[[nodiscard]] bool valid_raster_compose_configuration(const RasterComposeOperation& configuration);
[[nodiscard]] bool valid_raster_metrics_configuration(const RasterMetricsOperation& configuration);
[[nodiscard]] bool valid_raster_pack_configuration(const RasterPackOperation& configuration);
[[nodiscard]] bool valid_raster_indexed_highlights_configuration(
    const RasterIndexedHighlightsOperation& configuration);
void hash_raster_compose_configuration(codec::Sha256& producer_context,
                                       const RasterComposeOperation& configuration);
void hash_raster_metrics_configuration(codec::Sha256& producer_context,
                                       const RasterMetricsOperation& configuration);
void hash_raster_pack_configuration(codec::Sha256& producer_context,
                                    const RasterPackOperation& configuration);
void hash_raster_indexed_highlights_configuration(
    codec::Sha256& producer_context, const RasterIndexedHighlightsOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
