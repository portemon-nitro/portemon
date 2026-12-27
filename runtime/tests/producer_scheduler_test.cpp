// Demand, admission order, builds, failure propagation, sweep and settlement over the job graph.
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

using producer::JobSize;
using producer::NodeId;
using producer::NodeState;
using producer::Scheduler;
using producer::SweepMode;
using producer::Urgency;

NodeId add(Scheduler& scheduler, const std::string& name, std::vector<NodeId> depends = {},
           bool finalizer = false, JobSize size = JobSize::normal, bool committed = false) {
    return scheduler.declare(producer::JobRef{name, ""}, 0, size, finalizer, depends, committed,
                             false);
}

// Admits and commits everything that can run, returning the admission order.
std::vector<NodeId> run_all(Scheduler& scheduler) {
    std::vector<NodeId> order;
    while (auto node = scheduler.admit(1)) {
        order.push_back(*node);
        scheduler.committed(*node);
    }
    return order;
}

void diamond_with_finalizer_demand() {
    Scheduler scheduler;
    const NodeId leaf = add(scheduler, "leaf");
    const NodeId left = add(scheduler, "left", {leaf});
    const NodeId middle = add(scheduler, "finalizer", {leaf}, true);
    const NodeId root = add(scheduler, "root", {left, middle});
    const NodeId unrelated = add(scheduler, "unrelated");

    PORTEMON_CHECK(scheduler.statistics().queued == 0);
    const std::vector<NodeId> roots{root};
    scheduler.demand(roots, Urgency::required, true);
    PORTEMON_CHECK(scheduler.statistics().queued == 4);
    PORTEMON_CHECK(scheduler.state(unrelated) == NodeState::idle);
    PORTEMON_CHECK(scheduler.state(root) == NodeState::waiting);

    auto started = scheduler.admit(4);
    PORTEMON_CHECK(started && *started == leaf);
    PORTEMON_CHECK(!scheduler.admit(4));
    scheduler.committed(leaf);
    // The finalizer waits for its payload; the plain sibling runs.
    PORTEMON_CHECK(scheduler.state(middle) == NodeState::needs_build);
    started = scheduler.admit(4);
    PORTEMON_CHECK(started && *started == left);
    PORTEMON_CHECK(!scheduler.admit(4));
    scheduler.committed(left);
    PORTEMON_CHECK(scheduler.state(root) == NodeState::waiting);

    auto builds = scheduler.take_builds(8);
    PORTEMON_CHECK(builds.size() == 1 && builds.front() == middle);
    PORTEMON_CHECK(scheduler.take_builds(8).empty());
    PORTEMON_CHECK(scheduler.state(middle) == NodeState::building);
    PORTEMON_CHECK(!scheduler.admit(4));

    // Dependents of the unbuilt finalizer start by themselves after finalize.
    PORTEMON_CHECK(scheduler.payload_supplied(middle));
    PORTEMON_CHECK(!scheduler.payload_supplied(middle));
    started = scheduler.admit(4);
    PORTEMON_CHECK(started && *started == middle);
    scheduler.committed(middle);
    started = scheduler.admit(4);
    PORTEMON_CHECK(started && *started == root);
    scheduler.committed(root);

    const auto settled = scheduler.drain_settled();
    PORTEMON_CHECK(settled.size() == 1 && settled[0].node == root && settled[0].ready);
    PORTEMON_CHECK(scheduler.drain_settled().empty());
    PORTEMON_CHECK(scheduler.statistics().queued == 0);
    PORTEMON_CHECK(scheduler.statistics().running == 0);
}

void repeated_demand_is_idempotent_and_only_raises() {
    Scheduler scheduler;
    const NodeId leaf = add(scheduler, "leaf");
    const NodeId root = add(scheduler, "root", {leaf});
    const std::vector<NodeId> roots{root};
    scheduler.demand(roots, Urgency::near, true);
    scheduler.demand(roots, Urgency::sweep, true);
    scheduler.demand(roots, Urgency::near, true);
    PORTEMON_CHECK(scheduler.statistics().queued == 2);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == leaf);
    scheduler.committed(leaf);
    started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == root);
    scheduler.committed(root);
    PORTEMON_CHECK(scheduler.drain_settled().size() == 1);

    // A committed root settles ready again for every repeated demand.
    scheduler.demand(roots, Urgency::required, true);
    scheduler.demand(roots, Urgency::required, true);
    const auto repeated = scheduler.drain_settled();
    PORTEMON_CHECK(repeated.size() == 1 && repeated[0].node == root && repeated[0].ready);
}

void admission_prefers_urgency_then_size_class() {
    Scheduler scheduler;
    const NodeId heavy = add(scheduler, "sweep.heavy", {}, false, JobSize::heavy);
    const NodeId jumbo = add(scheduler, "sweep.jumbo", {}, false, JobSize::jumbo);
    const NodeId normal_a = add(scheduler, "sweep.normal-a");
    const NodeId normal_b = add(scheduler, "sweep.normal-b");
    const NodeId near = add(scheduler, "near");
    const NodeId required = add(scheduler, "required");
    scheduler.set_sweep(SweepMode::on);
    scheduler.demand(std::vector<NodeId>{heavy, jumbo, normal_a, normal_b}, Urgency::sweep, false);
    scheduler.demand(std::vector<NodeId>{near}, Urgency::near, false);
    scheduler.demand(std::vector<NodeId>{required}, Urgency::required, false);
    PORTEMON_CHECK(run_all(scheduler) ==
                   (std::vector<NodeId>{required, near, normal_a, normal_b, heavy, jumbo}));

    // The capacity bounds running jobs.
    Scheduler bounded;
    const NodeId first = add(bounded, "first");
    const NodeId second = add(bounded, "second");
    bounded.demand(std::vector<NodeId>{first, second}, Urgency::required, false);
    PORTEMON_CHECK(bounded.admit(1) == first);
    PORTEMON_CHECK(!bounded.admit(1));
    PORTEMON_CHECK(bounded.statistics().occupied == 1);
    bounded.committed(first);
    PORTEMON_CHECK(bounded.admit(1) == second);
}

void promotion_reaches_waiting_finalizers() {
    Scheduler scheduler;
    const NodeId leaf = add(scheduler, "leaf");
    const NodeId slow = add(scheduler, "slow", {leaf}, true);
    const NodeId fast = add(scheduler, "fast", {leaf}, true);
    const NodeId slow_root = add(scheduler, "slow-root", {slow});
    const NodeId fast_root = add(scheduler, "fast-root", {fast});
    scheduler.set_sweep(SweepMode::on);
    scheduler.demand(std::vector<NodeId>{slow_root}, Urgency::sweep, false);
    scheduler.demand(std::vector<NodeId>{fast_root}, Urgency::sweep, false);
    // Promotion while the finalizer still waits for its dependency.
    scheduler.demand(std::vector<NodeId>{fast_root}, Urgency::near, false);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == leaf);
    scheduler.committed(leaf);
    auto builds = scheduler.take_builds(1);
    PORTEMON_CHECK(builds.size() == 1 && builds[0] == fast);
    // Promotion of a finalizer already waiting for its build.
    scheduler.demand(std::vector<NodeId>{slow_root}, Urgency::required, false);
    builds = scheduler.take_builds(1);
    PORTEMON_CHECK(builds.size() == 1 && builds[0] == slow);
    PORTEMON_CHECK(scheduler.take_builds(8).empty());
    PORTEMON_CHECK(scheduler.payload_supplied(slow));
    PORTEMON_CHECK(scheduler.payload_supplied(fast));
    // Both are ready: required before near.
    PORTEMON_CHECK(run_all(scheduler) == (std::vector<NodeId>{slow, slow_root, fast, fast_root}));
}

void leaf_failure_settles_each_demanded_dependent_once() {
    Scheduler scheduler;
    const NodeId leaf = add(scheduler, "leaf");
    const NodeId mid = add(scheduler, "mid", {leaf});
    const NodeId first = add(scheduler, "first", {mid});
    const NodeId second = add(scheduler, "second", {leaf});
    const NodeId bystander = add(scheduler, "bystander");
    scheduler.demand(std::vector<NodeId>{first, second}, Urgency::required, true);
    scheduler.demand(std::vector<NodeId>{first}, Urgency::required, true);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == leaf);
    scheduler.failed(leaf, Error{ErrorCode::terminal, "leaf broke"});

    auto settled = scheduler.drain_settled();
    PORTEMON_CHECK(settled.size() == 2);
    for (const producer::Settlement& settlement : settled) {
        PORTEMON_CHECK(!settlement.ready);
        PORTEMON_CHECK(scheduler.error(settlement.node).context == "leaf broke");
    }
    PORTEMON_CHECK(scheduler.drain_settled().empty());
    PORTEMON_CHECK(scheduler.state(mid) == NodeState::failed);
    PORTEMON_CHECK(scheduler.cause(first) == leaf);
    PORTEMON_CHECK(scheduler.cause(leaf) == producer::invalid_node);
    PORTEMON_CHECK(scheduler.statistics().queued == 0);
    // The wanted failures: the leaf itself and everything wanted behind it.
    PORTEMON_CHECK(scheduler.wanted_failures() == (std::vector<NodeId>{leaf, mid, first, second}));

    // A later demand of a root whose closure already failed settles failed.
    scheduler.demand(std::vector<NodeId>{first}, Urgency::required, true);
    settled = scheduler.drain_settled();
    PORTEMON_CHECK(settled.size() == 1 && settled[0].node == first && !settled[0].ready);
    // A job declared on top of a failed job fails at once.
    const NodeId late = add(scheduler, "late", {mid});
    PORTEMON_CHECK(scheduler.state(late) == NodeState::failed);
    PORTEMON_CHECK(scheduler.cause(late) == leaf);
    PORTEMON_CHECK(scheduler.state(bystander) == NodeState::idle);
}

void failed_build_settles_dependents() {
    Scheduler scheduler;
    const NodeId finalizer = add(scheduler, "finalizer", {}, true);
    const NodeId root = add(scheduler, "root", {finalizer});
    scheduler.demand(std::vector<NodeId>{root}, Urgency::required, true);
    const auto builds = scheduler.take_builds(1);
    PORTEMON_CHECK(builds.size() == 1 && builds[0] == finalizer);
    scheduler.fail_build(finalizer, Error{ErrorCode::terminal, "builder raised"});
    const auto settled = scheduler.drain_settled();
    PORTEMON_CHECK(settled.size() == 1 && settled[0].node == root && !settled[0].ready);
    PORTEMON_CHECK(scheduler.error(root).context == "builder raised");
    PORTEMON_CHECK(!scheduler.payload_supplied(finalizer));
}

void sweep_runs_without_further_calls_until_it_needs_a_build() {
    Scheduler scheduler;
    constexpr std::size_t count = Scheduler::sweep_lookahead * 3;
    std::vector<NodeId> order;
    order.reserve(count * 2 + 2);
    for (std::size_t index = 0; index < count; ++index)
        order.push_back(add(scheduler, "plain-" + std::to_string(index)));
    const NodeId finalizer = add(scheduler, "finalizer", {}, true);
    const NodeId built = add(scheduler, "built", {finalizer});
    order.push_back(built);
    for (std::size_t index = 0; index < count; ++index)
        order.push_back(add(scheduler, "after-" + std::to_string(index)));

    scheduler.set_sweep_order(std::make_shared<const std::vector<NodeId>>(order));
    PORTEMON_CHECK(!scheduler.sweep_settled());
    // Not started: nothing runs and nothing is wanted.
    PORTEMON_CHECK(!scheduler.admit(4));
    PORTEMON_CHECK(scheduler.statistics().queued == 0);

    scheduler.set_sweep(SweepMode::on);
    PORTEMON_CHECK(scheduler.statistics().queued == Scheduler::sweep_lookahead);
    // Completions alone refill the lookahead; no demand call is made.
    std::size_t committed = 0;
    while (auto node = scheduler.admit(1)) {
        scheduler.committed(*node);
        ++committed;
        PORTEMON_CHECK(scheduler.statistics().queued <= Scheduler::sweep_lookahead + 1);
    }
    // Everything but the root behind the finalizer ran, including the roots after it.
    PORTEMON_CHECK(committed == count * 2);
    // The root behind the finalizer holds the sweep until its build lands.
    PORTEMON_CHECK(!scheduler.sweep_settled());
    PORTEMON_CHECK(scheduler.state(finalizer) == NodeState::needs_build);
    const auto builds = scheduler.take_builds(4);
    PORTEMON_CHECK(builds.size() == 1 && builds[0] == finalizer);
    PORTEMON_CHECK(scheduler.payload_supplied(finalizer));
    while (auto node = scheduler.admit(1))
        scheduler.committed(*node);
    PORTEMON_CHECK(scheduler.sweep_settled());
    PORTEMON_CHECK(scheduler.sweep_failure() == nullptr);
    PORTEMON_CHECK(scheduler.statistics().queued == 0);
}

void sweep_pause_stops_new_sweep_work_only() {
    Scheduler scheduler;
    std::vector<NodeId> order;
    order.reserve(4);
    for (std::size_t index = 0; index < 4; ++index)
        order.push_back(add(scheduler, "plain-" + std::to_string(index)));
    const NodeId foreground = add(scheduler, "foreground");
    scheduler.set_sweep_order(std::make_shared<const std::vector<NodeId>>(order));
    scheduler.set_sweep(SweepMode::on);
    auto started = scheduler.admit(2);
    PORTEMON_CHECK(started.has_value());
    if (!started)
        return;
    scheduler.set_sweep(SweepMode::paused);
    // No new sweep-urgency job starts, but foreground demand still does.
    PORTEMON_CHECK(!scheduler.admit(2));
    scheduler.demand(std::vector<NodeId>{foreground}, Urgency::near, false);
    auto foreground_start = scheduler.admit(2);
    PORTEMON_CHECK(foreground_start && *foreground_start == foreground);
    scheduler.committed(*started);
    scheduler.committed(foreground);
    PORTEMON_CHECK(!scheduler.admit(2));
    scheduler.set_sweep(SweepMode::on);
    PORTEMON_CHECK(scheduler.admit(2).has_value());
}

void sweep_continues_past_failed_roots() {
    Scheduler scheduler;
    std::vector<NodeId> order;
    const NodeId broken = add(scheduler, "broken");
    order.push_back(broken);
    for (std::size_t index = 0; index < Scheduler::sweep_lookahead + 4; ++index)
        order.push_back(add(scheduler, "plain-" + std::to_string(index)));
    scheduler.set_sweep_order(std::make_shared<const std::vector<NodeId>>(order));
    scheduler.set_sweep(SweepMode::on);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == broken);
    scheduler.failed(broken, Error{ErrorCode::terminal, "root failed"});
    PORTEMON_CHECK(scheduler.sweep_failure() != nullptr &&
                   scheduler.sweep_failure()->context == "root failed");
    PORTEMON_CHECK(!scheduler.sweep_settled());
    while (auto node = scheduler.admit(1))
        scheduler.committed(*node);
    PORTEMON_CHECK(scheduler.sweep_settled());
    PORTEMON_CHECK(scheduler.sweep_failure()->context == "root failed");
}

void install_restores_partial_state() {
    producer::JobGraph graph;
    const std::vector<NodeId> none;
    const NodeId leaf = graph.add(producer::JobRef{"leaf", ""}, 0, false, none);
    const NodeId root =
        graph.add(producer::JobRef{"root", ""}, 0, false, std::vector<NodeId>{leaf});
    Scheduler scheduler;
    scheduler.install(std::move(graph), {JobSize::normal, JobSize::normal}, {1, 0});
    PORTEMON_CHECK(scheduler.state(leaf) == NodeState::committed);
    PORTEMON_CHECK(scheduler.state(root) == NodeState::idle);
    scheduler.demand(std::vector<NodeId>{leaf, root}, Urgency::required, true);
    // Only the uncommitted root runs, and the committed one settles at once.
    PORTEMON_CHECK(scheduler.statistics().queued == 1);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started && *started == root);
    scheduler.committed(root);
    PORTEMON_CHECK(scheduler.drain_settled().size() == 2);
}

void pending_work_fails_together() {
    Scheduler scheduler;
    const NodeId running = add(scheduler, "running");
    const NodeId waiting = add(scheduler, "waiting", {running});
    const NodeId finalizer = add(scheduler, "finalizer", {}, true);
    const NodeId idle = add(scheduler, "idle", {waiting});
    scheduler.demand(std::vector<NodeId>{waiting, finalizer}, Urgency::required, true);
    PORTEMON_CHECK(scheduler.admit(1) == running);
    PORTEMON_CHECK(scheduler.take_builds(1).size() == 1);
    scheduler.fail_pending(Error{ErrorCode::cancelled, "session ended"});
    PORTEMON_CHECK(scheduler.state(running) == NodeState::running);
    PORTEMON_CHECK(scheduler.state(waiting) == NodeState::failed);
    PORTEMON_CHECK(scheduler.state(finalizer) == NodeState::failed);
    PORTEMON_CHECK(scheduler.state(idle) == NodeState::failed);
    PORTEMON_CHECK(scheduler.statistics().queued == 0);
    PORTEMON_CHECK(scheduler.drain_settled().size() == 2);
    PORTEMON_CHECK(!scheduler.admit(4));
}

} // namespace

void producer_scheduler_tests() {
    diamond_with_finalizer_demand();
    repeated_demand_is_idempotent_and_only_raises();
    admission_prefers_urgency_then_size_class();
    promotion_reaches_waiting_finalizers();
    leaf_failure_settles_each_demanded_dependent_once();
    failed_build_settles_dependents();
    sweep_runs_without_further_calls_until_it_needs_a_build();
    sweep_pause_stops_new_sweep_work_only();
    sweep_continues_past_failed_roots();
    install_restores_partial_state();
    pending_work_fails_together();
}

} // namespace portemon::runtime::tests
