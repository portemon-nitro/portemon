// Mon catalog/layout/visual and page-pack operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/ui/raster.hpp"

#include <array>
#include <string>

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_mon_catalog(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_layout(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_icon_visual(const InputValue& sources,
                                                       const InputValue& parameters,
                                                       const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_portrait_visual(const InputValue& sources,
                                                           const InputValue& parameters,
                                                           const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_indexed_portrait(const InputValue& sources,
                                                            const InputValue& parameters,
                                                            const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_mon_page_pack(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);

[[nodiscard]] Result<OperationSelector>
validate_mon_icon_visual_selector(const InputValue& selector);
[[nodiscard]] Result<OperationSelector>
validate_mon_portrait_visual_selector(const InputValue& selector);
[[nodiscard]] Result<OperationSelector> validate_mon_page_selector(const InputValue& selector);
[[nodiscard]] Result<std::monostate> validate_mon_icon_visual_result(const MonIconVisualOperation&,
                                                                     const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_mon_portrait_visual_result(const MonPortraitVisualOperation&,
                                    const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_page_pack_result(const MonPagePackOperation&,
                                                                   const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_mon_indexed_portrait_result(const MonIndexedPortraitOperation&,
                                     const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_catalog_result(const MonCatalogOperation&,
                                                                 const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_layout_result(const MonLayoutOperation&,
                                                                const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_icon_visual_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_indexed_portrait_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_portrait_visual_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_page_pack_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_mon_catalog_layout_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_mon_catalog_result_paths(const OperationResult&,
                                  const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_mon_indexed_portrait_result_paths(const OperationResult&,
                                           const std::vector<std::string>& output_paths);

// The canonical icon appearance discriminator: a DJB2 content hash per decoded
// frame ("<hash:08x>:<byte count>"), joined with "|" in frame order and hashed
// again.
[[nodiscard]] std::string icon_appearance_hash(const std::array<raster::Image, 2>& frames);

[[nodiscard]] Result<PreparedArtifact> execute_mon_catalog(const MonCatalogOperation& mon_operation,
                                                           OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_layout(const MonLayoutOperation& layout_operation, OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_icon_visual(const MonIconVisualOperation& visual_operation,
                        OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_portrait_visual(const MonPortraitVisualOperation& visual_operation,
                            OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_indexed_portrait(const MonIndexedPortraitOperation& indexed_operation,
                             OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_mon_page_pack(const MonPagePackOperation& pack_operation,
                      OperationExecutionContext context);

} // namespace portemon::runtime::producer::operation_detail
