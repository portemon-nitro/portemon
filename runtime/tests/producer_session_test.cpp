// Session lifecycle and source ownership through private native owners.
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/scheduler.hpp"
#include "runtime/src/storage/buffer.hpp"
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/store.hpp"
#include "runtime/tests/test_support.hpp"

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <type_traits>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

storage::ImmutableBuffer source_buffer(std::span<const std::byte> bytes) {
    auto created = storage::BufferBuilder::create(bytes.size());
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    PORTEMON_CHECK(builder.append(bytes));
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

struct ProducerTestAccess final {
    static Result<std::shared_ptr<Session>> select(Producer& producer, rom::SourceOwner source) {
        if (producer.stopped_)
            return Result<std::shared_ptr<Session>>::failure(
                Error{ErrorCode::closed, "producer is shut down"});
        if (source == nullptr)
            return Result<std::shared_ptr<Session>>::failure(
                Error{ErrorCode::invalid_input, "producer selection requires a source"});
        producer.reap_settled_retired_sessions();
        if (producer.active_ != nullptr) {
            auto retired = producer.active_->retire();
            if (!retired)
                return Result<std::shared_ptr<Session>>::failure(retired.error());
            auto retained =
                producer.retain_retired_session(producer.active_, std::move(retired).value());
            if (!retained)
                return Result<std::shared_ptr<Session>>::failure(retained.error());
        }
        producer.invalidate_import_permits();
        producer.active_ = std::make_shared<Session>(std::move(source));
        producer.sessions_.push_back(producer.active_);
        return Result<std::shared_ptr<Session>>::success(producer.active_);
    }

    static SourceTicket staged_ticket(Producer& producer) {
        auto state = std::make_shared<rom::SourceAdmissionState>();
        state->state = "staged";
        producer.live_source_admission_ = state;
        return SourceTicket(state, producer.host_, producer.coordinator_, producer.accounting_, 91,
                            producer.permit_revision_, {}, producer.executor_);
    }

    static SourceTicket verified_source_ticket(Producer& producer, std::span<const std::byte> bytes,
                                               std::uint64_t ticket_id) {
        auto state = std::make_shared<rom::SourceAdmissionState>();
        state->state = "verified";
        state->stage = "verified";
        rom::SourceOwner source(new rom::VerifiedSource(source_buffer(bytes)));
        state->verified = rom::VerifiedCartridge{
            source,
            rom::SourceDescriptor{"stage-cancel-fixture", std::string(40, 'a'), "nds", std::nullopt,
                                  "stage-cancel.nds", std::nullopt, bytes.size()},
            std::nullopt, std::nullopt};
        producer.live_source_admission_ = state;
        return SourceTicket(state, producer.host_, producer.coordinator_, producer.accounting_,
                            ticket_id, producer.permit_revision_, {}, producer.executor_);
    }

    static SourceTicket managed_icon_ticket(Producer& producer, storage::ImmutableBuffer icon_png) {
        auto state = std::make_shared<rom::SourceAdmissionState>();
        state->state = "verified";
        state->stage = "verified";
        rom::SourceOwner source(new rom::VerifiedSource(
            source_buffer(std::as_bytes(std::span("verified ROM", std::size_t{12})))));
        state->verified = rom::VerifiedCartridge{
            source,
            rom::SourceDescriptor{"icon-fixture", std::string(40, 'a'), "nds", std::nullopt,
                                  "icon.nds", std::nullopt, 12},
            std::nullopt, std::nullopt};
        state->icon_png = std::move(icon_png);
        state->icon_ready = true;
        producer.live_source_admission_ = state;
        return SourceTicket(state, producer.host_, producer.coordinator_, producer.accounting_, 92,
                            producer.permit_revision_, {}, producer.executor_);
    }
};

struct SessionTestAccess final {
    static Result<std::monostate> request(Session& session) {
        auto issued = session.request(RequestPlan{{}, {}}, Urgency::required);
        if (!issued)
            return Result<std::monostate>::failure(issued.error());
        return Result<std::monostate>::success();
    }

    static Result<std::uint64_t> quiesce(Session& session) {
        if (auto barrier = session.quiesce(); barrier)
            return Result<std::uint64_t>::success(barrier.value().value());
        auto retired = session.retire();
        if (!retired)
            return Result<std::uint64_t>::failure(retired.error());
        return Result<std::uint64_t>::success(retired.value().value());
    }

    static BarrierStatus barrier_status(const Session& session, std::uint64_t token) {
        const auto barrier = Barrier{token, session.barrier_owner_};
        return const_cast<Session&>(session).barrier_status(barrier);
    }

    static void source_task_started(Session& session) noexcept { ++session.active_source_tasks_; }
    static void source_task_finished(Session& session) noexcept {
        if (session.active_source_tasks_ != 0) {
            --session.active_source_tasks_;
        }
    }

    static void independent_job_started(Session& session) noexcept { ++session.active_job_tasks_; }

    static std::optional<Urgency> queued_urgency(Session& session, const JobRef& ref) {
        return session.scheduler_.queued_urgency(ref);
    }

    static std::shared_ptr<const storage::GenerationStore::State> store_state(Session& session) {
        std::lock_guard lock(session.mutex_);
        return session.store_.working_owner();
    }
};

} // namespace portemon::runtime::producer

namespace portemon::runtime::tests {
namespace {

using producer::source_buffer;

static_assert(std::is_move_constructible_v<producer::PreparedArtifact>);
static_assert(std::is_move_constructible_v<storage::SnapshotCut>);
static_assert(std::is_move_constructible_v<storage::HydratedCandidate>);
static_assert(std::is_copy_constructible_v<rom::SourceOwner>);

// Mirrors the real host's confined-relative-path rule (bridge/host_io.cpp
// validate_relative_path): nonempty, no leading separator, backslash,
// doubled separator or drive prefix, and no empty/`.`/`..` component.
bool fake_relative_path_valid(std::string_view path) {
    if (path.empty() || path.front() == '/' || path.find('\0') != std::string_view::npos ||
        path.find('\\') != std::string_view::npos || path.find("//") != std::string_view::npos ||
        (path.size() >= 2 && path[1] == ':')) {
        return false;
    }
    std::size_t begin = 0;
    while (begin <= path.size()) {
        const std::size_t slash = path.find('/', begin);
        const std::string_view component = path.substr(
            begin, slash == std::string_view::npos ? std::string_view::npos : slash - begin);
        if (component.empty() || component == "." || component == "..") {
            return false;
        }
        if (slash == std::string_view::npos) {
            break;
        }
        begin = slash + 1;
    }
    return true;
}

Error fake_cancelled_error() { return Error{ErrorCode::cancelled, "synthetic request cancelled"}; }

class ControlledHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<std::monostate> submit(producer::IoToken, producer::IoRequest) override {
        return Result<std::monostate>::failure(
            Error{ErrorCode::io, "unexpected controlled host request"});
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override { return {}; }
    void cancel(producer::IoToken) override {}

    Result<std::monostate> close() override {
        ++close_count;
        return Result<std::monostate>::success();
    }

    std::size_t close_count = 0;
};

class FailedSourceReadHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                completions_.emplace_back(producer::OpenReadCompletion{
                    token, open->owner, Result<producer::ReadLease>::success({9, 8})});
            } else if (const auto* read = std::get_if<producer::ReadIntoBuilder>(&request)) {
                completions_.emplace_back(producer::ReadIntoBuilderCompletion{
                    token, read->owner,
                    Result<storage::BufferBuilder>::failure(
                        Error{ErrorCode::io, "synthetic range read failed"})});
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count_;
                completions_.emplace_back(
                    producer::CloseReadCompletion{token, close->owner,
                                                  Result<std::monostate>::failure(Error{
                                                      ErrorCode::io, "synthetic close failed"})});
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected source-read command"});
            }
            notify = notifier_;
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override {
        std::lock_guard lock(mutex_);
        std::vector<producer::IoCompletion> result;
        result.swap(completions_);
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }
    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

  private:
    mutable std::mutex mutex_;
    std::vector<producer::IoCompletion> completions_;
    std::function<void()> notifier_;
    std::size_t close_count_ = 0;
};

class HeldOpenReadHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (auto* open = std::get_if<producer::OpenRead>(&request)) {
                pending_open_ = std::pair{token, open->owner};
                changed_.notify_all();
                return Result<std::monostate>::success();
            }
            if (auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count_;
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
                notify = notifier_;
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected held source request"});
            }
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        for (std::size_t index = 0; index < count; ++index) {
            result.push_back(std::move(completions_.front()));
            completions_.erase(completions_.begin());
        }
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> wait_for_open() {
        std::unique_lock lock(mutex_);
        changed_.wait_for(lock, std::chrono::seconds(1),
                          [this] { return pending_open_.has_value(); });
        return std::exchange(pending_open_, std::nullopt);
    }

    void complete_open(producer::IoToken token, producer::OperationOwner owner) {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            completions_.emplace_back(producer::OpenReadCompletion{
                token, owner, Result<producer::ReadLease>::success({7, 4})});
            notify = notifier_;
        }
        if (notify)
            notify();
    }

    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

  private:
    mutable std::mutex mutex_;
    std::condition_variable changed_;
    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> pending_open_;
    std::vector<producer::IoCompletion> completions_;
    std::function<void()> notifier_;
    std::size_t close_count_ = 0;
};

// Holds OpenRead / ReadRange completions until the test releases
// them, so a retired session's physical drain can be observed after
// every public handle to it has been dropped.
class HeldSourceReadHostIo final : public producer::HostIo {
  public:
    HeldSourceReadHostIo(bool hold_open, bool hold_range)
        : hold_open_(hold_open), hold_range_(hold_range) {}

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (const auto* read = std::get_if<producer::ReadOwned>(&request)) {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::failure(
                        Error{ErrorCode::not_found, "synthetic snapshot is missing"})});
                notify = notifier_;
            } else if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                if (hold_open_) {
                    pending_open_ = std::pair{token, open->owner};
                    changed_.notify_all();
                    return Result<std::monostate>::success();
                }
                completions_.emplace_back(producer::OpenReadCompletion{
                    token, open->owner, Result<producer::ReadLease>::success({7, 4})});
                notify = notifier_;
            } else if (const auto* range = std::get_if<producer::ReadRange>(&request)) {
                if (hold_range_) {
                    pending_range_ = std::pair{token, *range};
                    changed_.notify_all();
                    return Result<std::monostate>::success();
                }
                complete_range_locked(token, *range);
                notify = notifier_;
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count_;
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
                notify = notifier_;
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected held source read request"});
            }
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        for (std::size_t index = 0; index < count; ++index) {
            result.push_back(std::move(completions_.front()));
            completions_.erase(completions_.begin());
        }
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> wait_for_open() {
        std::unique_lock lock(mutex_);
        changed_.wait_for(lock, std::chrono::seconds(5),
                          [this] { return pending_open_.has_value(); });
        return std::exchange(pending_open_, std::nullopt);
    }

    std::optional<std::pair<producer::IoToken, producer::ReadRange>> wait_for_range() {
        std::unique_lock lock(mutex_);
        changed_.wait_for(lock, std::chrono::seconds(5),
                          [this] { return pending_range_.has_value(); });
        return pending_range_;
    }

    void complete_open(producer::IoToken token, producer::OperationOwner owner) {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            completions_.emplace_back(producer::OpenReadCompletion{
                token, owner, Result<producer::ReadLease>::success({7, 4})});
            notify = notifier_;
        }
        if (notify)
            notify();
    }

    void complete_range() {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (!pending_range_)
                return;
            const auto [token, request] = *pending_range_;
            pending_range_.reset();
            complete_range_locked(token, request);
            notify = notifier_;
        }
        if (notify)
            notify();
    }

    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

  private:
    void complete_range_locked(producer::IoToken token, const producer::ReadRange& range) {
        const std::vector<std::byte> bytes(range.length, std::byte{'a'});
        completions_.emplace_back(producer::ReadRangeCompletion{
            token, range.owner, Result<storage::ImmutableBuffer>::success(source_buffer(bytes))});
    }

    const bool hold_open_;
    const bool hold_range_;
    mutable std::mutex mutex_;
    std::condition_variable changed_;
    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> pending_open_;
    std::optional<std::pair<producer::IoToken, producer::ReadRange>> pending_range_;
    std::vector<producer::IoCompletion> completions_;
    std::function<void()> notifier_;
    std::size_t close_count_ = 0;
};

// Delivers the OpenRead completion to the coordinator, then holds
// the submit return until the test releases it: the completion is
// necessarily dispatched (and buffered as early) before the token
// can be installed, exactly the retirement race under test.
class EarlyOpenReadHostIo final : public producer::HostIo {
  public:
    explicit EarlyOpenReadHostIo(bool open_succeeds) : open_succeeds_(open_succeeds) {}

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        bool hold_submit = false;
        {
            std::lock_guard lock(mutex_);
            if (const auto* read = std::get_if<producer::ReadOwned>(&request)) {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::failure(
                        Error{ErrorCode::not_found, "synthetic snapshot is missing"})});
                notify = notifier_;
            } else if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                if (open_succeeds_) {
                    completions_.emplace_back(producer::OpenReadCompletion{
                        token, open->owner, Result<producer::ReadLease>::success({7, 4})});
                } else {
                    completions_.emplace_back(
                        producer::OpenReadCompletion{token, open->owner,
                                                     Result<producer::ReadLease>::failure(Error{
                                                         ErrorCode::io, "synthetic open failed"})});
                }
                notify = notifier_;
                hold_submit = true;
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count_;
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
                notify = notifier_;
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected early open read request"});
            }
        }
        if (notify)
            notify();
        if (hold_submit) {
            std::unique_lock lock(mutex_);
            submit_blocked_ = true;
            changed_.notify_all();
            changed_.wait(lock, [this] { return submit_released_; });
            submit_blocked_ = false;
        }
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        for (std::size_t index = 0; index < count; ++index) {
            result.push_back(std::move(completions_.front()));
            completions_.erase(completions_.begin());
        }
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    bool wait_submit_blocked() {
        std::unique_lock lock(mutex_);
        return changed_.wait_for(lock, std::chrono::seconds(5), [this] { return submit_blocked_; });
    }

    void release_submit() {
        std::lock_guard lock(mutex_);
        submit_released_ = true;
        changed_.notify_all();
    }

    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

  private:
    const bool open_succeeds_;
    mutable std::mutex mutex_;
    std::condition_variable changed_;
    std::vector<producer::IoCompletion> completions_;
    std::function<void()> notifier_;
    std::size_t close_count_ = 0;
    bool submit_blocked_ = false;
    bool submit_released_ = false;
};

class CorruptManagedStageHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (const auto* write = std::get_if<producer::WriteOwned>(&request)) {
                std::uint64_t size = 0;
                for (;;) {
                    auto next = write->stream->next(64U * 1024U);
                    if (!next)
                        return Result<std::monostate>::failure(next.error());
                    size += next.value().bytes.size();
                    if (next.value().end)
                        break;
                }
                stage_path = write->relative_path;
                last_stage_size_ = size;
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, write->owner,
                    Result<producer::ClosedStage>::success({write->relative_path, size})});
            } else if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                completions_.emplace_back(producer::OpenReadCompletion{
                    token, open->owner,
                    Result<producer::ReadLease>::success({21, last_stage_size_})});
            } else if (const auto* read = std::get_if<producer::ReadRange>(&request)) {
                std::string corrupt(read->length, 'x');
                const auto bytes = source_buffer(std::as_bytes(std::span(corrupt)));
                completions_.emplace_back(producer::ReadRangeCompletion{
                    token, read->owner, Result<storage::ImmutableBuffer>::success(bytes)});
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count;
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
            } else if (const auto* remove = std::get_if<producer::RemoveOwned>(&request)) {
                ++remove_count;
                removed_path = remove->relative_path;
                completions_.emplace_back(producer::RemoveOwnedCompletion{
                    token, remove->owner, Result<std::monostate>::success()});
            } else if (std::holds_alternative<producer::RotateOwned>(request)) {
                ++rotate_count;
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "stage verification must not publish"});
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected managed-stage host request"});
            }
            notify = notifier_;
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override {
        std::lock_guard lock(mutex_);
        std::vector<producer::IoCompletion> result;
        result.swap(completions_);
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    std::string stage_path;
    std::string removed_path;
    std::uint64_t last_stage_size_ = 0;
    std::size_t close_count = 0;
    std::size_t remove_count = 0;
    std::size_t rotate_count = 0;

  private:
    mutable std::mutex mutex_;
    std::vector<producer::IoCompletion> completions_;
    std::function<void()> notifier_;
};

class HeldManagedStageHostIo final : public producer::HostIo {
  public:
    explicit HeldManagedStageHostIo(bool hold_write, bool hold_remove, bool hold_read = false)
        : hold_write_(hold_write), hold_remove_(hold_remove), hold_read_(hold_read) {}

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        if (auto* write = std::get_if<producer::WriteOwned>(&request)) {
            std::vector<std::byte> bytes;
            for (;;) {
                auto next = write->stream->next(64U * 1024U);
                if (!next)
                    return Result<std::monostate>::failure(next.error());
                bytes.insert(bytes.end(), next.value().bytes.begin(), next.value().bytes.end());
                if (next.value().end)
                    break;
            }
            std::lock_guard lock(mutex_);
            requests_.push_back("write:" + write->relative_path);
            stage_path_ = write->relative_path;
            stage_bytes_ = std::move(bytes);
            pending_write_ = std::pair{token, write->owner};
            if (!hold_write_) {
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, write->owner,
                    Result<producer::ClosedStage>::success(
                        {write->relative_path, stage_bytes_.size()})});
                pending_write_.reset();
                notify = notifier_;
            }
        } else {
            std::lock_guard lock(mutex_);
            if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                const auto* temporary = std::get_if<producer::OwnedTemporary>(&open->source);
                requests_.push_back(temporary ? "open:" + temporary->relative_path
                                              : "open:external");
                if (temporary == nullptr || temporary->relative_path != stage_path_) {
                    completions_.emplace_back(producer::OpenReadCompletion{
                        token, open->owner,
                        Result<producer::ReadLease>::failure(
                            Error{ErrorCode::io, "synthetic external source unavailable"})});
                } else {
                    completions_.emplace_back(producer::OpenReadCompletion{
                        token, open->owner,
                        Result<producer::ReadLease>::success({77, stage_bytes_.size()})});
                }
                notify = notifier_;
            } else if (const auto* read = std::get_if<producer::ReadRange>(&request)) {
                requests_.push_back("read");
                if (read->offset > stage_bytes_.size() ||
                    read->length > stage_bytes_.size() - read->offset)
                    return Result<std::monostate>::failure(
                        Error{ErrorCode::io, "synthetic stage range is invalid"});
                if (hold_read_) {
                    pending_read_ = std::pair{token, *read};
                } else {
                    complete_read_locked(token, *read);
                    notify = notifier_;
                }
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                requests_.push_back("close");
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
                notify = notifier_;
            } else if (const auto* remove = std::get_if<producer::RemoveOwned>(&request)) {
                requests_.push_back("remove:" + remove->relative_path);
                pending_remove_ = std::pair{token, remove->owner};
                if (!hold_remove_) {
                    completions_.emplace_back(producer::RemoveOwnedCompletion{
                        token, remove->owner, Result<std::monostate>::success()});
                    pending_remove_.reset();
                    notify = notifier_;
                }
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected managed-stage request"});
            }
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        for (std::size_t index = 0; index < count; ++index) {
            result.push_back(std::move(completions_.front()));
            completions_.erase(completions_.begin());
        }
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    bool wait_for_write() const {
        return wait_for([this] { return pending_write_.has_value(); });
    }

    bool wait_for_remove() const {
        return wait_for([this] { return pending_remove_.has_value(); });
    }

    bool wait_for_read() const {
        return wait_for([this] { return pending_read_.has_value(); });
    }

    void complete_write() { complete_pending(true); }
    void complete_remove() { complete_pending(false); }

    void complete_read() {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (!pending_read_)
                return;
            const auto [token, request] = *pending_read_;
            pending_read_.reset();
            complete_read_locked(token, request);
            notify = notifier_;
        }
        if (notify)
            notify();
    }

    std::vector<std::string> requests() const {
        std::lock_guard lock(mutex_);
        return requests_;
    }

  private:
    void complete_read_locked(producer::IoToken token, const producer::ReadRange& read) {
        const auto begin = stage_bytes_.begin() + static_cast<std::ptrdiff_t>(read.offset);
        const auto bytes =
            std::span<const std::byte>(read.length == 0 ? nullptr : &*begin, read.length);
        completions_.emplace_back(producer::ReadRangeCompletion{
            token, read.owner, Result<storage::ImmutableBuffer>::success(source_buffer(bytes))});
    }

    template <typename Predicate> bool wait_for(Predicate predicate) const {
        return eventually([this, predicate] {
            std::lock_guard lock(mutex_);
            return predicate();
        });
    }

    void complete_pending(bool write) {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (write && pending_write_) {
                const auto [token, owner] = *pending_write_;
                pending_write_.reset();
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, owner,
                    Result<producer::ClosedStage>::success({stage_path_, stage_bytes_.size()})});
            } else if (!write && pending_remove_) {
                const auto [token, owner] = *pending_remove_;
                pending_remove_.reset();
                completions_.emplace_back(producer::RemoveOwnedCompletion{
                    token, owner, Result<std::monostate>::success()});
            }
            notify = notifier_;
        }
        if (notify)
            notify();
    }

    const bool hold_write_;
    const bool hold_remove_;
    const bool hold_read_;
    mutable std::mutex mutex_;
    std::function<void()> notifier_;
    std::vector<producer::IoCompletion> completions_;
    std::vector<std::string> requests_;
    std::vector<std::byte> stage_bytes_;
    std::string stage_path_;
    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> pending_write_;
    std::optional<std::pair<producer::IoToken, producer::OperationOwner>> pending_remove_;
    std::optional<std::pair<producer::IoToken, producer::ReadRange>> pending_read_;
};

class RecordingHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        completion_notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(completions_mutex_);
            if (const auto* read = std::get_if<producer::ReadOwned>(&request)) {
                completions.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::failure(
                        Error{ErrorCode::not_found, "synthetic snapshot is missing"})});
                notify = completion_notifier_;
            }
        }
        if (notify)
            notify();
        {
            std::lock_guard lock(completions_mutex_);
            requests.emplace_back(token, std::move(request));
        }
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t) override {
        std::lock_guard lock(completions_mutex_);
        std::vector<producer::IoCompletion> result;
        result.swap(completions);
        return result;
    }

    void cancel(producer::IoToken token) override {
        // Like the real host, a cancelled pending request completes
        // as cancelled rather than silently vanishing.
        std::lock_guard lock(completions_mutex_);
        cancelled.push_back(token);
        for (auto& completion : completions) {
            if (auto* read = std::get_if<producer::ReadOwnedCompletion>(&completion);
                read != nullptr && read->token == token) {
                read->result = Result<storage::ImmutableBuffer>::failure(fake_cancelled_error());
            }
        }
    }

    Result<std::monostate> close() override {
        ++close_count;
        return Result<std::monostate>::success();
    }

    std::vector<std::pair<producer::IoToken, producer::IoRequest>> requests;
    std::vector<producer::IoCompletion> completions;
    std::vector<producer::IoToken> cancelled;
    std::size_t close_count = 0;
    std::function<void()> completion_notifier_;
    mutable std::mutex completions_mutex_;
};

// Holds selected requests and completions; Session state remains production-owned.
class HeldRequestHostIo final : public producer::HostIo {
  public:
    void hold_owned_reads(bool hold) {
        std::lock_guard lock(mutex_);
        hold_owned_reads_ = hold;
    }

    void hold_rotate_submission(bool hold) {
        std::lock_guard lock(mutex_);
        hold_rotate_submission_ = hold;
        if (!hold)
            changed_.notify_all();
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::unique_lock lock(mutex_);
        if (const auto* write = std::get_if<producer::WriteOwned>(&request)) {
            // Real-host stage ownership: unconfined paths are refused
            // and a second live write to a stage path conflicts.
            if (!fake_relative_path_valid(write->relative_path)) {
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, write->owner,
                    Result<producer::ClosedStage>::failure(
                        Error{ErrorCode::invalid_input, "path is not confined"})});
                notify_locked();
            } else if (active_writes_.contains(write->relative_path)) {
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, write->owner,
                    Result<producer::ClosedStage>::failure(
                        Error{ErrorCode::conflict, "stage path is already being written"})});
                notify_locked();
            } else {
                active_writes_.emplace(write->relative_path, token);
            }
        }
        if (const auto* read = std::get_if<producer::ReadOwned>(&request);
            !hold_owned_reads_ && read != nullptr) {
            const auto file = files_.find(read->relative_path);
            if (file == files_.end()) {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::failure(
                        Error{ErrorCode::not_found, "synthetic snapshot is missing"})});
            } else {
                completions_.emplace_back(producer::ReadOwnedCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::success(source_buffer(file->second))});
            }
            notify_locked();
        }
        const bool rotate_request = std::holds_alternative<producer::RotateOwned>(request);
        requests_.emplace_back(token, std::move(request));
        changed_.notify_all();
        if (rotate_request && hold_rotate_submission_) {
            rotate_submission_blocked_ = true;
            changed_.notify_all();
            changed_.wait(lock, [this] { return !hold_rotate_submission_; });
            rotate_submission_blocked_ = false;
        }
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        const auto end = completions_.begin() +
                         static_cast<std::vector<producer::IoCompletion>::difference_type>(count);
        std::move(completions_.begin(), end, std::back_inserter(result));
        completions_.erase(completions_.begin(), end);
        changed_.notify_all();
        return result;
    }

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        if (notifier)
            ++notifier_install_count_;
        completion_notifier_ = std::move(notifier);
    }

    void cancel(producer::IoToken token) override {
        std::lock_guard lock(mutex_);
        cancelled_.push_back(token);
        // A held ReadOwned completes as cancelled, matching the real
        // host; other held requests stay test-driven via complete_*.
        for (const auto& [pending_token, pending] : requests_) {
            if (pending_token == token) {
                if (const auto* read = std::get_if<producer::ReadOwned>(&pending)) {
                    completions_.emplace_back(producer::ReadOwnedCompletion{
                        token, read->owner,
                        Result<storage::ImmutableBuffer>::failure(fake_cancelled_error())});
                    notify_locked();
                }
                break;
            }
        }
        changed_.notify_all();
    }

    Result<std::monostate> close() override {
        std::lock_guard lock(mutex_);
        ++close_count_;
        changed_.notify_all();
        return Result<std::monostate>::success();
    }

    template <typename Request>
    std::optional<std::pair<producer::IoToken, Request>> wait_for_request(std::size_t occurrence) {
        std::unique_lock lock(mutex_);
        const bool found = changed_.wait_for(lock, std::chrono::seconds(5), [&] {
            return std::count_if(requests_.begin(), requests_.end(), [](const auto& entry) {
                       return std::holds_alternative<Request>(entry.second);
                   }) >= static_cast<std::ptrdiff_t>(occurrence);
        });
        if (!found)
            return std::nullopt;
        std::size_t seen = 0;
        for (const auto& [token, request] : requests_) {
            if (!std::holds_alternative<Request>(request))
                continue;
            if (++seen == occurrence) {
                return std::pair{token, std::get<Request>(request)};
            }
        }
        return std::nullopt;
    }

    bool wait_until_rotate_submission_blocked() {
        std::unique_lock lock(mutex_);
        return changed_.wait_for(lock, std::chrono::seconds(5),
                                 [this] { return rotate_submission_blocked_; });
    }

    template <typename Request> std::size_t request_count() const {
        std::lock_guard lock(mutex_);
        return static_cast<std::size_t>(
            std::count_if(requests_.begin(), requests_.end(), [](const auto& entry) {
                return std::holds_alternative<Request>(entry.second);
            }));
    }

    void complete_open(producer::IoToken token, producer::OperationOwner owner,
                       Result<producer::ReadLease> result) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::OpenReadCompletion{token, owner, std::move(result)});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_range(producer::IoToken token, producer::OperationOwner owner,
                        storage::ImmutableBuffer bytes) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::ReadRangeCompletion{
            token, owner, Result<storage::ImmutableBuffer>::success(std::move(bytes))});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_close_read(producer::IoToken token, producer::OperationOwner owner) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(
            producer::CloseReadCompletion{token, owner, Result<std::monostate>::success()});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_read_owned(producer::IoToken token, producer::OperationOwner owner,
                             Result<storage::ImmutableBuffer> result) {
        std::unique_lock lock(mutex_);
        completions_.emplace_back(producer::ReadOwnedCompletion{token, owner, std::move(result)});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_write(producer::IoToken token, const producer::WriteOwned& request) {
        std::vector<std::byte> bytes;
        for (;;) {
            auto chunk = request.stream->next(4096);
            PORTEMON_CHECK(chunk);
            if (!chunk)
                return;
            bytes.insert(bytes.end(), chunk.value().bytes.begin(), chunk.value().bytes.end());
            if (chunk.value().end)
                break;
        }
        std::unique_lock lock(mutex_);
        active_writes_.erase(request.relative_path);
        files_[request.relative_path] = std::move(bytes);
        completions_.emplace_back(producer::WriteOwnedCompletion{
            token, request.owner,
            Result<producer::ClosedStage>::success(producer::ClosedStage{
                request.relative_path, files_[request.relative_path].size()})});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void fail_write(producer::IoToken token, const producer::WriteOwned& request) {
        std::unique_lock lock(mutex_);
        active_writes_.erase(request.relative_path);
        completions_.emplace_back(producer::WriteOwnedCompletion{
            token, request.owner,
            Result<producer::ClosedStage>::failure(
                Error{ErrorCode::io, "synthetic stage write/close failure"})});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    void complete_rotate(producer::IoToken token, const producer::RotateOwned& request,
                         bool succeed) {
        std::unique_lock lock(mutex_);
        // Match the real host: a revoked permit completes cancelled,
        // unconfined paths are refused, and a missing stage (or a
        // scripted refusal) is a failed Result, never success{false}.
        auto outcome = Result<producer::RotationResult>::failure(fake_cancelled_error());
        if (!request.permit.admit()) {
            outcome = Result<producer::RotationResult>::failure(
                Error{ErrorCode::cancelled, "epoch is retired"});
        } else if (!fake_relative_path_valid(request.canonical_path) ||
                   !fake_relative_path_valid(request.stage_path) ||
                   !fake_relative_path_valid(request.backup_path)) {
            outcome = Result<producer::RotationResult>::failure(
                Error{ErrorCode::invalid_input, "path is not confined"});
        } else if (!succeed) {
            outcome = Result<producer::RotationResult>::failure(
                Error{ErrorCode::io, "synthetic rotation refusal"});
        } else if (const auto stage = files_.find(request.stage_path); stage == files_.end()) {
            outcome = Result<producer::RotationResult>::failure(
                Error{ErrorCode::io, "stage could not be promoted"});
        } else {
            const auto current = files_.find(request.canonical_path);
            if (current != files_.end())
                files_[request.backup_path] = current->second;
            files_[request.canonical_path] = std::move(stage->second);
            files_.erase(stage);
            outcome = Result<producer::RotationResult>::success(producer::RotationResult{true});
        }
        completions_.emplace_back(
            producer::RotateOwnedCompletion{token, request.owner, std::move(outcome)});
        notify_locked();
        changed_.notify_all();
        changed_.wait(lock, [this] { return completions_.empty(); });
    }

    std::vector<producer::IoToken> cancelled() const {
        std::lock_guard lock(mutex_);
        return cancelled_;
    }

    std::optional<std::vector<std::byte>> file(const std::string& path) const {
        std::lock_guard lock(mutex_);
        const auto found = files_.find(path);
        if (found == files_.end())
            return std::nullopt;
        return found->second;
    }

    void seed_file(std::string path, std::vector<std::byte> bytes) {
        std::lock_guard lock(mutex_);
        files_[std::move(path)] = std::move(bytes);
    }

    std::size_t close_count() const {
        std::lock_guard lock(mutex_);
        return close_count_;
    }

    std::size_t notifier_install_count() const {
        std::lock_guard lock(mutex_);
        return notifier_install_count_;
    }

  private:
    void notify_locked() {
        if (completion_notifier_)
            completion_notifier_();
    }

    mutable std::mutex mutex_;
    std::condition_variable changed_;
    std::vector<std::pair<producer::IoToken, producer::IoRequest>> requests_;
    std::vector<producer::IoCompletion> completions_;
    std::vector<producer::IoToken> cancelled_;
    std::map<std::string, std::vector<std::byte>> files_;
    std::map<std::string, producer::IoToken> active_writes_;
    std::function<void()> completion_notifier_;
    bool hold_owned_reads_ = false;
    bool hold_rotate_submission_ = false;
    bool rotate_submission_blocked_ = false;
    std::size_t close_count_ = 0;
    std::size_t notifier_install_count_ = 0;
};

class OptionalIconFailureHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard lock(mutex_);
        notifier_ = std::move(notifier);
    }

    Result<std::monostate> submit(producer::IoToken token, producer::IoRequest request) override {
        std::function<void()> notify;
        {
            std::lock_guard lock(mutex_);
            if (const auto* write = std::get_if<producer::WriteOwned>(&request)) {
                ++write_count_;
                std::vector<std::byte> bytes;
                for (;;) {
                    auto chunk = write->stream->next(4096);
                    if (!chunk)
                        return Result<std::monostate>::failure(chunk.error());
                    bytes.insert(bytes.end(), chunk.value().bytes.begin(),
                                 chunk.value().bytes.end());
                    if (chunk.value().end)
                        break;
                }
                files_[write->relative_path] = std::move(bytes);
                completions_.emplace_back(producer::WriteOwnedCompletion{
                    token, write->owner,
                    Result<producer::ClosedStage>::success(
                        {write->relative_path, files_[write->relative_path].size()})});
            } else if (const auto* open = std::get_if<producer::OpenRead>(&request)) {
                const std::string* path = nullptr;
                if (const auto* managed = std::get_if<producer::ManagedArchive>(&open->source))
                    path = &managed->relative_path;
                else if (const auto* temporary =
                             std::get_if<producer::OwnedTemporary>(&open->source))
                    path = &temporary->relative_path;
                if (path == nullptr)
                    return Result<std::monostate>::failure(
                        Error{ErrorCode::io, "unexpected synthetic stage source"});
                const auto found = files_.find(*path);
                if (found == files_.end())
                    return Result<std::monostate>::failure(
                        Error{ErrorCode::io, "synthetic stage is missing"});
                staged_bytes_ = found->second;
                completions_.emplace_back(producer::OpenReadCompletion{
                    token, open->owner,
                    Result<producer::ReadLease>::success({31, staged_bytes_.size()})});
            } else if (const auto* read = std::get_if<producer::ReadRange>(&request)) {
                const auto range = std::span(staged_bytes_)
                                       .subspan(static_cast<std::size_t>(read->offset),
                                                static_cast<std::size_t>(read->length));
                completions_.emplace_back(producer::ReadRangeCompletion{
                    token, read->owner,
                    Result<storage::ImmutableBuffer>::success(source_buffer(range))});
            } else if (const auto* close = std::get_if<producer::CloseRead>(&request)) {
                ++close_count_;
                completions_.emplace_back(producer::CloseReadCompletion{
                    token, close->owner, Result<std::monostate>::success()});
            } else if (const auto* rotate = std::get_if<producer::RotateOwned>(&request)) {
                ++rotate_count_;
                // Real-host rules: revoked permit -> cancelled, unconfined
                // path -> invalid, missing stage -> io failure. The icon
                // rotation (any canonical but managed/game.zip) is the
                // scripted optional failure, delivered as a failure.
                auto outcome = Result<producer::RotationResult>::failure(
                    Error{ErrorCode::io, "synthetic icon rotation failure"});
                if (!rotate->permit.admit()) {
                    outcome = Result<producer::RotationResult>::failure(
                        Error{ErrorCode::cancelled, "epoch is retired"});
                } else if (!fake_relative_path_valid(rotate->canonical_path) ||
                           !fake_relative_path_valid(rotate->stage_path) ||
                           !fake_relative_path_valid(rotate->backup_path)) {
                    outcome = Result<producer::RotationResult>::failure(
                        Error{ErrorCode::invalid_input, "path is not confined"});
                } else if (rotate->canonical_path == "managed/game.zip") {
                    const auto stage = files_.find(rotate->stage_path);
                    if (stage != files_.end()) {
                        files_[rotate->canonical_path] = std::move(stage->second);
                        files_.erase(stage);
                        outcome = Result<producer::RotationResult>::success({true});
                    } else {
                        outcome = Result<producer::RotationResult>::failure(
                            Error{ErrorCode::io, "stage could not be promoted"});
                    }
                }
                completions_.emplace_back(
                    producer::RotateOwnedCompletion{token, rotate->owner, std::move(outcome)});
            } else if (const auto* remove = std::get_if<producer::RemoveOwned>(&request)) {
                ++remove_count_;
                removed_paths_.push_back(remove->relative_path);
                files_.erase(remove->relative_path);
                completions_.emplace_back(producer::RemoveOwnedCompletion{
                    token, remove->owner, Result<std::monostate>::success()});
            } else {
                return Result<std::monostate>::failure(
                    Error{ErrorCode::io, "unexpected optional-icon host request"});
            }
            notify = notifier_;
        }
        if (notify)
            notify();
        return Result<std::monostate>::success();
    }

    std::vector<producer::IoCompletion> drain(std::size_t maximum) override {
        std::lock_guard lock(mutex_);
        const std::size_t count = std::min(maximum, completions_.size());
        std::vector<producer::IoCompletion> result;
        result.reserve(count);
        auto end = completions_.begin() + static_cast<std::ptrdiff_t>(count);
        std::move(completions_.begin(), end, std::back_inserter(result));
        completions_.erase(completions_.begin(), end);
        return result;
    }

    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }

    std::size_t close_count() const { return close_count_; }
    std::size_t remove_count() const { return remove_count_; }
    std::size_t rotate_count() const { return rotate_count_; }
    std::size_t write_count() const { return write_count_; }
    bool has_file(std::string_view path) const { return files_.contains(std::string(path)); }
    bool removed_once(std::string_view path) const {
        return std::count(removed_paths_.begin(), removed_paths_.end(), path) == 1;
    }

  private:
    mutable std::mutex mutex_;
    std::function<void()> notifier_;
    std::map<std::string, std::vector<std::byte>> files_;
    std::vector<std::byte> staged_bytes_;
    std::vector<producer::IoCompletion> completions_;
    std::vector<std::string> removed_paths_;
    std::size_t close_count_ = 0;
    std::size_t remove_count_ = 0;
    std::size_t rotate_count_ = 0;
    std::size_t write_count_ = 0;
};

storage::ImmutableBuffer source_bytes() {
    auto created = storage::BufferBuilder::create(1);
    PORTEMON_CHECK(created);
    if (!created) {
        return nullptr;
    }
    auto builder = std::move(created).value();
    auto resized = builder.resize(1);
    PORTEMON_CHECK(resized);
    if (!resized) {
        return nullptr;
    }
    auto writable = builder.writable_range(0, 1);
    PORTEMON_CHECK(writable);
    if (!writable) {
        return nullptr;
    }
    writable.value()[0] = std::byte{0x42};
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

// Minimal valid cartridge (one NARC file at "matrix.bin") so the
// binding-acquired source can be indexed exactly like a retail dump.
std::string binding_cartridge_bytes() {
    constexpr std::size_t fnt_offset = 0x300;
    constexpr std::size_t fat_offset = 0x340;
    constexpr std::size_t narc_offset = 0x400;
    std::vector<std::byte> narc(60);
    const auto put_magic = [&narc](std::size_t offset, std::string_view value) {
        for (std::size_t index = 0; index < value.size(); ++index)
            narc[offset + index] = static_cast<std::byte>(value[index]);
    };
    const auto put_u16 = [&narc](std::size_t offset, std::uint16_t value) {
        narc[offset] = static_cast<std::byte>(value & 0xffU);
        narc[offset + 1] = static_cast<std::byte>(value >> 8U);
    };
    const auto put_u32 = [&narc](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            narc[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    put_magic(0, "NARC");
    put_u16(4, 0xfffeU);
    put_u16(6, 0x0100U);
    put_u32(8, static_cast<std::uint32_t>(narc.size()));
    put_u16(12, 16);
    put_u16(14, 2);
    put_magic(16, "BTAF");
    put_u32(20, 28);
    put_u16(24, 1);
    put_u16(26, 0);
    put_u32(28, 0);
    put_u32(32, 3);
    put_u32(36, 4);
    put_u32(40, 8);
    put_magic(44, "GMIF");
    put_u32(48, 16);
    for (std::size_t index = 0; index < 8; ++index)
        narc[52 + index] = static_cast<std::byte>("abcWXYZ!"[index]);

    std::vector<std::byte> bytes(narc_offset + narc.size());
    const auto header_u32 = [&bytes](std::size_t offset, std::uint32_t value) {
        for (std::size_t index = 0; index < 4; ++index)
            bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    };
    header_u32(0x40, static_cast<std::uint32_t>(fnt_offset));
    header_u32(0x44, 29);
    header_u32(0x48, static_cast<std::uint32_t>(fat_offset));
    header_u32(0x4c, 8);
    header_u32(0x80, static_cast<std::uint32_t>(bytes.size()));
    header_u32(fnt_offset, 8);
    bytes[fnt_offset + 4] = std::byte{0};
    bytes[fnt_offset + 5] = std::byte{0};
    bytes[fnt_offset + 6] = std::byte{1};
    bytes[fnt_offset + 7] = std::byte{0};
    bytes[fnt_offset + 8] = std::byte{10};
    constexpr std::string_view fname = "matrix.bin";
    for (std::size_t index = 0; index < fname.size(); ++index)
        bytes[fnt_offset + 9 + index] = static_cast<std::byte>(fname[index]);
    bytes[fnt_offset + 19] = std::byte{0};
    header_u32(fat_offset, static_cast<std::uint32_t>(narc_offset));
    header_u32(fat_offset + 4, static_cast<std::uint32_t>(bytes.size()));
    for (std::size_t index = 0; index < narc.size(); ++index)
        bytes[narc_offset + index] = narc[index];
    std::string result;
    result.reserve(bytes.size());
    for (const std::byte byte : bytes)
        result.push_back(static_cast<char>(byte));
    return result;
}

std::vector<std::byte> source_archive(std::string_view payload, std::string_view entry) {
    const auto logical = std::as_bytes(std::span(payload.data(), payload.size()));
    const std::vector<std::byte> packed(logical.begin(), logical.end());
    const codec::ZipMember member{std::string(entry), static_cast<std::uint32_t>(payload.size()),
                                  static_cast<std::uint32_t>(packed.size()), 0,
                                  codec::crc32(logical)};
    std::vector<std::byte> archive;
    codec::append_zip_local_header(archive, member);
    archive.insert(archive.end(), packed.begin(), packed.end());
    const std::uint32_t central_offset = static_cast<std::uint32_t>(archive.size());
    std::vector<std::byte> central;
    codec::append_zip_central_header(central, member, 0);
    archive.insert(archive.end(), central.begin(), central.end());
    codec::append_zip_end_record(archive, 1, static_cast<std::uint32_t>(central.size()),
                                 central_offset);
    return archive;
}

storage::ImmutableBuffer snapshot_buffer(storage::SnapshotCut cut) {
    auto created = storage::BufferBuilder::create(0);
    PORTEMON_CHECK(created);
    if (!created)
        return nullptr;
    auto builder = std::move(created).value();
    storage::SnapshotCursor cursor(std::move(cut));
    for (;;) {
        auto chunk = cursor.next(127);
        PORTEMON_CHECK(chunk);
        if (!chunk)
            return nullptr;
        auto appended = builder.append(chunk.value().bytes);
        PORTEMON_CHECK(appended);
        if (!appended)
            return nullptr;
        if (chunk.value().end)
            break;
    }
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : nullptr;
}

std::vector<std::byte> bytes_of(const storage::ImmutableBuffer& buffer) {
    if (buffer == nullptr)
        return {};
    const auto bytes = buffer->bytes();
    return {bytes.begin(), bytes.end()};
}

storage::StoredBlob packed(std::string_view value) {
    auto logical = source_buffer(std::as_bytes(std::span(value.data(), value.size())));
    PORTEMON_CHECK(logical);
    if (!logical)
        return {};
    auto stored = storage::StoredBlob::pack(std::move(logical));
    PORTEMON_CHECK(stored);
    return stored ? std::move(stored).value() : storage::StoredBlob{};
}

producer::FieldCellResult field_cell_result_fixture() {
    producer::FieldCellResult result;
    result.schema = "g4-field-cell-v5";
    result.matrix_member_id = 11;
    result.index = 3;
    result.x = 1;
    result.z = 1;
    result.map_header_id = 61;
    result.origin = {32, -1.0, 32};
    result.altitude = 0;
    result.land_data_member_id = 9;
    result.area_data_member_id = 4;
    result.collision = {32, 32, "data/generated/field/cells/11/3/collision.g4collision"};
    result.terrain = {"g4-terrain-surfaces-v1", "data/generated/field/cells/11/3/terrain.lua"};
    result.terrain_animations.texture_srt = false;
    result.calibration = {1.0, 1.0, 0.0625};
    return result;
}

producer::Profile restore_profile() {
    producer::Profile profile;
    profile.version_id = "restore-version";
    profile.rom_sha1 = codec::sha1_hex(source_bytes()->bytes());
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families = {
        producer::Family{
            "restore.prerequisite",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("pre", 3))),
                                producer::FileOutput{"data/generated/restore/pre.bin"}},
            producer::JobSize::normal},
        producer::Family{
            "restore.dependent",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("dep", 3))),
                                producer::FileOutput{"data/generated/restore/dep.bin"}},
            producer::JobSize::normal},
        producer::Family{
            "restore.unrelated",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("other", 5))),
                                producer::FileOutput{"data/generated/restore/other.bin"}},
            producer::JobSize::normal},
    };
    return profile;
}

storage::SnapshotCut restore_cut(const producer::GenerationIdentity& identity) {
    const producer::JobRef prerequisite{"restore.prerequisite", ""};
    const producer::JobRef dependent{"restore.dependent", ""};
    const producer::JobRef unrelated{"restore.unrelated", ""};
    storage::GenerationStore store;
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        prerequisite,
        {},
        {producer::PreparedOutput{"data/generated/restore/pre.bin", packed("pre")}},
        {}}));
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        dependent,
        {prerequisite},
        {producer::PreparedOutput{"data/generated/restore/dep.bin", packed("dep")}},
        {}}));
    PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
        unrelated,
        {},
        {producer::PreparedOutput{"data/generated/restore/other.bin", packed("other")}},
        {}}));
    storage::SnapshotCut cut;
    {
        auto frozen = store.freeze();
        cut.revision = frozen->revision;
        for (const auto& [_, entry] : frozen->entries)
            cut.entries.push_back(entry);
        for (const auto& [_, fact] : frozen->facts)
            cut.facts.push_back(*fact);
    }
    cut.identity = identity;
    cut.facts = {
        storage::ArtifactFact{prerequisite, {}, {"data/generated/restore/pre.bin"}, {}},
        storage::ArtifactFact{dependent, {prerequisite}, {"data/generated/restore/dep.bin"}, {}},
        storage::ArtifactFact{unrelated, {}, {"data/generated/restore/other.bin"}, {}},
    };
    cut.scopes =
        storage::SnapshotCut::Scopes{{{"complete-play", {dependent}}}, {dependent, unrelated}};
    cut.first_play_scope = "complete-play";
    return cut;
}

void await_hydrated(producer::Session& session) {
    eventually([&] { return !(session.status().state == "selecting"); });
    PORTEMON_CHECK(session.status().state == "active");
}

void lookup_during_hydration_returns_not_ready() {
    auto host = std::make_shared<HeldRequestHostIo>();
    host->hold_owned_reads(true);
    producer::Producer owner(host);
    producer::Profile profile;
    profile.version_id = "lookup-hydration-not-ready";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{source_bytes(), producer::FileOutput{"data/generated/lookup.bin"}},
        producer::JobSize::normal});

    auto selected = owner.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                 producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }
    const auto session = std::move(selected).value();
    const auto read = host->wait_for_request<producer::ReadOwned>(1);
    PORTEMON_CHECK(read.has_value());
    if (!read) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }

    const auto not_ready = session->lookup(producer::JobRef{"fixture.bytes", ""});
    PORTEMON_CHECK(!not_ready && not_ready.error().context == "SESSION_NOT_READY");
    host->complete_read_owned(read->first, read->second.owner,
                              Result<storage::ImmutableBuffer>::failure(
                                  Error{ErrorCode::not_found, "synthetic snapshot is missing"}));
    await_hydrated(*session);
    const auto absent = session->lookup(producer::JobRef{"fixture.bytes", ""});
    PORTEMON_CHECK(absent);
    if (absent)
        PORTEMON_CHECK(absent.value().state == "absent");
    PORTEMON_CHECK(session->retire());
    PORTEMON_CHECK(owner.shutdown());
}

// The execution policy is recorded session state, not a readiness-gated
// verb: the application syncs it every frame from boot (against a still-
// hydrating session on every warm reopen), so setting it during hydration
// must succeed and take effect for admissions after hydration completes.
void set_loading_during_hydration_records_the_policy() {
    auto host = std::make_shared<HeldRequestHostIo>();
    host->hold_owned_reads(true);
    producer::Producer owner(host);
    producer::Profile profile;
    profile.version_id = "set-loading-hydration";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{source_bytes(), producer::FileOutput{"data/generated/lookup.bin"}},
        producer::JobSize::normal});

    auto selected = owner.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                 producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }
    const auto session = std::move(selected).value();
    const auto read = host->wait_for_request<producer::ReadOwned>(1);
    PORTEMON_CHECK(read.has_value());
    if (!read) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }

    PORTEMON_CHECK(session->set_loading(true));
    PORTEMON_CHECK(session->set_loading(false));
    PORTEMON_CHECK(session->set_loading(true));
    host->complete_read_owned(read->first, read->second.owner,
                              Result<storage::ImmutableBuffer>::failure(
                                  Error{ErrorCode::not_found, "synthetic snapshot is missing"}));
    await_hydrated(*session);
    PORTEMON_CHECK(session->set_loading(true));
    PORTEMON_CHECK(session->retire());
    const auto rejected = session->set_loading(true);
    PORTEMON_CHECK(!rejected && rejected.error().code == ErrorCode::closed);
    PORTEMON_CHECK(owner.shutdown());
}

void source_cancellation_keeps_admission_until_the_read_lease_closes() {
    auto host = std::make_shared<HeldOpenReadHostIo>();
    producer::Producer owner(host);
    auto ticket = owner.begin_source(producer::ExternalPath{"cancel.nds"}, {}, std::nullopt,
                                     "cancel.nds", "nds", std::nullopt);
    PORTEMON_CHECK(ticket);
    if (!ticket)
        return;
    const auto open = host->wait_for_open();
    PORTEMON_CHECK(open.has_value());
    if (!open) {
        static_cast<void>(owner.shutdown());
        return;
    }
    auto cancelled = ticket.value().cancel();
    PORTEMON_CHECK(cancelled);
    const auto pending = ticket.value().status();
    PORTEMON_CHECK(pending.state == "reading");
    PORTEMON_CHECK(pending.stage == "cancelling");
    PORTEMON_CHECK(!pending.can_cancel);
    auto busy = owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt,
                                   "second.nds", "nds", std::nullopt);
    PORTEMON_CHECK(!busy);
    PORTEMON_CHECK(busy.error().code == ErrorCode::source_busy);

    host->complete_open(open->first, open->second);
    eventually([&] { return !(ticket.value().status().state != "cancelled"); });
    PORTEMON_CHECK(ticket.value().status().state == "cancelled");
    PORTEMON_CHECK(host->close_count() == 1);
    auto admitted = owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt,
                                       "second.nds", "nds", std::nullopt);
    PORTEMON_CHECK(admitted);
    static_cast<void>(owner.shutdown());
}

void managed_stage_cancellation_waits_for_ordered_physical_cleanup() {
    const auto source = std::as_bytes(std::span("stage cancellation", std::size_t{18}));
    const producer::ManagedStagePaths paths{
        "managed/rom.zip", "managed/rom.stage", "managed/rom.backup", "game.nds",
        std::nullopt,      std::nullopt,        std::nullopt};

    {
        auto host = std::make_shared<HeldManagedStageHostIo>(true, true);
        producer::Producer owner(host);
        auto ticket = producer::ProducerTestAccess::verified_source_ticket(owner, source, 93);
        auto staged = ticket.stage_managed(paths);
        PORTEMON_CHECK(staged);
        PORTEMON_CHECK(host->wait_for_write());

        auto cancelled = ticket.cancel();
        PORTEMON_CHECK(cancelled);
        PORTEMON_CHECK(ticket.status().state == "cancelling");
        auto busy_before_write =
            owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt, "second.nds",
                               "nds", std::nullopt);
        PORTEMON_CHECK(!busy_before_write);
        if (!busy_before_write)
            PORTEMON_CHECK(busy_before_write.error().code == ErrorCode::source_busy);
        PORTEMON_CHECK(host->requests() == std::vector<std::string>{"write:managed/rom.stage"});

        host->complete_write();
        PORTEMON_CHECK(host->wait_for_remove());
        PORTEMON_CHECK(host->requests() == (std::vector<std::string>{"write:managed/rom.stage",
                                                                     "remove:managed/rom.stage"}));
        auto busy_before_remove =
            owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt, "second.nds",
                               "nds", std::nullopt);
        PORTEMON_CHECK(!busy_before_remove);
        if (!busy_before_remove)
            PORTEMON_CHECK(busy_before_remove.error().code == ErrorCode::source_busy);

        host->complete_remove();
        eventually([&] { return !(ticket.status().state != "cancelled"); });
        PORTEMON_CHECK(ticket.status().state == "cancelled");
        PORTEMON_CHECK(!owner.source_permit(ticket, nullptr));
        auto admitted = owner.begin_source(producer::ExternalPath{"after.nds"}, {}, std::nullopt,
                                           "after.nds", "nds", std::nullopt);
        PORTEMON_CHECK(admitted);
        static_cast<void>(owner.shutdown());
    }

    {
        auto host = std::make_shared<HeldManagedStageHostIo>(false, true, true);
        producer::Producer owner(host);
        auto ticket = producer::ProducerTestAccess::verified_source_ticket(owner, source, 95);
        auto staged = ticket.stage_managed(paths);
        PORTEMON_CHECK(staged);
        PORTEMON_CHECK(host->wait_for_read());
        auto cancelled = ticket.cancel();
        PORTEMON_CHECK(cancelled);
        host->complete_read();
        PORTEMON_CHECK(host->wait_for_remove());
        PORTEMON_CHECK(host->requests() == (std::vector<std::string>{
                                               "write:managed/rom.stage", "open:managed/rom.stage",
                                               "read", "close", "remove:managed/rom.stage"}));
        auto busy = owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt,
                                       "second.nds", "nds", std::nullopt);
        PORTEMON_CHECK(!busy);
        if (!busy)
            PORTEMON_CHECK(busy.error().code == ErrorCode::source_busy);
        host->complete_remove();
        eventually([&] { return !(ticket.status().state != "cancelled"); });
        PORTEMON_CHECK(ticket.status().state == "cancelled");
        static_cast<void>(owner.shutdown());
    }

    {
        auto host = std::make_shared<HeldManagedStageHostIo>(false, true);
        producer::Producer owner(host);
        auto ticket = producer::ProducerTestAccess::verified_source_ticket(owner, source, 94);
        auto staged = ticket.stage_managed(paths);
        PORTEMON_CHECK(staged);
        eventually([&] { return !(ticket.status().state != "staged"); });
        PORTEMON_CHECK(ticket.status().state == "staged");
        auto permit = owner.source_permit(ticket, nullptr);
        PORTEMON_CHECK(permit);
        if (!permit) {
            static_cast<void>(owner.shutdown());
            return;
        }

        auto cancelled = ticket.cancel();
        PORTEMON_CHECK(cancelled);
        PORTEMON_CHECK(ticket.status().state == "cancelling");
        auto stale_commit = ticket.commit(std::move(permit).value());
        PORTEMON_CHECK(!stale_commit);
        if (!stale_commit)
            PORTEMON_CHECK(stale_commit.error().code == ErrorCode::stale_permit);
        PORTEMON_CHECK(host->wait_for_remove());
        auto busy_before_remove =
            owner.begin_source(producer::ExternalPath{"second.nds"}, {}, std::nullopt, "second.nds",
                               "nds", std::nullopt);
        PORTEMON_CHECK(!busy_before_remove);
        if (!busy_before_remove)
            PORTEMON_CHECK(busy_before_remove.error().code == ErrorCode::source_busy);

        host->complete_remove();
        eventually([&] { return !(ticket.status().state != "cancelled"); });
        PORTEMON_CHECK(ticket.status().state == "cancelled");
        PORTEMON_CHECK(host->requests() == (std::vector<std::string>{
                                               "write:managed/rom.stage", "open:managed/rom.stage",
                                               "read", "close", "remove:managed/rom.stage"}));
        auto admitted = owner.begin_source(producer::ExternalPath{"after.nds"}, {}, std::nullopt,
                                           "after.nds", "nds", std::nullopt);
        PORTEMON_CHECK(admitted);
        static_cast<void>(owner.shutdown());
    }
}

void source_permit_waits_for_retired_physical_users() {
    auto host = std::make_shared<ControlledHostIo>();
    producer::Producer owner(host);
    auto first = producer::ProducerTestAccess::select(
        owner, rom::SourceOwner(
                   new rom::VerifiedSource(source_buffer(std::as_bytes(std::span("source", 6))))));
    PORTEMON_CHECK(first);
    if (!first)
        return;
    const auto& retired = first.value();
    producer::SessionTestAccess::source_task_started(*retired);
    auto second = producer::ProducerTestAccess::select(
        owner, rom::SourceOwner(
                   new rom::VerifiedSource(source_buffer(std::as_bytes(std::span("source", 6))))));
    PORTEMON_CHECK(second);
    if (!second) {
        static_cast<void>(owner.shutdown());
        return;
    }
    auto barrier = retired->retire();
    PORTEMON_CHECK(barrier);
    if (!barrier) {
        static_cast<void>(owner.shutdown());
        return;
    }
    auto ticket = producer::ProducerTestAccess::staged_ticket(owner);
    auto pending = owner.source_permit(ticket, &barrier.value());
    PORTEMON_CHECK(!pending);
    producer::SessionTestAccess::source_task_finished(*retired);
    auto settled = owner.source_permit(ticket, &barrier.value());
    PORTEMON_CHECK(settled);
    static_cast<void>(owner.shutdown());
}

// Dropping every public handle to a retired session must not abandon
// its outstanding physical source I/O: the producer's settlement
// owner keeps the shell until the held completion routes, the lease
// closes, and only then does the source permit pass and the heavy
// resident store disappear.
void retired_settlement_outlives_public_handles_tests() {
    const auto make_profile = [](const char* version) {
        producer::Profile profile;
        profile.version_id = version;
        profile.rom_sha1 = std::string(40, 'a');
        profile.lua_digest = "d" + std::string(64, '8');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        profile.families = {producer::Family{
            "settle.root",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("held", std::size_t{4}))),
                                producer::FileOutput{"data/generated/settle/root.bin"}},
            producer::JobSize::normal}};
        return profile;
    };
    const auto settle_profile = [&make_profile]() {
        return std::pair{make_profile("settle-a"), make_profile("settle-b")};
    };
    const auto run_case = [&settle_profile](bool hold_open) {
        auto host = std::make_shared<HeldSourceReadHostIo>(hold_open, !hold_open);
        producer::Producer owner(host);
        auto [profile_a, profile_b] = settle_profile();
        producer::SourceBinding binding = producer::ExternalPathBinding{"settle-a.nds", false};
        auto selected_a = owner.select(std::move(profile_a), binding, producer::Mode::interactive,
                                       producer::Restore{});
        PORTEMON_CHECK(selected_a);
        if (!selected_a) {
            static_cast<void>(owner.shutdown());
            return;
        }
        auto session_a = std::move(selected_a).value();
        await_hydrated(*session_a);
        const producer::JobRef root{"settle.root", ""};
        auto ticket =
            session_a->request(producer::RequestPlan{{root}, {producer::JobDefinition{root, {}}}},
                               producer::Urgency::required);
        PORTEMON_CHECK(ticket);
        if (ticket) {
            auto observation = session_a->observe(ticket.value());
            eventually([&] {
                observation = session_a->observe(ticket.value());
                return observation.state != "pending";
            });
            PORTEMON_CHECK(observation.state == "ready");
        }
        PORTEMON_CHECK(session_a->statistics().committed_jobs == 1);
        static_cast<void>(session_a->check_boot_source());
        std::optional<std::pair<producer::IoToken, producer::OperationOwner>> open;
        if (hold_open) {
            open = host->wait_for_open();
            PORTEMON_CHECK(open.has_value());
        } else {
            PORTEMON_CHECK(host->wait_for_range().has_value());
        }
        if (hold_open && !open) {
            static_cast<void>(owner.shutdown());
            return;
        }
        auto barrier = session_a->retire();
        PORTEMON_CHECK(barrier);
        if (!barrier) {
            static_cast<void>(owner.shutdown());
            return;
        }
        std::weak_ptr<producer::Session> weak_a = session_a;
        auto selected_b = owner.select(std::move(profile_b), std::nullopt,
                                       producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected_b);
        session_a.reset();
        ticket = Result<producer::Ticket>::failure(Error{ErrorCode::closed, "dropped"});
        PORTEMON_CHECK(!weak_a.expired());
        auto permit_ticket = producer::ProducerTestAccess::staged_ticket(owner);
        PORTEMON_CHECK(!owner.source_permit(permit_ticket, &barrier.value()));
        if (hold_open)
            host->complete_open(open->first, open->second);
        else
            host->complete_range();
        eventually([&] { return !(host->close_count() != 1); });
        PORTEMON_CHECK(host->close_count() == 1);
        {
            auto settled = weak_a.lock();
            PORTEMON_CHECK(settled != nullptr);
            if (settled) {
                // The fake host counts close at submit; settlement
                // lands later on the coordinator thread, so wait
                // for the barrier itself before asserting on it.
                eventually(
                    [&] { return settled->barrier_status(barrier.value()).state == "ready"; });
                PORTEMON_CHECK(settled->barrier_status(barrier.value()).state == "ready");
                PORTEMON_CHECK(settled->statistics().committed_jobs == 0);
                PORTEMON_CHECK(settled->statistics().resident_packed_bytes == 0);
            }
        }
        auto permit = owner.source_permit(permit_ticket, &barrier.value());
        PORTEMON_CHECK(permit);
        PORTEMON_CHECK(weak_a.expired());
        static_cast<void>(owner.shutdown());
    };
    run_case(true);
    run_case(false);
}

// The OpenRead completion can be dispatched before its token is
// installed. Retiring in that window must still drain the buffered
// completion exactly once: a successful open closes its lease, a
// failed open just settles, and the barrier reaches ready.
void early_open_completion_retirement_tests() {
    for (const bool open_succeeds : {true, false}) {
        auto host = std::make_shared<EarlyOpenReadHostIo>(open_succeeds);
        producer::Producer owner(host);
        producer::Profile profile;
        profile.version_id = open_succeeds ? "early-open-ok" : "early-open-fail";
        profile.rom_sha1 = std::string(40, 'a');
        profile.lua_digest = "d" + std::string(64, '9');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        profile.families = {producer::Family{
            "settle.root",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("held", std::size_t{4}))),
                                producer::FileOutput{"data/generated/settle/root.bin"}},
            producer::JobSize::normal}};
        producer::SourceBinding binding = producer::ExternalPathBinding{"early.nds", false};
        auto selected = owner.select(std::move(profile), binding, producer::Mode::interactive,
                                     producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            static_cast<void>(owner.shutdown());
            continue;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        std::thread launcher([&session] { static_cast<void>(session->check_boot_source()); });
        PORTEMON_CHECK(host->wait_submit_blocked());
        // Caller-allocated tokens are installed before submit, so
        // the early completion is processed during the blocked
        // submit; wait until the source check leaves "checking".
        eventually([&] { return !(session->status().source.state == "checking"); });
        auto barrier = session->retire();
        PORTEMON_CHECK(barrier);
        host->release_submit();
        launcher.join();
        if (!barrier) {
            static_cast<void>(owner.shutdown());
            continue;
        }
        eventually([&] { return !(session->barrier_status(barrier.value()).state != "ready"); });
        PORTEMON_CHECK(session->barrier_status(barrier.value()).state == "ready");
        PORTEMON_CHECK(host->close_count() == (open_succeeds ? 1U : 0U));
        static_cast<void>(owner.shutdown());
    }
}

// Sealing a scope over an undefined root, failing an unrelated leaf,
// then late-registering the root against that leaf must fail the
// scope with the same cause the new ticket immediately reports.
void late_scope_root_against_failed_leaf_tests() {
    auto host = std::make_shared<RecordingHostIo>();
    producer::Producer producer(host);
    producer::Profile profile;
    profile.version_id = "scope-late-root";
    profile.rom_sha1 = std::string(40, 'b');
    profile.lua_digest = "d" + std::string(64, 'a');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families = {
        producer::Family{"scope.leaf",
                         producer::ScriptSummaryOperation{
                             producer::FileOutput{"data/generated/script/active/index.lua"},
                             producer::FileOutput{"data/generated/script/active/coverage.md"}},
                         producer::JobSize::normal},
        producer::Family{
            "scope.root",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("root", std::size_t{4}))),
                                producer::FileOutput{"data/generated/scope/root.bin"}},
            producer::JobSize::normal}};
    auto selected = producer.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto session = std::move(selected).value();
    await_hydrated(*session);
    const producer::JobRef leaf{"scope.leaf", ""};
    const producer::JobRef root{"scope.root", ""};
    producer::ScopePlan scopes;
    scopes.milestones = {producer::ScopeRoots{"milestone", {root}}};
    scopes.complete = {root};
    PORTEMON_CHECK(session->seal_scopes(std::move(scopes)));
    PORTEMON_CHECK(session->status().scopes.complete == "pending");
    auto leaf_ticket =
        session->request(producer::RequestPlan{{leaf}, {producer::JobDefinition{leaf, {}}}},
                         producer::Urgency::required);
    PORTEMON_CHECK(leaf_ticket);
    if (!leaf_ticket) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto leaf_observation = session->observe(leaf_ticket.value());
    eventually([&] {
        leaf_observation = session->observe(leaf_ticket.value());
        return leaf_observation.state != "pending";
    });
    PORTEMON_CHECK(leaf_observation.state == "failed");
    PORTEMON_CHECK(session->status().scopes.complete == "pending");
    auto root_ticket =
        session->request(producer::RequestPlan{{root}, {producer::JobDefinition{root, {leaf}}}},
                         producer::Urgency::required);
    PORTEMON_CHECK(root_ticket);
    if (root_ticket) {
        const auto observation = session->observe(root_ticket.value());
        PORTEMON_CHECK(observation.state == "failed");
        PORTEMON_CHECK(observation.error.has_value());
    }
    const auto status = session->status();
    PORTEMON_CHECK(status.scopes.complete == "failed");
    PORTEMON_CHECK(status.scopes.milestones.size() == 1);
    if (status.scopes.milestones.size() == 1)
        PORTEMON_CHECK(status.scopes.milestones[0].state == "failed");
    PORTEMON_CHECK(producer.shutdown());
}

// Sequential independent commits must not clone the committed
// index or rescan the sealed scope per job: transient dependency
// resolution and reader access freeze nothing, so the clone count
// and scope-root visits stay at zero while N doubles.
void scope_and_store_scaling_tests() {
    const auto run_count = [](std::size_t roots) {
        auto host = std::make_shared<RecordingHostIo>();
        producer::Producer producer(host);
        producer::Profile profile;
        profile.version_id = "scale-" + std::to_string(roots);
        profile.rom_sha1 = std::string(40, 'c');
        profile.lua_digest = "d" + std::string(64, 'b');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        std::vector<producer::JobRef> refs;
        for (std::size_t index = 0; index < roots; ++index) {
            const std::string family = "scale.f" + std::to_string(index);
            profile.families.push_back(producer::Family{
                family,
                producer::EmitBytes{
                    source_buffer(std::as_bytes(std::span("x", std::size_t{1}))),
                    producer::FileOutput{"data/generated/scale/" + std::to_string(index) + ".bin"}},
                producer::JobSize::normal});
            refs.push_back(producer::JobRef{family, ""});
        }
        auto selected = producer.select(std::move(profile), std::nullopt,
                                        producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            static_cast<void>(producer.shutdown());
            return;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        producer::ScopePlan scopes;
        scopes.complete = refs;
        PORTEMON_CHECK(session->seal_scopes(std::move(scopes)));
        auto initial_state = producer::SessionTestAccess::store_state(*session);
        for (std::size_t index = 0; index < roots; ++index) {
            const producer::JobRef& ref = refs[index];
            auto ticket =
                session->request(producer::RequestPlan{{ref}, {producer::JobDefinition{ref, {}}}},
                                 producer::Urgency::required);
            PORTEMON_CHECK(ticket);
            if (!ticket)
                break;
            auto observation = session->observe(ticket.value());
            eventually([&] {
                observation = session->observe(ticket.value());
                return observation.state != "pending";
            });
            PORTEMON_CHECK(observation.state == "ready");
            if (index + 1 == roots / 2) {
                auto handle = session->store();
                PORTEMON_CHECK(handle != nullptr);
                if (handle) {
                    PORTEMON_CHECK(handle->resolve_asset("data/generated/scale/0.bin").has_value());
                    PORTEMON_CHECK(handle->paths("data/generated/scale").size() == roots / 2);
                    PORTEMON_CHECK(handle->exists("data/generated/scale/0.bin", "file"));
                }
            }
        }
        PORTEMON_CHECK(session->status().scopes.complete == "ready");
        PORTEMON_CHECK(producer::SessionTestAccess::store_state(*session) == initial_state);
        PORTEMON_CHECK(producer.shutdown());
    };
    run_count(24);
    run_count(48);
}

} // namespace

namespace {

producer::SnapshotStatus await_snapshot_state(producer::Session& session,
                                              producer::SnapshotState expected) {
    auto status = session.snapshot_status();
    eventually([&] {
        status = session.snapshot_status();
        return status.state == expected;
    });
    PORTEMON_CHECK(status.state == expected);
    return status;
}

} // namespace

void dependency_job_handoff_tests() {
    auto host = std::make_shared<RecordingHostIo>();
    producer::Producer producer(host);
    producer::Profile profile;
    profile.version_id = "dependency-handoff";
    profile.rom_sha1 = std::string(40, 'b');
    profile.lua_digest = "d" + std::string(64, '2');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families = {
        producer::Family{
            "dependency.parent",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("parent", 6))),
                                producer::FileOutput{"data/generated/dependency/parent.bin"}},
            producer::JobSize::normal},
        producer::Family{
            "dependency.child",
            producer::EmitBytes{source_buffer(std::as_bytes(std::span("child", 5))),
                                producer::FileOutput{"data/generated/dependency/child.bin"}},
            producer::JobSize::normal},
    };
    auto selected = producer.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        PORTEMON_CHECK(producer.shutdown());
        return;
    }
    auto session = std::move(selected).value();
    await_hydrated(*session);
    const producer::JobRef parent{"dependency.parent", ""};
    const producer::JobRef child{"dependency.child", ""};
    auto parent_ticket =
        session->request(producer::RequestPlan{{parent}, {producer::JobDefinition{parent, {}}}},
                         producer::Urgency::required);
    PORTEMON_CHECK(parent_ticket);
    if (parent_ticket) {
        auto observation = session->observe(parent_ticket.value());
        eventually([&] {
            observation = session->observe(parent_ticket.value());
            return !(observation.state == "pending");
        });
        PORTEMON_CHECK(observation.state == "ready");
        auto child_ticket = session->request(
            producer::RequestPlan{{child}, {producer::JobDefinition{child, {parent}}}},
            producer::Urgency::required);
        PORTEMON_CHECK(child_ticket);
        if (child_ticket) {
            observation = session->observe(child_ticket.value());
            eventually([&] {
                observation = session->observe(child_ticket.value());
                return !(observation.state == "pending");
            });
            PORTEMON_CHECK(observation.state == "ready");
            const auto lookup = session->lookup(child);
            PORTEMON_CHECK(lookup);
            if (lookup && lookup.value().fact) {
                PORTEMON_CHECK(lookup.value().fact->depends ==
                               std::vector<producer::JobRef>{parent});
                PORTEMON_CHECK(lookup.value().fact->paths ==
                               std::vector<std::string>{"data/generated/dependency/child.bin"});
            }
        }
    }
    PORTEMON_CHECK(producer.shutdown());
    PORTEMON_CHECK(host->close_count == 1);
}

void dependency_order_snapshot_restore_tests() {
    // Admission canonicalizes dependency order: a root job declared with
    // unsorted, duplicated dependencies commits a fact whose depends are
    // sorted and unique, so the snapshot the session flushes hydrates in a
    // fresh session instead of being rejected as malformed.
    const auto make_profile = []() {
        producer::Profile profile;
        profile.version_id = "dependency-order-restore";
        profile.rom_sha1 = std::string(40, 'd');
        profile.lua_digest = "d" + std::string(64, '3');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        profile.families = {
            producer::Family{"dep.a",
                             producer::EmitBytes{source_buffer(std::as_bytes(std::span("a", 1))),
                                                 producer::FileOutput{"data/generated/dep/a.bin"}},
                             producer::JobSize::normal},
            producer::Family{"dep.b",
                             producer::EmitBytes{source_buffer(std::as_bytes(std::span("b", 1))),
                                                 producer::FileOutput{"data/generated/dep/b.bin"}},
                             producer::JobSize::normal},
            producer::Family{
                "dep.root",
                producer::EmitBytes{source_buffer(std::as_bytes(std::span("root", 4))),
                                    producer::FileOutput{"data/generated/dep/root.bin"}},
                producer::JobSize::normal},
        };
        return profile;
    };
    const auto await_ready = [](producer::Session& session, const producer::Ticket& ticket) {
        auto observation = session.observe(ticket);
        eventually([&] {
            observation = session.observe(ticket);
            return !(observation.state == "pending");
        });
        PORTEMON_CHECK(observation.state == "ready");
    };
    const producer::JobRef dep_a{"dep.a", ""};
    const producer::JobRef dep_b{"dep.b", ""};
    const producer::JobRef dep_root{"dep.root", ""};
    const std::vector<producer::JobRef> canonical_deps{dep_a, dep_b};
    auto host = std::make_shared<HeldRequestHostIo>();
    uint64_t revision = 0;
    {
        producer::Producer producer(host);
        auto selected = producer.select(make_profile(), std::nullopt, producer::Mode::interactive,
                                        producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        for (const producer::JobRef& leaf : {dep_a, dep_b}) {
            auto ticket =
                session->request(producer::RequestPlan{{leaf}, {producer::JobDefinition{leaf, {}}}},
                                 producer::Urgency::required);
            PORTEMON_CHECK(ticket);
            if (ticket)
                await_ready(*session, ticket.value());
        }
        auto root_ticket = session->request(
            producer::RequestPlan{{dep_root},
                                  {producer::JobDefinition{dep_root, {dep_b, dep_a, dep_b}}}},
            producer::Urgency::required);
        PORTEMON_CHECK(root_ticket);
        if (root_ticket)
            await_ready(*session, root_ticket.value());
        const auto lookup = session->lookup(dep_root);
        PORTEMON_CHECK(lookup && lookup.value().fact.has_value());
        if (lookup && lookup.value().fact)
            PORTEMON_CHECK(lookup.value().fact->depends == canonical_deps);
        auto flushed = session->flush();
        PORTEMON_CHECK(flushed);
        if (!flushed) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        revision = flushed.value();
        auto write = host->wait_for_request<producer::WriteOwned>(1);
        PORTEMON_CHECK(write.has_value());
        if (!write) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        host->complete_write(write->first, write->second);
        auto rotation = host->wait_for_request<producer::RotateOwned>(1);
        PORTEMON_CHECK(rotation.has_value());
        if (!rotation) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        host->complete_rotate(rotation->first, rotation->second, true);
        auto status = session->snapshot_status();
        eventually([&] {
            status = session->snapshot_status();
            return !(status.durable_revision != revision);
        });
        PORTEMON_CHECK(status.durable_revision == revision);
        PORTEMON_CHECK(producer.shutdown());
    }
    {
        producer::Producer producer(host);
        auto selected = producer.select(make_profile(), std::nullopt, producer::Mode::interactive,
                                        producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        const auto status = session->snapshot_status();
        PORTEMON_CHECK(status.state == producer::SnapshotState::clean);
        PORTEMON_CHECK(status.durable_revision == revision);
        const auto lookup = session->lookup(dep_root);
        PORTEMON_CHECK(lookup && lookup.value().fact.has_value());
        if (lookup && lookup.value().fact)
            PORTEMON_CHECK(lookup.value().fact->depends == canonical_deps);
        PORTEMON_CHECK(producer.shutdown());
    }
}

void field_cell_profile_restore_tests() {
    const auto run_restore = [](producer::Profile profile, bool expect_ready) {
        auto identity = producer::validate_profile(profile);
        PORTEMON_CHECK(identity);
        if (!identity)
            return;
        const producer::JobRef ref{"primary-cell", "cell:11:3"};
        storage::GenerationStore store;
        auto committed = store.commit(producer::PreparedArtifact{
            ref,
            {},
            {producer::PreparedOutput{"data/generated/field/cells/11/3/cell.lua", packed("cell")},
             producer::PreparedOutput{"data/generated/field/cells/11/3/collision.g4collision",
                                      packed("collision")},
             producer::PreparedOutput{"data/generated/field/cells/11/3/terrain.lua",
                                      packed("terrain")}},
            producer::OperationResult{field_cell_result_fixture()}});
        PORTEMON_CHECK(committed);
        if (!committed)
            return;
        storage::SnapshotCut cut;
        {
            auto frozen = store.freeze();
            cut.revision = frozen->revision;
            for (const auto& [_, entry] : frozen->entries)
                cut.entries.push_back(entry);
            for (const auto& [_, fact] : frozen->facts)
                cut.facts.push_back(*fact);
        }
        cut.identity = identity.value();
        auto archive = snapshot_buffer(std::move(cut));
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        auto host = std::make_shared<HeldRequestHostIo>();
        host->seed_file(profile.version_id + "/cache.zip", bytes_of(archive));
        producer::Producer producer(host);
        auto selected = producer.select(std::move(profile), std::nullopt,
                                        producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected);
        if (selected) {
            auto session = std::move(selected).value();
            await_hydrated(*session);
            const auto status = session->snapshot_status();
            PORTEMON_CHECK(status.state == (expect_ready ? producer::SnapshotState::clean
                                                         : producer::SnapshotState::failed));
            if (expect_ready) {
                auto restored_store = session->store();
                PORTEMON_CHECK(
                    restored_store->resolve_asset("data/generated/field/cells/11/3/cell.lua")
                        .has_value());
            }
        }
        PORTEMON_CHECK(producer.shutdown());
    };

    producer::Profile matching;
    matching.version_id = "field-cell-profile";
    matching.rom_sha1 = std::string(40, 'c');
    matching.lua_digest = "d" + std::string(64, '3');
    matching.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    matching.families.push_back(producer::Family{"primary-cell", producer::FieldCellOperation{},
                                                 producer::JobSize::normal});
    run_restore(matching, true);

    producer::Profile mismatched = matching;
    mismatched.version_id = "field-cell-profile-mismatch";
    mismatched.families[0].operation =
        producer::EmitBytes{source_buffer(std::as_bytes(std::span("unused", 6))),
                            producer::FileOutput{"data/generated/unused.bin"}};
    run_restore(std::move(mismatched), false);
}

producer::MonPagePackResult mon_page_pack_result_fixture() {
    producer::MonPagePackResult result;
    result.page_id = 0;
    result.width = 256;
    result.height = 128;
    result.portraits = false;
    result.palette_count = 0;
    return result;
}

void mon_page_pack_restore_tests() {
    const auto run_restore = [](producer::Profile profile, bool expect_ready) {
        auto identity = producer::validate_profile(profile);
        PORTEMON_CHECK(identity);
        if (!identity)
            return;
        const producer::JobRef ref{"icon-page-zero", "mon-icon-page:0"};
        storage::GenerationStore store;
        auto committed = store.commit(producer::PreparedArtifact{
            ref,
            {},
            {producer::PreparedOutput{"assets/generated/mon/icons/0.g4im", packed("icon")}},
            producer::OperationResult{mon_page_pack_result_fixture()}});
        PORTEMON_CHECK(committed);
        if (!committed)
            return;
        storage::SnapshotCut cut;
        {
            auto frozen = store.freeze();
            cut.revision = frozen->revision;
            for (const auto& [_, entry] : frozen->entries)
                cut.entries.push_back(entry);
            for (const auto& [_, fact] : frozen->facts)
                cut.facts.push_back(*fact);
        }
        cut.identity = identity.value();
        auto archive = snapshot_buffer(std::move(cut));
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        auto host = std::make_shared<HeldRequestHostIo>();
        host->seed_file(profile.version_id + "/cache.zip", bytes_of(archive));
        producer::Producer producer(host);
        auto selected = producer.select(std::move(profile), std::nullopt,
                                        producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected);
        if (selected) {
            auto session = std::move(selected).value();
            await_hydrated(*session);
            const auto status = session->snapshot_status();
            PORTEMON_CHECK(status.state == (expect_ready ? producer::SnapshotState::clean
                                                         : producer::SnapshotState::failed));
            if (expect_ready) {
                auto restored_store = session->store();
                PORTEMON_CHECK(
                    restored_store->resolve_asset("assets/generated/mon/icons/0.g4im").has_value());
                const auto restored = session->lookup(ref);
                PORTEMON_CHECK(restored);
                if (restored) {
                    PORTEMON_CHECK(restored.value().state == "ready");
                    PORTEMON_CHECK(restored.value().metadata != nullptr);
                    if (restored.value().metadata != nullptr)
                        PORTEMON_CHECK(*restored.value().metadata ==
                                       producer::OperationResult{mon_page_pack_result_fixture()});
                }
            }
        }
        PORTEMON_CHECK(producer.shutdown());
    };

    producer::Profile matching;
    matching.version_id = "mon-icon-page-profile";
    matching.rom_sha1 = std::string(40, 'c');
    matching.lua_digest = "d" + std::string(64, '3');
    matching.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    producer::MonPagePackOperation icon_operation;
    icon_operation.portraits = false;
    icon_operation.archive_paths = {"a/0/0/1", {}};
    icon_operation.images = {"assets/generated/mon/icons/", ".g4im"};
    matching.families.push_back(
        producer::Family{"icon-page-zero", std::move(icon_operation), producer::JobSize::normal});
    run_restore(matching, true);

    producer::Profile mismatched = matching;
    mismatched.version_id = "mon-icon-page-profile-mismatch";
    mismatched.families[0].operation =
        producer::EmitBytes{source_buffer(std::as_bytes(std::span("unused", 6))),
                            producer::FileOutput{"data/generated/unused.bin"}};
    run_restore(std::move(mismatched), false);
}

producer::MonPagePackResult mon_portrait_pack_result_fixture() {
    producer::MonPagePackResult result;
    result.page_id = 1;
    result.width = 640;
    result.height = 320;
    result.portraits = true;
    result.palette_count = 3;
    return result;
}

void mon_portrait_pack_restore_tests() {
    const auto run_restore = [](producer::Profile profile, bool expect_ready) {
        auto identity = producer::validate_profile(profile);
        PORTEMON_CHECK(identity);
        if (!identity)
            return;
        const producer::JobRef ref{"portrait-page-one", "mon-portrait-page:1"};
        storage::GenerationStore store;
        auto committed = store.commit(producer::PreparedArtifact{
            ref,
            {},
            {producer::PreparedOutput{"assets/generated/mon/portraits/1.g4im", packed("portrait")},
             producer::PreparedOutput{"assets/generated/mon/portraits/1.indices.r8",
                                      packed("portrait-indices")},
             producer::PreparedOutput{"assets/generated/mon/portraits/1.palettes.rgb555",
                                      packed("portrait-palettes")}},
            producer::OperationResult{mon_portrait_pack_result_fixture()}});
        PORTEMON_CHECK(committed);
        if (!committed)
            return;
        storage::SnapshotCut cut;
        {
            auto frozen = store.freeze();
            cut.revision = frozen->revision;
            for (const auto& [_, entry] : frozen->entries)
                cut.entries.push_back(entry);
            for (const auto& [_, fact] : frozen->facts)
                cut.facts.push_back(*fact);
        }
        cut.identity = identity.value();
        auto archive = snapshot_buffer(std::move(cut));
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        auto host = std::make_shared<HeldRequestHostIo>();
        host->seed_file(profile.version_id + "/cache.zip", bytes_of(archive));
        producer::Producer producer(host);
        auto selected = producer.select(std::move(profile), std::nullopt,
                                        producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected);
        if (selected) {
            auto session = std::move(selected).value();
            await_hydrated(*session);
            const auto status = session->snapshot_status();
            PORTEMON_CHECK(status.state == (expect_ready ? producer::SnapshotState::clean
                                                         : producer::SnapshotState::failed));
            if (expect_ready) {
                auto restored_store = session->store();
                PORTEMON_CHECK(
                    restored_store->resolve_asset("assets/generated/mon/portraits/1.g4im")
                        .has_value());
                PORTEMON_CHECK(
                    restored_store->resolve_asset("assets/generated/mon/portraits/1.indices.r8")
                        .has_value());
                PORTEMON_CHECK(
                    restored_store
                        ->resolve_asset("assets/generated/mon/portraits/1.palettes.rgb555")
                        .has_value());
                const auto restored = session->lookup(ref);
                PORTEMON_CHECK(restored);
                if (restored) {
                    PORTEMON_CHECK(restored.value().state == "ready");
                    PORTEMON_CHECK(restored.value().metadata != nullptr);
                    if (restored.value().metadata != nullptr)
                        PORTEMON_CHECK(
                            *restored.value().metadata ==
                            producer::OperationResult{mon_portrait_pack_result_fixture()});
                }
            }
        }
        PORTEMON_CHECK(producer.shutdown());
    };

    producer::Profile matching;
    matching.version_id = "mon-portrait-page-profile";
    matching.rom_sha1 = std::string(40, 'c');
    matching.lua_digest = "d" + std::string(64, '3');
    matching.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    producer::MonPagePackOperation portrait_operation;
    portrait_operation.portraits = true;
    portrait_operation.archive_paths = {"a/0/0/9", "a/0/0/10"};
    portrait_operation.images = {"assets/generated/mon/portraits/", ".g4im"};
    portrait_operation.indices = {"assets/generated/mon/portraits/", ".indices.r8"};
    portrait_operation.palettes = {"assets/generated/mon/portraits/", ".palettes.rgb555"};
    matching.families.push_back(producer::Family{"portrait-page-one", std::move(portrait_operation),
                                                 producer::JobSize::normal});
    run_restore(matching, true);

    producer::Profile mismatched = matching;
    mismatched.version_id = "mon-portrait-page-profile-mismatch";
    mismatched.families[0].operation =
        producer::EmitBytes{source_buffer(std::as_bytes(std::span("unused", 6))),
                            producer::FileOutput{"data/generated/unused.bin"}};
    run_restore(std::move(mismatched), false);
}

void bundle_finalizer_session_tests() {
    const producer::JobRef leaf{"bundle.leaf", ""};
    const producer::JobRef root{"bundle.root", ""};
    const auto manifest_literal = [](std::string_view text) {
        auto table = std::make_shared<producer::LiteralValue::Table>();
        table->entries.push_back({producer::LiteralKey{std::string("schema")},
                                  producer::LiteralValue{std::string(text)}});
        return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(table))};
    };
    const auto marker_buffer = [] {
        return source_buffer(std::as_bytes(std::span("bundle-complete", 15)));
    };
    const auto make_finalize = [&](std::string_view text) {
        producer::BundleFinalize finalize;
        finalize.records.push_back(
            producer::BundleRecord{"manifest", false, manifest_literal(text), {}});
        finalize.records.push_back(producer::BundleRecord{"complete", true, {}, marker_buffer()});
        finalize.references = {"data/generated/bundle/leaf.bin"};
        return finalize;
    };
    const auto bundle_profile = [] {
        producer::Profile profile;
        profile.version_id = "bundle-finalizer";
        profile.rom_sha1 = std::string(40, 'd');
        profile.lua_digest = "d" + std::string(64, '4');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        profile.families = {
            producer::Family{
                "bundle.leaf",
                producer::EmitBytes{source_buffer(std::as_bytes(std::span("leaf-body", 9))),
                                    producer::FileOutput{"data/generated/bundle/leaf.bin"}},
                producer::JobSize::normal},
            producer::Family{
                "bundle.other",
                producer::EmitBytes{source_buffer(std::as_bytes(std::span("other-body", 10))),
                                    producer::FileOutput{"data/generated/bundle/other.bin"}},
                producer::JobSize::normal},
            producer::Family{
                "bundle.root",
                producer::EmitBundle{{{"complete", "data/generated/bundle/complete"},
                                      {"manifest", "data/generated/bundle/manifest.lua"}}},
                producer::JobSize::normal},
        };
        return profile;
    };
    {
        auto host = std::make_shared<RecordingHostIo>();
        producer::Producer producer(host);
        auto selected = producer.select(bundle_profile(), std::nullopt, producer::Mode::interactive,
                                        producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        const auto await_ready = [&session](const producer::Ticket& ticket) {
            auto observation = session->observe(ticket);
            eventually([&] {
                observation = session->observe(ticket);
                return !(observation.state == "pending");
            });
            return observation;
        };
        const auto request_root = [&session, &root](std::optional<producer::BundleFinalize> fin) {
            producer::JobDefinition definition;
            definition.ref = root;
            definition.depends = {{"bundle.leaf", ""}};
            definition.finalize = std::move(fin);
            return session->request(producer::RequestPlan{{root}, {definition}},
                                    producer::Urgency::required);
        };
        const auto root_absent = [&session, &root] {
            auto lookup = session->lookup(root);
            return lookup && lookup.value().state == "absent";
        };
        // The finalizer cannot be admitted before its dependency commits.
        PORTEMON_CHECK(!request_root(make_finalize("synthetic-bundle-v1")));
        PORTEMON_CHECK(root_absent());
        auto leaf_ticket =
            session->request(producer::RequestPlan{{leaf}, {producer::JobDefinition{leaf, {}}}},
                             producer::Urgency::required);
        PORTEMON_CHECK(leaf_ticket);
        if (leaf_ticket)
            PORTEMON_CHECK(await_ready(leaf_ticket.value()).state == "ready");
        {
            auto missing_role = make_finalize("synthetic-bundle-v1");
            missing_role.records.erase(missing_role.records.begin() + 1);
            PORTEMON_CHECK(!request_root(std::move(missing_role)));
            auto extra_role = make_finalize("synthetic-bundle-v1");
            extra_role.records.push_back(
                producer::BundleRecord{"extra", true, {}, marker_buffer()});
            PORTEMON_CHECK(!request_root(std::move(extra_role)));
            auto duplicate_role = make_finalize("synthetic-bundle-v1");
            duplicate_role.records[1].role = "manifest";
            PORTEMON_CHECK(!request_root(std::move(duplicate_role)));
            auto unsorted_refs = make_finalize("synthetic-bundle-v1");
            unsorted_refs.references = {"data/generated/bundle/leaf.bin",
                                        "data/generated/bundle/complete"};
            PORTEMON_CHECK(!request_root(std::move(unsorted_refs)));
            auto missing_ref = make_finalize("synthetic-bundle-v1");
            missing_ref.references = {"data/generated/bundle/missing.bin"};
            PORTEMON_CHECK(!request_root(std::move(missing_ref)));
            auto escaped_ref = make_finalize("synthetic-bundle-v1");
            escaped_ref.references = {"data/generated/../escape.lua"};
            PORTEMON_CHECK(!request_root(std::move(escaped_ref)));
            auto non_ascii = make_finalize("synthetic-bundle-v1");
            const std::array<std::byte, 5> non_ascii_bytes{
                std::byte{'m'}, std::byte{'a'}, std::byte{'r'}, std::byte{'k'}, std::byte{0x80}};
            non_ascii.records[1].bytes = source_buffer(non_ascii_bytes);
            PORTEMON_CHECK(!request_root(std::move(non_ascii)));
            auto oversized = make_finalize("synthetic-bundle-v1");
            const std::vector<std::byte> oversized_bytes(4097, std::byte{'a'});
            oversized.records[1].bytes = source_buffer(oversized_bytes);
            PORTEMON_CHECK(!request_root(std::move(oversized)));
            PORTEMON_CHECK(!request_root(std::nullopt));
            producer::JobDefinition leaf_with_finalize;
            leaf_with_finalize.ref = leaf;
            leaf_with_finalize.finalize = make_finalize("synthetic-bundle-v1");
            PORTEMON_CHECK(!session->request(producer::RequestPlan{{leaf}, {leaf_with_finalize}},
                                             producer::Urgency::required));
            PORTEMON_CHECK(root_absent());
        }
        auto finalize = make_finalize("synthetic-bundle-v1");
        auto root_ticket = request_root(finalize);
        PORTEMON_CHECK(root_ticket);
        if (root_ticket) {
            auto observation = await_ready(root_ticket.value());
            PORTEMON_CHECK(observation.state == "ready");
            const auto* digest =
                observation.metadata == nullptr
                    ? nullptr
                    : std::get_if<producer::BundleDefinitionResult>(observation.metadata.get());
            PORTEMON_CHECK(digest != nullptr);
            if (digest != nullptr)
                PORTEMON_CHECK(digest->definition_digest ==
                               producer::bundle_definition_digest({leaf}, finalize));
            auto lookup = session->lookup(root);
            PORTEMON_CHECK(lookup && lookup.value().fact.has_value());
            if (lookup && lookup.value().fact) {
                auto paths = lookup.value().fact->paths;
                std::sort(paths.begin(), paths.end());
                const std::vector<std::string> expected_paths{"data/generated/bundle/complete",
                                                              "data/generated/bundle/manifest.lua"};
                PORTEMON_CHECK(paths == expected_paths);
            }
            auto repeated = request_root(finalize);
            PORTEMON_CHECK(repeated);
            if (repeated)
                PORTEMON_CHECK(await_ready(repeated.value()).state == "ready");
            PORTEMON_CHECK(!request_root(make_finalize("synthetic-bundle-v2")));
            auto lookup_after_conflict = session->lookup(root);
            PORTEMON_CHECK(lookup_after_conflict && lookup_after_conflict.value().fact.has_value());
        }
        PORTEMON_CHECK(producer.shutdown());
    }
    {
        auto profile = bundle_profile();
        profile.version_id = "bundle-finalizer-restore";
        auto identity = producer::validate_profile(profile);
        PORTEMON_CHECK(identity);
        if (!identity)
            return;
        auto finalize = make_finalize("synthetic-bundle-v1");
        const std::string digest = producer::bundle_definition_digest({leaf}, finalize);
        storage::GenerationStore store;
        PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
            leaf,
            {},
            {producer::PreparedOutput{"data/generated/bundle/leaf.bin", packed("leaf-body")}},
            {}}));
        PORTEMON_CHECK(store.commit(producer::PreparedArtifact{
            root,
            {leaf},
            {producer::PreparedOutput{"data/generated/bundle/manifest.lua", packed("manifest")},
             producer::PreparedOutput{"data/generated/bundle/complete", packed("complete")}},
            producer::OperationResult{producer::BundleDefinitionResult{digest}}}));
        storage::SnapshotCut cut;
        {
            auto frozen = store.freeze();
            cut.revision = frozen->revision;
            for (const auto& [_, entry] : frozen->entries)
                cut.entries.push_back(entry);
            for (const auto& [_, fact] : frozen->facts)
                cut.facts.push_back(*fact);
        }
        cut.identity = identity.value();
        auto archive = snapshot_buffer(std::move(cut));
        PORTEMON_CHECK(archive != nullptr);
        if (archive == nullptr)
            return;
        auto host = std::make_shared<HeldRequestHostIo>();
        host->seed_file(profile.version_id + "/cache.zip", bytes_of(archive));
        producer::Producer producer(host);
        auto selected = producer.select(std::move(profile), std::nullopt,
                                        producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(selected);
        if (!selected) {
            PORTEMON_CHECK(producer.shutdown());
            return;
        }
        auto session = std::move(selected).value();
        await_hydrated(*session);
        auto restored = session->lookup(root);
        PORTEMON_CHECK(restored && restored.value().fact.has_value());
        producer::JobDefinition definition;
        definition.ref = root;
        definition.depends = {leaf};
        definition.finalize = make_finalize("synthetic-bundle-v2");
        PORTEMON_CHECK(!session->request(producer::RequestPlan{{root}, {definition}},
                                         producer::Urgency::required));
        definition.finalize = make_finalize("synthetic-bundle-v1");
        auto repeated = session->request(producer::RequestPlan{{root}, {definition}},
                                         producer::Urgency::required);
        PORTEMON_CHECK(repeated);
        if (repeated) {
            auto observation = session->observe(repeated.value());
            PORTEMON_CHECK(observation.state == "ready");
        }
        PORTEMON_CHECK(producer.shutdown());
    }
}

void held_ticket_lifetime_tests() {
    auto host = std::make_shared<RecordingHostIo>();
    producer::Producer producer(host);
    producer::Profile profile;
    profile.version_id = "held-ticket";
    profile.rom_sha1 = std::string(40, 'f');
    profile.lua_digest = "d" + std::string(64, '5');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families = {producer::Family{
        "held.root",
        producer::EmitBytes{source_buffer(std::as_bytes(std::span("held", std::size_t{4}))),
                            producer::FileOutput{"data/generated/held/root.bin"}},
        producer::JobSize::normal}};
    auto selected = producer.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto session = std::move(selected).value();
    await_hydrated(*session);
    const producer::JobRef root{"held.root", ""};
    const producer::RequestPlan plan{{root}, {producer::JobDefinition{root, {}}}};
    auto held = session->request(plan, producer::Urgency::required);
    PORTEMON_CHECK(held.has_value());
    if (!held) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto observation = session->observe(held.value());
    eventually([&] {
        observation = session->observe(held.value());
        return !(observation.state == "pending");
    });
    PORTEMON_CHECK(observation.state == "ready");
    // Far beyond the old 16384-entry history cap: every ticket here
    // is dropped immediately, only `held` stays alive.
    for (std::size_t index = 0; index < 17000; ++index) {
        auto dropped = session->request(plan, producer::Urgency::required);
        PORTEMON_CHECK(dropped.has_value());
    }
    observation = session->observe(held.value());
    PORTEMON_CHECK(observation.state == "ready");
    PORTEMON_CHECK(producer.shutdown());
    PORTEMON_CHECK(host->close_count == 1);
}

// Retirement releases resident-store ownership at settlement: a
// body a caller independently retained (an issued store reference)
// stays readable while the generation's unrelated resident bytes
// are released, and the producer's retired list never keeps the
// retired session shell alive once external holders drop it -
// A -> B with no C must not retain A throughout B.
void retired_store_release_tests() {
    auto host = std::make_shared<RecordingHostIo>();
    producer::Producer producer(host);
    const auto make_profile = [](const char* version) {
        producer::Profile profile;
        profile.version_id = version;
        profile.rom_sha1 = std::string(40, 'f');
        profile.lua_digest = "d" + std::string(64, '6');
        profile.asset_contract = producer::AssetContract{
            23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
        profile.families = {
            producer::Family{
                "held.root",
                producer::EmitBytes{source_buffer(std::as_bytes(std::span("held", std::size_t{4}))),
                                    producer::FileOutput{"data/generated/held/root.bin"}},
                producer::JobSize::normal},
            producer::Family{"held.other",
                             producer::EmitBytes{
                                 source_buffer(std::as_bytes(std::span("other!", std::size_t{6}))),
                                 producer::FileOutput{"data/generated/held/other.bin"}},
                             producer::JobSize::normal}};
        return profile;
    };
    auto selected = producer.select(make_profile("retire-a"), std::nullopt,
                                    producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto session_a = std::move(selected).value();
    await_hydrated(*session_a);
    const producer::JobRef root{"held.root", ""};
    const producer::JobRef other{"held.other", ""};
    auto ticket = session_a->request(
        producer::RequestPlan{
            {root, other}, {producer::JobDefinition{root, {}}, producer::JobDefinition{other, {}}}},
        producer::Urgency::required);
    PORTEMON_CHECK(ticket);
    if (ticket) {
        auto observation = session_a->observe(ticket.value());
        eventually([&] {
            observation = session_a->observe(ticket.value());
            return observation.state != "pending";
        });
        PORTEMON_CHECK(observation.state == "ready");
    }
    const auto before = session_a->statistics();
    PORTEMON_CHECK(before.committed_jobs == 2);
    PORTEMON_CHECK(before.resident_packed_bytes > 0);
    auto store_a = session_a->store();
    PORTEMON_CHECK(store_a != nullptr);
    auto reference = store_a->resolve_asset("data/generated/held/root.bin");
    PORTEMON_CHECK(reference.has_value());
    auto retired = session_a->retire();
    PORTEMON_CHECK(retired);
    if (retired) {
        PORTEMON_CHECK(session_a->barrier_status(retired.value()).state == "ready");
    }
    // Settlement proof exists: the session's own resident ownership
    // is released even though this caller still holds the session.
    // The unretained blob's charge is gone; the retained blob's
    // charge remains until the reference drops.
    const auto after = session_a->statistics();
    PORTEMON_CHECK(after.committed_jobs == 0);
    PORTEMON_CHECK(after.resident_packed_bytes < before.resident_packed_bytes);
    PORTEMON_CHECK(after.resident_packed_bytes > 0);
    // The independently retained body stays readable...
    if (reference) {
        PORTEMON_CHECK(reference->body.buffer != nullptr);
        PORTEMON_CHECK(reference->body.buffer->bytes().size() == 4);
    }
    // ...and dropping it releases the last resident charge.
    reference.reset();
    PORTEMON_CHECK(session_a->statistics().resident_packed_bytes == 0);
    // Selecting B retires A in the producer, whose retired list is
    // weak: dropping the caller's A handle frees the shell while B
    // is live, with no C selection required.
    std::weak_ptr<producer::Session> weak_a = session_a;
    auto selected_b = producer.select(make_profile("retire-b"), std::nullopt,
                                      producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(selected_b);
    session_a.reset();
    store_a.reset();
    PORTEMON_CHECK(weak_a.expired());
    PORTEMON_CHECK(producer.shutdown());
    PORTEMON_CHECK(host->close_count == 1);
}

// One admission of a large layered DAG (512 chained definitions in
// a single request) settles through the indexed admission,
// closure, and ticket paths: every layer commits exactly once and
// the incremental scheduler counters return to quiescence.
void large_layered_dag_admission_tests() {
    auto host = std::make_shared<RecordingHostIo>();
    producer::Producer producer(host);
    constexpr std::size_t layers = 512;
    producer::Profile profile;
    profile.version_id = "dag";
    profile.rom_sha1 = std::string(40, 'f');
    profile.lua_digest = "d" + std::string(64, '7');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    std::vector<producer::JobDefinition> definitions;
    for (std::size_t index = 0; index < layers; ++index) {
        const std::string family = "dag.f" + std::to_string(index);
        profile.families.push_back(producer::Family{
            family,
            producer::EmitBytes{
                source_buffer(std::as_bytes(std::span("x", std::size_t{1}))),
                producer::FileOutput{"data/generated/dag/" + std::to_string(index) + ".bin"}},
            producer::JobSize::normal});
        producer::JobDefinition definition;
        definition.ref = producer::JobRef{family, ""};
        if (index != 0)
            definition.depends = {producer::JobRef{"dag.f" + std::to_string(index - 1), ""}};
        definitions.push_back(std::move(definition));
    }
    auto selected = producer.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        static_cast<void>(producer.shutdown());
        return;
    }
    auto session = std::move(selected).value();
    await_hydrated(*session);
    const producer::JobRef tip{"dag.f" + std::to_string(layers - 1), ""};
    auto ticket =
        session->request(producer::RequestPlan{{tip}, definitions}, producer::Urgency::required);
    PORTEMON_CHECK(ticket);
    if (ticket) {
        auto observation = session->observe(ticket.value());
        eventually([&] {
            observation = session->observe(ticket.value());
            return observation.state != "pending";
        });
        PORTEMON_CHECK(observation.state == "ready");
    }
    const auto statistics = session->statistics();
    PORTEMON_CHECK(statistics.committed_jobs == layers);
    PORTEMON_CHECK(statistics.queued_jobs == 0);
    PORTEMON_CHECK(statistics.running_jobs == 0);
    PORTEMON_CHECK(producer.shutdown());
    PORTEMON_CHECK(host->close_count == 1);
}

// A job enqueued after its dependency already failed must settle
// failed in the scheduler instead of staying queued forever.
void scheduler_failed_dependency_enqueues_failed() {
    producer::Scheduler scheduler;
    const producer::JobRef dependency{"fixture.dep", ""};
    const producer::JobRef dependent{"fixture.dependent", ""};
    auto enrolled = scheduler.enqueue(
        {producer::ScheduledJob{producer::JobDefinition{dependency, {}},
                                producer::Urgency::required, producer::JobSize::normal}});
    PORTEMON_CHECK(enrolled);
    auto started = scheduler.admit(1);
    PORTEMON_CHECK(started.has_value());
    auto failed =
        scheduler.finish(dependency, Result<producer::PreparedArtifact>::failure(
                                         Error{ErrorCode::terminal, "fixture dependency failed"}));
    PORTEMON_CHECK(failed);
    auto late = scheduler.enqueue(
        {producer::ScheduledJob{producer::JobDefinition{dependent, {dependency}},
                                producer::Urgency::required, producer::JobSize::normal}});
    PORTEMON_CHECK(late);
    PORTEMON_CHECK(scheduler.statistics().queued == 0);
    PORTEMON_CHECK(!scheduler.admit(1).has_value());
}

// An existing snapshot that cannot be read (distinct from a missing
// one) must latch a snapshot failure and block flush, so the first
// save can never overwrite the unreadable good cache.
void snapshot_read_failure_blocks_flush() {
    auto host = std::make_shared<HeldRequestHostIo>();
    host->hold_owned_reads(true);
    producer::Producer owner(host);
    producer::Profile profile;
    profile.version_id = "snapshot-read-failure";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{source_bytes(), producer::FileOutput{"data/generated/lookup.bin"}},
        producer::JobSize::normal});
    auto selected = owner.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                 producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }
    const auto session = std::move(selected).value();
    const auto read = host->wait_for_request<producer::ReadOwned>(1);
    PORTEMON_CHECK(read.has_value());
    if (!read) {
        PORTEMON_CHECK(owner.shutdown());
        return;
    }
    host->complete_read_owned(read->first, read->second.owner,
                              Result<storage::ImmutableBuffer>::failure(
                                  Error{ErrorCode::io, "synthetic snapshot is unreadable"}));
    await_hydrated(*session);
    const auto snapshot = session->snapshot_status();
    PORTEMON_CHECK(snapshot.state == producer::SnapshotState::failed);
    PORTEMON_CHECK(snapshot.error.has_value() && snapshot.error->code == ErrorCode::io);
    PORTEMON_CHECK(!session->flush());
    PORTEMON_CHECK(owner.shutdown());
}

// An empty asset body must not produce an empty non-end stream
// chunk (the host writer rejects those, which would fail every
// later snapshot write).
void snapshot_cursor_skips_empty_bodies() {
    auto blob = storage::StoredBlob::pack(source_buffer({}));
    PORTEMON_CHECK(blob);
    if (!blob)
        return;
    storage::SnapshotCut cut;
    cut.entries.push_back(storage::StoreEntry{"data/generated/empty.bin", std::move(blob).value()});
    auto cursor = storage::SnapshotCursor::create(std::move(cut));
    PORTEMON_CHECK(cursor);
    if (!cursor)
        return;
    bool ended = false;
    for (int index = 0; index < 64 && !ended; ++index) {
        auto chunk = cursor.value()->next(4096);
        PORTEMON_CHECK(chunk);
        if (!chunk)
            break;
        PORTEMON_CHECK(chunk.value().end || !chunk.value().bytes.empty());
        ended = chunk.value().end;
    }
    PORTEMON_CHECK(ended);
}

void producer_session_tests() {
    scheduler_failed_dependency_enqueues_failed();
    snapshot_read_failure_blocks_flush();
    snapshot_cursor_skips_empty_bodies();
    held_ticket_lifetime_tests();
    retired_store_release_tests();
    large_layered_dag_admission_tests();
    bundle_finalizer_session_tests();
    dependency_job_handoff_tests();
    dependency_order_snapshot_restore_tests();
    field_cell_profile_restore_tests();
    mon_page_pack_restore_tests();
    mon_portrait_pack_restore_tests();
    lookup_during_hydration_returns_not_ready();
    set_loading_during_hydration_records_the_policy();
    source_permit_waits_for_retired_physical_users();
    retired_settlement_outlives_public_handles_tests();
    early_open_completion_retirement_tests();
    late_scope_root_against_failed_leaf_tests();
    scope_and_store_scaling_tests();
    source_cancellation_keeps_admission_until_the_read_lease_closes();
    managed_stage_cancellation_waits_for_ordered_physical_cleanup();

    {
        auto host = std::make_shared<OptionalIconFailureHostIo>();
        producer::Producer owner(host);
        auto icon = source_buffer(std::as_bytes(std::span("synthetic PNG", std::size_t{13})));
        auto ticket = producer::ProducerTestAccess::managed_icon_ticket(owner, std::move(icon));
        auto stage = ticket.stage_managed(producer::ManagedStagePaths{
            "managed/game.zip", "managed/game.stage", "managed/game.backup", "game.nds",
            "managed/icon.png", "managed/icon.stage", "managed/icon.backup"});
        PORTEMON_CHECK(stage);
        eventually([&] { return !(ticket.status().state != "staged"); });
        PORTEMON_CHECK(ticket.status().state == "staged");
        auto permit = owner.source_permit(ticket, nullptr);
        PORTEMON_CHECK(permit);
        if (permit) {
            auto committed = ticket.commit(std::move(permit.value()));
            PORTEMON_CHECK(committed);
        }
        eventually([&] { return !(ticket.status().state != "complete"); });
        const auto status = ticket.status();
        PORTEMON_CHECK(status.state == "complete");
        PORTEMON_CHECK(status.diagnostic.has_value());
        PORTEMON_CHECK(host->write_count() == 2);
        PORTEMON_CHECK(host->rotate_count() == 2);
        PORTEMON_CHECK(host->close_count() == 1);
        PORTEMON_CHECK(host->remove_count() == 1);
        PORTEMON_CHECK(host->removed_once("managed/icon.stage"));
        PORTEMON_CHECK(host->has_file("managed/game.zip"));
        PORTEMON_CHECK(!host->has_file("managed/icon.png"));
        PORTEMON_CHECK(owner.shutdown());
    }

    {
        auto corrupt_host = std::make_shared<CorruptManagedStageHostIo>();
        auto coordinator = std::make_shared<producer::HostIoCoordinator>(corrupt_host);
        auto state = std::make_shared<rom::SourceAdmissionState>();
        state->state = "verified";
        state->stage = "verified";
        rom::SourceOwner verified(new rom::VerifiedSource(source_bytes()));
        state->verified = rom::VerifiedCartridge{
            verified,
            rom::SourceDescriptor{"stage-fixture", "fixture-sha1", "nds", std::nullopt, "stage.nds",
                                  std::nullopt, 1},
            std::nullopt, std::nullopt};
        auto executor = std::make_shared<producer::JobExecutor>(1, 4);
        producer::SourceTicket ticket(
            state, corrupt_host, coordinator, std::make_shared<storage::ByteAccounting>(), 91,
            std::make_shared<producer::ImportPermitRevision>(), {}, executor);
        auto stage = ticket.stage_managed(producer::ManagedStagePaths{
            "managed/rom.zip", "managed/rom.stage", "managed/rom.backup", "game.nds", std::nullopt,
            std::nullopt, std::nullopt});
        PORTEMON_CHECK(stage);
        eventually([&] { return ticket.status().state == "failed"; });
        PORTEMON_CHECK(ticket.status().state == "failed");
        PORTEMON_CHECK(corrupt_host->close_count == 1);
        PORTEMON_CHECK(corrupt_host->remove_count == 1);
        PORTEMON_CHECK(corrupt_host->removed_path == "managed/rom.stage");
        PORTEMON_CHECK(corrupt_host->rotate_count == 0);
        coordinator->shutdown();
    }

    {
        auto failed_host = std::make_shared<FailedSourceReadHostIo>();
        producer::Producer failed_source_producer(failed_host);
        auto ticket = failed_source_producer.begin_source(producer::ExternalPath{"unused.nds"}, {},
                                                          std::nullopt, "read-error.nds", "nds",
                                                          std::nullopt);
        PORTEMON_CHECK(ticket);
        eventually([&] { return ticket && ticket.value().status().state == "failed"; });
        PORTEMON_CHECK(ticket && ticket.value().status().state == "failed");
        PORTEMON_CHECK(failed_host->close_count() == 1);
        auto stopped = failed_source_producer.shutdown();
        PORTEMON_CHECK(stopped);
    }

    {
        auto intake_host = std::make_shared<RecordingHostIo>();
        producer::HostIoCoordinator coordinator(intake_host);
        std::mutex mutex;
        std::condition_variable changed;
        bool routed = false;
        auto registered = coordinator.register_intake(88, [&](producer::IoCompletion completion) {
            const auto* read = std::get_if<producer::ReadOwnedCompletion>(&completion);
            std::lock_guard lock(mutex);
            routed = read != nullptr && std::get<producer::IntakeTicket>(read->owner).value == 88;
            changed.notify_one();
        });
        PORTEMON_CHECK(registered);
        auto submitted = intake_host->submit(
            intake_host->next_token(),
            producer::ReadOwned{producer::IntakeTicket{88}, "intake/source.nds"});
        PORTEMON_CHECK(submitted);
        {
            std::unique_lock lock(mutex);
            changed.wait_for(lock, std::chrono::seconds(1), [&] { return routed; });
        }
        PORTEMON_CHECK(routed);
        coordinator.unregister_intake(88);
    }

    {
        producer::Session independent_work(producer::GenerationIdentity{});
        producer::SessionTestAccess::independent_job_started(independent_work);
        auto retired_independent = independent_work.retire();
        PORTEMON_CHECK(retired_independent);
        auto independent_barrier = independent_work.quiesce();
        PORTEMON_CHECK(independent_barrier);
        if (independent_barrier) {
            PORTEMON_CHECK(independent_work.barrier_status(independent_barrier.value()).state ==
                           "ready");
        }
    }

    auto host = std::make_shared<ControlledHostIo>();
    producer::Producer owner(host);
    std::size_t source_drops = 0;
    rom::SourceOwner source(
        new rom::VerifiedSource(source_bytes()), [&source_drops](const rom::VerifiedSource* value) {
            ++source_drops;
            delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
        });
    const storage::ImmutableBuffer issued_source_bytes = source->bytes();

    auto selected_old = producer::ProducerTestAccess::select(owner, source);
    PORTEMON_CHECK(selected_old);
    if (!selected_old) {
        return;
    }
    auto old = std::move(selected_old).value();
    rom::SourceOwner blocked_task = source;
    rom::SourceOwner second_task = source;
    rom::SourceOwner physical_task_source = source;
    producer::SessionTestAccess::source_task_started(*old);

    auto retired = old->retire();
    PORTEMON_CHECK(retired);
    PORTEMON_CHECK(old->status().retired);
    auto forbidden_request = producer::SessionTestAccess::request(*old);
    PORTEMON_CHECK(!forbidden_request);
    PORTEMON_CHECK(!old->status().failed);
    auto quiesced = producer::SessionTestAccess::quiesce(*old);
    PORTEMON_CHECK(quiesced);
    if (retired && quiesced)
        PORTEMON_CHECK(retired.value().value() == quiesced.value());
    if (quiesced) {
        auto repeated_quiesce = producer::SessionTestAccess::quiesce(*old);
        PORTEMON_CHECK(repeated_quiesce);
        PORTEMON_CHECK(repeated_quiesce && repeated_quiesce.value() == quiesced.value());
        const auto pending_barrier =
            producer::SessionTestAccess::barrier_status(*old, quiesced.value());
        PORTEMON_CHECK(pending_barrier.state == "pending");
    }

    auto selected_new = producer::ProducerTestAccess::select(owner, source);
    PORTEMON_CHECK(selected_new);
    if (selected_new) {
        PORTEMON_CHECK(selected_new.value() != old);
        PORTEMON_CHECK(!selected_new.value()->status().retired);
        if (retired) {
            PORTEMON_CHECK(selected_new.value()->barrier_status(retired.value()).state == "failed");
        }
    }
    source.reset();
    producer::SessionTestAccess::source_task_finished(*old);
    physical_task_source.reset();
    if (quiesced) {
        const auto completed_barrier =
            producer::SessionTestAccess::barrier_status(*old, quiesced.value());
        PORTEMON_CHECK(completed_barrier.state == "ready");
    }
    old.reset();
    PORTEMON_CHECK(source_drops == 0);
    blocked_task.reset();
    second_task.reset();
    PORTEMON_CHECK(source_drops == 0);

    auto first_shutdown = owner.shutdown();
    auto second_shutdown = owner.shutdown();
    PORTEMON_CHECK(first_shutdown);
    PORTEMON_CHECK(second_shutdown);
    if (!first_shutdown || !second_shutdown) {
        return;
    }
    PORTEMON_CHECK(host->close_count == 1);
    if (selected_new) {
        selected_new.value().reset();
    }
    PORTEMON_CHECK(issued_source_bytes->bytes().size() == 1);
    PORTEMON_CHECK(issued_source_bytes->bytes()[0] == std::byte{0x42});
    PORTEMON_CHECK(source_drops == 1);

    std::size_t task_source_drops = 0;
    rom::SourceOwner task_source(
        new rom::VerifiedSource(source_bytes()),
        [&task_source_drops](const rom::VerifiedSource* value) {
            ++task_source_drops;
            delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
        });
    producer::Session active_session(task_source);
    const auto initial_statistics = active_session.statistics();
    PORTEMON_CHECK(initial_statistics.source_bytes == task_source->bytes()->capacity());
    PORTEMON_CHECK(initial_statistics.index_bytes == 0);
    PORTEMON_CHECK(initial_statistics.resident_packed_bytes == 0);
    PORTEMON_CHECK(initial_statistics.prepared_bytes == 0);
    PORTEMON_CHECK(initial_statistics.active_logical_bytes == 0);
    PORTEMON_CHECK(initial_statistics.snapshot_extra_bytes == 0);
    producer::Scheduler physical_scheduler;
    const producer::JobRef task_ref{"fixture.source-task", ""};
    std::vector<producer::ScheduledJob> source_job;
    source_job.push_back(producer::ScheduledJob{producer::JobDefinition{task_ref, {}},
                                                producer::Urgency::required,
                                                producer::JobSize::normal});
    auto source_admission = physical_scheduler.enqueue(std::move(source_job));
    PORTEMON_CHECK(source_admission);
    auto physical_start = physical_scheduler.admit(1);
    PORTEMON_CHECK(physical_start.has_value());
    PORTEMON_CHECK(physical_scheduler.statistics().occupied == 1);
    producer::SessionTestAccess::source_task_started(active_session);
    PORTEMON_CHECK(active_session.retire());
    auto physical_barrier = producer::SessionTestAccess::quiesce(active_session);
    PORTEMON_CHECK(physical_barrier);
    if (physical_barrier) {
        PORTEMON_CHECK(
            producer::SessionTestAccess::barrier_status(active_session, physical_barrier.value())
                .state != "ready");
    }
    auto early_shutdown = physical_scheduler.shutdown();
    PORTEMON_CHECK(!early_shutdown);
    auto task_result = Result<producer::PreparedArtifact>::success(
        producer::PreparedArtifact{task_ref, {}, {}, {}});
    PORTEMON_CHECK(physical_scheduler.finish(task_ref, std::move(task_result)));
    producer::SessionTestAccess::source_task_finished(active_session);
    task_source.reset();
    PORTEMON_CHECK(physical_scheduler.statistics().occupied == 0);
    if (physical_barrier) {
        PORTEMON_CHECK(
            producer::SessionTestAccess::barrier_status(active_session, physical_barrier.value())
                .state == "ready");
    }
    PORTEMON_CHECK(physical_scheduler.shutdown());
    PORTEMON_CHECK(task_source_drops == 1);

    auto composed_host = std::make_shared<RecordingHostIo>();
    producer::Producer composed(composed_host);
    producer::Profile profile;
    profile.version_id = "synthetic-version";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    const storage::ImmutableBuffer fixture_input = source_bytes();
    profile.families.push_back(producer::Family{
        "fixture.bytes",
        producer::EmitBytes{fixture_input, producer::FileOutput{"data/generated/fixture.bin"}},
        producer::JobSize::normal});

    auto selected = composed.select(std::move(profile), std::nullopt, producer::Mode::interactive,
                                    producer::Restore{});
    PORTEMON_CHECK(selected);
    if (!selected) {
        auto stopped = composed.shutdown();
        PORTEMON_CHECK(stopped);
        PORTEMON_CHECK(composed_host->close_count == 1);
        return;
    }

    auto session = std::move(selected).value();
    await_hydrated(*session);
    PORTEMON_CHECK(fixture_input->charged_capacity() == fixture_input->capacity());
    PORTEMON_CHECK(composed.accounting()->get(storage::ByteCategory::prepared) > 0);
    PORTEMON_CHECK(session->statistics().prepared_bytes > 0);
    auto live_store = session->store();
    const producer::JobRef emitted{"fixture.bytes", ""};
    producer::RequestPlan plan{{emitted}, {producer::JobDefinition{emitted, {}}}};
    auto ticket = session->request(std::move(plan), producer::Urgency::required);
    producer::ScopePlan scopes{{producer::ScopeRoots{"boot", {emitted}}}, {emitted}};
    PORTEMON_CHECK(session->seal_scopes(std::move(scopes)));
    PORTEMON_CHECK(!session->seal_scopes(producer::ScopePlan{}));
    PORTEMON_CHECK(ticket);
    if (ticket) {
        auto observation = session->observe(ticket.value());
        eventually([&] {
            observation = session->observe(ticket.value());
            return observation.state != "pending";
        });
        PORTEMON_CHECK(observation.state == "ready");
        auto committed_root =
            session->request(producer::RequestPlan{{emitted}, {}}, producer::Urgency::required);
        PORTEMON_CHECK(committed_root);
        if (committed_root)
            PORTEMON_CHECK(session->observe(committed_root.value()).state == "ready");
        PORTEMON_CHECK(live_store->resolve_asset("data/generated/fixture.bin").has_value());
        const auto lookup = session->lookup(emitted);
        PORTEMON_CHECK(lookup);
        if (lookup) {
            PORTEMON_CHECK(lookup.value().state == "ready");
            PORTEMON_CHECK(lookup.value().fact.has_value());
            if (lookup.value().fact) {
                PORTEMON_CHECK(lookup.value().fact->depends.empty());
                PORTEMON_CHECK(lookup.value().fact->paths ==
                               std::vector<std::string>{"data/generated/fixture.bin"});
            }
        }
        const auto scoped_status = session->status();
        PORTEMON_CHECK(scoped_status.scopes.sealed);
        PORTEMON_CHECK(scoped_status.scopes.milestones.size() == 1);
        if (scoped_status.scopes.milestones.size() == 1) {
            PORTEMON_CHECK(scoped_status.scopes.milestones[0].name == "boot");
            PORTEMON_CHECK(scoped_status.scopes.milestones[0].state == "ready");
        }
        PORTEMON_CHECK(scoped_status.scopes.complete == "ready");
        PORTEMON_CHECK(session->check_boot_source().state == "not_needed");
        PORTEMON_CHECK(session->record_first_play("boot"));
        PORTEMON_CHECK(session->status().first_play_recorded == "boot");
        const auto first_play_revision = session->snapshot_status().revision;
        PORTEMON_CHECK(session->record_first_play("boot"));
        PORTEMON_CHECK(session->snapshot_status().revision == first_play_revision);
        const producer::SessionStatistics statistics = session->statistics();
        const unsigned int processors = std::thread::hardware_concurrency();
        const std::uint64_t expected_workers = processors > 1 ? processors - 1U : 1U;
        PORTEMON_CHECK(statistics.worker_count == expected_workers);
        PORTEMON_CHECK(statistics.committed_jobs == 1);
        PORTEMON_CHECK(statistics.prepared_bytes == 0);
        PORTEMON_CHECK(statistics.resident_packed_bytes > 0);
    }

    auto flush = session->flush();
    PORTEMON_CHECK(flush);
    if (flush) {
        const auto status = session->snapshot_status();
        PORTEMON_CHECK(status.revision >= flush.value());
    }

    auto issued_store = session->store();
    const auto issued_reference = issued_store->resolve_asset("data/generated/fixture.bin");
    PORTEMON_CHECK(issued_reference.has_value());
    if (issued_reference) {
        PORTEMON_CHECK(issued_reference->source_id ==
                       "base:" + session->status().identity.generation_id);
        PORTEMON_CHECK(issued_reference->content_id == session->status().identity.generation_id +
                                                           std::string("\0", 1) +
                                                           "data/generated/fixture.bin");
    }

    auto composed_retired = session->retire();
    PORTEMON_CHECK(composed_retired);
    PORTEMON_CHECK(!issued_store->resolve_asset("data/generated/fixture.bin"));
    if (issued_reference)
        PORTEMON_CHECK(issued_reference->body.buffer->bytes().size() > 0);
    auto barrier = session->quiesce();
    PORTEMON_CHECK(barrier);
    if (barrier) {
        const auto barrier_status = session->barrier_status(barrier.value());
        PORTEMON_CHECK(barrier_status.state == "ready" || barrier_status.state == "pending");
    }
    auto shutdown = composed.shutdown();
    auto repeated_shutdown = composed.shutdown();
    PORTEMON_CHECK(shutdown);
    PORTEMON_CHECK(repeated_shutdown);
    PORTEMON_CHECK(composed_host->close_count == 1);

    auto source_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer source_producer(source_host);
    const std::string source_payload = binding_cartridge_bytes();
    constexpr std::string_view source_entry = "nested/game.nds";
    const auto payload_span =
        std::as_bytes(std::span(source_payload.data(), source_payload.size()));
    const auto archive = source_archive(source_payload, source_entry);
    producer::Profile source_profile;
    source_profile.version_id = "source-version";
    source_profile.rom_sha1 = codec::sha1_hex(payload_span);
    source_profile.lua_digest = "d" + std::string(64, '3');
    source_profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    auto source_selected =
        source_producer.select(std::move(source_profile),
                               producer::SourceBinding{producer::ExternalPathBinding{
                                   "synthetic.zip", std::string(source_entry)}},
                               producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(source_selected);
    if (source_selected) {
        const auto& source_session = source_selected.value();
        await_hydrated(*source_session);
        PORTEMON_CHECK(source_session->check_boot_source().state == "checking");
        auto open = source_host->wait_for_request<producer::OpenRead>(1);
        PORTEMON_CHECK(open.has_value());
        if (open) {
            source_host->complete_open(open->first, open->second.owner,
                                       Result<producer::ReadLease>::success(producer::ReadLease{
                                           101, static_cast<std::uint64_t>(archive.size())}));
            auto range = source_host->wait_for_request<producer::ReadRange>(1);
            PORTEMON_CHECK(range.has_value());
            if (range) {
                PORTEMON_CHECK(range->second.offset == 0);
                PORTEMON_CHECK(range->second.length == archive.size());
                source_host->complete_range(range->first, range->second.owner,
                                            source_buffer(archive));
                auto close = source_host->wait_for_request<producer::CloseRead>(1);
                PORTEMON_CHECK(close.has_value());
                if (close)
                    source_host->complete_close_read(close->first, close->second.owner);
            }
        }
        eventually([&] { return !(source_session->status().source.state == "checking"); });
        PORTEMON_CHECK(source_session->status().source.state == "ready");
        auto source_flush = source_session->flush();
        PORTEMON_CHECK(source_flush);
        PORTEMON_CHECK(source_producer.shutdown());
    } else {
        PORTEMON_CHECK(source_producer.shutdown());
    }
    PORTEMON_CHECK(source_host->close_count() == 1);

    auto controlled_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer controlled_producer(controlled_host);
    producer::Profile controlled_profile;
    controlled_profile.version_id = "controlled-version";
    controlled_profile.rom_sha1 = std::string(40, 'c');
    controlled_profile.lua_digest = "d" + std::string(64, '2');
    controlled_profile.asset_contract =
        producer::AssetContract{23, 1, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    auto controlled_selection = controlled_producer.select(
        std::move(controlled_profile),
        producer::SourceBinding{producer::ExternalPathBinding{"synthetic.nds", false}},
        producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(controlled_selection);
    if (!controlled_selection) {
        PORTEMON_CHECK(controlled_producer.shutdown());
        PORTEMON_CHECK(controlled_host->close_count() == 1);
        return;
    }

    const auto& controlled_session = controlled_selection.value();
    await_hydrated(*controlled_session);
    constexpr std::string_view canonical = "controlled-version/cache.zip";
    constexpr std::string_view stage = "controlled-version/cache.zip.new";
    constexpr std::string_view backup = "controlled-version/cache.zip.bak";
    const std::vector<std::byte> previous_archive{std::byte{0x31}, std::byte{0x32}};
    controlled_host->seed_file(std::string(canonical), previous_archive);

    const producer::SourceStatus source_check = controlled_session->check_boot_source();
    PORTEMON_CHECK(source_check.state == "checking");
    auto open_request = controlled_host->wait_for_request<producer::OpenRead>(1);
    PORTEMON_CHECK(open_request.has_value());

    const auto reads_before_flush = controlled_host->request_count<producer::ReadOwned>();
    auto first_flush = controlled_session->flush();
    PORTEMON_CHECK(first_flush);
    if (first_flush) {
        const auto first_status = controlled_session->snapshot_status();
        PORTEMON_CHECK(first_status.revision >= first_flush.value());
        PORTEMON_CHECK(first_status.state == producer::SnapshotState::writing ||
                       first_status.state == producer::SnapshotState::dirty ||
                       first_status.state == producer::SnapshotState::failed);
        auto failed_write = controlled_host->wait_for_request<producer::WriteOwned>(1);
        PORTEMON_CHECK(failed_write.has_value());
        PORTEMON_CHECK(controlled_session->statistics().snapshot_extra_bytes > 0);
        if (failed_write) {
            PORTEMON_CHECK(failed_write->second.relative_path == stage);
            PORTEMON_CHECK(failed_write->second.pacing.count() == 0);
            controlled_host->fail_write(failed_write->first, failed_write->second);
            const auto failed_status =
                await_snapshot_state(*controlled_session, producer::SnapshotState::failed);
            PORTEMON_CHECK(failed_status.state == producer::SnapshotState::failed);
            const auto retained_archive = controlled_host->file(std::string(canonical));
            PORTEMON_CHECK(retained_archive == previous_archive);

            auto retry = controlled_session->flush();
            PORTEMON_CHECK(retry);
            auto successful_write = controlled_host->wait_for_request<producer::WriteOwned>(2);
            PORTEMON_CHECK(successful_write.has_value());
            if (successful_write) {
                controlled_host->complete_write(successful_write->first, successful_write->second);
                auto rotation = controlled_host->wait_for_request<producer::RotateOwned>(1);
                PORTEMON_CHECK(rotation.has_value());
                if (rotation) {
                    PORTEMON_CHECK(rotation->second.canonical_path == canonical);
                    PORTEMON_CHECK(rotation->second.stage_path == stage);
                    PORTEMON_CHECK(rotation->second.backup_path == backup);
                    controlled_host->complete_rotate(rotation->first, rotation->second, true);
                }
            }
            if (retry) {
                auto durable = controlled_session->snapshot_status();
                eventually([&] {
                    durable = controlled_session->snapshot_status();
                    return !(durable.durable_revision != retry.value());
                });
                PORTEMON_CHECK(durable.durable_revision == retry.value());
                PORTEMON_CHECK(controlled_host->file(std::string(backup)) == previous_archive);
                const auto canonical_before_stale = controlled_host->file(std::string(canonical));
                PORTEMON_CHECK(canonical_before_stale.has_value());

                PORTEMON_CHECK(controlled_session->seal_scopes(producer::ScopePlan{{}, {}}));
                auto stale_flush = controlled_session->flush();
                PORTEMON_CHECK(stale_flush);
                auto stale_write = controlled_host->wait_for_request<producer::WriteOwned>(3);
                PORTEMON_CHECK(stale_write.has_value());
                const auto durable_before_retire =
                    controlled_session->snapshot_status().durable_revision;
                auto retired_controlled = controlled_session->retire();
                PORTEMON_CHECK(retired_controlled);
                if (stale_write) {
                    auto cancelled = controlled_host->cancelled();
                    eventually([&] {
                        cancelled = controlled_host->cancelled();
                        return std::find(cancelled.begin(), cancelled.end(), stale_write->first) !=
                               cancelled.end();
                    });
                    PORTEMON_CHECK(std::find(cancelled.begin(), cancelled.end(),
                                             stale_write->first) != cancelled.end());
                    controlled_host->complete_write(stale_write->first, stale_write->second);
                    PORTEMON_CHECK(controlled_host->request_count<producer::RotateOwned>() == 1);
                }
                PORTEMON_CHECK(controlled_host->file(std::string(canonical)) ==
                               canonical_before_stale);
                PORTEMON_CHECK(controlled_session->snapshot_status().durable_revision ==
                               durable_before_retire);
                PORTEMON_CHECK(controlled_host->request_count<producer::ReadOwned>() ==
                               reads_before_flush);

                auto controlled_barrier = controlled_session->quiesce();
                PORTEMON_CHECK(controlled_barrier);
                if (controlled_barrier && open_request) {
                    PORTEMON_CHECK(
                        controlled_session->barrier_status(controlled_barrier.value()).state ==
                        "pending");
                    const auto cancelled_requests = controlled_host->cancelled();
                    PORTEMON_CHECK(std::find(cancelled_requests.begin(), cancelled_requests.end(),
                                             open_request->first) != cancelled_requests.end());
                    controlled_host->complete_open(
                        open_request->first, open_request->second.owner,
                        Result<producer::ReadLease>::success(producer::ReadLease{9, 1}));
                    auto close_read = controlled_host->wait_for_request<producer::CloseRead>(1);
                    PORTEMON_CHECK(close_read.has_value());
                    if (close_read) {
                        controlled_host->complete_close_read(close_read->first,
                                                             close_read->second.owner);
                    }
                    auto close_status =
                        controlled_session->barrier_status(controlled_barrier.value());
                    eventually([&] {
                        close_status =
                            controlled_session->barrier_status(controlled_barrier.value());
                        return close_status.state == "ready";
                    });
                    PORTEMON_CHECK(close_status.state == "ready");
                    PORTEMON_CHECK(controlled_session->check_boot_source().state != "ready");
                }
                auto controlled_shutdown = controlled_producer.shutdown();
                PORTEMON_CHECK(controlled_shutdown);
                PORTEMON_CHECK(controlled_producer.shutdown());
                PORTEMON_CHECK(controlled_host->close_count() == 1);
            }
        }
    }
    PORTEMON_CHECK(controlled_host->request_count<producer::ReadOwned>() == reads_before_flush);

    auto restore_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer restore_producer(restore_host);
    producer::Profile restore = restore_profile();
    auto identity = producer::validate_profile(restore);
    PORTEMON_CHECK(identity);
    if (identity) {
        const auto restore_archive = snapshot_buffer(restore_cut(identity.value()));
        PORTEMON_CHECK(restore_archive != nullptr);
        const auto original_archive = bytes_of(restore_archive);
        restore_host->seed_file("restore-version/cache.zip", original_archive);

        auto original_selection = restore_producer.select(
            restore, std::nullopt, producer::Mode::interactive, producer::Restore{});
        PORTEMON_CHECK(original_selection);
        if (original_selection) {
            const auto& original_session = original_selection.value();
            await_hydrated(*original_session);
            PORTEMON_CHECK(original_session->check_boot_source().state == "not_needed");
            std::size_t unused_drops = 0;
            rom::SourceOwner unused(
                new rom::VerifiedSource(source_bytes()),
                [&unused_drops](const rom::VerifiedSource* value) {
                    ++unused_drops;
                    delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
                });
            const std::weak_ptr<const rom::VerifiedSource> unused_owner = unused;
            auto unused_result = original_session->offer_source(std::move(unused));
            PORTEMON_CHECK(unused_result);
            PORTEMON_CHECK(unused_result.state == "unused");
            PORTEMON_CHECK(unused_owner.expired());
            PORTEMON_CHECK(unused_drops == 1);
            PORTEMON_CHECK(original_session->check_boot_source().state == "not_needed");
            auto original_store = original_session->store();
            auto issued_borrower = original_store->resolve_asset("data/generated/restore/pre.bin");
            PORTEMON_CHECK(issued_borrower.has_value());

            const producer::JobRef prerequisite{"restore.prerequisite", ""};
            const producer::JobRef dependent{"restore.dependent", ""};
            const producer::JobRef unrelated{"restore.unrelated", ""};
            producer::Restore omission;
            omission.omit.push_back(prerequisite);
            auto omitted_selection = restore_producer.select(
                restore, std::nullopt, producer::Mode::interactive, std::move(omission));
            PORTEMON_CHECK(omitted_selection);
            PORTEMON_CHECK(restore_host->notifier_install_count() == 1);
            if (omitted_selection) {
                const auto& omitted_session = omitted_selection.value();
                await_hydrated(*omitted_session);
                const auto prerequisite_lookup = omitted_session->lookup(prerequisite);
                const auto dependent_lookup = omitted_session->lookup(dependent);
                const auto unrelated_lookup = omitted_session->lookup(unrelated);
                PORTEMON_CHECK(prerequisite_lookup);
                PORTEMON_CHECK(dependent_lookup);
                PORTEMON_CHECK(unrelated_lookup);
                if (prerequisite_lookup)
                    PORTEMON_CHECK(prerequisite_lookup.value().state == "absent");
                if (dependent_lookup)
                    PORTEMON_CHECK(dependent_lookup.value().state == "absent");
                if (unrelated_lookup)
                    PORTEMON_CHECK(unrelated_lookup.value().state == "ready");
                auto omitted_store = omitted_session->store();
                PORTEMON_CHECK(!omitted_store->resolve_asset("data/generated/restore/pre.bin"));
                PORTEMON_CHECK(!omitted_store->resolve_asset("data/generated/restore/dep.bin"));
                PORTEMON_CHECK(
                    omitted_store->resolve_asset("data/generated/restore/other.bin").has_value());
                const auto omitted_status = omitted_session->status();
                PORTEMON_CHECK(omitted_status.scopes.sealed);
                PORTEMON_CHECK(omitted_status.scopes.milestones.size() == 1);
                if (omitted_status.scopes.milestones.size() == 1)
                    PORTEMON_CHECK(omitted_status.scopes.milestones[0].state == "pending");
                PORTEMON_CHECK(omitted_status.scopes.complete == "pending");
                PORTEMON_CHECK(!omitted_status.first_play_recorded.has_value());
                PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") ==
                               std::optional<std::vector<std::byte>>(original_archive));
                if (issued_borrower) {
                    const auto retained = issued_borrower->body.buffer->bytes();
                    PORTEMON_CHECK(retained.size() > 0);
                }

                producer::RequestPlan rebuild{{dependent},
                                              {producer::JobDefinition{prerequisite, {}},
                                               producer::JobDefinition{dependent, {prerequisite}}}};
                auto rebuild_ticket =
                    omitted_session->request(std::move(rebuild), producer::Urgency::required);
                PORTEMON_CHECK(rebuild_ticket);
                if (rebuild_ticket) {
                    auto observation = omitted_session->observe(rebuild_ticket.value());
                    eventually([&] {
                        observation = omitted_session->observe(rebuild_ticket.value());
                        return observation.state != "pending";
                    });
                    PORTEMON_CHECK(observation.state == "ready");
                    const auto rebuilt_lookup = omitted_session->lookup(dependent);
                    PORTEMON_CHECK(rebuilt_lookup);
                    if (rebuilt_lookup)
                        PORTEMON_CHECK(rebuilt_lookup.value().state == "ready");
                    PORTEMON_CHECK(!omitted_session->status().first_play_recorded.has_value());
                    PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") ==
                                   std::optional<std::vector<std::byte>>(original_archive));
                    auto rebuilt_flush = omitted_session->flush();
                    PORTEMON_CHECK(rebuilt_flush);
                    auto write = restore_host->wait_for_request<producer::WriteOwned>(1);
                    PORTEMON_CHECK(write.has_value());
                    if (write) {
                        restore_host->complete_write(write->first, write->second);
                        auto rotation = restore_host->wait_for_request<producer::RotateOwned>(1);
                        PORTEMON_CHECK(rotation.has_value());
                        if (rotation)
                            restore_host->complete_rotate(rotation->first, rotation->second, true);
                        PORTEMON_CHECK(restore_host->file("restore-version/cache.zip") !=
                                       std::optional<std::vector<std::byte>>(original_archive));
                    }
                }
            }
        }
    }
    PORTEMON_CHECK(restore_producer.shutdown());

    auto offered_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer offered_producer(offered_host);
    producer::Profile offered_profile = restore_profile();
    const storage::ImmutableBuffer offered_bytes = source_bytes();
    offered_profile.version_id = "source-offer-live";
    offered_profile.rom_sha1 = codec::sha1_hex(offered_bytes->bytes());
    auto offered_selection = offered_producer.select(
        offered_profile, std::nullopt, producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(offered_selection);
    if (offered_selection) {
        const auto& offered_session = offered_selection.value();
        await_hydrated(*offered_session);
        std::size_t offered_drops = 0;
        rom::SourceOwner offered(
            new rom::VerifiedSource(offered_bytes),
            [&offered_drops](const rom::VerifiedSource* value) {
                ++offered_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> offered_owner = offered;
        auto offer_result = offered_session->offer_source(std::move(offered));
        PORTEMON_CHECK(offer_result);
        PORTEMON_CHECK(offer_result.state == "accepted");
        PORTEMON_CHECK(offered_session->status().source.state == "ready");
        PORTEMON_CHECK(!offered_owner.expired());
        PORTEMON_CHECK(offered_session->statistics().source_bytes == offered_bytes->capacity());
        if (const auto retained = offered_owner.lock())
            PORTEMON_CHECK(retained->bytes() == offered_bytes);
        PORTEMON_CHECK(offered_session->check_boot_source().state == "ready");
        PORTEMON_CHECK(offered_host->request_count<producer::OpenRead>() == 0);
        PORTEMON_CHECK(offered_producer.shutdown());
        PORTEMON_CHECK(offered_drops == 1);
    }

    auto wrong_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer wrong_producer(wrong_host);
    producer::Profile wrong_profile = restore_profile();
    wrong_profile.version_id = "source-offer-wrong";
    auto wrong_selection = wrong_producer.select(wrong_profile, std::nullopt,
                                                 producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(wrong_selection);
    if (wrong_selection) {
        const auto& wrong_session = wrong_selection.value();
        await_hydrated(*wrong_session);
        std::size_t wrong_drops = 0;
        const storage::ImmutableBuffer wrong_bytes =
            source_buffer(std::as_bytes(std::span("wrong", std::size_t{5})));
        rom::SourceOwner wrong(
            new rom::VerifiedSource(wrong_bytes), [&wrong_drops](const rom::VerifiedSource* value) {
                ++wrong_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> wrong_owner = wrong;
        auto rejected = wrong_session->offer_source(std::move(wrong));
        PORTEMON_CHECK(!rejected);
        PORTEMON_CHECK(rejected.state == "rejected");
        if (!rejected)
            PORTEMON_CHECK(rejected.error().code == ErrorCode::source_mismatch);
        PORTEMON_CHECK(wrong_session->status().source.state != "ready");
        PORTEMON_CHECK(wrong_owner.expired());
        PORTEMON_CHECK(wrong_drops == 1);
        PORTEMON_CHECK(wrong_producer.shutdown());
    }

    auto retired_host = std::make_shared<HeldRequestHostIo>();
    producer::Producer retired_producer(retired_host);
    producer::Profile retired_profile = restore_profile();
    retired_profile.version_id = "source-offer-retired";
    auto retired_selection = retired_producer.select(
        retired_profile, std::nullopt, producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(retired_selection);
    if (retired_selection) {
        const auto& retired_session = retired_selection.value();
        await_hydrated(*retired_session);
        PORTEMON_CHECK(retired_session->retire());
        const auto before_offer = retired_session->status();
        std::size_t retired_drops = 0;
        rom::SourceOwner late(
            new rom::VerifiedSource(source_bytes()),
            [&retired_drops](const rom::VerifiedSource* value) {
                ++retired_drops;
                delete value; // NOLINT(cppcoreguidelines-owning-memory): test owner deleter.
            });
        const std::weak_ptr<const rom::VerifiedSource> late_owner = late;
        auto retired_offer = retired_session->offer_source(std::move(late));
        PORTEMON_CHECK(!retired_offer);
        PORTEMON_CHECK(retired_offer.state == "rejected");
        if (!retired_offer)
            PORTEMON_CHECK(retired_offer.error().code == ErrorCode::closed);
        PORTEMON_CHECK(late_owner.expired());
        PORTEMON_CHECK(retired_drops == 1);
        PORTEMON_CHECK(retired_session->status().state == before_offer.state);
        PORTEMON_CHECK(retired_session->status().source.state == before_offer.source.state);
        PORTEMON_CHECK(retired_producer.shutdown());
    }

    auto hydration_host = std::make_shared<HeldRequestHostIo>();
    hydration_host->hold_owned_reads(true);
    producer::Producer hydration_producer(hydration_host);
    producer::Profile hydration_profile = restore_profile();
    hydration_profile.version_id = "pending-hydration-store";
    auto hydration_selection =
        hydration_producer.select(std::move(hydration_profile), std::nullopt,
                                  producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(hydration_selection);
    if (hydration_selection) {
        const auto& hydration_session = hydration_selection.value();
        auto hydration_read = hydration_host->wait_for_request<producer::ReadOwned>(1);
        PORTEMON_CHECK(hydration_read.has_value());
        PORTEMON_CHECK(hydration_session->store() == nullptr);
        if (hydration_read) {
            hydration_host->complete_read_owned(
                hydration_read->first, hydration_read->second.owner,
                Result<storage::ImmutableBuffer>::failure(
                    Error{ErrorCode::not_found, "synthetic snapshot is missing"}));
            await_hydrated(*hydration_session);
        }
        PORTEMON_CHECK(hydration_producer.shutdown());
    }

    auto rotation_host = std::make_shared<HeldRequestHostIo>();
    rotation_host->hold_rotate_submission(true);
    producer::Producer rotation_producer(rotation_host);
    producer::Profile rotation_profile = restore_profile();
    rotation_profile.version_id = "snapshot-rotation";
    auto rotation_selection =
        rotation_producer.select(std::move(rotation_profile), std::nullopt,
                                 producer::Mode::interactive, producer::Restore{});
    PORTEMON_CHECK(rotation_selection);
    if (rotation_selection) {
        const auto& rotation_session = rotation_selection.value();
        await_hydrated(*rotation_session);
        auto first_write_target = rotation_session->flush();
        PORTEMON_CHECK(first_write_target);
        auto first_write = rotation_host->wait_for_request<producer::WriteOwned>(1);
        PORTEMON_CHECK(first_write.has_value());
        if (first_write) {
            rotation_host->complete_write(first_write->first, first_write->second);
            auto first_rotation = rotation_host->wait_for_request<producer::RotateOwned>(1);
            PORTEMON_CHECK(first_rotation.has_value());
            PORTEMON_CHECK(rotation_host->wait_until_rotate_submission_blocked());
            auto repeated_flush = rotation_session->flush();
            PORTEMON_CHECK(repeated_flush);
            rotation_host->hold_rotate_submission(false);
            if (first_rotation)
                rotation_host->complete_rotate(first_rotation->first, first_rotation->second, true);
            const auto duplicate_write = rotation_host->wait_for_request<producer::WriteOwned>(2);
            PORTEMON_CHECK(!duplicate_write.has_value());
            if (duplicate_write)
                PORTEMON_CHECK(duplicate_write->second.relative_path ==
                               "snapshot-rotation/cache.zip.new");
            PORTEMON_CHECK(rotation_host->request_count<producer::WriteOwned>() == 1);
        }
        PORTEMON_CHECK(rotation_producer.shutdown());
    }

    {
        auto inventory_profile = restore_profile();
        auto checked_identity = producer::validate_profile(inventory_profile);
        PORTEMON_CHECK(checked_identity);
        if (checked_identity) {
            const producer::JobRef ref{"hgss.source_plan", ""};
            producer::SourceInventory inventory;
            inventory.map_ids = {2, 7};
            inventory.message_bank_ids = {13, 219};
            inventory.map_data_ids = {2, 7};
            inventory.cells = {{11, 0}, {11, 3}};
            inventory.cell_index = {{11,
                                     2,
                                     2,
                                     {{{11, 0}, 0, 0, 2, 0, 5, 4, false, std::nullopt},
                                      {{11, 3}, 1, 1, 7, 0, 9, 4, false, std::nullopt}},
                                     {}}};
            inventory.map_cells = {{2, {{11, 0}}}, {7, {{11, 3}}}};
            inventory.script_member_ids = {4, 9};
            inventory.script_members = {{4, {{0, "vanilla.hgss.scr_seq.0004.script_000"}}},
                                        {9, {{0, "vanilla.hgss.scr_seq.0009.script_000"}}}};
            inventory.skipped_script_member_ids = {5};
            inventory.audio_bank_ids = {1, 6};
            inventory.audio_sequences = {{3, std::string("MUS_TEST"), 1}, {8, std::nullopt, 6}};
            inventory.excluded_maps = {{12, "unsupported layout"}};
            storage::GenerationStore store;
            PORTEMON_CHECK(store.commit(
                producer::PreparedArtifact{ref, {}, {}, producer::OperationResult{inventory}}));
            storage::SnapshotCut cut;
            cut.identity = checked_identity.value();
            cut.store_owner = store.state_owner();
            auto inventory_archive = snapshot_buffer(std::move(cut));
            PORTEMON_CHECK(inventory_archive != nullptr);
            auto restored = storage::hydrate_candidate(inventory_archive, checked_identity.value());
            PORTEMON_CHECK(restored);
            if (restored) {
                const auto fact = restored.value().store.state_owner()->facts.find(ref);
                PORTEMON_CHECK(fact != restored.value().store.state_owner()->facts.end());
                if (fact != restored.value().store.state_owner()->facts.end()) {
                    auto decoded_inventory = fact->second->result();
                    PORTEMON_CHECK(decoded_inventory);
                    if (decoded_inventory)
                        PORTEMON_CHECK(std::get<producer::SourceInventory>(
                                           *decoded_inventory.value()) == inventory);
                }
            }
        }
    }
}

} // namespace portemon::runtime::tests
