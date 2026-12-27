// The declared job graph and sweep order persisted next to the scopes.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/job_graph.hpp"
#include "runtime/src/producer/profile.hpp"

#include <functional>
#include <mutex>
#include <span>
#include <string>
#include <vector>

namespace portemon::runtime::storage {

// The encoded graph record, produced at most once: every later snapshot cut
// shares the same bytes.
class SnapshotGraph final {
  public:
    explicit SnapshotGraph(std::function<std::string()> encode) : encode_(std::move(encode)) {}
    explicit SnapshotGraph(std::string bytes) : bytes_(std::move(bytes)) {}
    SnapshotGraph(const SnapshotGraph&) = delete;
    SnapshotGraph& operator=(const SnapshotGraph&) = delete;
    SnapshotGraph(SnapshotGraph&&) = delete;
    SnapshotGraph& operator=(SnapshotGraph&&) = delete;
    ~SnapshotGraph() = default;

    [[nodiscard]] const std::string& bytes() const {
        std::call_once(once_, [this] {
            if (encode_)
                bytes_ = encode_();
            encode_ = nullptr;
        });
        return bytes_;
    }

  private:
    mutable std::once_flag once_;
    mutable std::function<std::string()> encode_;
    mutable std::string bytes_;
};

// `family_names` is indexed by the graph's family indices.
[[nodiscard]] std::string encode_graph(const producer::JobGraph& graph,
                                       std::span<const std::string> family_names,
                                       std::span<const producer::NodeId> sweep_order);

struct RestoredGraph final {
    producer::JobGraph graph;
    std::vector<producer::NodeId> sweep_order;
};

// Rebuilds the graph against the selected profile's families. Structural
// checks only (known families, dependencies before their dependents, sweep
// order naming distinct nodes); selectors are the caller's to validate.
[[nodiscard]] Result<RestoredGraph> decode_graph(std::span<const std::byte> bytes,
                                                 const producer::FamilyIndex& families);

} // namespace portemon::runtime::storage
