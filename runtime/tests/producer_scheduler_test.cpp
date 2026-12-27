// Admission order, promotion, deduplication, and occupied worker slots.
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

producer::ScheduledJob scheduled(std::string family, producer::Urgency urgency,
                                 producer::JobSize size = producer::JobSize::normal) {
    producer::JobRef ref{std::move(family), ""};
    return producer::ScheduledJob{producer::JobDefinition{ref, {}}, urgency, size};
}

Result<producer::PreparedArtifact> completion(const producer::JobRef& ref) {
    return Result<producer::PreparedArtifact>::success(producer::PreparedArtifact{ref, {}, {}, {}});
}

void admission_and_dependency_tests() {
    producer::Scheduler scheduler;
    auto jobs = std::vector<producer::ScheduledJob>{
        scheduled("sweep.first", producer::Urgency::sweep),
        scheduled("sweep.second", producer::Urgency::sweep),
        scheduled("sweep.heavy", producer::Urgency::sweep, producer::JobSize::heavy),
        scheduled("near", producer::Urgency::sweep),
        scheduled("required", producer::Urgency::sweep),
    };
    const producer::JobRef first = jobs[0].definition.ref;
    const producer::JobRef second = jobs[1].definition.ref;
    const producer::JobRef heavy = jobs[2].definition.ref;
    const producer::JobRef near = jobs[3].definition.ref;
    const producer::JobRef required = jobs[4].definition.ref;
    jobs.push_back(jobs[0]);

    auto enqueued = scheduler.enqueue(std::move(jobs));
    PORTEMON_CHECK(enqueued);
    if (!enqueued) {
        return;
    }
    PORTEMON_CHECK(scheduler.statistics().queued == 5);
    auto promoted = scheduler.promote({required}, producer::Urgency::required);
    PORTEMON_CHECK(promoted);
    promoted = scheduler.promote({near}, producer::Urgency::near);
    PORTEMON_CHECK(promoted);

    auto first_start = scheduler.admit(2);
    PORTEMON_CHECK(first_start.has_value());
    if (!first_start) {
        return;
    }
    PORTEMON_CHECK(first_start->ref == required);
    PORTEMON_CHECK(scheduler.statistics().running == 1);
    PORTEMON_CHECK(scheduler.statistics().occupied == 1);

    auto second_start = scheduler.admit(2);
    PORTEMON_CHECK(second_start.has_value());
    if (!second_start) {
        return;
    }
    PORTEMON_CHECK(second_start->ref == near);
    PORTEMON_CHECK(scheduler.statistics().occupied == 2);

    PORTEMON_CHECK(!scheduler.admit(1).has_value());
    PORTEMON_CHECK(scheduler.statistics().occupied == 2);
    PORTEMON_CHECK(scheduler.finish(required, completion(required)));
    PORTEMON_CHECK(scheduler.statistics().occupied == 1);
    PORTEMON_CHECK(scheduler.finish(near, completion(near)));
    PORTEMON_CHECK(scheduler.statistics().occupied == 0);

    auto third_start = scheduler.admit(1);
    PORTEMON_CHECK(third_start.has_value());
    if (!third_start) {
        return;
    }
    PORTEMON_CHECK(third_start->ref == first);
    PORTEMON_CHECK(scheduler.finish(first, completion(first)));

    auto fourth_start = scheduler.admit(1);
    PORTEMON_CHECK(fourth_start.has_value());
    if (!fourth_start) {
        return;
    }
    PORTEMON_CHECK(fourth_start->ref == second);
    PORTEMON_CHECK(scheduler.finish(second, completion(second)));
    auto fifth_start = scheduler.admit(1);
    PORTEMON_CHECK(fifth_start.has_value());
    if (!fifth_start) {
        return;
    }
    PORTEMON_CHECK(fifth_start->ref == heavy);
    PORTEMON_CHECK(scheduler.finish(heavy, completion(heavy)));
    const auto final = scheduler.statistics();
    PORTEMON_CHECK(final.queued == 0);
    PORTEMON_CHECK(final.running == 0);
    PORTEMON_CHECK(final.occupied == 0);

    const producer::JobRef prerequisite{"dependency", ""};
    const producer::JobRef consumer{"consumer", ""};
    std::vector<producer::ScheduledJob> dependent_jobs;
    dependent_jobs.push_back(
        producer::ScheduledJob{producer::JobDefinition{consumer, {prerequisite}},
                               producer::Urgency::required, producer::JobSize::normal});
    dependent_jobs.push_back(producer::ScheduledJob{producer::JobDefinition{prerequisite, {}},
                                                    producer::Urgency::required,
                                                    producer::JobSize::normal});
    auto dependency_enqueue = scheduler.enqueue(std::move(dependent_jobs));
    PORTEMON_CHECK(dependency_enqueue);
    if (!dependency_enqueue) {
        return;
    }
    auto dependency_start = scheduler.admit(1);
    PORTEMON_CHECK(dependency_start.has_value());
    if (!dependency_start) {
        return;
    }
    PORTEMON_CHECK(dependency_start->ref == prerequisite);
    PORTEMON_CHECK(scheduler.finish(prerequisite, completion(prerequisite)));
    auto consumer_start = scheduler.admit(1);
    PORTEMON_CHECK(consumer_start.has_value());
    if (!consumer_start) {
        return;
    }
    PORTEMON_CHECK(consumer_start->ref == consumer);
    PORTEMON_CHECK(scheduler.finish(consumer, completion(consumer)));
}

void failed_dependency_tests() {
    const producer::JobRef failed_prerequisite{"failed.prerequisite", ""};
    const producer::JobRef failed_consumer{"failed.consumer", ""};
    const producer::JobRef independent{"independent", ""};
    producer::Scheduler failure_scheduler;
    auto failure_enqueue = failure_scheduler.enqueue(std::vector<producer::ScheduledJob>{
        producer::ScheduledJob{producer::JobDefinition{failed_consumer, {failed_prerequisite}},
                               producer::Urgency::required, producer::JobSize::normal},
        producer::ScheduledJob{producer::JobDefinition{failed_prerequisite, {}},
                               producer::Urgency::required, producer::JobSize::normal},
        producer::ScheduledJob{producer::JobDefinition{independent, {}},
                               producer::Urgency::required, producer::JobSize::normal},
    });
    PORTEMON_CHECK(failure_enqueue);
    if (!failure_enqueue)
        return;
    auto failed_start = failure_scheduler.admit(1);
    PORTEMON_CHECK(failed_start.has_value());
    if (!failed_start)
        return;
    PORTEMON_CHECK(failed_start->ref == failed_prerequisite);
    PORTEMON_CHECK(failure_scheduler.finish(
        failed_prerequisite,
        Result<producer::PreparedArtifact>::failure(Error{ErrorCode::codec, "synthetic failure"})));
    auto independent_start = failure_scheduler.admit(1);
    PORTEMON_CHECK(independent_start.has_value());
    if (independent_start) {
        PORTEMON_CHECK(independent_start->ref == independent);
        if (independent_start->ref != independent) {
            PORTEMON_CHECK(failure_scheduler.finish(failed_consumer, completion(failed_consumer)));
            independent_start = failure_scheduler.admit(1);
            PORTEMON_CHECK(independent_start.has_value());
            PORTEMON_CHECK(independent_start && independent_start->ref == independent);
        }
        if (independent_start && independent_start->ref == independent)
            PORTEMON_CHECK(failure_scheduler.finish(independent, completion(independent)));
    }
    auto dependent_after_unrelated = failure_scheduler.admit(1);
    PORTEMON_CHECK(!dependent_after_unrelated.has_value());
    if (dependent_after_unrelated)
        PORTEMON_CHECK(failure_scheduler.finish(failed_consumer, completion(failed_consumer)));
    PORTEMON_CHECK(failure_scheduler.statistics().occupied == 0);
    PORTEMON_CHECK(failure_scheduler.statistics().queued == 0);
}

void cancellation_tests() {
    // cancel_epoch fails every queued job of this (single-epoch)
    // scheduler and leaves the running attempt untouched.
    producer::Scheduler cancellation_scheduler;
    const producer::JobRef running_ref{"cancel.running", ""};
    const producer::JobRef queued_ref{"cancel.queued", ""};
    auto cancellation_enqueue = cancellation_scheduler.enqueue(std::vector<producer::ScheduledJob>{
        producer::ScheduledJob{producer::JobDefinition{running_ref, {}},
                               producer::Urgency::required, producer::JobSize::normal},
        producer::ScheduledJob{producer::JobDefinition{queued_ref, {}}, producer::Urgency::required,
                               producer::JobSize::normal},
    });
    PORTEMON_CHECK(cancellation_enqueue);
    auto cancellation_running = cancellation_scheduler.admit(1);
    PORTEMON_CHECK(cancellation_running.has_value());
    if (!cancellation_running)
        return;
    PORTEMON_CHECK(cancellation_running->ref == running_ref);
    cancellation_scheduler.cancel_epoch(73);
    PORTEMON_CHECK(cancellation_scheduler.statistics().queued == 0);
    PORTEMON_CHECK(cancellation_scheduler.statistics().running == 1);
    PORTEMON_CHECK(cancellation_scheduler.finish(running_ref, completion(running_ref)));
    PORTEMON_CHECK(cancellation_scheduler.statistics().occupied == 0);
}

void retract_reenroll_tests() {
    // Retract + re-enroll: the retracted attempt's reverse edges must
    // not survive, or finishing one dependency would decrement the
    // re-enrolled job's pending count twice and admit it early.
    {
        producer::Scheduler candidate;
        const producer::JobRef dep_d{"retry.dep-d", ""};
        const producer::JobRef dep_e{"retry.dep-e", ""};
        const producer::JobRef dependent{"retry.dependent", ""};
        const auto job = [&dependent, &dep_d, &dep_e]() {
            return std::vector<producer::ScheduledJob>{
                producer::ScheduledJob{producer::JobDefinition{dependent, {dep_d, dep_e}},
                                       producer::Urgency::required, producer::JobSize::normal},
                producer::ScheduledJob{producer::JobDefinition{dep_d, {}},
                                       producer::Urgency::required, producer::JobSize::normal},
                producer::ScheduledJob{producer::JobDefinition{dep_e, {}},
                                       producer::Urgency::required, producer::JobSize::normal},
            };
        };
        PORTEMON_CHECK(candidate.enqueue(job()));
        candidate.retract({dependent});
        PORTEMON_CHECK(candidate.enqueue(job()));
        auto start_d = candidate.admit(10);
        PORTEMON_CHECK(start_d && start_d->ref == dep_d);
        if (!start_d)
            return;
        PORTEMON_CHECK(candidate.finish(dep_d, completion(dep_d)));
        auto start_e = candidate.admit(10);
        PORTEMON_CHECK(start_e && start_e->ref == dep_e);
        if (!start_e)
            return;
        // The dependent still waits on dep_e: nothing else may start.
        PORTEMON_CHECK(!candidate.admit(10).has_value());
        PORTEMON_CHECK(candidate.finish(dep_e, completion(dep_e)));
        auto start_dependent = candidate.admit(10);
        PORTEMON_CHECK(start_dependent && start_dependent->ref == dependent);
        if (start_dependent)
            PORTEMON_CHECK(candidate.finish(dependent, completion(dependent)));
        PORTEMON_CHECK(candidate.statistics().occupied == 0);
    }
}

void transitive_failure_tests() {
    // Transitive failure: failing the head of a dependency chain
    // fails every dependent behind it, so none stays queued.
    {
        producer::Scheduler candidate;
        const producer::JobRef chain_a{"chain.a", ""};
        const producer::JobRef chain_b{"chain.b", ""};
        const producer::JobRef chain_c{"chain.c", ""};
        PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
            producer::ScheduledJob{producer::JobDefinition{chain_c, {chain_b}},
                                   producer::Urgency::required, producer::JobSize::normal},
            producer::ScheduledJob{producer::JobDefinition{chain_b, {chain_a}},
                                   producer::Urgency::required, producer::JobSize::normal},
            producer::ScheduledJob{producer::JobDefinition{chain_a, {}},
                                   producer::Urgency::required, producer::JobSize::normal},
        }));
        auto start_a = candidate.admit(1);
        PORTEMON_CHECK(start_a && start_a->ref == chain_a);
        if (!start_a)
            return;
        PORTEMON_CHECK(candidate.finish(chain_a, Result<producer::PreparedArtifact>::failure(Error{
                                                     ErrorCode::codec, "synthetic failure"})));
        PORTEMON_CHECK(candidate.statistics().queued == 0);
        PORTEMON_CHECK(candidate.statistics().occupied == 0);
        PORTEMON_CHECK(!candidate.admit(1).has_value());
    }
}

void sweep_ordering_tests() {
    // Sweep ordering: within the sweep lane, size classes admit in
    // normal, heavy, jumbo order (FIFO inside each class) regardless
    // of enqueue order. Required/near lanes stay arrival-ordered.
    {
        producer::Scheduler candidate;
        PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
            scheduled("sweeporder.heavy", producer::Urgency::sweep, producer::JobSize::heavy),
            scheduled("sweeporder.jumbo", producer::Urgency::sweep, producer::JobSize::jumbo),
            scheduled("sweeporder.normal-a", producer::Urgency::sweep, producer::JobSize::normal),
            scheduled("sweeporder.normal-b", producer::Urgency::sweep, producer::JobSize::normal),
        }));
        const std::vector<std::string> expected{"sweeporder.normal-a", "sweeporder.normal-b",
                                                "sweeporder.heavy", "sweeporder.jumbo"};
        for (const std::string& family : expected) {
            auto started = candidate.admit(1);
            PORTEMON_CHECK(started && started->ref.family == family);
            if (!started)
                return;
            PORTEMON_CHECK(candidate.finish(started->ref, completion(started->ref)));
        }
        PORTEMON_CHECK(candidate.statistics().occupied == 0);
    }
}

} // namespace

void producer_scheduler_tests() {
    admission_and_dependency_tests();
    failed_dependency_tests();
    cancellation_tests();
    retract_reenroll_tests();
    transitive_failure_tests();
    sweep_ordering_tests();
}

} // namespace portemon::runtime::tests
