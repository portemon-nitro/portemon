#include "runtime/src/producer/scheduler.hpp"

#include <algorithm>
#include <utility>

namespace portemon::runtime::producer {
namespace {

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

} // namespace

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
    const auto push_ready = [this](const JobRef& ref, Urgency urgency, JobSize size) {
        switch (urgency) {
        case Urgency::required:
            required_.push_back(ref);
            break;
        case Urgency::near:
            near_.push_back(ref);
            break;
        case Urgency::sweep: {
            std::size_t insert_at = sweep_.size();
            for (std::size_t index = 0; index < sweep_.size(); ++index) {
                const auto found = jobs_.find(sweep_[index]);
                if (found == jobs_.end() || found->second.state != State::queued ||
                    found->second.job.urgency != Urgency::sweep ||
                    found->second.pending_deps != 0) {
                    continue;
                }
                if (found->second.job.size > size) {
                    insert_at = index;
                    break;
                }
            }
            sweep_.insert(sweep_.begin() + static_cast<std::ptrdiff_t>(insert_at), ref);
            break;
        }
        }
    };
    for (ScheduledJob& job : jobs) {
        const auto existing = jobs_.find(job.definition.ref);
        if (existing != jobs_.end()) {
            if (existing->second.state == State::queued &&
                job.urgency > existing->second.job.urgency) {
                existing->second.job.urgency = job.urgency;
                if (existing->second.pending_deps == 0)
                    push_ready(job.definition.ref, job.urgency, existing->second.job.size);
            }
            continue;
        }
        const JobRef ref = job.definition.ref;
        const Urgency urgency = job.urgency;
        const JobSize size = job.size;
        std::size_t pending_deps = 0;
        bool dependency_failed = false;
        for (const JobRef& dependency : job.definition.depends) {
            const auto dep = jobs_.find(dependency);
            if (dep != jobs_.end() && dep->second.state == State::failed)
                dependency_failed = true;
            else if (dep == jobs_.end() || dep->second.state != State::succeeded)
                ++pending_deps;
        }
        // A dependency that already failed can never succeed: settle
        // failed at once instead of queueing behind it forever.
        Record record{std::move(job), dependency_failed ? State::failed : State::queued,
                      pending_deps};
        for (const JobRef& dependency : record.job.definition.depends)
            dependents_[dependency].push_back(ref);
        const bool ready = record.state == State::queued;
        jobs_.emplace(ref, std::move(record));
        if (ready) {
            ++queued_count_;
            if (pending_deps == 0)
                push_ready(ref, urgency, size);
        }
    }
    return Result<std::monostate>::success();
}

void Scheduler::retract(const std::vector<JobRef>& refs) noexcept {
    for (const JobRef& ref : refs) {
        const auto found = jobs_.find(ref);
        if (found == jobs_.end() || found->second.state != State::queued)
            continue;
        // Remove this job's own reverse edges so a later re-enrollment
        // of the same ref does not inherit duplicate edges that would
        // decrement its pending count more than once per dependency.
        // Edges other jobs registered on this ref stay: their pending
        // counts still include it, and they remove themselves when
        // they are retracted. Queue entries for the retracted ref are
        // skipped lazily by admission.
        for (const JobRef& dependency : found->second.job.definition.depends) {
            const auto dependents = dependents_.find(dependency);
            if (dependents == dependents_.end())
                continue;
            auto& list = dependents->second;
            list.erase(std::remove(list.begin(), list.end(), ref), list.end());
            if (list.empty())
                dependents_.erase(dependents);
        }
        jobs_.erase(found);
        if (queued_count_ != 0)
            --queued_count_;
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
    for (const JobRef& ref : roots) {
        Record& record = jobs_.at(ref);
        if (record.state != State::queued || urgency <= record.job.urgency) {
            continue;
        }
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
    return Result<std::monostate>::success();
}

std::optional<Urgency> Scheduler::queued_urgency(const JobRef& ref) const {
    const auto found = jobs_.find(ref);
    if (found == jobs_.end() || found->second.state != State::queued)
        return std::nullopt;
    return found->second.job.urgency;
}

void Scheduler::restore_urgencies(const std::vector<std::pair<JobRef, Urgency>>& prior) noexcept {
    for (const auto& [ref, urgency] : prior) {
        const auto found = jobs_.find(ref);
        if (found != jobs_.end() && found->second.state == State::queued)
            found->second.job.urgency = urgency;
    }
}

std::optional<StartedJob> Scheduler::admit(std::size_t capacity) {
    if (stopped_ || running_count_ >= capacity) {
        return std::nullopt;
    }
    // Ready queues hold only jobs whose dependencies have succeeded
    // (pushed exactly when their pending count reaches zero), so each
    // admission is a bounded front-pop with stale-entry skipping for
    // retracted or urgency-promoted refs.
    const auto take = [this](std::deque<JobRef>& queue,
                             Urgency urgency) -> std::optional<StartedJob> {
        while (!queue.empty()) {
            const JobRef& front = queue.front();
            const auto found = jobs_.find(front);
            if (found == jobs_.end() || found->second.state != State::queued ||
                found->second.job.urgency != urgency || found->second.pending_deps != 0) {
                queue.pop_front();
                continue;
            }
            StartedJob started{found->first};
            queue.pop_front();
            found->second.state = State::running;
            if (queued_count_ != 0)
                --queued_count_;
            ++running_count_;
            return started;
        }
        return std::nullopt;
    };
    if (auto start = take(required_, Urgency::required))
        return start;
    if (auto start = take(near_, Urgency::near))
        return start;
    return take(sweep_, Urgency::sweep);
}

Result<std::monostate> Scheduler::finish(const JobRef& ref, Result<PreparedArtifact> result) {
    const auto found = jobs_.find(ref);
    if (found == jobs_.end() || found->second.state != State::running) {
        return Result<std::monostate>::failure(invalid("job completion has no running attempt"));
    }
    if (result && result.value().job != ref) {
        return Result<std::monostate>::failure(invalid("job completion identity does not match"));
    }
    found->second.state = result ? State::succeeded : State::failed;
    if (running_count_ != 0)
        --running_count_;
    if (result) {
        // Wake dependents whose last pending dependency this was.
        const auto dependents = dependents_.find(ref);
        if (dependents != dependents_.end()) {
            for (const JobRef& dependent_ref : dependents->second) {
                const auto dependent = jobs_.find(dependent_ref);
                if (dependent == jobs_.end() || dependent->second.state != State::queued ||
                    dependent->second.pending_deps == 0) {
                    continue;
                }
                --dependent->second.pending_deps;
            }
            for (const JobRef& dependent_ref : dependents->second) {
                const auto dependent = jobs_.find(dependent_ref);
                if (dependent == jobs_.end() || dependent->second.state != State::queued ||
                    dependent->second.pending_deps != 0) {
                    continue;
                }
                switch (dependent->second.job.urgency) {
                case Urgency::required:
                    required_.push_back(dependent_ref);
                    break;
                case Urgency::near:
                    near_.push_back(dependent_ref);
                    break;
                case Urgency::sweep: {
                    const JobSize size = dependent->second.job.size;
                    std::size_t insert_at = sweep_.size();
                    for (std::size_t index = 0; index < sweep_.size(); ++index) {
                        const auto entry = jobs_.find(sweep_[index]);
                        if (entry == jobs_.end() || entry->second.state != State::queued ||
                            entry->second.job.urgency != Urgency::sweep ||
                            entry->second.pending_deps != 0) {
                            continue;
                        }
                        if (entry->second.job.size > size) {
                            insert_at = index;
                            break;
                        }
                    }
                    sweep_.insert(sweep_.begin() + static_cast<std::ptrdiff_t>(insert_at),
                                  dependent_ref);
                    break;
                }
                }
            }
        }
    } else {
        // Dependents of a failed job can never run: fail them (and
        // their transitive dependents) now instead of leaving them
        // queued for the life of the session.
        std::vector<JobRef> pending;
        const auto collect = [this, &pending](const JobRef& dependency) {
            const auto dependents = dependents_.find(dependency);
            if (dependents == dependents_.end())
                return;
            for (const JobRef& dependent_ref : dependents->second)
                pending.push_back(dependent_ref);
        };
        collect(ref);
        while (!pending.empty()) {
            const JobRef dependent_ref = std::move(pending.back());
            pending.pop_back();
            const auto dependent = jobs_.find(dependent_ref);
            if (dependent == jobs_.end() || dependent->second.state != State::queued)
                continue;
            dependent->second.state = State::failed;
            if (queued_count_ != 0)
                --queued_count_;
            collect(dependent_ref);
        }
    }
    return Result<std::monostate>::success();
}

void Scheduler::cancel_epoch(std::uint64_t) noexcept {
    for (auto& [_, record] : jobs_) {
        if (record.state == State::queued) {
            record.state = State::failed;
            if (queued_count_ != 0)
                --queued_count_;
        }
    }
}

Result<std::monostate> Scheduler::shutdown() {
    for (const auto& [_, record] : jobs_) {
        if (record.state == State::running) {
            return Result<std::monostate>::failure(
                Error{ErrorCode::terminal, "scheduler still owns active work"});
        }
    }
    stopped_ = true;
    return Result<std::monostate>::success();
}

SchedulerStatistics Scheduler::statistics() const noexcept {
    // O(1): counts are maintained incrementally at every transition
    // site, never rescanned from the retained record map.
    SchedulerStatistics result;
    result.queued = queued_count_;
    result.running = running_count_;
    result.occupied = result.running;
    return result;
}

} // namespace portemon::runtime::producer
