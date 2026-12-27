#include "runtime/src/producer/scheduler.hpp"

#include <algorithm>
#include <cassert>
#include <utility>

namespace portemon::runtime::producer {
namespace {

bool terminal(NodeState state) noexcept {
    return state == NodeState::committed || state == NodeState::failed;
}

bool counts_as_queued(NodeState state) noexcept {
    return state == NodeState::waiting || state == NodeState::needs_build ||
           state == NodeState::preparing || state == NodeState::prepared ||
           state == NodeState::building || state == NodeState::ready;
}

bool is_prepared_ahead(NodeState state) noexcept {
    return state == NodeState::preparing || state == NodeState::prepared;
}

} // namespace

Scheduler::Scheduler() : graph_(std::make_shared<JobGraph>()) {}

NodeId Scheduler::declare(JobRef ref, std::uint32_t family, JobSize size, bool finalizer,
                          std::span<const NodeId> depends, bool committed) {
    const NodeId node = graph_->add(std::move(ref), family, finalizer, depends);
    state_.push_back(committed ? NodeState::committed : NodeState::idle);
    urgency_.push_back(0);
    flags_.push_back(0);
    pending_.push_back(0);
    size_.push_back(size);
    error_.push_back(0);
    cause_.push_back(invalid_node);
    if (committed)
        return node;
    for (const NodeId dependency : depends) {
        if (state_[dependency] == NodeState::failed) {
            error_[node] = error_[dependency];
            cause_[node] = cause_[dependency] == invalid_node ? dependency : cause_[dependency];
            state_[node] = NodeState::failed;
            failed_order_.push_back(node);
            return node;
        }
        if (state_[dependency] != NodeState::committed)
            ++pending_[node];
    }
    return node;
}

void Scheduler::install(JobGraph graph, std::vector<JobSize> sizes,
                        const std::vector<char>& committed) {
    assert(graph_->size() == 0);
    assert(sizes.size() == graph.size() && committed.size() == graph.size());
    const std::size_t count = graph.size();
    graph_ = std::make_shared<JobGraph>(std::move(graph));
    size_ = std::move(sizes);
    state_.assign(count, NodeState::idle);
    urgency_.assign(count, 0);
    flags_.assign(count, 0);
    pending_.assign(count, 0);
    error_.assign(count, 0);
    cause_.assign(count, invalid_node);
    for (std::size_t index = 0; index < count; ++index) {
        const auto node = static_cast<NodeId>(index);
        if (committed[index] != 0) {
            state_[index] = NodeState::committed;
            continue;
        }
        for (const NodeId dependency : graph_->depends(node)) {
            if (committed[dependency] == 0)
                ++pending_[index];
        }
    }
}

void Scheduler::set_sweep_order(std::shared_ptr<const std::vector<NodeId>> order) {
    sweep_order_ = std::move(order);
    sweep_cursor_ = 0;
    refill_sweep();
}

void Scheduler::set_state(NodeId node, NodeState next) noexcept {
    const NodeState previous = state_[node];
    if (counts_as_queued(previous))
        --queued_count_;
    if (previous == NodeState::running)
        --running_count_;
    if (previous == NodeState::building)
        --building_count_;
    if (is_prepared_ahead(previous))
        --prepared_count_;
    state_[node] = next;
    if (counts_as_queued(next))
        ++queued_count_;
    if (next == NodeState::running)
        ++running_count_;
    if (next == NodeState::building)
        ++building_count_;
    if (is_prepared_ahead(next))
        ++prepared_count_;
}

void Scheduler::demand(std::span<const NodeId> roots, Urgency urgency) {
    for (const NodeId root : roots) {
        flags_[root] |= wanted_flag;
        switch (state_[root]) {
        case NodeState::committed:
            report(root, true);
            continue;
        case NodeState::failed:
            report(root, false);
            continue;
        default:
            break;
        }
        flags_[root] |= demanded_flag;
        raise(root, urgency);
    }
}

void Scheduler::raise(NodeId root, Urgency urgency) {
    const auto wanted = static_cast<std::uint8_t>(static_cast<std::uint8_t>(urgency) + 1U);
    scratch_.clear();
    scratch_.push_back(root);
    while (!scratch_.empty()) {
        const NodeId node = scratch_.back();
        scratch_.pop_back();
        if (terminal(state_[node]) || urgency_[node] >= wanted)
            continue;
        urgency_[node] = wanted;
        flags_[node] |= wanted_flag;
        apply_raise(node);
        for (const NodeId dependency : graph_->depends(node)) {
            if (!terminal(state_[dependency]))
                scratch_.push_back(dependency);
        }
    }
}

void Scheduler::apply_raise(NodeId node) {
    switch (state_[node]) {
    case NodeState::idle:
        set_state(node, NodeState::waiting);
        if (pending_[node] == 0)
            make_runnable(node);
        break;
    case NodeState::needs_build:
        preparations_[static_cast<std::size_t>(urgency_of(node))].push_back(node);
        break;
    case NodeState::prepared:
        builds_[static_cast<std::size_t>(urgency_of(node))].push_back(node);
        break;
    case NodeState::ready:
        push_ready(node);
        break;
    case NodeState::waiting:
    case NodeState::preparing:
    case NodeState::building:
    case NodeState::running:
    case NodeState::committed:
    case NodeState::failed:
        break;
    }
}

void Scheduler::make_runnable(NodeId node) {
    if (graph_->finalizer(node) && !has_payload(node)) {
        set_state(node, NodeState::needs_build);
        preparations_[static_cast<std::size_t>(urgency_of(node))].push_back(node);
        return;
    }
    set_state(node, NodeState::ready);
    push_ready(node);
}

void Scheduler::push_ready(NodeId node) {
    switch (urgency_of(node)) {
    case Urgency::required:
        ready_required_.push_back(node);
        break;
    case Urgency::near:
        ready_near_.push_back(node);
        break;
    case Urgency::sweep:
        ready_sweep_[static_cast<std::size_t>(size_[node])].push_back(node);
        break;
    }
}

void Scheduler::report(NodeId node, bool ready) {
    if ((flags_[node] & settle_pending_flag) != 0)
        return;
    flags_[node] |= settle_pending_flag;
    settled_.push_back(Settlement{node, ready});
}

void Scheduler::settle(NodeId node, bool ready) {
    const std::uint8_t flags = flags_[node];
    if ((flags & demanded_flag) != 0) {
        flags_[node] &= static_cast<std::uint8_t>(~demanded_flag);
        report(node, ready);
    }
    if ((flags & sweep_root_flag) != 0) {
        flags_[node] &= static_cast<std::uint8_t>(~sweep_root_flag);
        --sweep_outstanding_;
        if (!ready && !sweep_failure_)
            sweep_failure_ = error_[node];
    }
}

void Scheduler::set_sweep(SweepMode mode) {
    sweep_mode_ = mode;
    refill_sweep();
}

bool Scheduler::sweep_settled() const noexcept {
    return sweep_order_ != nullptr && sweep_cursor_ >= sweep_order_->size() &&
           sweep_outstanding_ == 0;
}

const Error* Scheduler::sweep_failure() const noexcept {
    return sweep_failure_ ? &errors_[*sweep_failure_ - 1U] : nullptr;
}

void Scheduler::refill_sweep() {
    if (sweep_mode_ != SweepMode::on || sweep_order_ == nullptr)
        return;
    while (sweep_outstanding_ < sweep_lookahead && sweep_cursor_ < sweep_order_->size()) {
        const NodeId node = (*sweep_order_)[sweep_cursor_++];
        if (state_[node] == NodeState::committed)
            continue;
        if (state_[node] == NodeState::failed) {
            flags_[node] |= wanted_flag;
            if (!sweep_failure_)
                sweep_failure_ = error_[node];
            continue;
        }
        flags_[node] |= sweep_root_flag;
        ++sweep_outstanding_;
        raise(node, Urgency::sweep);
    }
}

std::optional<NodeId> Scheduler::take_ready(std::deque<NodeId>& lane, Urgency urgency) {
    while (!lane.empty()) {
        const NodeId node = lane.front();
        lane.pop_front();
        if (state_[node] != NodeState::ready || urgency_of(node) != urgency)
            continue;
        set_state(node, NodeState::running);
        return node;
    }
    return std::nullopt;
}

bool Scheduler::runnable() const noexcept {
    if (!ready_required_.empty() || !ready_near_.empty())
        return true;
    return sweep_mode_ == SweepMode::on &&
           std::any_of(ready_sweep_.begin(), ready_sweep_.end(),
                       [](const std::deque<NodeId>& lane) { return !lane.empty(); });
}

std::optional<NodeId> Scheduler::admit(std::size_t capacity) {
    if (running_count_ >= capacity)
        return std::nullopt;
    if (auto started = take_ready(ready_required_, Urgency::required))
        return started;
    if (auto started = take_ready(ready_near_, Urgency::near))
        return started;
    if (sweep_mode_ != SweepMode::on)
        return std::nullopt;
    for (auto& lane : ready_sweep_) {
        if (auto started = take_ready(lane, Urgency::sweep))
            return started;
    }
    return std::nullopt;
}

void Scheduler::committed(NodeId node) {
    assert(state_[node] == NodeState::running);
    set_state(node, NodeState::committed);
    graph_->for_each_dependent(node, [this](NodeId dependent) {
        if (pending_[dependent] != 0 && --pending_[dependent] == 0 &&
            state_[dependent] == NodeState::waiting)
            make_runnable(dependent);
    });
    settle(node, true);
    refill_sweep();
}

void Scheduler::failed(NodeId node, Error error) {
    errors_.push_back(std::move(error));
    fail_from(node, static_cast<std::uint32_t>(errors_.size()));
    refill_sweep();
}

void Scheduler::fail_from(NodeId origin, std::uint32_t error_index) {
    scratch_.clear();
    scratch_.push_back(origin);
    while (!scratch_.empty()) {
        const NodeId node = scratch_.back();
        scratch_.pop_back();
        if (terminal(state_[node]) || (node != origin && state_[node] == NodeState::running))
            continue;
        set_state(node, NodeState::failed);
        error_[node] = error_index;
        cause_[node] = node == origin ? invalid_node : origin;
        failed_order_.push_back(node);
        settle(node, false);
        graph_->for_each_dependent(node, [this](NodeId dependent) {
            if (!terminal(state_[dependent]))
                scratch_.push_back(dependent);
        });
    }
}

void Scheduler::fail_pending(const Error& error) {
    errors_.push_back(error);
    const auto index = static_cast<std::uint32_t>(errors_.size());
    for (std::size_t node = 0; node < state_.size(); ++node) {
        if (counts_as_queued(state_[node]))
            fail_from(static_cast<NodeId>(node), index);
    }
    refill_sweep();
}

std::size_t Scheduler::prepared_ahead(Urgency urgency) const {
    if (urgency == Urgency::sweep || sweep_mode_ == SweepMode::on)
        return prepared_count_;
    // Prepared sweep builds wait for the sweep to run; they must not hold
    // slots against the player's own work.
    const auto& waiting = builds_[static_cast<std::size_t>(Urgency::sweep)];
    const auto idle =
        static_cast<std::size_t>(std::count_if(waiting.begin(), waiting.end(), [this](NodeId node) {
            return state_[node] == NodeState::prepared && urgency_of(node) == Urgency::sweep;
        }));
    return prepared_count_ - idle;
}

std::vector<NodeId> Scheduler::take_preparations() {
    std::vector<NodeId> taken;
    const auto drain = [&](Urgency urgency) {
        auto& lane = preparations_[static_cast<std::size_t>(urgency)];
        while (prepared_ahead(urgency) < build_window_ && !lane.empty()) {
            const NodeId node = lane.front();
            lane.pop_front();
            if (state_[node] != NodeState::needs_build || urgency_of(node) != urgency)
                continue;
            set_state(node, NodeState::preparing);
            taken.push_back(node);
        }
    };
    drain(Urgency::required);
    drain(Urgency::near);
    if (sweep_mode_ == SweepMode::on)
        drain(Urgency::sweep);
    return taken;
}

bool Scheduler::preparable() const {
    const auto open = [this](Urgency urgency) {
        return !preparations_[static_cast<std::size_t>(urgency)].empty() &&
               prepared_ahead(urgency) < build_window_;
    };
    return open(Urgency::required) || open(Urgency::near) ||
           (sweep_mode_ == SweepMode::on && open(Urgency::sweep));
}

bool Scheduler::preparation_done(NodeId node) {
    if (state_[node] != NodeState::preparing)
        return false;
    set_state(node, NodeState::prepared);
    builds_[static_cast<std::size_t>(urgency_of(node))].push_back(node);
    return true;
}

void Scheduler::fail_preparation(NodeId node, Error error) {
    assert(state_[node] == NodeState::preparing);
    failed(node, std::move(error));
}

std::vector<NodeId> Scheduler::take_builds(std::size_t maximum) {
    std::vector<NodeId> taken;
    const auto drain = [&](Urgency urgency) {
        auto& lane = builds_[static_cast<std::size_t>(urgency)];
        while (taken.size() < maximum && !lane.empty()) {
            const NodeId node = lane.front();
            lane.pop_front();
            if (state_[node] != NodeState::prepared || urgency_of(node) != urgency)
                continue;
            set_state(node, NodeState::building);
            taken.push_back(node);
        }
    };
    drain(Urgency::required);
    drain(Urgency::near);
    if (sweep_mode_ == SweepMode::on)
        drain(Urgency::sweep);
    return taken;
}

bool Scheduler::payload_supplied(NodeId node) {
    if (state_[node] != NodeState::building)
        return false;
    flags_[node] |= payload_flag;
    set_state(node, NodeState::ready);
    push_ready(node);
    return true;
}

void Scheduler::fail_build(NodeId node, Error error) {
    assert(state_[node] == NodeState::building);
    failed(node, std::move(error));
}

std::vector<Settlement> Scheduler::drain_settled() {
    std::vector<Settlement> drained;
    drained.swap(settled_);
    for (const Settlement& settlement : drained)
        flags_[settlement.node] &= static_cast<std::uint8_t>(~settle_pending_flag);
    return drained;
}

const Error& Scheduler::error(NodeId node) const {
    assert(error_[node] != 0);
    return errors_[error_[node] - 1U];
}

std::vector<NodeId> Scheduler::wanted_failures() const {
    std::vector<NodeId> nodes;
    for (const NodeId node : failed_order_) {
        if ((flags_[node] & wanted_flag) != 0)
            nodes.push_back(node);
    }
    std::sort(nodes.begin(), nodes.end());
    return nodes;
}

SchedulerStatistics Scheduler::statistics() const noexcept {
    return SchedulerStatistics{queued_count_, running_count_, running_count_};
}

} // namespace portemon::runtime::producer
