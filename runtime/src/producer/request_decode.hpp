// Pure request/profile decoding for the producer bridge: InputValue
// trees in, closed producer values out, with no Lua state involved.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/session.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <memory>
#include <vector>

namespace portemon::runtime::producer {

[[nodiscard]] Result<Profile>
decode_profile(const InputValue& value, const std::shared_ptr<storage::ByteAccounting>& accounting);
[[nodiscard]] Result<JobRef> decode_job_ref(const InputValue& value);
[[nodiscard]] Result<std::vector<JobRef>> decode_job_refs(const InputValue& value);
[[nodiscard]] Result<Restore> decode_restore(const InputValue& value);
[[nodiscard]] Result<BundleFinalize> decode_finalize(const InputValue& value);
[[nodiscard]] Result<RequestPlan> decode_request_plan(const InputValue& value);
[[nodiscard]] Result<ScopePlan> decode_scope_plan(const InputValue& value);

} // namespace portemon::runtime::producer
