// Bounded computation workers and their single completion coordinator.
#include "runtime/src/producer/job.hpp"

#include "runtime/src/producer/input_value.hpp"

#include <algorithm>
#include <new>
#include <set>
#include <utility>

namespace portemon::runtime::producer {
namespace {

Error terminal(const char* message) { return Error{ErrorCode::terminal, message}; }

Error cancelled_error(const char* message) { return Error{ErrorCode::cancelled, message}; }

[[noreturn]] void executor_fatal(const char* message) noexcept {
    std::fputs("portemon: job executor shutdown on its own thread: ", stderr);
    std::fputs(message, stderr);
    std::fputc('\n', stderr);
    std::fflush(stderr);
    std::abort();
}

// Runs the preparation work of a task that was not cancelled before it started.
void run_preparation(const std::function<void()>& work,
                     const std::shared_ptr<const std::atomic<bool>>& cancelled) noexcept {
    if (cancelled != nullptr && cancelled->load(std::memory_order_acquire))
        return;
    try {
        work();
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        executor_fatal(error.what());
    } catch (...) {
        executor_fatal("preparation threw an exception");
    }
}

const InputValue* asset_ref_field(const InputValue& value, std::string_view name) {
    if (!value.is_table())
        return nullptr;
    const auto& table = value.as_table();
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

bool asset_ref_exact_fields(const InputValue& value,
                            std::initializer_list<std::string_view> names) {
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    if (table.keys.size() != names.size())
        return false;
    std::set<std::string_view> seen;
    for (const auto& key_value : table.keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || !seen.insert(*key).second ||
            std::find(names.begin(), names.end(), *key) == names.end())
            return false;
    }
    return true;
}

bool asset_ref_valid_path(std::string_view path) noexcept {
    if (!(path.starts_with("data/generated/") || path.starts_with("assets/generated/")) ||
        path.empty() || path.back() == '/' || path.find('\\') != std::string_view::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component =
            path.substr(start, (end == std::string_view::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

} // namespace

Result<AssetRef> decode_asset_ref(const InputValue& value) {
    if (!asset_ref_exact_fields(value, {"job", "path"}))
        return Result<AssetRef>::failure(
            Error{ErrorCode::invalid_input, "asset reference fields are invalid"});
    const InputValue* job_value = asset_ref_field(value, "job");
    const InputValue* path_value = asset_ref_field(value, "path");
    if (job_value == nullptr || path_value == nullptr || !path_value->is_string() ||
        !asset_ref_exact_fields(*job_value, {"family", "selector"}))
        return Result<AssetRef>::failure(
            Error{ErrorCode::invalid_input, "asset reference fields are invalid"});
    const InputValue* family_value = asset_ref_field(*job_value, "family");
    const InputValue* selector_value = asset_ref_field(*job_value, "selector");
    if (family_value == nullptr || selector_value == nullptr || !family_value->is_string() ||
        !selector_value->is_string() || family_value->as_string().empty() ||
        !asset_ref_valid_path(path_value->as_string()))
        return Result<AssetRef>::failure(
            Error{ErrorCode::invalid_input, "asset reference target is invalid"});
    return Result<AssetRef>::success(AssetRef{
        {family_value->as_string(), selector_value->as_string()}, path_value->as_string()});
}

Result<std::monostate> validate_asset_refs(const std::vector<AssetRef>& refs,
                                           const std::vector<JobRef>& depends) {
    for (const AssetRef& ref : refs) {
        if (std::find(depends.begin(), depends.end(), ref.job) == depends.end())
            return Result<std::monostate>::failure(Error{
                ErrorCode::invalid_input, "asset reference job is not a declared dependency"});
    }
    return Result<std::monostate>::success();
}

void collect_asset_refs(const Operation& operation, std::vector<AssetRef>& refs) {
    std::visit(
        [&refs](const auto& configuration) {
            if constexpr (requires { configuration.asset_refs; }) {
                refs.insert(refs.end(), configuration.asset_refs.begin(),
                            configuration.asset_refs.end());
            } else if constexpr (std::is_same_v<std::decay_t<decltype(configuration)>,
                                                RasterComposeOperation> ||
                                 std::is_same_v<std::decay_t<decltype(configuration)>,
                                                RasterMetricsOperation> ||
                                 std::is_same_v<std::decay_t<decltype(configuration)>,
                                                RasterPackOperation>) {
                // Raster layers carry their AssetRef by value (operation.hpp
                // cannot name AssetRef); convert at this seam.
                const std::vector<RasterLayer>* layers = nullptr;
                if constexpr (std::is_same_v<std::decay_t<decltype(configuration)>,
                                             RasterComposeOperation>)
                    layers = &configuration.layers;
                else
                    layers = &configuration.images;
                for (const RasterLayer& layer : *layers) {
                    if (layer.asset_ref)
                        refs.push_back(
                            AssetRef{{layer.asset_ref->family, layer.asset_ref->selector},
                                     layer.asset_ref->path});
                    if (layer.crop_to)
                        refs.push_back(
                            AssetRef{{layer.crop_to->asset.family, layer.crop_to->asset.selector},
                                     layer.crop_to->asset.path});
                }
            } else if constexpr (std::is_same_v<std::decay_t<decltype(configuration)>,
                                                MessageEntriesOperation>) {
                if (configuration.asset_ref)
                    refs.push_back(AssetRef{
                        {configuration.asset_ref->family, configuration.asset_ref->selector},
                        configuration.asset_ref->path});
            }
        },
        operation);
}

Result<storage::ImmutableBuffer>
resolve_asset_ref(const std::vector<DependencyArtifact>& dependencies, const AssetRef& ref) {
    PORTEMON_TRY(dependency, find_dependency_artifact(dependencies, ref.job));
    for (const DependencyOutput& output : dependency->outputs) {
        if (output.path != ref.path)
            continue;
        PORTEMON_TRY(materialized, output.blob.materialize());
        return Result<storage::ImmutableBuffer>::success(std::move(materialized));
    }
    return Result<storage::ImmutableBuffer>::failure(
        Error{ErrorCode::invalid_input, "asset reference names no committed dependency file"});
}

Result<const DependencyArtifact*>
find_dependency_artifact(const std::vector<DependencyArtifact>& dependencies, const JobRef& ref) {
    const DependencyArtifact* found = nullptr;
    for (const DependencyArtifact& dependency : dependencies) {
        if (dependency.job != ref)
            continue;
        if (found != nullptr)
            return Result<const DependencyArtifact*>::failure(
                Error{ErrorCode::invalid_input, "dependency artifact is ambiguous"});
        found = &dependency;
    }
    if (found == nullptr)
        return Result<const DependencyArtifact*>::failure(
            Error{ErrorCode::invalid_input, "dependency artifact is missing"});
    return Result<const DependencyArtifact*>::success(found);
}

Result<std::monostate>
validate_dependency_artifacts(const std::vector<JobRef>& declared,
                              const std::vector<DependencyArtifact>& dependencies) {
    if (declared.size() != dependencies.size())
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "dependency artifact set does not match job"});
    for (const JobRef& ref : declared) {
        PORTEMON_TRY(found, find_dependency_artifact(dependencies, ref));
        if (found->result == nullptr)
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, "dependency result is missing"});
    }
    return Result<std::monostate>::success();
}

JobExecutor::JobExecutor(std::size_t worker_count, std::size_t queue_capacity)
    : worker_count_(worker_count), queue_capacity_(queue_capacity),
      completion_slots_(worker_count) {
    if (worker_count_ == 0 || queue_capacity_ == 0)
        throw std::invalid_argument("job executor bounds must be positive");
    workers_.reserve(worker_count_);
    try {
        for (std::size_t index = 0; index < worker_count_; ++index)
            workers_.emplace_back([this] { worker_loop(); });
        coordinator_ = std::thread([this] { coordinator_loop(); });
    } catch (...) {
        shutdown();
        throw;
    }
}

JobExecutor::~JobExecutor() { shutdown(); }

Result<std::monostate> JobExecutor::submit(JobRef job, std::shared_ptr<const Operation> operation,
                                           std::vector<JobRef> depends, rom::SourceOwner source,
                                           std::vector<DependencyArtifact> dependency_artifacts,
                                           std::shared_ptr<storage::ByteAccounting> accounting,
                                           Completion completion, OperationSelector selector,
                                           std::shared_ptr<const std::string> producer_fingerprint,
                                           std::shared_ptr<const std::string> version_id,
                                           std::optional<BundleFinalize> finalize,
                                           std::shared_ptr<const std::atomic<bool>> cancelled) {
    if (operation == nullptr)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "production job has no operation"});
    std::lock_guard lock(mutex_);
    if (!accepting_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "job executor is closed"});
    tasks_.push_back(JobTask{std::move(job), std::move(operation), std::move(selector),
                             std::move(depends), std::move(source), std::move(dependency_artifacts),
                             std::move(accounting), std::move(producer_fingerprint),
                             std::move(version_id), std::move(finalize), std::move(completion),
                             std::move(cancelled)});
    work_ready_.notify_one();
    return Result<std::monostate>::success();
}

Result<std::monostate>
JobExecutor::submit_preparation(std::function<void()> work, std::function<void()> done,
                                std::shared_ptr<const std::atomic<bool>> cancelled) {
    if (!work || !done)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "preparation task is empty"});
    std::lock_guard lock(mutex_);
    if (!accepting_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "job executor is closed"});
    tasks_.push_back(PreparationTask{std::move(work), std::move(done), std::move(cancelled)});
    work_ready_.notify_one();
    return Result<std::monostate>::success();
}

Result<std::monostate> JobExecutor::submit_source_admission(
    std::shared_ptr<rom::SourceAdmissionState> state, storage::ImmutableBuffer bytes,
    std::vector<rom::CartridgeVersion> catalog, std::optional<std::string> expected_version_id,
    std::string display_name, std::string format, std::optional<std::string> zip_entry,
    std::optional<std::string> descriptor_path,
    std::shared_ptr<storage::ByteAccounting> accounting) {
    if (state == nullptr || bytes == nullptr ||
        (expected_version_id && expected_version_id->empty()) || display_name.empty())
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "source-admission task is incomplete"});
    std::lock_guard lock(mutex_);
    if (!accepting_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "job executor is closed"});
    if (tasks_.size() >= queue_capacity_)
        return Result<std::monostate>::failure(
            Error{ErrorCode::out_of_range, "job executor queue is full"});
    tasks_.push_back(SourceAdmissionTask{std::move(state), std::move(bytes), std::move(catalog),
                                         std::move(expected_version_id), std::move(display_name),
                                         std::move(format), std::move(zip_entry),
                                         std::move(descriptor_path), std::move(accounting)});
    work_ready_.notify_one();
    return Result<std::monostate>::success();
}

Result<std::monostate>
JobExecutor::submit_source_inspection(std::shared_ptr<rom::SourceInspectionState> state,
                                      rom::SourceOwner source, rom::SourceInspectionQuery query,
                                      std::shared_ptr<storage::ByteAccounting> accounting) {
    if (state == nullptr || source == nullptr)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "source-inspection task is incomplete"});
    std::lock_guard lock(mutex_);
    if (!accepting_)
        return Result<std::monostate>::failure(Error{ErrorCode::closed, "job executor is closed"});
    if (tasks_.size() >= queue_capacity_)
        return Result<std::monostate>::failure(
            Error{ErrorCode::out_of_range, "job executor queue is full"});
    tasks_.push_back(SourceInspectionTask{std::move(state), std::move(source), std::move(query),
                                          std::move(accounting)});
    work_ready_.notify_one();
    return Result<std::monostate>::success();
}

std::optional<JobExecutor::SourceInspectionTask> JobExecutor::cancel_source_inspection_locked(
    const std::shared_ptr<rom::SourceInspectionState>& state) {
    const auto found = std::find_if(tasks_.begin(), tasks_.end(), [&state](const Task& task) {
        const auto* inspection = std::get_if<SourceInspectionTask>(&task);
        return inspection != nullptr && inspection->state == state;
    });
    if (found == tasks_.end())
        return std::nullopt;
    auto* inspection = std::get_if<SourceInspectionTask>(&*found);
    assert(inspection != nullptr);
    {
        std::lock_guard state_lock(state->mutex);
        if (state->state != "pending")
            return std::nullopt;
        state->cancellation_requested = true;
        state->state = "cancelled";
        state->error = Error{ErrorCode::source_state, "source inspection was cancelled"};
    }
    SourceInspectionTask removed = std::move(*inspection);
    tasks_.erase(found);
    return removed;
}

bool JobExecutor::cancel_source_inspection(
    const std::shared_ptr<rom::SourceInspectionState>& state) {
    if (state == nullptr)
        return false;
    std::optional<SourceInspectionTask> removed;
    bool accepted = false;
    {
        std::lock_guard lock(mutex_);
        removed = cancel_source_inspection_locked(state);
        if (removed) {
            accepted = true;
        } else {
            std::lock_guard state_lock(state->mutex);
            if (state->state == "running" && state->in_flight) {
                state->cancellation_requested = true;
                accepted = true;
            } else if (state->state == "ready" && !state->taken) {
                state->result.reset();
                state->state = "cancelled";
                state->error =
                    Error{ErrorCode::source_state, "source inspection result was revoked"};
                accepted = true;
            }
        }
    }
    work_ready_.notify_one();
    return accepted;
}

Result<std::monostate> JobExecutor::post(std::function<void()> task) {
    if (!task)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "coordinator task is empty"});
    {
        std::lock_guard lock(mutex_);
        if (!accepting_)
            return Result<std::monostate>::failure(
                Error{ErrorCode::closed, "job executor is closed"});
        coordinator_tasks_.push_back(std::move(task));
    }
    completion_ready_.notify_one();
    return Result<std::monostate>::success();
}

void JobExecutor::shutdown() noexcept {
    const auto join_or_fatal = [](std::thread& thread, const char* role) {
        if (!thread.joinable())
            return;
        if (thread.get_id() == std::this_thread::get_id())
            // Detaching would leave a thread using this executor's
            // members after destruction. Production joins from the
            // main thread first; reaching this is a fatal misuse.
            executor_fatal(role);
        try {
            thread.join();
        } catch (const std::exception& error) {
            executor_fatal(error.what());
        }
    };
    std::deque<Task> queued;
    {
        std::lock_guard lock(mutex_);
        if (!accepting_ && stop_workers_) {
            // shutdown already ran (destructor after explicit call).
            queued.clear();
        } else {
            accepting_ = false;
            stop_workers_ = true;
            queued.swap(tasks_);
        }
    }
    work_ready_.notify_all();
    for (std::thread& worker : workers_)
        join_or_fatal(worker, "worker thread cannot be joined from itself");
    // Queued work settles cancelled instead of running: workers are
    // gone, so completions are invoked directly from here, exactly
    // once per task.
    for (Task& task : queued) {
        if (auto* job = std::get_if<JobTask>(&task)) {
            if (job->completion)
                job->completion(std::move(job->job),
                                Result<PreparedArtifact>::failure(
                                    cancelled_error("job executor is shut down")));
        } else if (auto* admission = std::get_if<SourceAdmissionTask>(&task)) {
            publish_finished(SourceAdmissionFinished{
                std::move(admission->state), Result<rom::VerifiedCartridge>::failure(
                                                 cancelled_error("job executor is shut down"))});
        } else if (auto* inspection = std::get_if<SourceInspectionTask>(&task)) {
            publish_finished(SourceInspectionFinished{
                std::move(inspection->state), Result<rom::SourceInspectionResult>::failure(
                                                  cancelled_error("job executor is shut down"))});
        } else if (auto* preparation = std::get_if<PreparationTask>(&task)) {
            publish_finished(PreparationFinished{std::move(preparation->done)});
        }
    }
    {
        std::lock_guard lock(mutex_);
        stop_coordinator_ = true;
    }
    completion_ready_.notify_all();
    join_or_fatal(coordinator_, "coordinator thread cannot be joined from itself");
    workers_.clear();
}

std::size_t JobExecutor::worker_count() const noexcept { return worker_count_; }

void JobExecutor::worker_loop() noexcept {
    const auto run_source_admission = [this](auto& source_task) {
        std::optional<Result<rom::VerifiedCartridge>> outcome;
        try {
            outcome = rom::verify_cartridge_selection(
                source_task.bytes, source_task.catalog, std::move(source_task.expected_version_id),
                std::move(source_task.display_name), source_task.format,
                std::move(source_task.zip_entry), source_task.accounting);
        } catch (const std::bad_alloc&) {
            allocation_fatal();
        } catch (const std::exception& error) {
            outcome = Result<rom::VerifiedCartridge>::failure(terminal(error.what()));
        } catch (...) {
            outcome = Result<rom::VerifiedCartridge>::failure(
                terminal("source admission threw an exception"));
        }
        Result<rom::VerifiedCartridge> result = std::move(*outcome);
        if (result && source_task.descriptor_path)
            result.value().descriptor.path = source_task.descriptor_path;
        publish_finished(SourceAdmissionFinished{std::move(source_task.state), std::move(result)});
    };
    const auto run_source_inspection = [this](auto& inspection_task) {
        std::optional<Result<rom::SourceInspectionResult>> outcome;
        try {
            outcome = rom::inspect_source(inspection_task.source, inspection_task.query,
                                          inspection_task.accounting);
        } catch (const std::bad_alloc&) {
            allocation_fatal();
        } catch (const std::exception& error) {
            outcome = Result<rom::SourceInspectionResult>::failure(terminal(error.what()));
        } catch (...) {
            outcome = Result<rom::SourceInspectionResult>::failure(
                terminal("source inspection threw an exception"));
        }
        Result<rom::SourceInspectionResult> result = std::move(*outcome);
        inspection_task.source.reset();
        publish_finished(
            SourceInspectionFinished{std::move(inspection_task.state), std::move(result)});
    };
    for (;;) {
        Task task{JobTask{}};
        {
            std::unique_lock lock(mutex_);
            work_ready_.wait(lock, [this] { return stop_workers_ || !tasks_.empty(); });
            if (tasks_.empty()) {
                if (stop_workers_)
                    return;
                continue;
            }
            task = std::move(tasks_.front());
            tasks_.pop_front();
            if (auto* inspection = std::get_if<SourceInspectionTask>(&task)) {
                std::lock_guard state_lock(inspection->state->mutex);
                inspection->state->in_flight = true;
                inspection->state->state = "running";
            }
        }
        if (auto* source_task = std::get_if<SourceAdmissionTask>(&task)) {
            run_source_admission(*source_task);
            continue;
        }
        if (auto* inspection_task = std::get_if<SourceInspectionTask>(&task)) {
            run_source_inspection(*inspection_task);
            continue;
        }
        if (auto* preparation = std::get_if<PreparationTask>(&task)) {
            run_preparation(preparation->work, preparation->cancelled);
            publish_finished(PreparationFinished{std::move(preparation->done)});
            continue;
        }
        JobTask job_task = std::move(std::get<JobTask>(task));
        if (job_task.cancelled != nullptr && job_task.cancelled->load(std::memory_order_acquire)) {
            publish_finished(JobFinished{std::move(job_task.job),
                                         Result<PreparedArtifact>::failure(cancelled_error(
                                             "production job was cancelled before it started")),
                                         std::move(job_task.completion)});
            continue;
        }
        std::optional<Result<PreparedArtifact>> outcome;
        try {
            outcome = execute_operation(
                *job_task.operation, job_task.job, std::move(job_task.depends), job_task.source,
                std::move(job_task.dependency_artifacts), job_task.accounting, job_task.selector,
                job_task.producer_fingerprint != nullptr
                    ? std::string_view(*job_task.producer_fingerprint)
                    : std::string_view{},
                job_task.version_id != nullptr ? std::string_view(*job_task.version_id)
                                               : std::string_view{},
                job_task.finalize.has_value() ? &job_task.finalize.value() : nullptr,
                job_task.cancelled);
        } catch (const std::bad_alloc&) {
            allocation_fatal();
        } catch (const std::exception& error) {
            outcome = Result<PreparedArtifact>::failure(terminal(error.what()));
        } catch (...) {
            outcome =
                Result<PreparedArtifact>::failure(terminal("production job threw an exception"));
        }
        Result<PreparedArtifact> result = std::move(*outcome);
        // Cancellation that landed while the operation ran discards
        // its result instead of publishing work nobody will commit.
        if (job_task.cancelled != nullptr && job_task.cancelled->load(std::memory_order_acquire)) {
            result =
                Result<PreparedArtifact>::failure(cancelled_error("production job was cancelled"));
        }
        publish_finished(JobFinished{std::move(job_task.job), std::move(result),
                                     std::move(job_task.completion)});
    }
}

void JobExecutor::publish_finished(Finished finished) noexcept {
#if !defined(_MSC_VER)
    // MSVC's STL does not report this move noexcept (variant/function
    // traits), so the trait guarantee is enforced where the STL states it;
    // publish_finished stays noexcept regardless (a throwing move there
    // terminates, like allocation failure).
    static_assert(std::is_nothrow_move_constructible_v<Finished>);
#endif
    std::unique_lock lock(mutex_);
    completion_space_.wait(lock, [this] { return completion_count_ < completion_slots_.size(); });
    completion_slots_[completion_tail_].emplace(std::move(finished));
    completion_tail_ = (completion_tail_ + 1) % completion_slots_.size();
    ++completion_count_;
    completion_ready_.notify_one();
}

void JobExecutor::coordinator_loop() noexcept {
    for (;;) {
        try {
            Finished completion{JobFinished{
                JobRef{}, Result<PreparedArtifact>::failure(terminal("empty slot")), {}}};
            std::function<void()> task;
            {
                std::unique_lock lock(mutex_);
                completion_ready_.wait(lock, [this] {
                    return stop_coordinator_ || completion_count_ != 0 ||
                           !coordinator_tasks_.empty();
                });
                if (completion_count_ == 0 && coordinator_tasks_.empty() && stop_coordinator_)
                    return;
                if (!coordinator_tasks_.empty()) {
                    task = std::move(coordinator_tasks_.front());
                    coordinator_tasks_.pop_front();
                }
                if (task) {
                    lock.unlock();
                    run_coordinator_task(task);
                    continue;
                }
                auto& slot = completion_slots_[completion_head_];
                if (!slot.has_value())
                    continue;
                completion = std::move(slot).value();
                slot.reset();
                completion_head_ = (completion_head_ + 1) % completion_slots_.size();
                --completion_count_;
                completion_space_.notify_one();
            }
            dispatch_finished(std::move(completion));
        } catch (const std::bad_alloc&) {
            allocation_fatal();
        } catch (...) {
            // Coordinator loop is noexcept: visit failures cannot unwind.
            continue;
        }
    }
}

void JobExecutor::run_coordinator_task(const std::function<void()>& task) noexcept {
    try {
        task();
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        executor_fatal(error.what());
    } catch (...) {
        executor_fatal("coordinator task threw an unknown exception");
    }
}

void JobExecutor::dispatch_finished(Finished finished) noexcept {
    try {
        std::visit(
            [this](auto&& done) {
                using T = std::decay_t<decltype(done)>;
                if constexpr (std::is_same_v<T, JobFinished>) {
                    finish_job(std::move(done));
                } else if constexpr (std::is_same_v<T, SourceAdmissionFinished>) {
                    finish_source_admission(std::move(done));
                } else if constexpr (std::is_same_v<T, PreparationFinished>) {
                    finish_preparation(done);
                } else {
                    finish_source_inspection(std::move(done));
                }
            },
            std::move(finished));
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (...) {
        std::abort();
    }
}

void JobExecutor::finish_job(JobFinished finished) noexcept {
    try {
        finished.completion(std::move(finished.job), std::move(finished.result));
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        // The callback owns failure latching; an escaping exception
        // here is a programming error, and losing the completion
        // would strand its job. End the process.
        executor_fatal(error.what());
    } catch (...) {
        executor_fatal("completion callback threw an exception");
    }
}

void JobExecutor::finish_preparation(const PreparationFinished& finished) noexcept {
    try {
        finished.done();
    } catch (const std::bad_alloc&) {
        allocation_fatal();
    } catch (const std::exception& error) {
        executor_fatal(error.what());
    } catch (...) {
        executor_fatal("preparation completion threw an exception");
    }
}

void JobExecutor::finish_source_admission(SourceAdmissionFinished finished) noexcept {
    std::function<void(storage::ImmutableBuffer)> encode_icon;
    std::optional<storage::ImmutableBuffer> banner;
    {
        std::lock_guard lock(finished.state->mutex);
        if (finished.state->cancellation_requested) {
            finished.state->verified.reset();
            finished.state->state = "cancelled";
            finished.state->stage = "cancelled";
            finished.state->progress = 1.0;
            return;
        }
        if (!finished.result) {
            finished.state->error = finished.result.error();
            finished.state->state = "failed";
            finished.state->stage = "failed";
            finished.state->progress = 1.0;
            return;
        }
        rom::VerifiedCartridge verified = std::move(finished.result).value();
        finished.state->descriptor = verified.descriptor;
        finished.state->icon_error = verified.banner_error;
        if (verified.banner_rgba) {
            auto builder = storage::BufferBuilder::create(4096);
            if (builder && builder.value().append(std::span<const std::byte>(
                               std::as_bytes(std::span{*verified.banner_rgba})))) {
                auto sealed = std::move(builder).value().seal();
                if (sealed)
                    banner = std::move(sealed).value();
            }
        }
        finished.state->verified = std::move(verified);
        if (banner && finished.state->encode_icon) {
            finished.state->state = "encoding_icon";
            finished.state->stage = "encoding_icon";
            encode_icon = finished.state->encode_icon;
        } else {
            if (banner)
                finished.state->icon_error =
                    Error{ErrorCode::io, "banner PNG encoder is unavailable"};
            finished.state->icon_ready = true;
            finished.state->state = "verified";
            finished.state->stage = "verified";
            finished.state->progress = 1.0;
        }
    }
    if (encode_icon && banner)
        encode_icon(*banner);
}

void JobExecutor::finish_source_inspection(SourceInspectionFinished finished) noexcept {
    std::lock_guard lock(finished.state->mutex);
    finished.state->in_flight = false;
    if (finished.state->cancellation_requested) {
        finished.state->result.reset();
        finished.state->state = "cancelled";
        finished.state->error = Error{ErrorCode::source_state, "source inspection was cancelled"};
    } else if (finished.result) {
        finished.state->result = std::move(finished.result).value();
        finished.state->state = "ready";
    } else {
        finished.state->error = finished.result.error();
        finished.state->state = "failed";
    }
}

} // namespace portemon::runtime::producer
