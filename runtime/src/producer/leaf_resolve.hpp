// Worker-side substitution of finalize leaf references.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/job.hpp"

#include <map>
#include <vector>

namespace portemon::runtime::producer {

// Replaces every leaf reference in a finalize record value with the value it
// names inside the dependency's projected result, so the result encodes
// exactly as if Lua had written the value inline. Each dependency is
// projected at most once per resolver; a reference to an undeclared
// dependency or an absent path fails with an error naming both.
class LeafResolver final {
  public:
    explicit LeafResolver(const std::vector<DependencyArtifact>& dependencies)
        : dependencies_(dependencies) {}

    [[nodiscard]] Result<LiteralValue> resolve(const LiteralValue& value);

  private:
    [[nodiscard]] Result<LiteralValue> resolve_leaf(const LeafRef& leaf);
    [[nodiscard]] Result<LiteralValue> resolve_value(const LiteralValue& value, std::size_t depth);

    const std::vector<DependencyArtifact>& dependencies_;
    std::map<JobRef, LiteralValue> projected_;
};

} // namespace portemon::runtime::producer
