#include "runtime/src/producer/scheduler.hpp"

#include <algorithm>
#include <new>
#include <utility>

namespace portemon::runtime::producer {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

} // namespace

void Scheduler::swap(Scheduler& other) noexcept {
    jobs_.swap(other.jobs_);
    dependents_.swap(other.dependents_);
    required_.swap(other.required_);
    near_.swap(other.near_);
    sweep_.swap(other.sweep_);
    std::swap(next_sequence_, other.next_sequence_);
    std::swap(next_attempt_, other.next_attempt_);
    std::swap(loading_, other.loading_);
    std::swap(wake_failed_, other.wake_failed_);
    std::swap(stopped_, other.stopped_);
}

Result<std::monostate> Scheduler::enqueue(std::vector<ScheduledJob> jobs) {
    if (stopped_) {
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "scheduler is shut down"});
    }
    for (const ScheduledJob& job : jobs) {
        const auto existing = jobs_.find(job.definition.ref);
        if (existing != jobs_.end() &&
            existing->second.job.definition.depends != job.definition.depends) {
            return Result<std::monostate>::failure(
                invalid("job definition conflicts with registration"));
        }
    }
    // Mutate live with a rollback log instead of staging whole-map
    // copies per request: on allocation failure the appended queue
    // entries truncate, inserted records erase, promoted urgencies
    // restore, and the sequence counter rewinds.
    const std::size_t required_size = required_.size();
    const std::size_t near_size = near_.size();
    const std::size_t sweep_size = sweep_.size();
    const std::uint64_t sequence_before = next_sequence_;
    std::vector<JobRef> inserted;
    std::vector<std::pair<JobRef, Urgency>> promoted;
    const auto push_ready = [this](const JobRef& ref, Urgency urgency) {
        switch (urgency) {
        case Urgency::required:
            required_.push_back(ref);
            break;
        case Urgency::near:
            near_.push_back(ref);
            break;
        case Urgency::sweep:
            sweep_.push_back(ref);
            break;
        }
    };
    try {
        for (ScheduledJob& job : jobs) {
            const auto existing = jobs_.find(job.definition.ref);
            if (existing != jobs_.end()) {
                if (existing->second.state == State::queued &&
                    job.urgency > existing->second.job.urgency) {
                    promoted.emplace_back(job.definition.ref, existing->second.job.urgency);
                    existing->second.job.urgency = job.urgency;
                    if (existing->second.pending_deps == 0)
                        push_ready(job.definition.ref, job.urgency);
                }
                continue;
            }
            const JobRef ref = job.definition.ref;
            const Urgency urgency = job.urgency;
            std::size_t pending_deps = 0;
            for (const JobRef& dependency : job.definition.depends) {
                const auto dep = jobs_.find(dependency);
                if (dep == jobs_.end() || dep->second.state != State::succeeded)
                    ++pending_deps;
            }
            Record record{std::move(job), next_sequence_++, State::queued, pending_deps};
            const std::vector<JobRef> depends = record.job.definition.depends;
            // Log the insertion before any further allocation can
            // throw, so rollback always knows to erase this record.
            inserted.push_back(ref);
            for (const JobRef& dependency : depends)
                dependents_[dependency].push_back(ref);
            jobs_.emplace(ref, std::move(record));
            if (pending_deps == 0)
                push_ready(ref, urgency);
        }
    } catch (const std::bad_alloc&) {
        required_.resize(required_size);
        near_.resize(near_size);
        sweep_.resize(sweep_size);
        for (const auto& [ref, urgency] : promoted) {
            if (auto found = jobs_.find(ref); found != jobs_.end())
                found->second.job.urgency = urgency;
        }
        for (const JobRef& ref : inserted) {
            const auto found = jobs_.find(ref);
            if (found != jobs_.end()) {
                for (const JobRef& dependency : found->second.job.definition.depends) {
                    if (auto dependents = dependents_.find(dependency);
                        dependents != dependents_.end()) {
                        auto& list = dependents->second;
                        list.erase(std::remove(list.begin(), list.end(), ref), list.end());
                    }
                }
                jobs_.erase(found);
            }
        }
        next_sequence_ = sequence_before;
        return Result<std::monostate>::failure(
            Error{ErrorCode::allocation_failed, "could not stage scheduler admission"});
    }
    return Result<std::monostate>::success();
}

void Scheduler::retract(const std::vector<JobRef>& refs) noexcept {
    for (const JobRef& ref : refs) {
        const auto found = jobs_.find(ref);
        if (found == jobs_.end() || found->second.state != State::queued)
            continue;
        // Queue entries for the retracted ref are skipped lazily by
        // admission; dependents registered on it can never become
        // ready, matching a job that was never admitted.
        jobs_.erase(found);
    }
}

Result<std::monostate> Scheduler::promote(const std::vector<JobRef>& roots, Urgency urgency) {
    if (stopped_) {
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "scheduler is shut down"});
    }
    for (const JobRef& ref : roots) {
        const auto found = jobs_.find(ref);
        if (found == jobs_.end()) {
            return Result<std::monostate>::failure(invalid("cannot promote an unknown job"));
        }
    }
    const std::size_t required_size = required_.size();
    const std::size_t near_size = near_.size();
    const std::size_t sweep_size = sweep_.size();
    std::vector<std::pair<JobRef, Urgency>> promoted;
    try {
        for (const JobRef& ref : roots) {
            Record& record = jobs_.at(ref);
            if (record.state != State::queued || urgency <= record.job.urgency) {
                continue;
            }
            promoted.emplace_back(ref, record.job.urgency);
            record.job.urgency = urgency;
            if (record.pending_deps == 0) {
                switch (urgency) {
                case Urgency::required:
                    required_.push_back(ref);
                    break;
                case Urgency::near:
                    near_.push_back(ref);
                    break;
                case Urgency::sweep:
                    sweep_.push_back(ref);
                    break;
                }
            }
        }
    } catch (const std::bad_alloc&) {
        required_.resize(required_size);
        near_.resize(near_size);
        sweep_.resize(sweep_size);
        for (const auto& [ref, old_urgency] : promoted) {
            if (auto found = jobs_.find(ref); found != jobs_.end())
                found->second.job.urgency = old_urgency;
        }
        return Result<std::monostate>::failure(
            Error{ErrorCode::allocation_failed, "could not promote scheduled jobs"});
    }
    return Result<std::monostate>::success();
}

std::optional<StartedJob> Scheduler::admit(std::size_t capacity) {
    if (stopped_ || statistics().occupied >= capacity) {
        return std::nullopt;
    }
    // Ready queues hold only jobs whose dependencies have succeeded
    // (pushed exactly when their pending count reaches zero), so each
    // admission is a bounded front-pop with stale-entry skipping for
    // retracted or urgency-promoted refs.
    const auto take = [this](std::deque<JobRef>& queue,
                             Urgency urgency) -> std::optional<StartedJob> {
        while (!queue.empty()) {
            JobRef ref = std::move(queue.front());
            queue.pop_front();
            const auto found = jobs_.find(ref);
            if (found == jobs_.end() || found->second.state != State::queued ||
                found->second.job.urgency != urgency || found->second.pending_deps != 0) {
                continue;
            }
            found->second.state = State::running;
            return StartedJob{found->first, next_attempt_++};
        }
        return std::nullopt;
    };
    if (auto start = take(required_, Urgency::required))
        return start;
    if (auto start = take(near_, Urgency::near))
        return start;
    if (auto start = take(sweep_, Urgency::sweep))
        return start;
    if (wake_failed_) {
        wake_failed_ = false;
        for (auto& [ref, record] : jobs_) {
            if (record.state == State::queued && record.pending_deps == 0) {
                record.state = State::running;
                return StartedJob{ref, next_attempt_++};
            }
        }
    }
    return std::nullopt;
}

Result<std::monostate> Scheduler::finish(const JobRef& ref, Result<PreparedArtifact> result) {
    const auto found = jobs_.find(ref);
    if (found == jobs_.end() || found->second.state != State::running) {
        return Result<std::monostate>::failure(invalid("job completion has no running attempt"));
    }
    if (result && result.value().job != ref) {
        return Result<std::monostate>::failure(invalid("job completion identity does not match"));
    }
    found->second.job.source.reset();
    found->second.state = result ? State::succeeded : State::failed;
    if (result) {
        // Wake dependents whose last pending dependency this was.
        // Allocation failure here only delays readiness: the job stays
        // queued with a nonzero count and a later finish of another
        // dependency cannot re-push it, so guard the push by counting
        // through the map without allocating where possible. The
        // dependents list copy is the allocation risk; on failure the
        // dependent remains queued (never admitted early), which the
        // session surfaces as its ticket staying pending.
        try {
            const auto dependents = dependents_.find(ref);
            if (dependents != dependents_.end()) {
                for (const JobRef& dependent_ref : dependents->second) {
                    const auto dependent = jobs_.find(dependent_ref);
                    if (dependent == jobs_.end() || dependent->second.state != State::queued ||
                        dependent->second.pending_deps == 0) {
                        continue;
                    }
                    if (--dependent->second.pending_deps == 0) {
                        switch (dependent->second.job.urgency) {
                        case Urgency::required:
                            required_.push_back(dependent_ref);
                            break;
                        case Urgency::near:
                            near_.push_back(dependent_ref);
                            break;
                        case Urgency::sweep:
                            sweep_.push_back(dependent_ref);
                            break;
                        }
                    }
                }
            }
        } catch (const std::bad_alloc&) {
            // Readiness wake-up is best-effort under allocation
            // failure; admission rescans for stranded ready jobs via
            // wake_failed_ instead of stranding them forever.
            wake_failed_ = true;
        }
    }
    return Result<std::monostate>::success();
}

void Scheduler::set_loading(bool loading) noexcept { loading_ = loading; }

void Scheduler::cancel_epoch(std::uint64_t epoch) noexcept {
    for (auto& [_, record] : jobs_) {
        if (record.job.epoch.value == epoch && record.state == State::queued) {
            record.job.source.reset();
            record.state = State::failed;
        }
    }
}

Result<std::monostate> Scheduler::shutdown() {
    for (const auto& [_, record] : jobs_) {
        if (record.state == State::running || record.state == State::prepared) {
            return Result<std::monostate>::failure(
                Error{ErrorCode::terminal, "scheduler still owns active work"});
        }
    }
    stopped_ = true;
    return Result<std::monostate>::success();
}

SchedulerStatistics Scheduler::statistics() const noexcept {
    SchedulerStatistics result;
    for (const auto& [_, record] : jobs_) {
        switch (record.state) {
        case State::queued:
            ++result.queued;
            break;
        case State::running:
            ++result.running;
            break;
        case State::prepared:
            ++result.prepared;
            break;
        case State::succeeded:
        case State::failed:
            break;
        }
    }
    result.occupied = result.running + result.prepared;
    return result;
}

} // namespace portemon::runtime::producer
