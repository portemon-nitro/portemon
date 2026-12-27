// Terrain boundary conformance over draw geometries in shared draw space.
#include "runtime/src/producer/map/terrain_conformer.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <map>
#include <optional>
#include <set>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::map {
namespace {

constexpr double tolerance = 1e-9;
constexpr std::uint32_t max_conformance_passes = 128;

Error invalid_terrain(std::string message) {
    return Error{ErrorCode::invalid_input, std::move(message)};
}

struct EdgeInfo final {
    std::uint32_t count = 0;
    // First owning triangle's local endpoints, oriented so ia sits at a.
    std::uint32_t ia = 0;
    std::uint32_t ib = 0;
};

struct SplitEvent final {
    std::uint32_t batch = 0;
    std::uint32_t candidate_batch = 0;
    std::uint32_t edge_a = 0;
    std::uint32_t edge_b = 0;
    std::uint32_t ia = 0;
    std::uint32_t ib = 0;
    std::uint32_t point = 0;
    double t = 0;
};

using Position = std::array<double, 3>;

std::array<std::uint32_t, 3> position_key(const Position& position) {
    return {std::bit_cast<std::uint32_t>(static_cast<float>(position[0])),
            std::bit_cast<std::uint32_t>(static_cast<float>(position[1])),
            std::bit_cast<std::uint32_t>(static_cast<float>(position[2]))};
}

std::optional<double> split_param(const std::vector<Position>& positions, std::uint32_t a_id,
                                  std::uint32_t b_id, std::uint32_t point_id) {
    if (point_id == a_id || point_id == b_id)
        return std::nullopt;
    const Position& a = positions[a_id];
    const Position& b = positions[b_id];
    const Position& p = positions[point_id];
    const double abx = b[0] - a[0];
    const double aby = b[1] - a[1];
    const double abz = b[2] - a[2];
    const double apx = p[0] - a[0];
    const double apy = p[1] - a[1];
    const double apz = p[2] - a[2];
    const double length2 = abx * abx + aby * aby + abz * abz;
    if (length2 == 0)
        return std::nullopt;
    const double t = (apx * abx + apy * aby + apz * abz) / length2;
    if (t <= 0 || t >= 1)
        return std::nullopt;
    const double crx = apy * abz - apz * aby;
    const double cry = apz * abx - apx * abz;
    const double crz = apx * aby - apy * abx;
    if ((crx * crx + cry * cry + crz * crz) / length2 > tolerance * tolerance)
        return std::nullopt;
    if (apx * apx + apy * apy + apz * apz <= tolerance * tolerance)
        return std::nullopt;
    const double bpx = p[0] - b[0];
    const double bpy = p[1] - b[1];
    const double bpz = p[2] - b[2];
    if (bpx * bpx + bpy * bpy + bpz * bpz <= tolerance * tolerance)
        return std::nullopt;
    return t;
}

bool may_lie_inside_edge_bounds(const std::vector<Position>& positions, std::uint32_t a_id,
                                std::uint32_t b_id, std::uint32_t point_id) {
    const Position& a = positions[a_id];
    const Position& b = positions[b_id];
    const Position& p = positions[point_id];
    for (std::size_t axis = 0; axis < 3; ++axis) {
        if (p[axis] < std::min(a[axis], b[axis]) - tolerance ||
            p[axis] > std::max(a[axis], b[axis]) + tolerance)
            return false;
    }
    return true;
}

std::uint8_t lerp_byte(std::uint8_t a, std::uint8_t b, double t) {
    const double value =
        static_cast<double>(a) + (static_cast<double>(b) - static_cast<double>(a)) * t + 0.5;
    return static_cast<std::uint8_t>(std::clamp(std::floor(value), 0.0, 255.0));
}

void split_triangle(std::vector<std::array<std::uint32_t, 3>>& triangles, std::size_t owner,
                    std::uint32_t start, std::uint32_t finish, std::uint32_t point) {
    std::array<std::uint32_t, 3> tri = triangles[owner];
    const auto has_pair = [&tri](std::uint32_t x, std::uint32_t y, std::uint32_t u,
                                 std::uint32_t v) {
        return (tri[x] == u || tri[x] == v) && (tri[y] == u || tri[y] == v);
    };
    std::array<std::uint32_t, 3> first{};
    std::array<std::uint32_t, 3> second{};
    if (has_pair(0, 1, start, finish)) {
        first = {tri[0], point, tri[2]};
        second = {point, tri[1], tri[2]};
    } else if (has_pair(1, 2, start, finish)) {
        first = {tri[1], point, tri[0]};
        second = {point, tri[2], tri[0]};
    } else {
        first = {tri[2], point, tri[1]};
        second = {point, tri[0], tri[1]};
    }
    triangles[owner] = first;
    triangles.push_back(second);
}

struct TerrainAnalyzedBatch final {
    std::vector<std::pair<std::pair<std::uint32_t, std::uint32_t>, EdgeInfo>> edges;
    std::vector<std::uint32_t> points;
};

struct TerrainCandidate final {
    double x;
    std::uint32_t point;
    std::uint32_t batch;
};

bool terrain_same_edge(const SplitEvent& a, const SplitEvent& b) {
    return a.batch == b.batch && a.edge_a == b.edge_a && a.edge_b == b.edge_b;
}

std::vector<SplitEvent> collect_terrain_breaks(const std::vector<SplitEvent>& events,
                                               std::size_t start, std::size_t finish) {
    std::vector<SplitEvent> breaks;
    for (std::size_t index = start; index < finish; ++index) {
        if (std::none_of(breaks.begin(), breaks.end(), [&events, index](const SplitEvent& item) {
                return item.point == events[index].point;
            }))
            breaks.push_back(events[index]);
    }
    std::sort(breaks.begin(), breaks.end(), [](const SplitEvent& a, const SplitEvent& b) {
        if (a.t != b.t)
            return a.t < b.t;
        return a.point < b.point;
    });
    return breaks;
}
Result<std::monostate> validate_terrain_batches(std::span<nitro::gx::Geometry* const> batches) {
    for (const nitro::gx::Geometry* batch : batches) {
        if (batch == nullptr || batch->indices.size() % 3U != 0)
            return Result<std::monostate>::failure(
                invalid_terrain("terrain conformance requires triangle geometry slices"));
        for (const std::uint32_t index : batch->indices) {
            if (index >= batch->vertices.size())
                return Result<std::monostate>::failure(
                    invalid_terrain("terrain batch index references a missing vertex"));
        }
        for (const nitro::gx::Vertex& vertex : batch->vertices) {
            const auto finite = [](float value) { return std::isfinite(value); };
            if (!finite(vertex.position[0]) || !finite(vertex.position[1]) ||
                !finite(vertex.position[2]) || !finite(vertex.texture_coordinate[0]) ||
                !finite(vertex.texture_coordinate[1]) || !finite(vertex.normal[0]) ||
                !finite(vertex.normal[1]) || !finite(vertex.normal[2]))
                return Result<std::monostate>::failure(
                    invalid_terrain("terrain geometry values must be finite"));
        }
    }
    return Result<std::monostate>::success();
}

void assign_terrain_positions(std::span<nitro::gx::Geometry* const> batches,
                              std::vector<Position>& positions,
                              std::vector<std::vector<std::uint32_t>>& batch_position_ids) {
    std::map<std::array<std::uint32_t, 3>, std::uint32_t> position_ids_by_key;
    // Assign one id per distinct position, in first-seen order.
    for (std::size_t batch_index = 0; batch_index < batches.size(); ++batch_index) {
        const auto& vertices = batches[batch_index]->vertices;
        batch_position_ids[batch_index].reserve(vertices.size());
        for (const nitro::gx::Vertex& vertex : vertices) {
            Position position{vertex.position[0], vertex.position[1], vertex.position[2]};
            for (double& component : position)
                if (component == 0)
                    component = 0;
            const auto key = position_key(position);
            const auto inserted =
                position_ids_by_key.try_emplace(key, static_cast<std::uint32_t>(positions.size()));
            if (inserted.second)
                positions.push_back(position);
            batch_position_ids[batch_index].push_back(inserted.first->second);
        }
    }
}

void analyze_terrain_batches(std::span<nitro::gx::Geometry* const> batches,
                             const std::vector<std::vector<std::uint32_t>>& batch_position_ids,
                             std::vector<TerrainAnalyzedBatch>& analyses) {
    for (std::size_t batch_index = 0; batch_index < batches.size(); ++batch_index) {
        const nitro::gx::Geometry& batch = *batches[batch_index];
        const auto& ids = batch_position_ids[batch_index];
        std::set<std::array<std::uint32_t, 3>> seen_triangles;
        std::map<std::pair<std::uint32_t, std::uint32_t>, EdgeInfo> edge_counts;
        const std::size_t triangle_count = batch.indices.size() / 3U;
        for (std::size_t triangle = 0; triangle < triangle_count; ++triangle) {
            const std::array<std::uint32_t, 3> local{batch.indices[triangle * 3U],
                                                     batch.indices[triangle * 3U + 1U],
                                                     batch.indices[triangle * 3U + 2U]};
            const std::array<std::uint32_t, 3> p{ids[local[0]], ids[local[1]], ids[local[2]]};
            if (p[0] == p[1] || p[1] == p[2] || p[2] == p[0])
                continue;
            std::array<std::uint32_t, 3> canonical = p;
            std::sort(canonical.begin(), canonical.end());
            if (!seen_triangles.insert(canonical).second)
                continue;
            for (std::size_t corner = 0; corner < 3; ++corner) {
                const std::size_t next = (corner + 1U) % 3U;
                const std::uint32_t a = std::min(p[corner], p[next]);
                const std::uint32_t b = std::max(p[corner], p[next]);
                EdgeInfo& edge = edge_counts[{a, b}];
                if (edge.count == 0) {
                    edge.ia = p[corner] == a ? local[corner] : local[next];
                    edge.ib = p[corner] == a ? local[next] : local[corner];
                }
                ++edge.count;
            }
        }
        std::set<std::uint32_t> point_set;
        for (const auto& [pair, edge] : edge_counts) {
            if (edge.count != 1)
                continue;
            analyses[batch_index].edges.push_back({pair, edge});
            point_set.insert(pair.first);
            point_set.insert(pair.second);
        }
        analyses[batch_index].points.assign(point_set.begin(), point_set.end());
    }
}

std::vector<TerrainCandidate>
collect_terrain_candidates(const std::vector<Position>& positions,
                           const std::vector<TerrainAnalyzedBatch>& analyses) {
    std::vector<TerrainCandidate> candidates;
    std::map<std::uint32_t, std::uint32_t> candidate_source;
    for (std::size_t batch_index = 0; batch_index < analyses.size(); ++batch_index) {
        for (const std::uint32_t point : analyses[batch_index].points)
            candidate_source.try_emplace(point, static_cast<std::uint32_t>(batch_index));
    }

    // Candidates sorted by x: an edge can only split at points inside
    // its x bounds, so binary-search that window instead of testing
    // every candidate. Events are sorted afterwards, so the result
    // is identical to the exhaustive scan.

    candidates.reserve(candidate_source.size());
    for (const auto& [point, candidate_batch] : candidate_source)
        candidates.push_back(TerrainCandidate{positions[point][0], point, candidate_batch});
    std::sort(candidates.begin(), candidates.end(),
              [](const TerrainCandidate& a, const TerrainCandidate& b) { return a.x < b.x; });
    return candidates;
}

std::vector<SplitEvent>
collect_terrain_split_events(const std::vector<Position>& positions,
                             const std::vector<TerrainAnalyzedBatch>& analyses,
                             const std::vector<TerrainCandidate>& candidates) {
    std::vector<SplitEvent> events;
    for (std::size_t batch_index = 0; batch_index < analyses.size(); ++batch_index) {
        for (const auto& [pair, edge] : analyses[batch_index].edges) {
            const double min_x =
                std::min(positions[pair.first][0], positions[pair.second][0]) - tolerance;
            const double max_x =
                std::max(positions[pair.first][0], positions[pair.second][0]) + tolerance;
            const auto first = std::lower_bound(
                candidates.begin(), candidates.end(), min_x,
                [](const TerrainCandidate& c, double value) { return c.x < value; });
            const auto last = std::upper_bound(
                candidates.begin(), candidates.end(), max_x,
                [](double value, const TerrainCandidate& c) { return value < c.x; });
            for (auto it = first; it != last; ++it) {
                const std::uint32_t point = it->point;
                if (!may_lie_inside_edge_bounds(positions, pair.first, pair.second, point))
                    continue;
                const auto t = split_param(positions, pair.first, pair.second, point);
                if (!t)
                    continue;
                events.push_back(SplitEvent{static_cast<std::uint32_t>(batch_index), it->batch,
                                            pair.first, pair.second, edge.ia, edge.ib, point, *t});
            }
        }
    }
    std::sort(events.begin(), events.end(), [](const SplitEvent& a, const SplitEvent& b) {
        if (a.batch != b.batch)
            return a.batch < b.batch;
        if (a.edge_a != b.edge_a)
            return a.edge_a < b.edge_a;
        if (a.edge_b != b.edge_b)
            return a.edge_b < b.edge_b;
        if (a.candidate_batch != b.candidate_batch)
            return a.candidate_batch < b.candidate_batch;
        if (a.t != b.t)
            return a.t < b.t;
        return a.point < b.point;
    });
    return events;
}

Result<std::uint64_t> plan_terrain_splits(std::span<nitro::gx::Geometry* const> batches,
                                          const std::vector<SplitEvent>& events,
                                          std::size_t positions_size,
                                          std::uint64_t initial_triangles,
                                          std::uint64_t refinements,
                                          std::vector<std::uint32_t>& planned_counts) {
    std::uint64_t planned = 0;
    for (std::size_t index = 0; index < events.size();) {
        std::size_t finish = index + 1;
        while (finish < events.size() && terrain_same_edge(events[index], events[finish]))
            ++finish;
        const std::uint32_t batch_index = events[index].batch;
        const nitro::gx::Geometry& batch = *batches[batch_index];
        const nitro::gx::Vertex& va = batch.vertices[events[index].ia];
        const nitro::gx::Vertex& vb = batch.vertices[events[index].ib];
        if (va.color_source != vb.color_source)
            return Result<std::uint64_t>::failure(
                invalid_terrain("terrain boundary edge endpoints disagree on color source"));
        const std::uint64_t count = collect_terrain_breaks(events, index, finish).size();
        planned += count;
        planned_counts[batch_index] += static_cast<std::uint32_t>(count);
        index = finish;
    }
    const std::uint64_t max_refinements =
        initial_triangles * static_cast<std::uint64_t>(positions_size);
    if (planned == 0 || refinements + planned > max_refinements)
        return Result<std::uint64_t>::failure(
            invalid_terrain("terrain boundary repair did not converge"));
    return Result<std::uint64_t>::success(planned);
}

Result<std::monostate> apply_terrain_splits(std::span<nitro::gx::Geometry* const> batches,
                                            const std::vector<SplitEvent>& events,
                                            const std::vector<Position>& positions,
                                            const std::vector<std::uint32_t>& planned_counts) {
    for (std::size_t batch_index = 0; batch_index < batches.size(); ++batch_index) {
        nitro::gx::Geometry& batch = *batches[batch_index];
        std::vector<std::array<std::uint32_t, 3>> triangles;
        triangles.reserve(batch.indices.size() / 3U + planned_counts[batch_index]);
        for (std::size_t index = 0; index + 2 < batch.indices.size(); index += 3U)
            triangles.push_back(
                {batch.indices[index], batch.indices[index + 1U], batch.indices[index + 2U]});
        std::size_t event_index = 0;
        while (event_index < events.size() && events[event_index].batch < batch_index)
            ++event_index;
        while (event_index < events.size() && events[event_index].batch == batch_index) {
            std::size_t finish = event_index + 1;
            while (finish < events.size() && terrain_same_edge(events[event_index], events[finish]))
                ++finish;
            const std::vector<SplitEvent> breaks =
                collect_terrain_breaks(events, event_index, finish);
            const SplitEvent& first = events[event_index];
            std::uint32_t start = first.ia;
            const std::uint32_t edge_finish = first.ib;
            std::uint32_t current_start_id = first.edge_a;
            for (const SplitEvent& br : breaks) {
                if (!split_param(positions, current_start_id, first.edge_b, br.point))
                    return Result<std::monostate>::failure(invalid_terrain(
                        "terrain boundary breakpoint is outside the remaining edge segment"));
                const nitro::gx::Vertex va = batch.vertices[first.ia];
                const nitro::gx::Vertex vb = batch.vertices[first.ib];
                nitro::gx::Vertex inserted{};
                const Position& point_position = positions[br.point];
                inserted.position = {static_cast<float>(point_position[0]),
                                     static_cast<float>(point_position[1]),
                                     static_cast<float>(point_position[2])};
                for (std::size_t axis = 0; axis < 2; ++axis)
                    inserted.texture_coordinate[axis] = static_cast<float>(
                        va.texture_coordinate[axis] +
                        (vb.texture_coordinate[axis] - va.texture_coordinate[axis]) * br.t);
                for (std::size_t axis = 0; axis < 3; ++axis)
                    inserted.normal[axis] = static_cast<float>(
                        va.normal[axis] + (vb.normal[axis] - va.normal[axis]) * br.t);
                for (std::size_t channel = 0; channel < 4; ++channel)
                    inserted.color[channel] = lerp_byte(va.color[channel], vb.color[channel], br.t);
                inserted.color_source = va.color_source;
                inserted.color_source_explicit = true;
                const auto owner = std::find_if(
                    triangles.begin(), triangles.end(), [&start, edge_finish](const auto& tri) {
                        const auto has = [](const auto& tri, std::uint32_t value) {
                            return tri[0] == value || tri[1] == value || tri[2] == value;
                        };
                        return has(tri, start) && has(tri, edge_finish);
                    });
                if (owner == triangles.end())
                    return Result<std::monostate>::failure(
                        invalid_terrain("terrain boundary repair found no owning triangle"));
                const std::uint32_t inserted_index =
                    static_cast<std::uint32_t>(batch.vertices.size());
                batch.vertices.push_back(inserted);
                split_triangle(triangles, static_cast<std::size_t>(owner - triangles.begin()),
                               start, edge_finish, inserted_index);
                current_start_id = br.point;
                start = inserted_index;
            }
            event_index = finish;
        }
        batch.indices.clear();
        batch.indices.reserve(triangles.size() * 3U);
        for (const auto& tri : triangles)
            batch.indices.insert(batch.indices.end(), tri.begin(), tri.end());
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<std::monostate> conform_terrain_boundaries(std::span<nitro::gx::Geometry* const> batches) {
    if (batches.size() <= 1)
        return Result<std::monostate>::success();
    if (auto step = validate_terrain_batches(batches); !step)
        return Result<std::monostate>::failure(step.error());

    std::uint64_t initial_triangles = 0;
    for (const nitro::gx::Geometry* batch : batches)
        initial_triangles += batch->indices.size() / 3U;
    std::uint64_t refinements = 0;

    for (std::uint32_t pass = 1; pass <= max_conformance_passes; ++pass) {
        std::vector<Position> positions;
        std::vector<std::vector<std::uint32_t>> batch_position_ids(batches.size());
        assign_terrain_positions(batches, positions, batch_position_ids);
        std::vector<TerrainAnalyzedBatch> analyses(batches.size());
        analyze_terrain_batches(batches, batch_position_ids, analyses);
        auto candidates = collect_terrain_candidates(positions, analyses);
        auto events = collect_terrain_split_events(positions, analyses, candidates);
        if (events.empty())
            return Result<std::monostate>::success();
        std::vector<std::uint32_t> planned_counts(batches.size(), 0);
        auto planned_result = plan_terrain_splits(batches, events, positions.size(),
                                                  initial_triangles, refinements, planned_counts);
        if (!planned_result)
            return Result<std::monostate>::failure(planned_result.error());
        const std::uint64_t planned = planned_result.value();
        if (auto step = apply_terrain_splits(batches, events, positions, planned_counts); !step)
            return Result<std::monostate>::failure(step.error());

        refinements += planned;
    }
    return Result<std::monostate>::failure(
        invalid_terrain("terrain boundary repair exceeded its convergence pass safeguard"));
}

} // namespace portemon::runtime::producer::map
