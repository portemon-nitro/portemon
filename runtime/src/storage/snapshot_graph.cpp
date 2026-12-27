#include "runtime/src/storage/snapshot_graph.hpp"

#include "runtime/src/storage/snapshot_io.hpp"

#include <algorithm>
#include <limits>

namespace portemon::runtime::storage {
namespace {

Error malformed() { return Error{ErrorCode::codec, "snapshot job graph is invalid"}; }

} // namespace

std::string encode_graph(const producer::JobGraph& graph, std::span<const std::string> family_names,
                         std::span<const producer::NodeId> sweep_order) {
    IndexWriter writer;
    writer.varint(family_names.size());
    for (const std::string& name : family_names)
        writer.text(name);
    writer.varint(graph.size());
    for (std::size_t index = 0; index < graph.size(); ++index) {
        const auto node = static_cast<producer::NodeId>(index);
        writer.varint(graph.family(node));
        writer.text(graph.ref(node).selector);
        writer.boolean(graph.finalizer(node));
        const auto depends = graph.depends(node);
        writer.varint(depends.size());
        for (auto dependency = depends.rbegin(); dependency != depends.rend(); ++dependency)
            writer.varint(node - *dependency);
    }
    writer.varint(sweep_order.size());
    for (const producer::NodeId node : sweep_order)
        writer.varint(node);
    return std::string(as_chars(writer.bytes.data()), writer.bytes.size());
}

Result<RestoredGraph> decode_graph(std::span<const std::byte> bytes,
                                   const producer::FamilyIndex& families) {
    IndexReader reader{bytes};
    std::uint64_t family_count = 0;
    if (!reader.count(family_count))
        return Result<RestoredGraph>::failure(malformed());
    std::vector<std::string> names(static_cast<std::size_t>(family_count));
    std::vector<std::uint32_t> profile_index(names.size());
    for (std::size_t index = 0; index < names.size(); ++index) {
        if (!reader.text(names[index]))
            return Result<RestoredGraph>::failure(malformed());
        const auto position = families.find(names[index]);
        if (!position || *position > std::numeric_limits<std::uint32_t>::max())
            return Result<RestoredGraph>::failure(Error{
                ErrorCode::codec, "snapshot job graph family is absent from selected profile"});
        profile_index[index] = static_cast<std::uint32_t>(*position);
    }
    std::uint64_t node_count = 0;
    if (!reader.count(node_count) || node_count > producer::JobGraph::maximum_nodes)
        return Result<RestoredGraph>::failure(malformed());
    RestoredGraph restored;
    std::vector<producer::NodeId> depends;
    for (std::uint64_t node = 0; node < node_count; ++node) {
        std::uint64_t family = 0;
        std::string selector;
        bool finalizer = false;
        std::uint64_t dependency_count = 0;
        if (!reader.varint(family) || family >= names.size() || !reader.text(selector) ||
            !reader.boolean(finalizer) || !reader.count(dependency_count))
            return Result<RestoredGraph>::failure(malformed());
        depends.clear();
        std::uint64_t previous_distance = 0;
        for (std::uint64_t edge = 0; edge < dependency_count; ++edge) {
            std::uint64_t distance = 0;
            // Dependencies are stored nearest-first with strictly increasing
            // distance, so they are unique and always earlier nodes.
            if (!reader.varint(distance) || distance <= previous_distance || distance > node)
                return Result<RestoredGraph>::failure(malformed());
            previous_distance = distance;
            depends.push_back(static_cast<producer::NodeId>(node - distance));
        }
        std::sort(depends.begin(), depends.end());
        if (!restored.graph.has_room(1, depends.size()))
            return Result<RestoredGraph>::failure(malformed());
        const producer::JobRef ref{names[static_cast<std::size_t>(family)], std::move(selector)};
        if (restored.graph.find(ref))
            return Result<RestoredGraph>::failure(malformed());
        restored.graph.add(ref, profile_index[static_cast<std::size_t>(family)], finalizer,
                           depends);
    }
    std::uint64_t sweep_count = 0;
    if (!reader.count(sweep_count) || sweep_count > node_count)
        return Result<RestoredGraph>::failure(malformed());
    std::vector<char> seen(static_cast<std::size_t>(node_count), 0);
    restored.sweep_order.reserve(static_cast<std::size_t>(sweep_count));
    for (std::uint64_t index = 0; index < sweep_count; ++index) {
        std::uint64_t node = 0;
        if (!reader.varint(node) || node >= node_count || seen[static_cast<std::size_t>(node)] != 0)
            return Result<RestoredGraph>::failure(malformed());
        seen[static_cast<std::size_t>(node)] = 1;
        restored.sweep_order.push_back(static_cast<producer::NodeId>(node));
    }
    if (!reader.done())
        return Result<RestoredGraph>::failure(malformed());
    return Result<RestoredGraph>::success(std::move(restored));
}

} // namespace portemon::runtime::storage
