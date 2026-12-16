// Field camera/weather/emotes operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

[[nodiscard]] Result<Operation> decode_field_camera(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_field_weather(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_field_emotes(const InputValue& sources,
                                                    const InputValue& parameters,
                                                    const InputValue& outputs);

[[nodiscard]] Result<PreparedArtifact>
execute_field_camera(const FieldCameraOperation& camera_operation,
                     OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_field_weather(const FieldWeatherOperation& weather_operation,
                      OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_field_emotes(const FieldEmotesOperation& emotes_operation,
                     OperationExecutionContext context);

[[nodiscard]] bool valid_field_camera_configuration(const FieldCameraOperation& configuration);
[[nodiscard]] bool valid_field_weather_configuration(const FieldWeatherOperation& configuration);
[[nodiscard]] bool valid_field_emotes_configuration(const FieldEmotesOperation& configuration);
void hash_field_camera_configuration(codec::Sha256& producer_context,
                                     const FieldCameraOperation& configuration);
void hash_field_weather_configuration(codec::Sha256& producer_context,
                                      const FieldWeatherOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
