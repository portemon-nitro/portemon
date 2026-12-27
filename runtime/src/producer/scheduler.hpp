// Demand, admission and settlement state over the declared job graph.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/job_graph.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <memory>
#include <optional>
#include <span>
#include <vector>

namespace portemon::runtime::producer {

enum class Urgency : std::uint8_t { sweep, near, required };

enum class SweepMode : std::uint8_t { off, paused, on };

// idle: declared, not wanted. waiting: wanted, a dependency is not
// committed. needs_build: wanted finalizer whose dependencies are
// committed and whose inputs are not prepared yet. preparing: a worker
// is projecting its dependencies. prepared: inputs ready, payload not
// handed out. building: payload handed out. ready: queued on an
// admission lane. running: admitted to the executor.
enum class NodeState : std::uint8_t {
    idle,
    waiting,
    needs_build,
    preparing,
    prepared,
    building,
    ready,
    running,
    committed,
    failed
};

struct Settlement final {
    NodeId node = invalid_node;
    bool ready = false;
};

struct SchedulerStatistics final {
    std::size_t queued = 0;
    std::size_t running = 0;
    std::size_t occupied = 0;
};

// Owns the graph and every node's run state. Not thread-safe: the
// owning session serializes all access under its mutex.
class Scheduler final {
  public:
    // Roots a running sweep keeps in flight at once.
    static constexpr std::size_t sweep_lookahead = 16;

    Scheduler();
    Scheduler(const Scheduler&) = delete;
    Scheduler& operator=(const Scheduler&) = delete;
    Scheduler(Scheduler&&) = delete;
    Scheduler& operator=(Scheduler&&) = delete;
    ~Scheduler() = default;

    [[nodiscard]] const JobGraph& graph() const noexcept { return *graph_; }
    [[nodiscard]] std::shared_ptr<const JobGraph> graph_owner() const { return graph_; }

    // Appends a job whose dependencies are nodes already. `committed`
    // marks a result already in the store. A job with a failed
    // dependency is failed at once with that dependency's cause.
    NodeId declare(JobRef ref, std::uint32_t family, JobSize size, bool finalizer,
                   std::span<const NodeId> depends, bool committed);
    // Replaces the empty graph with a restored one (`sizes` and
    // `committed` are indexed by node).
    void install(JobGraph graph, std::vector<JobSize> sizes, const std::vector<char>& committed);
    void set_sweep_order(std::shared_ptr<const std::vector<NodeId>> order);

    // Schedules the uncommitted closure of each root at `urgency` or
    // stronger and queues a settlement for each root.
    void demand(std::span<const NodeId> roots, Urgency urgency);
    void set_sweep(SweepMode mode);
    [[nodiscard]] SweepMode sweep_mode() const noexcept { return sweep_mode_; }
    [[nodiscard]] bool sweep_settled() const noexcept;
    [[nodiscard]] const Error* sweep_failure() const noexcept;

    // Whether a job is queued that admit could start now, capacity aside.
    [[nodiscard]] bool runnable() const noexcept;
    [[nodiscard]] std::optional<NodeId> admit(std::size_t capacity);
    void committed(NodeId node);
    void failed(NodeId node, Error error);
    // Fails every job that has not started, with one shared error.
    void fail_pending(const Error& error);

    // Finalizers whose inputs should be prepared now, strongest urgency
    // first, while fewer than the build window are prepared or being
    // prepared; each is handed out once.
    [[nodiscard]] std::vector<NodeId> take_preparations();
    [[nodiscard]] bool preparable() const;
    // How many finalizers may be prepared ahead of their hand-out.
    void set_build_window(std::size_t window) noexcept { build_window_ = window; }
    [[nodiscard]] std::size_t building_count() const noexcept { return building_count_; }
    // False when the node is not being prepared.
    [[nodiscard]] bool preparation_done(NodeId node);
    void fail_preparation(NodeId node, Error error);

    // Up to `maximum` prepared finalizers, strongest urgency first; each
    // is handed out once.
    [[nodiscard]] std::vector<NodeId> take_builds(std::size_t maximum);
    // False when the node is not a handed-out build.
    [[nodiscard]] bool payload_supplied(NodeId node);
    void fail_build(NodeId node, Error error);

    [[nodiscard]] std::vector<Settlement> drain_settled();
    [[nodiscard]] NodeState state(NodeId node) const { return state_[node]; }
    [[nodiscard]] bool has_payload(NodeId node) const { return (flags_[node] & payload_flag) != 0; }
    // The error a failed node carries (its own or its cause's).
    [[nodiscard]] const Error& error(NodeId node) const;
    // The failed job a propagated failure came from; invalid_node for
    // a node that failed on its own.
    [[nodiscard]] NodeId cause(NodeId node) const { return cause_[node]; }
    [[nodiscard]] std::size_t failed_count() const noexcept { return failed_order_.size(); }
    [[nodiscard]] NodeId failed_at(std::size_t index) const { return failed_order_[index]; }
    // Failed nodes that were wanted, in node order.
    [[nodiscard]] std::vector<NodeId> wanted_failures() const;
    [[nodiscard]] SchedulerStatistics statistics() const noexcept;

  private:
    static constexpr std::uint8_t payload_flag = 1;
    static constexpr std::uint8_t demanded_flag = 2;
    static constexpr std::uint8_t settle_pending_flag = 4;
    static constexpr std::uint8_t sweep_root_flag = 8;
    static constexpr std::uint8_t wanted_flag = 16;

    void set_state(NodeId node, NodeState next) noexcept;
    void raise(NodeId root, Urgency urgency);
    void apply_raise(NodeId node);
    void make_runnable(NodeId node);
    void push_ready(NodeId node);
    void report(NodeId node, bool ready);
    void settle(NodeId node, bool ready);
    void fail_from(NodeId origin, std::uint32_t error_index);
    void refill_sweep();
    // Finalizers preparing or prepared that count against the build window
    // when a build of `urgency` is to be prepared.
    [[nodiscard]] std::size_t prepared_ahead(Urgency urgency) const;
    [[nodiscard]] std::optional<NodeId> take_ready(std::deque<NodeId>& lane, Urgency urgency);
    [[nodiscard]] Urgency urgency_of(NodeId node) const {
        return static_cast<Urgency>(urgency_[node] - 1U);
    }

    std::shared_ptr<JobGraph> graph_;
    std::vector<NodeState> state_;
    // 0 while unwanted, otherwise the Urgency value + 1.
    std::vector<std::uint8_t> urgency_;
    std::vector<std::uint8_t> flags_;
    // Dependencies not yet committed.
    std::vector<std::uint32_t> pending_;
    std::vector<JobSize> size_;
    // Index + 1 into errors_, 0 while the node has not failed.
    std::vector<std::uint32_t> error_;
    std::vector<NodeId> cause_;
    std::vector<Error> errors_;
    std::vector<NodeId> failed_order_;

    // Admission lanes hold ready jobs; entries made stale by promotion
    // or completion are skipped when popped. Sweep jobs are ordered by
    // size class (normal, heavy, jumbo; FIFO within a class).
    std::deque<NodeId> ready_required_;
    std::deque<NodeId> ready_near_;
    std::array<std::deque<NodeId>, 3> ready_sweep_;
    std::array<std::deque<NodeId>, 3> preparations_;
    std::array<std::deque<NodeId>, 3> builds_;
    std::vector<Settlement> settled_;
    std::vector<NodeId> scratch_;

    SweepMode sweep_mode_ = SweepMode::off;
    std::shared_ptr<const std::vector<NodeId>> sweep_order_;
    std::size_t sweep_cursor_ = 0;
    std::size_t sweep_outstanding_ = 0;
    std::optional<std::uint32_t> sweep_failure_;

    std::size_t queued_count_ = 0;
    std::size_t running_count_ = 0;
    std::size_t building_count_ = 0;
    // Finalizers preparing or prepared.
    std::size_t prepared_count_ = 0;
    std::size_t build_window_ = 1;
};

} // namespace portemon::runtime::producer
