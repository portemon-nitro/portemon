// Catalog-resource operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_g2d_catalog_resource(const InputValue& sources,
                                                            const InputValue& parameters,
                                                            const InputValue& outputs);
[[nodiscard]] Result<std::monostate>
validate_g2d_catalog_resource_result(const G2dCatalogResourceOperation& catalog_operation,
                                     const OperationResult& result);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_catalog_resource(const G2dCatalogResourceOperation& catalog_operation,
                             OperationExecutionContext context);
[[nodiscard]] bool
valid_g2d_catalog_resource_configuration(const G2dCatalogResourceOperation& configuration);
void hash_g2d_catalog_resource_configuration(codec::Sha256& producer_context,
                                             const G2dCatalogResourceOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
