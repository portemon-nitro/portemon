// Immutable job identities and the values handed between production stages.
#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct JobRef final {
    std::string family;
    std::string selector;
    friend bool operator==(const JobRef&, const JobRef&) = default;
    friend bool operator<(const JobRef& left, const JobRef& right) noexcept {
        return left.family < right.family ||
               (left.family == right.family && left.selector < right.selector);
    }
};

struct BundleRecord final {
    std::string role;
    LiteralValue literal;
};

// Late-bound finalizer payload carried by one emit.bundle job definition.
struct BundleFinalize final {
    std::vector<BundleRecord> records;
    std::vector<std::string> references;
};

// Typed reference from one operation input to a committed dependency file.
struct AssetRef final {
    JobRef job;
    std::string path;
};

enum class JobSize : std::uint8_t { normal, heavy, jumbo };

struct PreparedOutput final {
    std::string path;
    storage::StoredBlob blob;
};

struct DependencyOutput final {
    std::string path;
    storage::StoredBlob blob;
};

// A job result's Lua-visible projection, shared by every reader of it.
// `ordered`: every table is ordered by key, so lookups may bisect.
struct ProjectedResult final {
    LiteralValue value;
    bool ordered = true;
};

struct DependencyArtifact final {
    JobRef job;
    std::shared_ptr<const OperationResult> result;
    std::vector<DependencyOutput> outputs;
    // The projection of `result` when a worker prepared it ahead of the job.
    std::shared_ptr<const ProjectedResult> projection = nullptr;
};

[[nodiscard]] Result<const DependencyArtifact*>
find_dependency_artifact(const std::vector<DependencyArtifact>& dependencies, const JobRef& ref);
[[nodiscard]] Result<std::monostate>
validate_dependency_artifacts(const std::vector<JobRef>& declared,
                              const std::vector<DependencyArtifact>& dependencies);
[[nodiscard]] Result<AssetRef> decode_asset_ref(const class InputValue& value);
[[nodiscard]] Result<std::monostate> validate_asset_refs(const std::vector<AssetRef>& refs,
                                                         const std::vector<JobRef>& depends);
void collect_asset_refs(const Operation& operation, std::vector<AssetRef>& refs);
[[nodiscard]] Result<storage::ImmutableBuffer>
resolve_asset_ref(const std::vector<DependencyArtifact>& dependencies, const AssetRef& ref);

struct PreparedArtifact final {
    JobRef job;
    std::vector<JobRef> depends;
    std::vector<PreparedOutput> outputs;
    OperationResult result;
};

[[nodiscard]] Result<PreparedArtifact> execute_operation(
    const Operation& operation, const JobRef& job, std::vector<JobRef> depends,
    const rom::SourceOwner& source, std::vector<DependencyArtifact> dependency_artifacts = {},
    const std::shared_ptr<storage::ByteAccounting>& accounting = nullptr,
    const OperationSelector& selector = {}, std::string_view producer_fingerprint = {},
    std::string_view version_id = {}, const BundleFinalize* finalize = nullptr,
    const std::shared_ptr<const std::atomic<bool>>& cancelled = nullptr);

struct JobExecutorTestAccess;

class JobExecutor final {
    friend struct JobExecutorTestAccess;

  public:
    using Completion = std::function<void(JobRef, Result<PreparedArtifact>)>;

    JobExecutor(std::size_t worker_count, std::size_t queue_capacity);
    JobExecutor(const JobExecutor&) = delete;
    JobExecutor& operator=(const JobExecutor&) = delete;
    JobExecutor(JobExecutor&&) = delete;
    JobExecutor& operator=(JobExecutor&&) = delete;
    ~JobExecutor();

    // Job admission is bounded by the owning session (it admits at
    // most worker_count_ jobs at a time), so the executor queue for
    // jobs is unbounded: a submission is never refused for space.
    // queue_capacity_ still bounds the single-producer source tasks.
    // `cancelled`, when given, is checked before the job starts;
    // a retired session sets it and queued work settles cancelled
    // instead of running.
    [[nodiscard]] Result<std::monostate>
    submit(JobRef job, std::shared_ptr<const Operation> operation, std::vector<JobRef> depends,
           rom::SourceOwner source, std::vector<DependencyArtifact> dependency_artifacts,
           std::shared_ptr<storage::ByteAccounting> accounting, Completion completion,
           OperationSelector selector = {},
           std::shared_ptr<const std::string> producer_fingerprint = {},
           std::shared_ptr<const std::string> version_id = {},
           std::optional<BundleFinalize> finalize = {},
           std::shared_ptr<const std::atomic<bool>> cancelled = nullptr);
    [[nodiscard]] Result<std::monostate> submit_source_admission(
        std::shared_ptr<rom::SourceAdmissionState> state, storage::ImmutableBuffer bytes,
        std::vector<rom::CartridgeVersion> catalog, std::optional<std::string> expected_version_id,
        std::string display_name, std::string format, std::optional<std::string> zip_entry,
        std::optional<std::string> descriptor_path,
        std::shared_ptr<storage::ByteAccounting> accounting);
    [[nodiscard]] Result<std::monostate>
    submit_source_inspection(std::shared_ptr<rom::SourceInspectionState> state,
                             rom::SourceOwner source, rom::SourceInspectionQuery query,
                             std::shared_ptr<storage::ByteAccounting> accounting);
    [[nodiscard]] bool
    cancel_source_inspection(const std::shared_ptr<rom::SourceInspectionState>& state);
    // Runs `work` on a worker, unless `cancelled` is set by then, and
    // `done` afterwards on the coordinator thread, also for work that
    // never ran.
    [[nodiscard]] Result<std::monostate>
    submit_preparation(std::function<void()> work, std::function<void()> done,
                       std::shared_ptr<const std::atomic<bool>> cancelled);
    [[nodiscard]] Result<std::monostate> post(std::function<void()> task);
    void shutdown() noexcept;
    [[nodiscard]] std::size_t worker_count() const noexcept;

  private:
    struct JobTask final {
        JobRef job;
        std::shared_ptr<const Operation> operation;
        OperationSelector selector;
        std::vector<JobRef> depends;
        rom::SourceOwner source;
        std::vector<DependencyArtifact> dependency_artifacts;
        std::shared_ptr<storage::ByteAccounting> accounting;
        std::shared_ptr<const std::string> producer_fingerprint;
        std::shared_ptr<const std::string> version_id;
        std::optional<BundleFinalize> finalize;
        Completion completion;
        std::shared_ptr<const std::atomic<bool>> cancelled;
    };
    struct SourceAdmissionTask final {
        std::shared_ptr<rom::SourceAdmissionState> state;
        storage::ImmutableBuffer bytes;
        std::vector<rom::CartridgeVersion> catalog;
        std::optional<std::string> expected_version_id;
        std::string display_name;
        std::string format;
        std::optional<std::string> zip_entry;
        std::optional<std::string> descriptor_path;
        std::shared_ptr<storage::ByteAccounting> accounting;
    };
    struct SourceInspectionTask final {
        std::shared_ptr<rom::SourceInspectionState> state;
        rom::SourceOwner source;
        rom::SourceInspectionQuery query;
        std::shared_ptr<storage::ByteAccounting> accounting;
    };
    struct PreparationTask final {
        std::function<void()> work;
        std::function<void()> done;
        std::shared_ptr<const std::atomic<bool>> cancelled;
    };
    using Task = std::variant<JobTask, SourceAdmissionTask, SourceInspectionTask, PreparationTask>;
    struct JobFinished final {
        JobRef job;
        Result<PreparedArtifact> result;
        Completion completion;
    };
    struct SourceAdmissionFinished final {
        std::shared_ptr<rom::SourceAdmissionState> state;
        Result<rom::VerifiedCartridge> result;
    };
    struct SourceInspectionFinished final {
        std::shared_ptr<rom::SourceInspectionState> state;
        Result<rom::SourceInspectionResult> result;
    };
    struct PreparationFinished final {
        std::function<void()> done;
    };
    using Finished = std::variant<JobFinished, SourceAdmissionFinished, SourceInspectionFinished,
                                  PreparationFinished>;

    void worker_loop() noexcept;
    void coordinator_loop() noexcept;
    void run_coordinator_task(const std::function<void()>& task) noexcept;
    void dispatch_finished(Finished finished) noexcept;
    void finish_job(JobFinished finished) noexcept;
    void finish_source_admission(SourceAdmissionFinished finished) noexcept;
    void finish_source_inspection(SourceInspectionFinished finished) noexcept;
    void finish_preparation(const PreparationFinished& finished) noexcept;
    void publish_finished(Finished finished) noexcept;
    [[nodiscard]] std::optional<SourceInspectionTask>
    cancel_source_inspection_locked(const std::shared_ptr<rom::SourceInspectionState>& state);

    const std::size_t worker_count_;
    const std::size_t queue_capacity_;
    mutable std::mutex mutex_;
    std::condition_variable work_ready_;
    std::condition_variable completion_ready_;
    std::condition_variable completion_space_;
    std::deque<Task> tasks_ PORTEMON_GUARDED_BY(mutex_);
    std::deque<std::function<void()>> coordinator_tasks_ PORTEMON_GUARDED_BY(mutex_);
    std::vector<std::optional<Finished>> completion_slots_ PORTEMON_GUARDED_BY(mutex_);
    std::size_t completion_head_ PORTEMON_GUARDED_BY(mutex_) = 0;
    std::size_t completion_tail_ PORTEMON_GUARDED_BY(mutex_) = 0;
    std::size_t completion_count_ PORTEMON_GUARDED_BY(mutex_) = 0;
    std::vector<std::thread> workers_;
    std::thread coordinator_;
    bool accepting_ PORTEMON_GUARDED_BY(mutex_) = true;
    bool stop_workers_ PORTEMON_GUARDED_BY(mutex_) = false;
    bool stop_coordinator_ PORTEMON_GUARDED_BY(mutex_) = false;
};

} // namespace portemon::runtime::producer
