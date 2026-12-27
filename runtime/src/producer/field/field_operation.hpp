// Field camera/emotes operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_field_camera(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_field_emotes(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);

[[nodiscard]] Result<PreparedArtifact>
execute_field_camera(const FieldCameraOperation& camera_operation,
                     OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_field_emotes(const FieldEmotesOperation& emotes_operation,
                     OperationExecutionContext context);

} // namespace portemon::runtime::producer::operation_detail
