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
    SessionEpoch epoch{0};
    Urgency urgency = Urgency::sweep;
    JobSize size = JobSize::normal;
    rom::SourceOwner source;
};

struct StartedJob final {
    JobRef ref;
    std::uint64_t sequence = 0;
};

struct SchedulerStatistics final {
    std::size_t queued = 0;
    std::size_t running = 0;
    std::size_t prepared = 0;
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
    void swap(Scheduler& other) noexcept;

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
    void set_loading(bool loading) noexcept;
    void cancel_epoch(std::uint64_t epoch) noexcept;
    [[nodiscard]] Result<std::monostate> shutdown();
    [[nodiscard]] SchedulerStatistics statistics() const noexcept;

  private:
    enum class State : std::uint8_t { queued, running, prepared, succeeded, failed };
    struct Record final {
        ScheduledJob job;
        std::uint64_t sequence = 0;
        State state = State::queued;
        // Dependencies not yet succeeded; the job is admitted only at
        // zero, pushed onto its urgency deque exactly when it hits
        // zero (enqueue or the last dependency finish), so admission
        // never scans queued jobs waiting on dependencies.
        std::size_t pending_deps = 0;
    };
    std::map<JobRef, Record> jobs_;
    std::map<JobRef, std::vector<JobRef>> dependents_;
    std::deque<JobRef> required_;
    std::deque<JobRef> near_;
    std::deque<JobRef> sweep_;
    std::uint64_t next_sequence_ = 1;
    std::uint64_t next_attempt_ = 1;
    // Incremental state counts: statistics() and the admission
    // occupancy gate read these instead of rescanning every
    // retained record (succeeded/failed records stay in jobs_ for
    // dependency checks, so a scan grows with settled history).
    // Updated at every state transition site below.
    std::size_t queued_count_ = 0;
    std::size_t running_count_ = 0;
    bool loading_ = false;
    bool stopped_ = false;
    // Set only when a readiness wake-up allocation failed mid-finish;
    // admission then rescans once for stranded ready jobs instead of
    // dropping them forever. Never set on the ordinary path.
    bool wake_failed_ = false;
};

} // namespace portemon::runtime::producer
