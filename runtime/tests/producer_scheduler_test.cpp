// Admission order, promotion, deduplication, and occupied worker slots.
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/tests/allocation_failure_seam.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <new>
#include <optional>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

producer::ScheduledJob scheduled(std::string family, producer::Urgency urgency,
                                 producer::JobSize size = producer::JobSize::normal) {
    producer::JobRef ref{std::move(family), ""};
    return producer::ScheduledJob{
        producer::JobDefinition{ref, {}}, producer::SessionEpoch{1}, urgency, size, {}};
}

Result<producer::PreparedArtifact> completion(const producer::JobRef& ref) {
    return Result<producer::PreparedArtifact>::success(producer::PreparedArtifact{ref, {}, {}, {}});
}

rom::SourceOwner source_owner() {
    auto created = storage::BufferBuilder::create(0);
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto sealed = std::move(created).value().seal();
    PORTEMON_CHECK(sealed);
    if (!sealed)
        return nullptr;
    return std::make_shared<const rom::VerifiedSource>(std::move(sealed).value());
}

} // namespace

void producer_scheduler_tests() {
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

    scheduler.set_loading(true);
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
    PORTEMON_CHECK(second_start->sequence > first_start->sequence);
    PORTEMON_CHECK(scheduler.statistics().occupied == 2);

    scheduler.set_loading(false);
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
    PORTEMON_CHECK(final.prepared == 0);
    PORTEMON_CHECK(final.occupied == 0);

    const producer::JobRef prerequisite{"dependency", ""};
    const producer::JobRef consumer{"consumer", ""};
    std::vector<producer::ScheduledJob> dependent_jobs;
    dependent_jobs.push_back(
        producer::ScheduledJob{producer::JobDefinition{consumer, {prerequisite}},
                               producer::SessionEpoch{2},
                               producer::Urgency::required,
                               producer::JobSize::normal,
                               {}});
    dependent_jobs.push_back(producer::ScheduledJob{producer::JobDefinition{prerequisite, {}},
                                                    producer::SessionEpoch{2},
                                                    producer::Urgency::required,
                                                    producer::JobSize::normal,
                                                    {}});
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

    const producer::JobRef failed_prerequisite{"failed.prerequisite", ""};
    const producer::JobRef failed_consumer{"failed.consumer", ""};
    const producer::JobRef independent{"independent", ""};
    producer::Scheduler failure_scheduler;
    auto failure_enqueue = failure_scheduler.enqueue(std::vector<producer::ScheduledJob>{
        producer::ScheduledJob{producer::JobDefinition{failed_consumer, {failed_prerequisite}},
                               producer::SessionEpoch{4},
                               producer::Urgency::required,
                               producer::JobSize::normal,
                               {}},
        producer::ScheduledJob{producer::JobDefinition{failed_prerequisite, {}},
                               producer::SessionEpoch{4},
                               producer::Urgency::required,
                               producer::JobSize::normal,
                               {}},
        producer::ScheduledJob{producer::JobDefinition{independent, {}},
                               producer::SessionEpoch{4},
                               producer::Urgency::required,
                               producer::JobSize::normal,
                               {}},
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

    producer::Scheduler cancellation_scheduler;
    auto running_source = source_owner();
    auto queued_source = source_owner();
    std::weak_ptr<const rom::VerifiedSource> running_source_lifetime = running_source;
    std::weak_ptr<const rom::VerifiedSource> queued_source_lifetime = queued_source;
    const producer::JobRef running_ref{"cancel.running", ""};
    const producer::JobRef queued_ref{"cancel.queued", ""};
    auto cancellation_enqueue = cancellation_scheduler.enqueue(std::vector<producer::ScheduledJob>{
        producer::ScheduledJob{producer::JobDefinition{running_ref, {}}, producer::SessionEpoch{73},
                               producer::Urgency::required, producer::JobSize::normal,
                               running_source},
        producer::ScheduledJob{producer::JobDefinition{queued_ref, {}}, producer::SessionEpoch{73},
                               producer::Urgency::required, producer::JobSize::normal,
                               queued_source},
    });
    PORTEMON_CHECK(cancellation_enqueue);
    auto cancellation_running = cancellation_scheduler.admit(1);
    PORTEMON_CHECK(cancellation_running.has_value());
    if (!cancellation_running)
        return;
    PORTEMON_CHECK(cancellation_running->ref == running_ref);
    running_source.reset();
    queued_source.reset();
    cancellation_scheduler.cancel_epoch(73);
    PORTEMON_CHECK(queued_source_lifetime.expired());
    PORTEMON_CHECK(!running_source_lifetime.expired());
    PORTEMON_CHECK(cancellation_scheduler.statistics().running == 1);
    PORTEMON_CHECK(cancellation_scheduler.finish(running_ref, completion(running_ref)));
    PORTEMON_CHECK(running_source_lifetime.expired());

    bool saw_injected_failure = false;
    bool admitted_all = false;
    for (std::size_t allocation = 0; allocation < 64; ++allocation) {
        producer::Scheduler candidate;
        std::vector<producer::ScheduledJob> admission{
            scheduled("atomic.first", producer::Urgency::required),
            scheduled("atomic.second", producer::Urgency::sweep)};
        AllocationFailureSeam::fail_after(allocation);
        bool admitted = false;
        try {
            admitted = candidate.enqueue(std::move(admission)).has_value();
        } catch (const std::bad_alloc&) {
        }
        const bool injected = AllocationFailureSeam::triggered();
        AllocationFailureSeam::disable();
        if (injected) {
            saw_injected_failure = true;
            const auto state = candidate.statistics();
            PORTEMON_CHECK(state.queued == 0);
            PORTEMON_CHECK(state.occupied == 0);
            PORTEMON_CHECK(!candidate.admit(2).has_value());
        }
        if (admitted) {
            admitted_all = true;
            PORTEMON_CHECK(candidate.statistics().queued == 2);
            break;
        }
        PORTEMON_CHECK(candidate.statistics().queued == 0);
    }
    PORTEMON_CHECK(saw_injected_failure);
    PORTEMON_CHECK(admitted_all);

    bool preserved_existing_graph = false;
    for (std::size_t allocation = 0; allocation < 64; ++allocation) {
        producer::Scheduler candidate;
        const producer::JobRef retained{"atomic.retained", ""};
        auto retained_admission = candidate.enqueue(std::vector<producer::ScheduledJob>{
            producer::ScheduledJob{producer::JobDefinition{retained, {}},
                                   producer::SessionEpoch{3},
                                   producer::Urgency::required,
                                   producer::JobSize::normal,
                                   {}}});
        PORTEMON_CHECK(retained_admission);
        if (!retained_admission) {
            return;
        }

        std::vector<producer::ScheduledJob> replacement{
            scheduled("atomic.replacement.first", producer::Urgency::required),
            scheduled("atomic.replacement.second", producer::Urgency::sweep)};
        AllocationFailureSeam::fail_after(allocation);
        try {
            static_cast<void>(candidate.enqueue(std::move(replacement)));
        } catch (const std::bad_alloc&) {
        }
        const bool injected = AllocationFailureSeam::triggered();
        AllocationFailureSeam::disable();
        if (!injected) {
            continue;
        }

        const auto state = candidate.statistics();
        PORTEMON_CHECK(state.queued == 1);
        PORTEMON_CHECK(state.occupied == 0);
        auto start = candidate.admit(1);
        PORTEMON_CHECK(start.has_value());
        PORTEMON_CHECK(start && start->ref == retained);
        if (start) {
            PORTEMON_CHECK(candidate.finish(retained, completion(retained)));
        }
        PORTEMON_CHECK(candidate.statistics().occupied == 0);
        preserved_existing_graph = true;
        break;
    }
    PORTEMON_CHECK(preserved_existing_graph);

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
                                       producer::SessionEpoch{5},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{dep_d, {}},
                                       producer::SessionEpoch{5},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{dep_e, {}},
                                       producer::SessionEpoch{5},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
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

    // Mid-edge-construction allocation failure: every injected point
    // must leave the pre-existing graph untouched, and retrying the
    // same admission on the same scheduler must then run in clean
    // dependency order (no stale edge decrementing the retry twice).
    {
        bool saw_edge_injection = false;
        for (std::size_t allocation = 0; allocation < 96; ++allocation) {
            producer::Scheduler candidate;
            const producer::JobRef dep_one{"edge.dep-one", ""};
            const producer::JobRef dep_two{"edge.dep-two", ""};
            const producer::JobRef dependent{"edge.dependent", ""};
            PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
                producer::ScheduledJob{producer::JobDefinition{dep_one, {}},
                                       producer::SessionEpoch{6},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{dep_two, {}},
                                       producer::SessionEpoch{6},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
            }));
            const auto admission = [&dependent, &dep_one, &dep_two]() {
                return std::vector<producer::ScheduledJob>{
                    producer::ScheduledJob{producer::JobDefinition{dependent, {dep_one, dep_two}},
                                           producer::SessionEpoch{6},
                                           producer::Urgency::required,
                                           producer::JobSize::normal,
                                           {}}};
            };
            AllocationFailureSeam::fail_after(allocation);
            bool admitted = false;
            try {
                admitted = candidate.enqueue(admission()).has_value();
            } catch (const std::bad_alloc&) {
            }
            const bool injected = AllocationFailureSeam::triggered();
            AllocationFailureSeam::disable();
            if (!injected) {
                continue;
            }
            saw_edge_injection = true;
            PORTEMON_CHECK(!admitted || candidate.statistics().queued == 3);
            if (!admitted) {
                PORTEMON_CHECK(candidate.statistics().queued == 2);
                PORTEMON_CHECK(candidate.enqueue(admission()));
            }
            auto start_one = candidate.admit(10);
            PORTEMON_CHECK(start_one && start_one->ref == dep_one);
            if (!start_one)
                return;
            PORTEMON_CHECK(candidate.finish(dep_one, completion(dep_one)));
            auto start_two = candidate.admit(10);
            PORTEMON_CHECK(start_two && start_two->ref == dep_two);
            if (!start_two)
                return;
            PORTEMON_CHECK(!candidate.admit(10).has_value());
            PORTEMON_CHECK(candidate.finish(dep_two, completion(dep_two)));
            auto start_dependent = candidate.admit(10);
            PORTEMON_CHECK(start_dependent && start_dependent->ref == dependent);
            if (start_dependent)
                PORTEMON_CHECK(candidate.finish(dependent, completion(dependent)));
            PORTEMON_CHECK(candidate.statistics().occupied == 0);
            PORTEMON_CHECK(candidate.statistics().queued == 0);
        }
        PORTEMON_CHECK(saw_edge_injection);
    }

    // Fanout wake allocation failure: decrementing every dependent
    // happens before any readiness push, so a failed push delays only
    // that dependent (recovered from its zero count at admission)
    // and never strands the later dependents.
    {
        bool saw_fanout_injection = false;
        for (std::size_t allocation = 0; allocation < 64; ++allocation) {
            producer::Scheduler candidate;
            const producer::JobRef fan_prerequisite{"fanout.prerequisite", ""};
            const producer::JobRef fan_a{"fanout.dependent-a", ""};
            const producer::JobRef fan_b{"fanout.dependent-b", ""};
            const producer::JobRef fan_c{"fanout.dependent-c", ""};
            PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
                producer::ScheduledJob{producer::JobDefinition{fan_prerequisite, {}},
                                       producer::SessionEpoch{7},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{fan_a, {fan_prerequisite}},
                                       producer::SessionEpoch{7},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{fan_b, {fan_prerequisite}},
                                       producer::SessionEpoch{7},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
                producer::ScheduledJob{producer::JobDefinition{fan_c, {fan_prerequisite}},
                                       producer::SessionEpoch{7},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}},
            }));
            auto start_pre = candidate.admit(10);
            PORTEMON_CHECK(start_pre && start_pre->ref == fan_prerequisite);
            if (!start_pre)
                return;
            auto prerequisite_done = completion(fan_prerequisite);
            AllocationFailureSeam::fail_after(allocation);
            const auto finished = candidate.finish(fan_prerequisite, std::move(prerequisite_done));
            const bool injected = AllocationFailureSeam::triggered();
            AllocationFailureSeam::disable();
            PORTEMON_CHECK(finished);
            if (!injected) {
                continue;
            }
            saw_fanout_injection = true;
            std::vector<producer::JobRef> admitted_refs;
            for (;;) {
                auto started = candidate.admit(10);
                if (!started)
                    break;
                admitted_refs.push_back(started->ref);
                PORTEMON_CHECK(candidate.finish(started->ref, completion(started->ref)));
            }
            PORTEMON_CHECK(admitted_refs.size() == 3);
            PORTEMON_CHECK(candidate.statistics().occupied == 0);
        }
        PORTEMON_CHECK(saw_fanout_injection);
    }

    // Admission staging: copying the started ref (a long family name
    // forces a heap allocation) must happen before any queue/state
    // mutation, so an injected failure leaves the job queued and a
    // retry admits it cleanly instead of stranding a running attempt.
    {
        bool saw_staging_injection = false;
        for (std::size_t allocation = 0; allocation < 4; ++allocation) {
            producer::Scheduler candidate;
            const producer::JobRef staged{"admit.long.family.name.for.staging", ""};
            PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
                producer::ScheduledJob{producer::JobDefinition{staged, {}},
                                       producer::SessionEpoch{8},
                                       producer::Urgency::required,
                                       producer::JobSize::normal,
                                       {}}}));
            AllocationFailureSeam::fail_after(allocation);
            std::optional<producer::StartedJob> started;
            bool threw = false;
            try {
                started = candidate.admit(1);
            } catch (const std::bad_alloc&) {
                threw = true;
            }
            const bool injected = AllocationFailureSeam::triggered();
            AllocationFailureSeam::disable();
            if (!injected) {
                PORTEMON_CHECK(!threw && started.has_value());
                if (started)
                    PORTEMON_CHECK(candidate.finish(staged, completion(staged)));
                continue;
            }
            saw_staging_injection = true;
            PORTEMON_CHECK(!started.has_value());
            PORTEMON_CHECK(candidate.statistics().queued == 1);
            PORTEMON_CHECK(candidate.statistics().running == 0);
            started = candidate.admit(1);
            PORTEMON_CHECK(started && started->ref == staged);
            if (started)
                PORTEMON_CHECK(candidate.finish(staged, completion(staged)));
            PORTEMON_CHECK(candidate.statistics().occupied == 0);
        }
        PORTEMON_CHECK(saw_staging_injection);
    }

    // Multiple fanout readiness pushes can each fail under sustained
    // pressure: recovery must remain available until every missed
    // job is admitted again, in urgency order.
    {
        producer::Scheduler candidate;
        const producer::JobRef wake_prerequisite{"wake.long.prerequisite.family.name", ""};
        const producer::JobRef sweep_a{"wake.aaa.sweep.family.name.long", ""};
        const producer::JobRef sweep_b{"wake.bbb.sweep.family.name.long", ""};
        const producer::JobRef mid_ref{"wake.mmm.near.family.name.long", ""};
        const producer::JobRef required_ref{"wake.zzz.required.family.name.long", ""};
        const auto job = [](const producer::JobRef& ref, const producer::JobRef& dependency,
                            producer::Urgency urgency) {
            return producer::ScheduledJob{
                producer::JobDefinition{ref, dependency.family.empty()
                                                 ? std::vector<producer::JobRef>{}
                                                 : std::vector<producer::JobRef>{dependency}},
                producer::SessionEpoch{9},
                urgency,
                producer::JobSize::normal,
                {}};
        };
        PORTEMON_CHECK(candidate.enqueue(std::vector<producer::ScheduledJob>{
            job(wake_prerequisite, producer::JobRef{"", ""}, producer::Urgency::required),
            job(sweep_a, wake_prerequisite, producer::Urgency::sweep),
            job(sweep_b, wake_prerequisite, producer::Urgency::sweep),
            job(mid_ref, wake_prerequisite, producer::Urgency::near),
            job(required_ref, wake_prerequisite, producer::Urgency::required),
        }));
        auto start_pre = candidate.admit(10);
        PORTEMON_CHECK(start_pre && start_pre->ref == wake_prerequisite);
        if (!start_pre)
            return;
        auto prerequisite_done = completion(wake_prerequisite);
        AllocationFailureSeam::fail_next(1000);
        const auto finished = candidate.finish(wake_prerequisite, std::move(prerequisite_done));
        AllocationFailureSeam::disable();
        PORTEMON_CHECK(finished);
        std::vector<producer::JobRef> admitted_refs;
        for (;;) {
            auto started = candidate.admit(10);
            if (!started)
                break;
            admitted_refs.push_back(started->ref);
            PORTEMON_CHECK(candidate.finish(started->ref, completion(started->ref)));
        }
        PORTEMON_CHECK(admitted_refs.size() == 4);
        if (admitted_refs.size() == 4) {
            PORTEMON_CHECK(admitted_refs[0] == required_ref);
            PORTEMON_CHECK(admitted_refs[1] == mid_ref);
            PORTEMON_CHECK(admitted_refs[2] == sweep_a);
            PORTEMON_CHECK(admitted_refs[3] == sweep_b);
        }
        PORTEMON_CHECK(candidate.statistics().occupied == 0);
    }
}

} // namespace portemon::runtime::tests
