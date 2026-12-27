// Compact declared job graph: node indices with forward and reverse index edges.
#pragma once

#include "runtime/src/producer/job.hpp"

#include <cstddef>
#include <cstdint>
#include <limits>
#include <optional>
#include <span>
#include <unordered_map>
#include <vector>

namespace portemon::runtime::producer {

using NodeId = std::uint32_t;
inline constexpr NodeId invalid_node = std::numeric_limits<NodeId>::max();

struct JobRefHash final {
    [[nodiscard]] std::size_t operator()(const JobRef& ref) const noexcept;
};

// Append-only: a node's dependencies are nodes added before it, so node
// order is a topological order and the graph is acyclic by construction.
// Not thread-safe: the owning session serializes access, and a sealed
// graph is shared read-only.
class JobGraph final {
  public:
    static constexpr std::size_t maximum_nodes = std::size_t{1} << 24U;
    static constexpr std::size_t maximum_edges = std::size_t{1} << 26U;

    JobGraph();

    // Whether `nodes` more nodes and `edges` more edges stay within the limits.
    [[nodiscard]] bool has_room(std::size_t nodes, std::size_t edges) const noexcept;
    // `depends` must be sorted, unique, and already nodes.
    NodeId add(JobRef ref, std::uint32_t family, bool finalizer, std::span<const NodeId> depends);

    [[nodiscard]] std::size_t size() const noexcept { return refs_.size(); }
    [[nodiscard]] std::size_t edge_count() const noexcept { return depends_.size(); }
    [[nodiscard]] std::optional<NodeId> find(const JobRef& ref) const;
    // The node of a ref that must be declared.
    [[nodiscard]] NodeId at(const JobRef& ref) const;
    [[nodiscard]] const JobRef& ref(NodeId node) const { return refs_[node]; }
    // The index of the node's family in the selected profile.
    [[nodiscard]] std::uint32_t family(NodeId node) const { return families_[node]; }
    [[nodiscard]] bool finalizer(NodeId node) const { return finalizers_[node] != 0; }
    [[nodiscard]] std::span<const NodeId> depends(NodeId node) const {
        return std::span<const NodeId>(depends_).subspan(
            depend_begin_[node], depend_begin_[node + 1U] - depend_begin_[node]);
    }
    template <typename Visit> void for_each_dependent(NodeId node, Visit&& visit) const {
        for (std::uint32_t edge = dependent_head_[node]; edge != 0; edge = reverse_next_[edge - 1U])
            visit(reverse_node_[edge - 1U]);
    }

  private:
    std::vector<JobRef> refs_;
    std::vector<std::uint32_t> families_;
    std::vector<std::uint8_t> finalizers_;
    // depend_begin_[n] .. depend_begin_[n + 1] bound node n's forward edges.
    std::vector<std::uint32_t> depend_begin_;
    std::vector<NodeId> depends_;
    // Reverse edges form one singly linked list per node: dependent_head_
    // holds the newest edge index + 1 (0 is empty), reverse_next_ the
    // previous edge index + 1 of the same list.
    std::vector<std::uint32_t> dependent_head_;
    std::vector<NodeId> reverse_node_;
    std::vector<std::uint32_t> reverse_next_;
    std::unordered_map<JobRef, NodeId, JobRefHash> index_;
};

} // namespace portemon::runtime::producer
