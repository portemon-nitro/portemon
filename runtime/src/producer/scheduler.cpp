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
    std::swap(queued_count_, other.queued_count_);
    std::swap(running_count_, other.running_count_);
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
    // Erase one reverse edge plus its (now possibly empty) index entry.
    // Never allocates, so it is safe on every rollback path.
    const auto remove_edge = [this](const JobRef& dependency, const JobRef& ref) noexcept {
        const auto dependents = dependents_.find(dependency);
        if (dependents == dependents_.end())
            return;
        auto& list = dependents->second;
        list.erase(std::remove(list.begin(), list.end(), ref), list.end());
        if (list.empty())
            dependents_.erase(dependents);
    };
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
        inserted.reserve(jobs.size());
        promoted.reserve(jobs.size());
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
            // Edge construction and record insertion are one staged
            // step: a failure in either removes exactly the edges
            // this attempt added, even when the record never landed.
            inserted.push_back(ref);
            try {
                for (const JobRef& dependency : depends)
                    dependents_[dependency].push_back(ref);
                jobs_.emplace(ref, std::move(record));
                ++queued_count_;
            } catch (...) {
                for (const JobRef& dependency : depends)
                    remove_edge(dependency, ref);
                throw;
            }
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
                for (const JobRef& dependency : found->second.job.definition.depends)
                    remove_edge(dependency, ref);
                jobs_.erase(found);
                if (queued_count_ != 0)
                    --queued_count_;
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
    // Every StartedJob copy is staged before any queue or state
    // mutation: an allocation failure there leaves admission exactly
    // as it was, discoverable again on the next attempt.
    try {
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
                StartedJob started{found->first, next_attempt_};
                queue.pop_front();
                found->second.state = State::running;
                if (queued_count_ != 0)
                    --queued_count_;
                ++running_count_;
                ++next_attempt_;
                return started;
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
            // Recovery stays armed until a scan finds no ready job:
            // several pushes may have failed, and the missed jobs are
            // recovered one per admission in urgency order.
            Record* best = nullptr;
            const JobRef* best_ref = nullptr;
            for (auto& [ref, record] : jobs_) {
                if (record.state == State::queued && record.pending_deps == 0 &&
                    (best == nullptr || record.job.urgency > best->job.urgency)) {
                    best = &record;
                    best_ref = &ref;
                }
            }
            if (best == nullptr) {
                wake_failed_ = false;
            } else {
                StartedJob started{*best_ref, next_attempt_};
                best->state = State::running;
                if (queued_count_ != 0)
                    --queued_count_;
                ++running_count_;
                ++next_attempt_;
                return started;
            }
        }
    } catch (const std::bad_alloc&) {
        return std::nullopt;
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
    if (running_count_ != 0)
        --running_count_;
    if (result) {
        // Wake dependents whose last pending dependency this was, in
        // two phases so a readiness-push allocation failure can never
        // strand a counter: first decrement every dependent (map
        // finds only, no allocation), then push each newly ready
        // dependent onto its queue. A failed push flags wake_failed_
        // and admission recovers that job from its zero count, while
        // later dependents are still pushed normally.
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
                try {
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
                } catch (const std::bad_alloc&) {
                    wake_failed_ = true;
                }
            }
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
            if (queued_count_ != 0)
                --queued_count_;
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
    // O(1): counts are maintained incrementally at every transition
    // site, never rescanned from the retained record map.
    SchedulerStatistics result;
    result.queued = queued_count_;
    result.running = running_count_;
    result.occupied = result.running + result.prepared;
    return result;
}

} // namespace portemon::runtime::producer
