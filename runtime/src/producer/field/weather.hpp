// Field-weather catalog projection and cache output.
#pragma once

#include "runtime/src/producer/job.hpp"

namespace portemon::runtime::producer::field_weather {

[[nodiscard]] Result<PreparedArtifact>
compile_weather(const FieldWeatherOperation& operation, const JobRef& job,
                std::vector<JobRef> depends, const rom::SourceOwner& source,
                const std::shared_ptr<storage::ByteAccounting>& accounting);

} // namespace portemon::runtime::producer::field_weather
