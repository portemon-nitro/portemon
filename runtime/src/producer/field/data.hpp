// Closed single-map field-data compilation (hgss.map_data).
#pragma once

#include "runtime/src/producer/job.hpp"

namespace portemon::runtime::producer::field_data {

[[nodiscard]] Result<PreparedArtifact>
compile_map_data(const MapDataOperation& operation, const JobRef& job, std::vector<JobRef> depends,
                 const rom::SourceOwner& source,
                 const std::shared_ptr<storage::ByteAccounting>& accounting,
                 const MapSelector& selector, std::string_view producer_fingerprint,
                 std::string_view version_id);

} // namespace portemon::runtime::producer::field_data
