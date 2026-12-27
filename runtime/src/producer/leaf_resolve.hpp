// Worker-side substitution of finalize leaf references.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/job.hpp"

#include <map>
#include <memory>
#include <vector>

namespace portemon::runtime::producer {

// The value stored under `key`, null when absent. A table whose entries are
// ordered by key (`ordered`) is searched by bisection; otherwise a miss on the
// ordered probe falls back to a scan, since operation-built descriptors
// embedded in a projection need not be ordered.
[[nodiscard]] const LiteralValue* find_projection_entry(const LiteralValue::Table& table,
                                                        const LiteralKey& key, bool ordered);
// Whether every table of the tree is ordered by key, so lookups may bisect.
[[nodiscard]] bool projection_is_ordered(const LiteralValue& value);

// The projection of a job result, ready for ordered lookups.
[[nodiscard]] Result<std::shared_ptr<const ProjectedResult>>
make_projection(const OperationResult& result);

// The value at `path` inside a projected result; fails with "path leaves the
// result" or "path is absent from the result". The pointer stays valid as
// long as `projected` does.
[[nodiscard]] Result<const LiteralValue*> walk_projection_path(const LiteralValue& projected,
                                                               const std::vector<LiteralKey>& path);

// Replaces every leaf reference in a finalize record value with the value it
// names inside the dependency's projected result, so the result encodes
// exactly as if Lua had written the value inline. Each dependency is
// projected at most once per resolver, unless a worker already prepared its
// projection; a reference to an undeclared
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
    std::map<JobRef, std::shared_ptr<const ProjectedResult>> projected_;
};

} // namespace portemon::runtime::producer
