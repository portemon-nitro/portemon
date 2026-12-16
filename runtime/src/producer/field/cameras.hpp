// Field-camera operation compilation.
#pragma once

#include "runtime/src/producer/job.hpp"

namespace portemon::runtime::producer::field_camera {

[[nodiscard]] Result<PreparedArtifact>
compile_cameras(const FieldCameraOperation& operation, const JobRef& job,
                std::vector<JobRef> depends, const rom::SourceOwner& source,
                const std::shared_ptr<storage::ByteAccounting>& accounting);

} // namespace portemon::runtime::producer::field_camera
