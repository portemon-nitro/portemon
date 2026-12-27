// Bounded admission and physical occupancy for registered jobs.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/rom/source.hpp"

#include <cstddef>
#include <cstdint>
#include <deque>
#include <map>
#include <optional>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {

enum class Urgency : std::uint8_t { sweep, near, required };

struct ScheduledJob final {
    JobDefinition definition;
    Urgency urgency = Urgency::sweep;
    JobSize size = JobSize::normal;
};

struct StartedJob final {
    JobRef ref;
};

struct SchedulerStatistics final {
    std::size_t queued = 0;
    std::size_t running = 0;
    std::size_t occupied = 0;
};

class Scheduler final {
  public:
    Scheduler() = default;
    Scheduler(const Scheduler&) = default;
    Scheduler& operator=(const Scheduler&) = default;
    Scheduler(Scheduler&&) noexcept = default;
    Scheduler& operator=(Scheduler&&) noexcept = default;
    ~Scheduler() = default;

    [[nodiscard]] Result<std::monostate> enqueue(std::vector<ScheduledJob> jobs);
    [[nodiscard]] Result<std::monostate> promote(const std::vector<JobRef>& roots, Urgency urgency);
    // The queued record's urgency, if the job is still queued.
    [[nodiscard]] std::optional<Urgency> queued_urgency(const JobRef& ref) const;
    // Roll back a promotion whose enclosing transaction failed:
    // records return to their prior urgency (ready entries pushed
    // at the stronger urgency become stale and are skipped by
    // admission). Callers restore before admission resumes.
    void restore_urgencies(const std::vector<std::pair<JobRef, Urgency>>& prior) noexcept;
    // Remove still-queued jobs admitted by a request that later failed
    // to publish: the session's request rollback path retracts exactly
    // the scheduled refs it added. Running jobs are untouched.
    void retract(const std::vector<JobRef>& refs) noexcept;
    [[nodiscard]] std::optional<StartedJob> admit(std::size_t capacity);
    [[nodiscard]] Result<std::monostate> finish(const JobRef& ref, Result<PreparedArtifact> result);
    // A scheduler serves one session epoch, so this fails every
    // queued job; the epoch argument only identifies the caller's
    // session for symmetry with the other retirement paths.
    void cancel_epoch(std::uint64_t epoch) noexcept;
    [[nodiscard]] Result<std::monostate> shutdown();
    [[nodiscard]] SchedulerStatistics statistics() const noexcept;

  private:
    enum class State : std::uint8_t { queued, running, succeeded, failed };
    struct Record final {
        ScheduledJob job;
        State state = State::queued;
        // Dependencies not yet succeeded; the job is admitted only at
        // zero, pushed onto its urgency deque exactly when it hits
        // zero (enqueue or the last dependency finish), so admission
        // never scans queued jobs waiting on dependencies.
        std::size_t pending_deps = 0;
    };
    // Push a ready job onto its urgency lane; sweep entries stay
    // ordered by size class (normal, heavy, jumbo; FIFO within).
    void push_ready(const JobRef& ref, Urgency urgency, JobSize size);
    // After a success: decrement each dependent's pending count and
    // push those whose last dependency this was onto their lanes.
    void wake_dependents(const JobRef& ref);
    // After a failure: fail every queued transitive dependent.
    void fail_dependents(const JobRef& ref);
    std::map<JobRef, Record> jobs_;
    std::map<JobRef, std::vector<JobRef>> dependents_;
    std::deque<JobRef> required_;
    std::deque<JobRef> near_;
    // Sweep entries stay ordered by size class (normal, heavy,
    // jumbo; FIFO within a class) so the cheapest sweep work is
    // admitted first. Required and near lanes are arrival-ordered.
    std::deque<JobRef> sweep_;
    // Incremental state counts: statistics() and the admission
    // occupancy gate read these instead of rescanning every
    // retained record (succeeded/failed records stay in jobs_ for
    // dependency checks, so a scan grows with settled history).
    // Updated at every state transition site below.
    std::size_t queued_count_ = 0;
    std::size_t running_count_ = 0;
    bool stopped_ = false;
};

} // namespace portemon::runtime::producer
