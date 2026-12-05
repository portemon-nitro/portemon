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
}

} // namespace portemon::runtime::tests
