#include "runtime/src/producer/job_graph.hpp"

#include <cassert>
#include <functional>
#include <string_view>
#include <utility>

namespace portemon::runtime::producer {

std::size_t JobRefHash::operator()(const JobRef& ref) const noexcept {
    const std::size_t family = std::hash<std::string_view>{}(ref.family);
    const std::size_t selector = std::hash<std::string_view>{}(ref.selector);
    return family ^ (selector + static_cast<std::size_t>(0x9e3779b97f4a7c15ULL) + (family << 6U) +
                     (family >> 2U));
}

JobGraph::JobGraph() : depend_begin_(1, 0) {}

bool JobGraph::has_room(std::size_t nodes, std::size_t edges) const noexcept {
    return nodes <= maximum_nodes - size() && edges <= maximum_edges - edge_count();
}

NodeId JobGraph::add(JobRef ref, std::uint32_t family, bool finalizer,
                     std::span<const NodeId> depends) {
    assert(has_room(1, depends.size()));
    const auto node = static_cast<NodeId>(refs_.size());
    for (const NodeId dependency : depends) {
        assert(dependency < node);
        depends_.push_back(dependency);
        reverse_node_.push_back(node);
        reverse_next_.push_back(dependent_head_[dependency]);
        dependent_head_[dependency] = static_cast<std::uint32_t>(reverse_node_.size());
    }
    depend_begin_.push_back(static_cast<std::uint32_t>(depends_.size()));
    dependent_head_.push_back(0);
    families_.push_back(family);
    finalizers_.push_back(finalizer ? 1U : 0U);
    index_.emplace(ref, node);
    refs_.push_back(std::move(ref));
    return node;
}

std::optional<NodeId> JobGraph::find(const JobRef& ref) const {
    const auto found = index_.find(ref);
    if (found == index_.end())
        return std::nullopt;
    return found->second;
}

NodeId JobGraph::at(const JobRef& ref) const {
    const auto found = index_.find(ref);
    assert(found != index_.end());
    return found->second;
}

} // namespace portemon::runtime::producer
