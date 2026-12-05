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
    required_.swap(other.required_);
    near_.swap(other.near_);
    sweep_.swap(other.sweep_);
    std::swap(next_sequence_, other.next_sequence_);
    std::swap(next_attempt_, other.next_attempt_);
    std::swap(loading_, other.loading_);
    std::swap(stopped_, other.stopped_);
}

Result<std::monostate> Scheduler::enqueue(std::vector<ScheduledJob> jobs) {
    if (stopped_) {
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "scheduler is shut down"});
    }
    try {
        auto staged_jobs = jobs_;
        auto staged_required = required_;
        auto staged_near = near_;
        auto staged_sweep = sweep_;
        std::uint64_t staged_sequence = next_sequence_;
        for (const ScheduledJob& job : jobs) {
            const auto existing = staged_jobs.find(job.definition.ref);
            if (existing != staged_jobs.end() &&
                existing->second.job.definition.depends != job.definition.depends) {
                return Result<std::monostate>::failure(
                    invalid("job definition conflicts with registration"));
            }
        }
        for (ScheduledJob& job : jobs) {
            const auto existing = staged_jobs.find(job.definition.ref);
            if (existing != staged_jobs.end()) {
                if (existing->second.state == State::queued &&
                    job.urgency > existing->second.job.urgency) {
                    existing->second.job.urgency = job.urgency;
                    switch (job.urgency) {
                    case Urgency::required:
                        staged_required.push_back(job.definition.ref);
                        break;
                    case Urgency::near:
                        staged_near.push_back(job.definition.ref);
                        break;
                    case Urgency::sweep:
                        staged_sweep.push_back(job.definition.ref);
                        break;
                    }
                }
                continue;
            }
            Record record{std::move(job), staged_sequence++, State::queued};
            const JobRef ref = record.job.definition.ref;
            const Urgency urgency = record.job.urgency;
            staged_jobs.emplace(ref, std::move(record));
            switch (urgency) {
            case Urgency::required:
                staged_required.push_back(ref);
                break;
            case Urgency::near:
                staged_near.push_back(ref);
                break;
            case Urgency::sweep:
                staged_sweep.push_back(ref);
                break;
            }
        }
        jobs_.swap(staged_jobs);
        required_.swap(staged_required);
        near_.swap(staged_near);
        sweep_.swap(staged_sweep);
        next_sequence_ = staged_sequence;
    } catch (const std::bad_alloc&) {
        return Result<std::monostate>::failure(
            Error{ErrorCode::allocation_failed, "could not stage scheduler admission"});
    }
    return Result<std::monostate>::success();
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
    return Result<std::monostate>::success();
}

std::optional<StartedJob> Scheduler::admit(std::size_t capacity) {
    if (stopped_ || statistics().occupied >= capacity) {
        return std::nullopt;
    }
    const auto ready = [this](const Record& candidate) {
        return std::all_of(
            candidate.job.definition.depends.begin(), candidate.job.definition.depends.end(),
            [this](const JobRef& dependency) {
                const auto found = jobs_.find(dependency);
                return found != jobs_.end() && found->second.state == State::succeeded;
            });
    };
    const auto take = [this, &ready](std::deque<JobRef>& queue,
                                     Urgency urgency) -> std::optional<StartedJob> {
        const std::size_t count = queue.size();
        for (std::size_t index = 0; index < count; ++index) {
            JobRef ref = std::move(queue.front());
            queue.pop_front();
            const auto found = jobs_.find(ref);
            if (found == jobs_.end() || found->second.state != State::queued ||
                found->second.job.urgency != urgency) {
                continue;
            }
            if (!ready(found->second)) {
                queue.push_back(std::move(ref));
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
    found->second.job.source.reset();
    found->second.state = result ? State::succeeded : State::failed;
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
