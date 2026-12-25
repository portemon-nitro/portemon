// One selected generation's request and physical source lifetime.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/store.hpp"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::storage {
class StoreHandle;
}

namespace portemon::runtime::producer {

class HostIo;
class HostIoCoordinator;
class Producer;
enum class Urgency : std::uint8_t;

struct SourceStatus final {
    std::string state = "unchecked";
    std::optional<Error> error;
};

struct SourceOfferResult final {
    std::string state;
    std::optional<Error> failure;
    [[nodiscard]] explicit operator bool() const noexcept { return state != "rejected"; }
    [[nodiscard]] const Error& error() const& { return failure.value(); }
};

struct MilestoneStatus final {
    std::string name;
    std::string state = "pending";
    std::optional<Error> error;
};

struct ScopeStatus final {
    bool sealed = false;
    std::vector<MilestoneStatus> milestones;
    std::string complete = "pending";
};

struct SessionStatus final {
    bool retired = false;
    bool failed = false;
    std::string state = "selecting";
    GenerationIdentity identity;
    SourceStatus source;
    ScopeStatus scopes;
    std::optional<std::string> first_play_recorded;
    std::optional<Error> error;
};

struct Observation;

// A ticket owns its observation record: the session references the
// record weakly while the ticket is pending and releases it at
// settlement, so a held ticket stays observable through any amount
// of later work and dropping the last ticket handle frees the
// record. There is no history cap to invalidate a live ticket.
class Ticket final {
  public:
    Ticket() = default;
    Ticket(std::uint64_t value, std::shared_ptr<const void> owner,
           std::shared_ptr<Observation> record = nullptr)
        : value_(value), owner_(std::move(owner)), record_(std::move(record)) {}
    [[nodiscard]] std::uint64_t value() const noexcept { return value_; }
    [[nodiscard]] bool belongs_to(const std::shared_ptr<const void>& owner) const noexcept {
        return owner_ == owner;
    }
    [[nodiscard]] const std::shared_ptr<Observation>& record() const noexcept { return record_; }

  private:
    std::uint64_t value_ = 0;
    std::shared_ptr<const void> owner_;
    std::shared_ptr<Observation> record_;
};

class Barrier final {
  public:
    Barrier() = default;
    Barrier(std::uint64_t value, std::shared_ptr<const void> owner)
        : value_(value), owner_(std::move(owner)) {}
    [[nodiscard]] std::uint64_t value() const noexcept { return value_; }
    [[nodiscard]] bool belongs_to(const std::shared_ptr<const void>& owner) const noexcept {
        return owner_ == owner;
    }
    friend bool operator==(const Barrier&, const Barrier&) = default;

  private:
    std::uint64_t value_ = 0;
    std::shared_ptr<const void> owner_;
};

struct Observation final {
    std::string state = "pending";
    std::optional<Error> error;
    std::shared_ptr<const OperationResult> metadata;
};

struct LookupFact final {
    std::vector<JobRef> depends;
    std::vector<std::string> paths;
};

struct LookupResult final {
    std::string state = "absent";
    std::optional<LookupFact> fact;
    std::shared_ptr<const OperationResult> metadata;
};

struct ScopeRoots final {
    std::string name;
    std::vector<JobRef> roots;
};

struct ScopePlan final {
    std::vector<ScopeRoots> milestones;
    std::vector<JobRef> complete;
};

struct SessionStatistics final {
    std::uint64_t source_bytes = 0;
    std::uint64_t index_bytes = 0;
    std::uint64_t resident_packed_bytes = 0;
    std::uint64_t prepared_bytes = 0;
    std::uint64_t active_logical_bytes = 0;
    std::uint64_t snapshot_extra_bytes = 0;
    std::uint64_t queued_jobs = 0;
    std::uint64_t running_jobs = 0;
    std::uint64_t prepared_jobs = 0;
    std::uint64_t committed_jobs = 0;
    std::uint64_t worker_count = 0;
};

struct BarrierStatus final {
    std::string state = "pending";
    std::optional<Error> error;
};

struct BarrierTestObservation final {
    std::uint64_t token = 0;
    bool complete = false;
    std::size_t source_tasks = 0;
};

enum class SnapshotState : std::uint8_t { clean, dirty, writing, failed, closed };

struct SnapshotStatus final {
    SnapshotState state = SnapshotState::clean;
    std::uint64_t revision = 0;
    std::optional<std::uint64_t> durable_revision;
    std::optional<std::uint64_t> writing_revision;
    std::optional<Error> error;
};

// Decode a job's canonical selector identity back to its selector record
// (the inverse of the bridge's canonical encoding owner). Committed
// lookup facts expose dependencies through this so Lua never sees a
// family-only placeholder reference.
[[nodiscard]] Result<InputValue> selector_input_value(const JobRef& ref);

struct SessionTestAccess;

// Lock rule:
// - mutex_ guards every mutable member of this class, on both
//   sides of the mutex declarations. Immutable-after-construction
//   members (identity_, families_, host_, executor_, accounting_,
//   binding_, restore_, epoch_, mode_) are the only exception.
//   Never take a pointer/reference to guarded state and dereference
//   it after dropping mutex_: copy it while held (status(),
//   check_boot_source(), snapshot_status()).
// - control_mutex_ serializes the public verbs against each other
//   and against completion handling. Helpers that take a
//   unique_lock& on mutex_ (fail_job, update_ticket_states,
//   update_scope_status) unlock mutex_ to work on state, so their
//   callers must hold control_mutex_ for the whole call; that is
//   what excludes concurrent verbs while mutex_ is dropped. The
//   hydration publish phase in process_completion therefore takes
//   control_mutex_ (then mutex_) before publishing, and releases
//   both before launch_source_check().
// - Lock order is always control_mutex_ before mutex_.
// - Host submissions happen with the token already installed under
//   mutex_, never with either lock held across the submit call.
class Session final : public std::enable_shared_from_this<Session> {
  public:
    explicit Session(rom::SourceOwner source);
    explicit Session(GenerationIdentity identity);
    Session(std::shared_ptr<HostIo> host, Profile profile, GenerationIdentity identity,
            std::optional<SourceBinding> binding,
            std::shared_ptr<storage::ByteAccounting> accounting = nullptr,
            std::shared_ptr<JobExecutor> executor = nullptr, Mode mode = Mode::interactive,
            Restore restore = {}, std::uint64_t epoch = 0);
    Session(const Session&) = delete;
    Session& operator=(const Session&) = delete;
    Session(Session&&) = delete;
    Session& operator=(Session&&) = delete;
    ~Session();
    [[nodiscard]] SessionStatus status() const noexcept;
    [[nodiscard]] Result<Ticket> request(RequestPlan plan, Urgency urgency);
    [[nodiscard]] Observation observe(const Ticket& ticket) const;
    [[nodiscard]] Result<LookupResult> lookup(const JobRef& ref) const;
    // Presence-only committed check for Lua readiness polls: unlike
    // lookup it never decodes the result or projects metadata.
    [[nodiscard]] bool committed(const JobRef& ref) const;
    [[nodiscard]] std::shared_ptr<storage::StoreHandle> store() const;
    [[nodiscard]] Result<std::monostate> seal_scopes(ScopePlan scopes);
    [[nodiscard]] SourceOfferResult offer_source(rom::SourceOwner source);
    [[nodiscard]] SourceStatus check_boot_source();
    [[nodiscard]] Result<std::monostate> set_loading(bool loading);
    [[nodiscard]] Result<std::monostate> record_first_play(const std::string& scope_name);
    [[nodiscard]] Result<Barrier> retire();
    [[nodiscard]] Result<Barrier> quiesce();
    // Observing a ready barrier is the settlement proof that
    // releases this session's resident-store ownership (see
    // retire()): bodies still retained independently through
    // issued store references, snapshot cuts, or tasks keep their
    // bytes, everything else is freed at that moment.
    [[nodiscard]] BarrierStatus barrier_status(const Barrier& barrier) noexcept;
    [[nodiscard]] SnapshotStatus snapshot_status() const;
    [[nodiscard]] bool hydrating() const noexcept;
    void start_hydration();
    [[nodiscard]] SessionStatistics statistics() const noexcept;
    [[nodiscard]] Result<std::uint64_t> flush();

  private:
    friend class storage::StoreHandle;
    friend class Producer;
    friend class HostIoCoordinator;
    friend struct SessionTestAccess;
    void process_completion(IoCompletion completion) noexcept;
    void schedule_jobs();
    void complete_job(JobRef job, Result<PreparedArtifact> result);
    void fail_job(std::unique_lock<std::mutex>& lock, const JobRef& job, const Error* error,
                  ErrorCode code, std::string_view context) noexcept;
    void update_ticket_states(std::unique_lock<std::mutex>& lock) noexcept;
    // Drop resident-store ownership once no physical source task
    // remains; callers hold mutex_. Independently retained bodies
    // (issued references, snapshot cuts, in-flight preparations)
    // hold their own shared state and are unaffected.
    void release_resident_store_locked() noexcept;
    void update_scope_status(std::unique_lock<std::mutex>& lock) noexcept;
    // Memoized per pass by the caller: layered DAGs share subtrees
    // across roots, so each distinct ref is walked once per pass
    // instead of once per (root, path) pair.
    [[nodiscard]] const Error* closure_failure_locked(const JobRef& root,
                                                      std::map<JobRef, const Error*>& memo) const;
    [[nodiscard]] std::size_t admission_capacity_locked() const noexcept;
    void begin_source_check_locked(SourceStatus missing_binding_status);
    void launch_source_check() noexcept;
    void process_open_read(OpenReadCompletion completion) noexcept;
    void process_read_range(ReadRangeCompletion completion) noexcept;
    void process_close_read(const CloseReadCompletion& completion) noexcept;
    void close_source() noexcept;
    void submit_remove_stage(const std::string& stage_path) noexcept;
    // Jobs whose executor submit found the queue full: held here
    // and retried on the next pump instead of failing the session.
    struct PendingSubmit final {
        JobRef ref;
        std::shared_ptr<const Operation> operation;
        std::vector<JobRef> depends;
        rom::SourceOwner source;
        std::vector<DependencyArtifact> dependency_artifacts;
        std::shared_ptr<storage::ByteAccounting> accounting;
        OperationSelector selector;
        std::shared_ptr<const std::string> producer_fingerprint;
        std::shared_ptr<const std::string> version_id;
        std::optional<BundleFinalize> finalize;
    };
    std::deque<PendingSubmit> pending_submits_;
    void submit_snapshot_cut(storage::SnapshotCut cut,
                             const std::shared_ptr<const ScopePlan>& scopes,
                             const std::shared_ptr<const std::string>& first_play) noexcept;
    rom::SourceOwner source_;
    std::shared_ptr<HostIo> host_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    std::shared_ptr<JobExecutor> executor_;
    Mode mode_ = Mode::interactive;
    bool loading_ = false;
    std::vector<Family> families_;
    std::shared_ptr<const SourceBinding> binding_;
    Restore restore_;
    SessionEpoch epoch_{0};
    std::optional<IoToken> hydration_token_;
    bool hydration_pending_ = false;
    bool source_check_requested_ = false;
    bool source_check_pending_ = false;
    storage::GenerationStore store_;
    std::shared_ptr<std::atomic<bool>> store_epoch_ = std::make_shared<std::atomic<bool>>(true);
    Scheduler scheduler_;
    std::map<JobRef, JobDefinition> definitions_;
    std::map<JobRef, Error> job_failures_;
    std::map<std::uint64_t, std::vector<JobRef>> ticket_roots_;
    std::uint64_t next_ticket_ = 1;
    // Pending ticket records only, held weakly: settlement moves
    // sole ownership to the issued ticket handle.
    std::map<std::uint64_t, std::weak_ptr<Observation>> pending_observations_;
    std::shared_ptr<const ScopePlan> scopes_owner_;
    ScopeStatus scope_status_;
    // Incremental scope accounting: group indices are the milestone
    // positions in scope_status_.milestones, with the complete group
    // last. Commits decrement remaining counts through the
    // root-to-group reverse index; failure flags are rescanned only
    // when the failure set changes or definitions publish (a late
    // definition can link a sealed root to an existing failure).
    std::map<JobRef, std::vector<std::size_t>> scope_root_groups_;
    std::vector<std::size_t> scope_group_remaining_;
    std::vector<char> scope_group_failed_;
    bool scope_tracker_ready_ = false;
    bool scope_definition_dirty_ = false;
    std::size_t scope_scan_failures_ = 0;
    // Roots visited by failure rescans; read by tests to prove the
    // commit hot path performs no whole-scope traversal.
    std::size_t scope_root_visits_ = 0;
    std::shared_ptr<const std::string> first_play_owner_;
    SourceStatus source_status_;
    // Tokens are caller-allocated (HostIo::next_token) and installed
    // before submit, so completions always find their token.
    std::optional<IoToken> source_token_;
    std::optional<IoToken> write_token_;
    std::optional<IoToken> rotate_token_;
    std::optional<IoToken> close_token_;
    std::optional<ReadLease> source_lease_;
    std::optional<OperationOwner> source_owner_;
    std::optional<storage::BufferBuilder> source_builder_;
    std::optional<rom::SourceOwner> pending_verified_source_;
    std::optional<rom::SourceOwner> pending_offered_source_;
    std::optional<std::string> source_zip_entry_;
    std::size_t source_read_offset_ = 0;
    std::size_t source_read_length_ = 0;
    EpochPermit snapshot_permit_;
    mutable std::mutex control_mutex_;
    mutable std::mutex mutex_;
    GenerationIdentity identity_;
    std::shared_ptr<const std::string> producer_fingerprint_;
    std::shared_ptr<const std::string> version_id_;
    bool retired_ = false;
    bool snapshot_capture_pending_ = false;
    std::optional<std::uint64_t> barrier_;
    std::shared_ptr<const void> barrier_owner_ = std::make_shared<const std::uint8_t>(0);
    std::uint64_t next_barrier_ = 1;
    std::size_t active_source_tasks_ = 0;
    std::size_t active_job_tasks_ = 0;
    std::optional<Error> terminal_error_;
    struct SnapshotFields final {
        SnapshotState state = SnapshotState::clean;
        std::uint64_t revision = 0;
        std::optional<std::uint64_t> durable_revision;
        std::optional<std::uint64_t> writing_revision;
    } snapshot_;
    std::optional<Error> snapshot_error_;
};

} // namespace portemon::runtime::producer
