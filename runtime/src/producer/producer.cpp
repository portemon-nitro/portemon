#include "runtime/src/producer/producer.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"
#include "runtime/src/producer/host.hpp"

#include <algorithm>
#include <array>
#include <condition_variable>
#include <cstddef>
#include <limits>
#include <map>
#include <mutex>
#include <span>
#include <thread>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {
namespace {

struct ManagedArchiveBytes final {
    storage::ImmutableBuffer prefix;
    storage::ImmutableBuffer source;
    storage::ImmutableBuffer suffix;
    std::uint64_t size;
};

Result<storage::ImmutableBuffer>
seal_bytes(std::span<const std::byte> bytes,
           const std::shared_ptr<storage::ByteAccounting>& accounting) {
    PORTEMON_TRY(builder, storage::BufferBuilder::create(bytes.size(), accounting,
                                                         storage::ByteCategory::prepared));
    PORTEMON_TRY(_, builder.append(bytes));
    return std::move(builder).seal();
}

Result<ManagedArchiveBytes>
make_managed_archive_bytes(storage::ImmutableBuffer source, const std::string& member_name,
                           const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (source == nullptr || source->size() > std::numeric_limits<std::uint32_t>::max())
        return Result<ManagedArchiveBytes>::failure(
            Error{ErrorCode::out_of_range, "managed NDS source exceeds Zip32 limits"});
    const auto source_bytes = source->bytes();
    const auto source_size = static_cast<std::uint32_t>(source_bytes.size());
    codec::ZipMember member{member_name, source_size, source_size, 0, codec::crc32(source_bytes)};
    std::vector<std::byte> prefix;
    codec::append_zip_local_header(prefix, member);
    std::vector<std::byte> suffix;
    const std::uint64_t central_offset = prefix.size() + source_size;
    if (central_offset > std::numeric_limits<std::uint32_t>::max())
        return Result<ManagedArchiveBytes>::failure(
            Error{ErrorCode::out_of_range, "managed ZIP exceeds Zip32 offset limits"});
    const std::size_t central_start = suffix.size();
    codec::append_zip_central_header(suffix, member, 0);
    const std::uint64_t central_size = suffix.size() - central_start;
    codec::append_zip_end_record(suffix, 1, static_cast<std::uint32_t>(central_size),
                                 static_cast<std::uint32_t>(central_offset));
    const std::uint64_t total_size = central_offset + suffix.size();
    if (total_size > std::numeric_limits<std::uint32_t>::max())
        return Result<ManagedArchiveBytes>::failure(
            Error{ErrorCode::out_of_range, "managed ZIP exceeds Zip32 size limits"});
    PORTEMON_TRY(prefix_buffer, seal_bytes(prefix, accounting));
    PORTEMON_TRY(suffix_buffer, seal_bytes(suffix, accounting));
    return Result<ManagedArchiveBytes>::success(ManagedArchiveBytes{
        std::move(prefix_buffer), std::move(source), std::move(suffix_buffer), total_size});
}

class ManagedArchiveStream final : public ByteStream {
  public:
    explicit ManagedArchiveStream(ManagedArchiveBytes archive) : archive_(std::move(archive)) {}

    Result<StreamChunk> next(std::size_t maximum_bytes) override {
        if (maximum_bytes == 0)
            return Result<StreamChunk>::failure(
                Error{ErrorCode::invalid_input, "managed archive stream limit is zero"});
        if (offset_ == archive_.size)
            return Result<StreamChunk>::success(StreamChunk{nullptr, {}, true});
        const std::array<storage::ImmutableBuffer, 3> parts = {archive_.prefix, archive_.source,
                                                               archive_.suffix};
        std::uint64_t part_start = 0;
        for (const auto& part : parts) {
            const std::uint64_t part_end = part_start + part->size();
            if (offset_ < part_end) {
                const std::size_t within = static_cast<std::size_t>(offset_ - part_start);
                const std::size_t length = static_cast<std::size_t>(
                    std::min<std::uint64_t>(part_end - offset_, maximum_bytes));
                const auto bytes = part->bytes().subspan(within, length);
                offset_ += length;
                return Result<StreamChunk>::success(
                    StreamChunk{part, bytes, offset_ == archive_.size});
            }
            part_start = part_end;
        }
        return Result<StreamChunk>::failure(
            Error{ErrorCode::terminal, "managed archive stream position is invalid"});
    }

  private:
    ManagedArchiveBytes archive_;
    std::uint64_t offset_ = 0;
};

class BufferStream final : public ByteStream {
  public:
    explicit BufferStream(storage::ImmutableBuffer bytes) : bytes_(std::move(bytes)) {}

    Result<StreamChunk> next(std::size_t maximum_bytes) override {
        if (maximum_bytes == 0 || bytes_ == nullptr)
            return Result<StreamChunk>::failure(
                Error{ErrorCode::invalid_input, "buffer stream input is invalid"});
        if (offset_ == bytes_->size())
            return Result<StreamChunk>::success(StreamChunk{nullptr, {}, true});
        const std::size_t length = std::min(maximum_bytes, bytes_->size() - offset_);
        const auto chunk = bytes_->bytes().subspan(offset_, length);
        offset_ += length;
        return Result<StreamChunk>::success(StreamChunk{bytes_, chunk, offset_ == bytes_->size()});
    }

  private:
    storage::ImmutableBuffer bytes_;
    std::size_t offset_ = 0;
};

void configure_icon_encoding(const std::shared_ptr<rom::SourceAdmissionState>& state,
                             const std::shared_ptr<HostIo>& host,
                             const std::shared_ptr<HostIoCoordinator>& coordinator,
                             std::uint64_t ticket) {
    std::weak_ptr<rom::SourceAdmissionState> weak_state = state;
    std::weak_ptr<HostIoCoordinator> weak_coordinator = coordinator;
    state->encode_icon = [weak_state, host, weak_coordinator,
                          ticket](storage::ImmutableBuffer rgba8) {
        auto finish = [weak_state, weak_coordinator, ticket](IoCompletion completion) {
            if (auto live_coordinator = weak_coordinator.lock())
                live_coordinator->unregister_intake(ticket);
            auto admission = weak_state.lock();
            if (!admission)
                return;
            auto* encoded = std::get_if<EncodeIconPngCompletion>(&completion);
            std::lock_guard lock(admission->mutex);
            if (admission->cancellation_requested) {
                admission->verified.reset();
                admission->state = "cancelled";
                admission->stage = "cancelled";
                admission->progress = 1.0;
            } else {
                if (encoded && encoded->result)
                    admission->icon_png = std::move(encoded->result).value();
                else if (encoded)
                    admission->icon_error = encoded->result.error();
                else
                    admission->icon_error =
                        Error{ErrorCode::terminal, "banner encoder completion is invalid"};
                admission->icon_ready = true;
                admission->state = "verified";
                admission->stage = "verified";
                admission->progress = 1.0;
            }
        };
        auto live_coordinator = weak_coordinator.lock();
        if (!live_coordinator) {
            if (auto current = weak_state.lock()) {
                std::lock_guard lock(current->mutex);
                current->icon_error = Error{ErrorCode::closed, "host coordinator is shut down"};
                current->icon_ready = true;
                current->state = "verified";
                current->stage = "verified";
                current->progress = 1.0;
            }
            return;
        }
        auto registered = live_coordinator->register_intake(ticket, std::move(finish));
        if (!registered) {
            if (auto current = weak_state.lock()) {
                std::lock_guard lock(current->mutex);
                current->icon_error = registered.error();
                current->icon_ready = true;
                current->state = "verified";
                current->stage = "verified";
                current->progress = 1.0;
            }
            return;
        }
        auto submitted =
            host->submit(host->next_token(), EncodeIconPng{IntakeTicket{ticket}, rgba8});
        if (!submitted) {
            live_coordinator->unregister_intake(ticket);
            if (auto current = weak_state.lock()) {
                std::lock_guard lock(current->mutex);
                if (current->cancellation_requested) {
                    current->verified.reset();
                    current->state = "cancelled";
                    current->stage = "cancelled";
                } else {
                    current->icon_error = submitted.error();
                    current->icon_ready = true;
                    current->state = "verified";
                    current->stage = "verified";
                }
                current->progress = 1.0;
            }
        }
    };
}

class LocatedSourceReader final : public std::enable_shared_from_this<LocatedSourceReader> {
  public:
    LocatedSourceReader(std::shared_ptr<HostIo> host,
                        const std::shared_ptr<HostIoCoordinator>& coordinator,
                        std::shared_ptr<JobExecutor> executor,
                        std::shared_ptr<storage::ByteAccounting> accounting,
                        std::shared_ptr<rom::SourceAdmissionState> state, std::uint64_t ticket,
                        SourceInput input, std::vector<rom::CartridgeVersion> catalog,
                        std::optional<std::string> expected_version_id, std::string display_name,
                        std::string format, std::optional<std::string> zip_entry)
        : host_(std::move(host)), coordinator_(coordinator), executor_(std::move(executor)),
          accounting_(std::move(accounting)), state_(std::move(state)), ticket_(ticket),
          input_(std::move(input)), catalog_(std::move(catalog)),
          expected_version_id_(std::move(expected_version_id)),
          display_name_(std::move(display_name)), format_(std::move(format)),
          zip_entry_(std::move(zip_entry)) {
        // start() moves input_ into the host request, so capture the
        // descriptor locator path here while the variant is intact.
        if (const auto* external = std::get_if<ExternalPath>(&input_))
            descriptor_path_ = external->path;
        else if (const auto* managed = std::get_if<ManagedArchive>(&input_))
            descriptor_path_ = managed->relative_path;
        else if (const auto* temporary = std::get_if<OwnedTemporary>(&input_))
            descriptor_path_ = temporary->relative_path;
    }

    void dispatch(IoCompletion completion) {
        if (auto* opened = std::get_if<OpenReadCompletion>(&completion)) {
            on_open(std::move(opened->result));
        } else if (auto* read = std::get_if<ReadIntoBuilderCompletion>(&completion)) {
            on_read(std::move(read->result));
        } else if (auto* closed = std::get_if<CloseReadCompletion>(&completion)) {
            on_close(closed->result);
        }
    }

    void request_cancel() noexcept {
        std::lock_guard lock(state_->mutex);
        if (state_->state == "reading" || state_->state == "verifying") {
            state_->cancellation_requested = true;
            state_->stage = "cancelling";
        }
    }

    Result<std::monostate> start() {
        auto submitted =
            host_->submit(host_->next_token(), OpenRead{IntakeTicket{ticket_}, std::move(input_)});
        if (!submitted)
            return Result<std::monostate>::failure(submitted.error());
        return Result<std::monostate>::success();
    }

  private:
    bool cancellation_requested() const {
        std::lock_guard lock(state_->mutex);
        return state_->cancellation_requested;
    }

    void finish_cancelled() {
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        std::lock_guard lock(state_->mutex);
        state_->verified.reset();
        state_->state = "cancelled";
        state_->stage = "cancelled";
        state_->progress = 1.0;
    }

    void set_progress(double progress) {
        std::lock_guard lock(state_->mutex);
        state_->progress = std::max(state_->progress, progress);
    }

    void finish_failure(Error error) {
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        std::lock_guard lock(state_->mutex);
        state_->error = std::move(error);
        state_->state = "failed";
        state_->stage = "failed";
        state_->progress = 1.0;
    }

    void close_after_failure(Error error) {
        pending_error_ = std::move(error);
        auto submitted =
            host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
        if (!submitted)
            finish_failure(std::move(pending_error_.value()));
    }

    void on_open(Result<ReadLease> result) {
        if (!result) {
            if (cancellation_requested())
                finish_cancelled();
            else
                finish_failure(result.error());
            return;
        }
        lease_id_ = result.value().id;
        size_ = result.value().size;
        if (cancellation_requested()) {
            close_for_cancel();
            return;
        }
        if (size_ > std::numeric_limits<std::uint32_t>::max() ||
            size_ > std::numeric_limits<std::size_t>::max()) {
            close_after_failure(Error{ErrorCode::out_of_range, "source input is too large"});
            return;
        }
        auto builder = storage::BufferBuilder::create(static_cast<std::size_t>(size_), accounting_,
                                                      storage::ByteCategory::source);
        if (!builder) {
            close_after_failure(builder.error());
            return;
        }
        builder_ = std::move(builder).value();
        auto resized = builder_->resize(static_cast<std::size_t>(size_));
        if (!resized) {
            close_after_failure(resized.error());
            return;
        }
        read_next();
    }

    void read_next() {
        if (cancellation_requested()) {
            close_for_cancel();
            return;
        }
        if (offset_ == size_) {
            auto submitted =
                host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
            if (!submitted)
                finish_failure(submitted.error());
            return;
        }
        constexpr std::size_t chunk_size = 128U * 1024U;
        const std::size_t length =
            static_cast<std::size_t>(std::min<std::uint64_t>(size_ - offset_, chunk_size));
        auto builder = std::move(*builder_);
        builder_.reset();
        auto submitted = host_->submit(host_->next_token(),
                                       ReadIntoBuilder{IntakeTicket{ticket_}, lease_id_, offset_,
                                                       std::move(builder),
                                                       static_cast<std::size_t>(offset_), length});
        if (!submitted)
            close_after_failure(submitted.error());
    }

    void on_read(Result<storage::BufferBuilder> result) {
        if (!result) {
            if (cancellation_requested())
                close_for_cancel();
            else
                close_after_failure(result.error());
            return;
        }
        builder_ = std::move(result).value();
        if (cancellation_requested()) {
            builder_.reset();
            close_for_cancel();
            return;
        }
        constexpr std::size_t chunk_size = 128U * 1024U;
        offset_ += std::min<std::uint64_t>(size_ - offset_, chunk_size);
        set_progress(size_ == 0 ? 0.8
                                : 0.8 * static_cast<double>(offset_) / static_cast<double>(size_));
        read_next();
    }

    void on_close(const Result<std::monostate>& result) {
        lease_id_ = 0;
        if (cancellation_requested()) {
            if (!result)
                finish_failure(result.error());
            else
                finish_cancelled();
            return;
        }
        if (pending_error_) {
            finish_failure(std::move(*pending_error_));
            return;
        }
        if (!result) {
            finish_failure(result.error());
            return;
        }
        auto sealed = std::move(*builder_).seal();
        builder_.reset();
        if (!sealed) {
            finish_failure(sealed.error());
            return;
        }
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        {
            std::lock_guard lock(state_->mutex);
            state_->state = "verifying";
            state_->stage = "verifying";
            state_->progress = std::max(state_->progress, 0.8);
        }
        auto submitted = executor_->submit_source_admission(
            state_, std::move(sealed).value(), std::move(catalog_), std::move(expected_version_id_),
            std::move(display_name_), std::move(format_), std::move(zip_entry_),
            std::move(descriptor_path_), accounting_);
        if (!submitted)
            finish_failure(submitted.error());
    }

    void close_for_cancel() {
        if (lease_id_ == 0) {
            finish_cancelled();
            return;
        }
        auto submitted =
            host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
        if (!submitted)
            finish_failure(submitted.error());
    }

    std::shared_ptr<HostIo> host_;
    std::weak_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<JobExecutor> executor_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    std::shared_ptr<rom::SourceAdmissionState> state_;
    const std::uint64_t ticket_;
    SourceInput input_;
    std::vector<rom::CartridgeVersion> catalog_;
    std::optional<std::string> expected_version_id_;
    std::string display_name_;
    std::string format_;
    std::optional<std::string> zip_entry_;
    std::optional<std::string> descriptor_path_;
    std::optional<storage::BufferBuilder> builder_;
    std::optional<Error> pending_error_;
    std::uint64_t lease_id_ = 0;
    std::uint64_t size_ = 0;
    std::uint64_t offset_ = 0;
};

class ManagedStageWork final : public std::enable_shared_from_this<ManagedStageWork> {
  public:
    ManagedStageWork(std::shared_ptr<HostIo> host, std::weak_ptr<HostIoCoordinator> coordinator,
                     std::shared_ptr<rom::SourceAdmissionState> state, std::uint64_t ticket,
                     ManagedStagePaths paths, storage::ImmutableBuffer source,
                     std::string member_name,
                     const std::shared_ptr<storage::ByteAccounting>& accounting)
        : host_(std::move(host)), coordinator_(std::move(coordinator)), state_(std::move(state)),
          ticket_(ticket), paths_(std::move(paths)), source_(std::move(source)),
          member_name_(std::move(member_name)), accounting_(accounting) {}

    // Runs on an executor coordinator thread (posted by
    // SourceTicket::stage_managed): building the ZIP header hashes
    // the whole ROM (CRC32), which must not happen on the main
    // thread that called stage_managed.
    void begin() {
        auto archive = make_managed_archive_bytes(source_, member_name_, accounting_);
        std::lock_guard lock(mutex_);
        if (!archive) {
            finish_failure(archive.error());
            return;
        }
        if (cancellation_requested_) {
            finish_cancelled();
            return;
        }
        archive_ = std::move(archive).value();
        source_.reset();
        phase_ = Phase::writing;
        auto stream = std::make_shared<ManagedArchiveStream>(archive_);
        auto submitted = host_->submit(host_->next_token(),
                                       WriteOwned{IntakeTicket{ticket_}, paths_.stage,
                                                  std::move(stream), std::chrono::milliseconds(0)});
        if (!submitted)
            finish_failure(submitted.error());
    }

    void set_registered() noexcept {
        std::lock_guard lock(mutex_);
        registered_ = true;
    }

    Result<std::monostate> request_cancel() {
        std::lock_guard lock(mutex_);
        if (phase_ == Phase::done)
            return Result<std::monostate>::success();
        cancellation_requested_ = true;
        if (phase_ != Phase::staged)
            return Result<std::monostate>::success();
        auto coordinator = coordinator_.lock();
        if (!coordinator)
            return Result<std::monostate>::failure(
                Error{ErrorCode::closed, "host coordinator is shut down"});
        auto registered = coordinator->register_intake(
            ticket_, [self = shared_from_this()](IoCompletion completion) {
                self->dispatch(std::move(completion));
            });
        if (!registered)
            return registered;
        registered_ = true;
        remove_stage(std::nullopt);
        return Result<std::monostate>::success();
    }

    void dispatch(IoCompletion completion) {
        std::lock_guard lock(mutex_);
        if (auto* written = std::get_if<WriteOwnedCompletion>(&completion)) {
            on_write(std::move(written->result));
        } else if (auto* opened = std::get_if<OpenReadCompletion>(&completion)) {
            on_open(std::move(opened->result));
        } else if (auto* read = std::get_if<ReadRangeCompletion>(&completion)) {
            on_read(std::move(read->result));
        } else if (auto* closed = std::get_if<CloseReadCompletion>(&completion)) {
            on_close(closed->result);
        } else if (auto* removed = std::get_if<RemoveOwnedCompletion>(&completion)) {
            on_remove(removed->result);
        }
    }

  private:
    enum class Phase : std::uint8_t {
        idle,
        writing,
        opening,
        reading,
        closing,
        removing,
        staged,
        done
    };

    bool expected_range(std::uint64_t offset, std::span<const std::byte> actual) const {
        if (offset > archive_.size || actual.size() > archive_.size - offset)
            return false;
        const std::array<storage::ImmutableBuffer, 3> parts = {archive_.prefix, archive_.source,
                                                               archive_.suffix};
        std::uint64_t part_start = 0;
        std::size_t actual_offset = 0;
        for (const auto& part : parts) {
            const std::uint64_t part_end = part_start + part->size();
            if (offset + actual_offset < part_end && actual_offset < actual.size()) {
                const std::uint64_t position = offset + actual_offset;
                const std::size_t within = static_cast<std::size_t>(position - part_start);
                const std::size_t length = static_cast<std::size_t>(
                    std::min<std::uint64_t>(part_end - position, actual.size() - actual_offset));
                if (!std::equal(actual.begin() + static_cast<std::ptrdiff_t>(actual_offset),
                                actual.begin() +
                                    static_cast<std::ptrdiff_t>(actual_offset + length),
                                part->bytes().begin() + static_cast<std::ptrdiff_t>(within)))
                    return false;
                actual_offset += length;
            }
            part_start = part_end;
        }
        return actual_offset == actual.size();
    }

    void finish_failure(Error error) {
        unregister_intake();
        archive_ = {};
        phase_ = Phase::done;
        std::lock_guard lock(state_->mutex);
        state_->error = std::move(error);
        state_->state = "failed";
        state_->stage = "failed";
        state_->progress = 1.0;
    }

    void on_write(Result<ClosedStage> result) {
        if (!result) {
            if (cancellation_requested_) {
                remove_stage(std::nullopt);
                return;
            }
            finish_failure(result.error());
            return;
        }
        if (result.value().relative_path != paths_.stage || result.value().size != archive_.size) {
            remove_stage(Error{ErrorCode::io, "managed stage size or path is inconsistent"});
            return;
        }
        if (cancellation_requested_) {
            remove_stage(std::nullopt);
            return;
        }
        phase_ = Phase::opening;
        auto submitted = host_->submit(
            host_->next_token(), OpenRead{IntakeTicket{ticket_}, OwnedTemporary{paths_.stage}});
        if (!submitted)
            remove_stage(submitted.error());
    }

    void on_open(Result<ReadLease> result) {
        if (!result) {
            remove_stage(cancellation_requested_ ? std::nullopt
                                                 : std::optional<Error>(result.error()));
            return;
        }
        lease_id_ = result.value().id;
        if (result.value().size != archive_.size) {
            close_with_error(Error{ErrorCode::io, "closed managed stage size changed"});
            return;
        }
        if (cancellation_requested_) {
            close_for_cancellation();
            return;
        }
        read_next();
    }

    void read_next() {
        if (offset_ == archive_.size) {
            close_for_success();
            return;
        }
        constexpr std::size_t chunk_size = 128U * 1024U;
        const std::size_t length =
            static_cast<std::size_t>(std::min<std::uint64_t>(archive_.size - offset_, chunk_size));
        phase_ = Phase::reading;
        auto submitted = host_->submit(
            host_->next_token(), ReadRange{IntakeTicket{ticket_}, lease_id_, offset_, length});
        if (!submitted)
            close_with_error(submitted.error());
    }

    void on_read(Result<storage::ImmutableBuffer> result) {
        if (cancellation_requested_) {
            close_for_cancellation();
            return;
        }
        if (!result) {
            close_with_error(result.error());
            return;
        }
        const auto bytes = result.value()->bytes();
        if (!expected_range(offset_, bytes)) {
            close_with_error(Error{ErrorCode::codec, "closed managed stage bytes do not verify"});
            return;
        }
        offset_ += bytes.size();
        {
            std::lock_guard lock(state_->mutex);
            state_->progress =
                std::max(state_->progress, 0.5 + 0.5 * static_cast<double>(offset_) /
                                                     static_cast<double>(archive_.size));
        }
        read_next();
    }

    void close_for_success() {
        phase_ = Phase::closing;
        auto submitted =
            host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
        if (!submitted)
            remove_stage(submitted.error());
    }

    void close_with_error(Error error) {
        pending_error_ = std::move(error);
        phase_ = Phase::closing;
        auto submitted =
            host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
        if (!submitted) {
            lease_id_ = 0;
            remove_stage(std::move(*pending_error_));
        }
    }

    void close_for_cancellation() {
        phase_ = Phase::closing;
        auto submitted =
            host_->submit(host_->next_token(), CloseRead{IntakeTicket{ticket_}, lease_id_});
        if (!submitted)
            remove_stage(submitted.error());
    }

    void on_close(const Result<std::monostate>& result) {
        lease_id_ = 0;
        if (!result && !pending_error_)
            pending_error_ = result.error();
        if (pending_error_ || cancellation_requested_) {
            auto error = std::move(pending_error_);
            pending_error_.reset();
            archive_ = {};
            remove_stage(std::move(error));
            return;
        }
        if (!result) {
            remove_stage(result.error());
            return;
        }
        archive_ = {};
        unregister_intake();
        phase_ = Phase::staged;
        std::lock_guard lock(state_->mutex);
        state_->state = "staged";
        state_->stage = "staged";
        state_->progress = 1.0;
    }

    void remove_stage(std::optional<Error> error) {
        if (lease_id_ != 0) {
            close_with_error(error.value_or(
                Error{ErrorCode::terminal, "managed stage cancellation closed its read lease"}));
            return;
        }
        if (error)
            pending_error_ = std::move(error);
        archive_ = {};
        phase_ = Phase::removing;
        auto submitted =
            host_->submit(host_->next_token(), RemoveOwned{IntakeTicket{ticket_}, paths_.stage});
        if (!submitted) {
            finish_failure(pending_error_.value_or(submitted.error()));
            pending_error_.reset();
        }
    }

    void on_remove(const Result<std::monostate>& result) {
        std::optional<Error> error = std::move(pending_error_);
        pending_error_.reset();
        if (!result) {
            if (error)
                error->context += "; stage cleanup failed: " + result.error().context;
            else
                error = result.error();
        }
        if (error) {
            finish_failure(std::move(*error));
            return;
        }
        if (cancellation_requested_) {
            finish_cancelled();
            return;
        }
        finish_failure(Error{ErrorCode::terminal, "managed stage cleanup failed"});
    }

    void finish_cancelled() {
        unregister_intake();
        archive_ = {};
        phase_ = Phase::done;
        std::lock_guard lock(state_->mutex);
        state_->verified.reset();
        state_->icon_png.reset();
        state_->state = "cancelled";
        state_->stage = "cancelled";
        state_->progress = 1.0;
    }

    void unregister_intake() {
        if (!registered_)
            return;
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        registered_ = false;
    }

    std::shared_ptr<HostIo> host_;
    std::weak_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<rom::SourceAdmissionState> state_;
    const std::uint64_t ticket_;
    ManagedStagePaths paths_;
    storage::ImmutableBuffer source_;
    std::string member_name_;
    std::shared_ptr<storage::ByteAccounting> accounting_;
    ManagedArchiveBytes archive_;
    std::optional<Error> pending_error_;
    std::uint64_t lease_id_ = 0;
    std::uint64_t offset_ = 0;
    std::mutex mutex_;
    Phase phase_ = Phase::idle;
    bool cancellation_requested_ = false;
    bool registered_ = false;
};

void fail_source_state(const std::shared_ptr<rom::SourceAdmissionState>& state, Error error);

class ManagedCommitWork final : public std::enable_shared_from_this<ManagedCommitWork> {
  public:
    ManagedCommitWork(std::shared_ptr<HostIo> host, std::weak_ptr<HostIoCoordinator> coordinator,
                      std::shared_ptr<rom::SourceAdmissionState> state, std::uint64_t ticket,
                      ManagedStagePaths paths, std::optional<storage::ImmutableBuffer> icon_png,
                      EpochPermit permit)
        : host_(std::move(host)), coordinator_(std::move(coordinator)), state_(std::move(state)),
          ticket_(ticket), paths_(std::move(paths)), icon_png_(std::move(icon_png)),
          permit_(std::move(permit)) {}

    Result<std::monostate> start() {
        auto submitted =
            host_->submit(host_->next_token(), RotateOwned{IntakeTicket{ticket_}, paths_.canonical,
                                                           paths_.stage, paths_.backup, permit_});
        if (!submitted)
            return Result<std::monostate>::failure(submitted.error());
        return Result<std::monostate>::success();
    }

    void abort(Error error) {
        pending_error_ = std::move(error);
        remove_stage();
    }

    void dispatch(IoCompletion completion) {
        if (auto* rotated = std::get_if<RotateOwnedCompletion>(&completion)) {
            on_rotate(std::move(rotated->result));
        } else if (auto* written = std::get_if<WriteOwnedCompletion>(&completion)) {
            on_icon_write(std::move(written->result));
        } else if (auto* removed = std::get_if<RemoveOwnedCompletion>(&completion)) {
            if (removing_icon_stage_)
                on_remove_icon(removed->result);
            else
                on_remove(removed->result);
        }
    }

  private:
    void on_rotate(Result<RotationResult> result) {
        if (rotating_icon_) {
            if (!result || !result.value().published) {
                icon_failure(result ? Error{ErrorCode::io, "managed icon was not published"}
                                    : result.error());
                remove_icon_stage();
            } else {
                finish_complete();
            }
            return;
        }
        if (!result || !result.value().published) {
            pending_error_ =
                result ? Error{ErrorCode::io, "managed archive was not published"} : result.error();
            remove_stage();
            return;
        }
        if (icon_png_ && paths_.icon && paths_.icon_stage && paths_.icon_backup) {
            auto stream = std::make_shared<BufferStream>(*icon_png_);
            auto submitted = host_->submit(
                host_->next_token(), WriteOwned{IntakeTicket{ticket_}, *paths_.icon_stage,
                                                std::move(stream), std::chrono::milliseconds(0)});
            if (!submitted) {
                icon_failure(submitted.error());
                finish_complete();
                return;
            }
            return;
        }
        finish_complete();
    }

    void on_icon_write(Result<ClosedStage> result) {
        if (!result || result.value().relative_path != *paths_.icon_stage ||
            result.value().size != (*icon_png_)->size()) {
            icon_failure(result ? Error{ErrorCode::io, "managed icon stage is inconsistent"}
                                : result.error());
            remove_icon_stage();
            return;
        }
        rotating_icon_ = true;
        auto submitted = host_->submit(
            host_->next_token(), RotateOwned{IntakeTicket{ticket_}, *paths_.icon,
                                             *paths_.icon_stage, *paths_.icon_backup, permit_});
        if (!submitted) {
            rotating_icon_ = false;
            icon_failure(submitted.error());
            remove_icon_stage();
        }
    }

    void icon_failure(Error error) {
        std::lock_guard lock(state_->mutex);
        state_->icon_error = std::move(error);
    }

    void finish_complete() {
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        std::lock_guard lock(state_->mutex);
        state_->state = "complete";
        state_->stage = "complete";
        state_->progress = 1.0;
    }

    void remove_icon_stage() {
        removing_icon_stage_ = true;
        auto submitted = host_->submit(host_->next_token(),
                                       RemoveOwned{IntakeTicket{ticket_}, *paths_.icon_stage});
        if (!submitted) {
            removing_icon_stage_ = false;
            finish_complete();
        }
    }

    void on_remove_icon(const Result<std::monostate>& result) {
        removing_icon_stage_ = false;
        if (!result)
            icon_failure(Error{ErrorCode::io,
                               "managed icon stage cleanup failed: " + result.error().context});
        finish_complete();
    }

    void on_remove(const Result<std::monostate>& result) {
        Error error = pending_error_.value_or(Error{ErrorCode::terminal, "managed commit failed"});
        pending_error_.reset();
        if (!result)
            error.context += "; stage cleanup failed: " + result.error().context;
        finish_failure(std::move(error));
    }

    void remove_stage() {
        auto submitted =
            host_->submit(host_->next_token(), RemoveOwned{IntakeTicket{ticket_}, paths_.stage});
        if (!submitted)
            finish_failure(std::move(pending_error_.value()));
    }

    void finish_failure(Error error) {
        if (auto coordinator = coordinator_.lock())
            coordinator->unregister_intake(ticket_);
        fail_source_state(state_, std::move(error));
    }

    std::shared_ptr<HostIo> host_;
    std::weak_ptr<HostIoCoordinator> coordinator_;
    std::shared_ptr<rom::SourceAdmissionState> state_;
    const std::uint64_t ticket_;
    ManagedStagePaths paths_;
    std::optional<storage::ImmutableBuffer> icon_png_;
    EpochPermit permit_;
    std::optional<Error> pending_error_;
    bool rotating_icon_ = false;
    bool removing_icon_stage_ = false;
};

bool safe_relative_path(const std::string& path) {
    if (path.empty() || path.front() == '/' || path.find('\\') != std::string::npos ||
        path.find('\0') != std::string::npos || path.find(':') != std::string::npos)
        return false;
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component(path.data() + start,
                                         (end == std::string::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string::npos)
            return true;
        start = end + 1;
    }
    return false;
}

void fail_source_state(const std::shared_ptr<rom::SourceAdmissionState>& state, Error error) {
    std::lock_guard lock(state->mutex);
    state->error = std::move(error);
    state->state = "failed";
    state->stage = "failed";
    state->progress = 1.0;
}

} // namespace

[[noreturn]] static void dispatch_fatal(const char* message) noexcept {
    std::fputs("portemon: host completion dispatch failed: ", stderr);
    std::fputs(message, stderr);
    std::fputc('\n', stderr);
    std::fflush(stderr);
    std::abort();
}

struct HostIoCoordinator::Impl final {
    explicit Impl(std::shared_ptr<HostIo> host_value) : host(std::move(host_value)) {
        host->set_completion_notifier([this] {
            {
                std::lock_guard lock(mutex);
                pending = true;
            }
            changed.notify_one();
        });
        worker = std::thread([this] { run(); });
    }

    void run() noexcept {
        for (;;) {
            bool stopping = false;
            {
                std::unique_lock lock(mutex);
                changed.wait(lock, [this] { return pending || stop_requested; });
                pending = false;
                stopping = stop_requested;
            }
            bool drained = false;
            std::vector<IoCompletion> completions;
            bool drained_any = false;
            try {
                completions = host->drain(64);
                drained_any = true;
                drained = completions.size() == 64;
            } catch (const std::bad_alloc&) {
                allocation_fatal();
            } catch (...) {
                drained_any = false;
            }
            if (drained_any) {
                for (auto& completion : completions) {
                    try {
                        dispatch(std::move(completion));
                    } catch (const std::bad_alloc&) {
                        allocation_fatal();
                    } catch (const std::exception& error) {
                        // A lost completion would strand its ticket
                        // forever; dispatch failures are fatal here
                        // rather than silently dropped.
                        dispatch_fatal(error.what());
                    } catch (...) {
                        dispatch_fatal("unknown exception");
                    }
                }
            }
            if (drained) {
                std::lock_guard lock(mutex);
                pending = true;
            } else if (stopping) {
                return;
            }
            if (drained)
                changed.notify_one();
        }
    }

    void dispatch(IoCompletion completion) {
        const OperationOwner owner =
            std::visit([](const auto& value) -> OperationOwner { return value.owner; }, completion);
        if (const auto* intake = std::get_if<IntakeTicket>(&owner)) {
            IntakeCompletion route;
            {
                std::lock_guard lock(mutex);
                const auto found = intakes.find(intake->value);
                if (found != intakes.end())
                    route = found->second;
            }
            if (route)
                route(std::move(completion));
            return;
        }
        const std::uint64_t epoch = std::get<SessionEpoch>(owner).value;
        std::shared_ptr<Session> session;
        {
            std::lock_guard lock(mutex);
            const auto found = sessions.find(epoch);
            if (found != sessions.end())
                session = found->second.lock();
        }
        if (session != nullptr)
            session->process_completion(std::move(completion));
    }

    std::shared_ptr<HostIo> host;
    std::mutex mutex;
    std::condition_variable changed;
    std::map<std::uint64_t, std::weak_ptr<Session>> sessions PORTEMON_GUARDED_BY(mutex);
    std::map<std::uint64_t, IntakeCompletion> intakes PORTEMON_GUARDED_BY(mutex);
    std::thread worker;
    bool pending PORTEMON_GUARDED_BY(mutex) = false;
    bool stop_requested PORTEMON_GUARDED_BY(mutex) = false;
};

HostIoCoordinator::HostIoCoordinator(std::shared_ptr<HostIo> host)
    : impl_(std::make_unique<Impl>(std::move(host))) {}

HostIoCoordinator::~HostIoCoordinator() { shutdown(); }

Result<std::monostate> HostIoCoordinator::register_session(std::uint64_t epoch,
                                                           std::weak_ptr<Session> session) {
    std::lock_guard lock(impl_->mutex);
    std::erase_if(impl_->sessions, [](const auto& entry) { return entry.second.expired(); });
    if (!impl_->sessions.emplace(epoch, std::move(session)).second)
        return Result<std::monostate>::failure(
            Error{ErrorCode::conflict, "session epoch is already registered"});
    return Result<std::monostate>::success();
}

Result<std::monostate> HostIoCoordinator::register_intake(std::uint64_t ticket,
                                                          IntakeCompletion completion) {
    if (!completion)
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "intake completion route is empty"});
    std::lock_guard lock(impl_->mutex);
    if (!impl_->intakes.emplace(ticket, std::move(completion)).second)
        return Result<std::monostate>::failure(
            Error{ErrorCode::conflict, "intake ticket is already registered"});
    return Result<std::monostate>::success();
}

void HostIoCoordinator::unregister_intake(std::uint64_t ticket) noexcept {
    std::lock_guard lock(impl_->mutex);
    impl_->intakes.erase(ticket);
}

void HostIoCoordinator::shutdown() noexcept {
    if (impl_ == nullptr)
        return;
    impl_->host->set_completion_notifier({});
    {
        std::lock_guard lock(impl_->mutex);
        // Intake routes capture their readers, and readers capture this
        // coordinator: dropping live registrations at shutdown breaks the
        // cycle for tickets abandoned mid-read. Dispatch copies its route
        // under the same lock before invoking it.
        impl_->intakes.clear();
        impl_->stop_requested = true;
    }
    impl_->changed.notify_all();
    if (impl_->worker.joinable() && impl_->worker.get_id() != std::this_thread::get_id())
        impl_->worker.join();
}

Producer::Producer(std::shared_ptr<HostIo> host)
    : host_(std::move(host)), coordinator_(std::make_shared<HostIoCoordinator>(host_)),
      accounting_(std::make_shared<storage::ByteAccounting>()),
      executor_(std::make_shared<JobExecutor>(
          std::max<std::size_t>(1, std::thread::hardware_concurrency() > 0
                                       ? std::thread::hardware_concurrency() - 1U
                                       : 1U),
          std::max<std::size_t>(1, std::thread::hardware_concurrency()) * 2U)) {}

Producer::~Producer() { static_cast<void>(shutdown()); }

SourceTicketStatus SourceTicket::status() const {
    if (state_ == nullptr)
        return SourceTicketStatus{
            "failed",     "failed",     "",
            1.0,          false,        Error{ErrorCode::source_state, "source ticket is invalid"},
            std::nullopt, std::nullopt, false,
            std::nullopt};
    std::lock_guard lock(state_->mutex);
    const bool can_cancel = !state_->cancellation_requested &&
                            (state_->state == "reading" || state_->state == "verifying" ||
                             state_->state == "encoding_icon" || state_->state == "verified" ||
                             state_->state == "staging" || state_->state == "staged");
    SourceTicketStatus result{state_->state,     state_->stage, state_->source_name,
                              state_->progress,  can_cancel,    state_->error,
                              std::nullopt,      std::nullopt,  state_->icon_png.has_value(),
                              state_->icon_error};
    if (state_->descriptor) {
        result.version_id = state_->descriptor->version_id;
        result.descriptor = state_->descriptor;
    }
    return result;
}

Result<std::monostate> SourceTicket::cancel() {
    if (state_ == nullptr)
        return Result<std::monostate>::failure(
            Error{ErrorCode::source_state, "source ticket is invalid"});
    bool pending = false;
    bool managed_stage = false;
    bool first_cancellation = false;
    {
        std::lock_guard lock(state_->mutex);
        if (state_->state == "complete" || state_->state == "failed" ||
            state_->state == "cancelled")
            return Result<std::monostate>::success();
        if (state_->state == "committing")
            return Result<std::monostate>::failure(
                Error{ErrorCode::source_state, "managed source promotion cannot be cancelled"});
        managed_stage = state_->state == "staging" || state_->state == "staged" ||
                        state_->state == "cancelling";
        if (state_->cancellation_requested && !managed_stage)
            return Result<std::monostate>::success();
        first_cancellation = !state_->cancellation_requested;
        state_->cancellation_requested = true;
        state_->stage = "cancelling";
        pending = state_->state == "reading" || state_->state == "verifying" ||
                  state_->state == "encoding_icon";
        if (managed_stage)
            state_->state = "cancelling";
        if (!pending) {
            if (!managed_stage) {
                state_->verified.reset();
                state_->state = "cancelled";
                state_->stage = "cancelled";
                state_->progress = 1.0;
            }
        }
    }
    if (first_cancellation && permit_revision_ != nullptr) {
        std::uint64_t current = permit_revision_->value.load(std::memory_order_acquire);
        while (current != std::numeric_limits<std::uint64_t>::max() &&
               !permit_revision_->value.compare_exchange_weak(
                   current, current + 1, std::memory_order_acq_rel, std::memory_order_acquire)) {
        }
    }
    if (managed_stage) {
        if (!managed_cancel_)
            return Result<std::monostate>::failure(
                Error{ErrorCode::source_state, "managed stage cancellation is unavailable"});
        managed_icon_png_.reset();
        auto cancelled = managed_cancel_();
        if (!cancelled)
            return cancelled;
    } else if (pending && cancel_) {
        cancel_();
    }
    return Result<std::monostate>::success();
}

Result<SourceIcon> SourceTicket::take_icon() {
    if (state_ == nullptr)
        return Result<SourceIcon>::failure(
            Error{ErrorCode::source_state, "source ticket is invalid"});
    std::lock_guard lock(state_->mutex);
    if (state_->icon_taken)
        return Result<SourceIcon>::failure(
            Error{ErrorCode::source_consumed, "source icon was already transferred"});
    if (!state_->icon_ready || (state_->state != "verified" && state_->state != "complete"))
        return Result<SourceIcon>::failure(
            Error{ErrorCode::source_state, "source icon is not ready"});
    state_->icon_taken = true;
    SourceIcon result{state_->icon_png, state_->icon_error};
    return Result<SourceIcon>::success(std::move(result));
}

Result<rom::VerifiedCartridge> SourceTicket::take_source() {
    if (state_ == nullptr)
        return Result<rom::VerifiedCartridge>::failure(
            Error{ErrorCode::source_state, "source ticket is invalid"});
    std::lock_guard lock(state_->mutex);
    if (state_->taken || !state_->verified)
        return Result<rom::VerifiedCartridge>::failure(
            Error{ErrorCode::source_consumed, "verified source ownership was already transferred"});
    if (state_->state != "verified" && state_->state != "complete") {
        if (state_->error)
            return Result<rom::VerifiedCartridge>::failure(*state_->error);
        return Result<rom::VerifiedCartridge>::failure(
            Error{ErrorCode::source_state, "source ticket is not verified"});
    }
    rom::VerifiedCartridge result = std::move(*state_->verified);
    state_->verified.reset();
    state_->taken = true;
    state_->state = "complete";
    state_->stage = "complete";
    state_->progress = 1.0;
    return Result<rom::VerifiedCartridge>::success(std::move(result));
}

Result<std::monostate> SourceTicket::stage_managed(ManagedStagePaths paths) {
    if (state_ == nullptr || host_ == nullptr || coordinator_ == nullptr || ticket_ == 0)
        return Result<std::monostate>::failure(
            Error{ErrorCode::source_state, "source ticket cannot stage a managed archive"});
    if (!safe_relative_path(paths.canonical) || !safe_relative_path(paths.stage) ||
        !safe_relative_path(paths.backup) || !safe_relative_path(paths.member) ||
        paths.canonical == paths.stage || paths.canonical == paths.backup ||
        paths.stage == paths.backup || (paths.icon.has_value() != paths.icon_stage.has_value()) ||
        (paths.icon.has_value() != paths.icon_backup.has_value()) ||
        (paths.icon &&
         (!safe_relative_path(*paths.icon) || !safe_relative_path(*paths.icon_stage) ||
          !safe_relative_path(*paths.icon_backup) || *paths.icon == *paths.icon_stage ||
          *paths.icon == *paths.icon_backup || *paths.icon_stage == *paths.icon_backup)))
        return Result<std::monostate>::failure(
            Error{ErrorCode::invalid_input, "managed source paths are invalid"});
    rom::SourceOwner source;
    {
        std::lock_guard lock(state_->mutex);
        if (state_->state != "verified" || !state_->verified)
            return Result<std::monostate>::failure(
                Error{ErrorCode::source_state, "managed staging requires a verified source"});
        if (state_->verified->descriptor.kind == "managed_archive")
            return Result<std::monostate>::failure(
                Error{ErrorCode::source_state, "source ticket is already managed"});
        source = state_->verified->source;
        managed_icon_png_ = state_->icon_png;
        state_->state = "staging";
        state_->stage = "staging";
        state_->progress = 0.5;
    }
    if (executor_ == nullptr) {
        auto error = Error{ErrorCode::source_state, "managed staging requires an executor"};
        fail_source_state(state_, error);
        return Result<std::monostate>::failure(error);
    }
    stage_paths_ = paths;
    const std::string member_name = paths.member;
    auto work =
        std::make_shared<ManagedStageWork>(host_, coordinator_, state_, ticket_, std::move(paths),
                                           source->bytes(), member_name, accounting_);
    auto registered = coordinator_->register_intake(
        ticket_, [work](IoCompletion completion) { work->dispatch(std::move(completion)); });
    if (!registered) {
        fail_source_state(state_, registered.error());
        return registered;
    }
    work->set_registered();
    managed_cancel_ = [work] { return work->request_cancel(); };
    auto posted = executor_->post([work] { work->begin(); });
    if (!posted) {
        coordinator_->unregister_intake(ticket_);
        managed_cancel_ = {};
        fail_source_state(state_, posted.error());
        return posted;
    }
    return Result<std::monostate>::success();
}

Result<std::monostate> SourceTicket::commit(ImportPermit permit) {
    if (state_ == nullptr || host_ == nullptr || coordinator_ == nullptr || ticket_ == 0 ||
        !stage_paths_ || permit.consumed_ || permit.state_ != state_ || permit.ticket_ != ticket_ ||
        permit.authority_ != permit_revision_ || permit.authority_ == nullptr ||
        permit.authority_->value.load(std::memory_order_acquire) != permit.revision_ ||
        !permit.host_permit_.admit())
        return Result<std::monostate>::failure(
            Error{ErrorCode::stale_permit, "managed import permit is invalid or stale"});
    {
        std::lock_guard lock(state_->mutex);
        if (state_->state != "staged")
            return Result<std::monostate>::failure(
                Error{ErrorCode::source_state, "managed commit requires a staged source"});
        state_->state = "committing";
        state_->stage = "committing";
    }
    managed_cancel_ = {};
    permit.consumed_ = true;
    auto work =
        std::make_shared<ManagedCommitWork>(host_, coordinator_, state_, ticket_, *stage_paths_,
                                            managed_icon_png_, std::move(permit.host_permit_));
    auto registered = coordinator_->register_intake(
        ticket_, [work](IoCompletion completion) { work->dispatch(std::move(completion)); });
    if (!registered) {
        fail_source_state(state_, registered.error());
        return registered;
    }
    auto started = work->start();
    if (!started) {
        work->abort(started.error());
        return started;
    }
    return Result<std::monostate>::success();
}

InspectionTicketStatus InspectionTicket::status() const {
    if (state_ == nullptr)
        return InspectionTicketStatus{
            "failed", Error{ErrorCode::source_state, "inspection ticket is invalid"}};
    std::lock_guard lock(state_->mutex);
    return InspectionTicketStatus{state_->state, state_->error};
}

bool InspectionTicket::cancel() {
    if (state_ == nullptr || !cancel_)
        return false;
    return cancel_();
}

Result<rom::SourceInspectionResult> InspectionTicket::take() {
    if (state_ == nullptr)
        return Result<rom::SourceInspectionResult>::failure(
            Error{ErrorCode::source_state, "inspection ticket is invalid"});
    std::lock_guard lock(state_->mutex);
    if (state_->taken || state_->state == "complete")
        return Result<rom::SourceInspectionResult>::failure(
            Error{ErrorCode::source_consumed, "inspection result was already transferred"});
    if (state_->state != "ready" || !state_->result) {
        if (state_->error)
            return Result<rom::SourceInspectionResult>::failure(*state_->error);
        return Result<rom::SourceInspectionResult>::failure(
            Error{ErrorCode::source_state, "inspection result is not ready"});
    }
    rom::SourceInspectionResult result = std::move(*state_->result);
    state_->result.reset();
    state_->taken = true;
    state_->state = "complete";
    return Result<rom::SourceInspectionResult>::success(std::move(result));
}

Result<SourceTicket> Producer::begin_source(storage::ImmutableBuffer bytes,
                                            std::vector<rom::CartridgeVersion> catalog,
                                            std::optional<std::string> expected_version_id,
                                            std::string display_name, std::string format,
                                            std::optional<std::string> zip_entry) {
    if (stopped_)
        return Result<SourceTicket>::failure(Error{ErrorCode::closed, "producer is shut down"});
    if (auto current = live_source_admission_.lock()) {
        std::lock_guard lock(current->mutex);
        if (current->state != "complete" && current->state != "failed" &&
            current->state != "cancelled")
            return Result<SourceTicket>::failure(
                Error{ErrorCode::source_busy, "another source admission is still live"});
    }
    if (next_intake_ticket_ == 0 ||
        next_intake_ticket_ == std::numeric_limits<std::uint64_t>::max())
        return Result<SourceTicket>::failure(
            Error{ErrorCode::overflow, "intake ticket identity is exhausted"});
    const std::uint64_t ticket = next_intake_ticket_++;
    auto state = std::make_shared<rom::SourceAdmissionState>();
    state->state = "verifying";
    state->stage = "verifying";
    state->source_name = display_name;
    configure_icon_encoding(state, host_, coordinator_, ticket);
    auto submitted = executor_->submit_source_admission(
        state, std::move(bytes), std::move(catalog), std::move(expected_version_id),
        std::move(display_name), std::move(format), std::move(zip_entry), std::nullopt,
        accounting_);
    if (!submitted)
        return Result<SourceTicket>::failure(submitted.error());
    invalidate_import_permits();
    live_source_admission_ = state;
    return Result<SourceTicket>::success(SourceTicket(std::move(state), host_, coordinator_,
                                                      accounting_, ticket, permit_revision_, {},
                                                      executor_));
}

Result<SourceTicket> Producer::begin_source(SourceInput input,
                                            std::vector<rom::CartridgeVersion> catalog,
                                            std::optional<std::string> expected_version_id,
                                            std::string display_name, std::string format,
                                            std::optional<std::string> zip_entry) {
    if (stopped_)
        return Result<SourceTicket>::failure(Error{ErrorCode::closed, "producer is shut down"});
    if (auto current = live_source_admission_.lock()) {
        std::lock_guard lock(current->mutex);
        if (current->state != "complete" && current->state != "failed" &&
            current->state != "cancelled")
            return Result<SourceTicket>::failure(
                Error{ErrorCode::source_busy, "another source admission is still live"});
    }
    if (display_name.empty() || (format != "nds" && format != "zip") ||
        (format == "nds" && zip_entry))
        return Result<SourceTicket>::failure(
            Error{ErrorCode::invalid_input, "located source selection is malformed"});
    if (next_intake_ticket_ == 0 ||
        next_intake_ticket_ == std::numeric_limits<std::uint64_t>::max())
        return Result<SourceTicket>::failure(
            Error{ErrorCode::overflow, "intake ticket identity is exhausted"});
    auto state = std::make_shared<rom::SourceAdmissionState>();
    state->state = "reading";
    state->stage = "reading";
    state->source_name = display_name;
    const std::uint64_t ticket = next_intake_ticket_++;
    configure_icon_encoding(state, host_, coordinator_, ticket);
    auto reader = std::make_shared<LocatedSourceReader>(
        host_, coordinator_, executor_, accounting_, state, ticket, std::move(input),
        std::move(catalog), std::move(expected_version_id), std::move(display_name),
        std::move(format), std::move(zip_entry));
    auto registered = coordinator_->register_intake(
        ticket, [reader](IoCompletion completion) { reader->dispatch(std::move(completion)); });
    if (!registered)
        return Result<SourceTicket>::failure(registered.error());
    auto started = reader->start();
    if (!started) {
        coordinator_->unregister_intake(ticket);
        return Result<SourceTicket>::failure(started.error());
    }
    invalidate_import_permits();
    live_source_admission_ = state;
    return Result<SourceTicket>::success(SourceTicket(
        std::move(state), host_, coordinator_, accounting_, ticket, permit_revision_,
        [reader] { reader->request_cancel(); }, executor_));
}

Result<ImportPermit> Producer::source_permit(const SourceTicket& ticket, const Barrier* barrier) {
    auto live = live_source_admission_.lock();
    if (stopped_ || ticket.state_ == nullptr || live == nullptr || live != ticket.state_ ||
        ticket.permit_revision_ != permit_revision_ ||
        permit_revision_->value.load(std::memory_order_acquire) ==
            std::numeric_limits<std::uint64_t>::max())
        return Result<ImportPermit>::failure(
            Error{ErrorCode::stale_permit, "source ticket is not current"});
    {
        std::lock_guard lock(ticket.state_->mutex);
        if (ticket.state_->state != "staged")
            return Result<ImportPermit>::failure(
                Error{ErrorCode::source_state, "import permit requires a staged source"});
    }
    // Reap settled retired sessions first: the permit answers
    // whether every session this producer ever selected has
    // settled, independently of which selection retired last. A
    // retained retired session that has not settled blocks the
    // permit; settled ones are dropped by the reaper.
    std::vector<Barrier> settled_retired_barriers;
    std::vector<std::shared_ptr<Session>> settled_retired_sessions;
    for (const RetiredSession& retired : retired_sessions_) {
        if (retired.session->barrier_status(retired.barrier).state == "ready") {
            settled_retired_barriers.push_back(retired.barrier);
            settled_retired_sessions.push_back(retired.session);
        }
    }
    reap_settled_retired_sessions();
    if (!retired_sessions_.empty())
        return Result<ImportPermit>::failure(
            Error{ErrorCode::source_state, "retired source users have not settled"});
    std::erase_if(sessions_, [&settled_retired_sessions](const auto& weak_session) {
        auto session = weak_session.lock();
        return session == nullptr ||
               std::any_of(settled_retired_sessions.begin(), settled_retired_sessions.end(),
                           [&session](const std::shared_ptr<Session>& settled) {
                               return settled == session;
                           });
    });
    if (barrier != nullptr) {
        const bool settled_barrier =
            std::any_of(settled_retired_barriers.begin(), settled_retired_barriers.end(),
                        [barrier](const Barrier& settled) { return settled == *barrier; }) ||
            std::any_of(sessions_.begin(), sessions_.end(), [barrier](const auto& weak_session) {
                auto session = weak_session.lock();
                return session != nullptr && session->barrier_status(*barrier).state == "ready";
            });
        if (!settled_barrier) {
            if (sessions_.empty() && settled_retired_barriers.empty())
                return Result<ImportPermit>::failure(Error{
                    ErrorCode::invalid_input, "source barrier does not belong to this producer"});
            return Result<ImportPermit>::failure(
                Error{ErrorCode::source_state, "source publication barrier is not ready"});
        }
    } else if (!sessions_.empty()) {
        return Result<ImportPermit>::failure(
            Error{ErrorCode::source_state, "source publication requires one settled barrier"});
    }
    EpochPermit host_permit;
    import_permits_.push_back(host_permit);
    const std::uint64_t revision = permit_revision_->value.load(std::memory_order_acquire);
    return Result<ImportPermit>::success(ImportPermit(ticket.state_, ticket.ticket_, revision,
                                                      permit_revision_, std::move(host_permit)));
}

Result<InspectionTicket> Producer::inspect_source(rom::SourceOwner source,
                                                  rom::SourceInspectionQuery query) {
    if (stopped_)
        return Result<InspectionTicket>::failure(Error{ErrorCode::closed, "producer is shut down"});
    if (source == nullptr)
        return Result<InspectionTicket>::failure(
            Error{ErrorCode::invalid_input, "source inspection requires a verified source"});
    auto state = std::make_shared<rom::SourceInspectionState>();
    auto submitted = executor_->submit_source_inspection(state, std::move(source), std::move(query),
                                                         accounting_);
    if (!submitted)
        return Result<InspectionTicket>::failure(submitted.error());
    std::weak_ptr<JobExecutor> executor = executor_;
    std::weak_ptr<rom::SourceInspectionState> inspection = state;
    auto cancel = [executor = std::move(executor), inspection = std::move(inspection)] {
        auto owner = executor.lock();
        auto state = inspection.lock();
        return owner != nullptr && state != nullptr && owner->cancel_source_inspection(state);
    };
    return Result<InspectionTicket>::success(InspectionTicket(std::move(state), std::move(cancel)));
}

Result<std::shared_ptr<Session>>
Producer::select(Profile profile, std::optional<SourceBinding> binding, Mode mode, Restore restore,
                 std::shared_ptr<storage::ByteAccounting> accounting) {
    if (stopped_) {
        return Result<std::shared_ptr<Session>>::failure(
            Error{ErrorCode::closed, "producer is shut down"});
    }
    PORTEMON_TRY(identity, validate_profile(profile));
    std::sort(restore.omit.begin(), restore.omit.end());
    if (std::adjacent_find(restore.omit.begin(), restore.omit.end()) != restore.omit.end())
        return Result<std::shared_ptr<Session>>::failure(
            Error{ErrorCode::invalid_input, "restore omission list repeats a job"});
    for (const JobRef& ref : restore.omit) {
        const auto family =
            std::find_if(profile.families.begin(), profile.families.end(),
                         [&ref](const Family& candidate) { return candidate.name == ref.family; });
        // Omissions validate exactly like admission: canonical decode
        // plus the operation's selector validation, so a scoped forced
        // rebuild of a selector-bearing root and its own leaves works
        // while malformed selectors stay rejected.
        auto selector_input =
            family != profile.families.end()
                ? selector_input_value(ref)
                : Result<InputValue>::failure(Error{
                      ErrorCode::invalid_input, "restore omission references an unknown family"});
        if (family == profile.families.end() || !selector_input ||
            !validate_selector(family->operation, selector_input.value()))
            return Result<std::shared_ptr<Session>>::failure(
                Error{ErrorCode::invalid_input, "restore omission references an invalid job"});
    }
    if (binding) {
        if (const auto* managed = std::get_if<ManagedArchiveBinding>(&*binding)) {
            if (managed->relative_path.empty() || managed->zip_entry.empty() ||
                managed->rom_sha1 != identity.rom_sha1)
                return Result<std::shared_ptr<Session>>::failure(
                    Error{ErrorCode::invalid_input, "managed source binding is invalid"});
        } else {
            const auto& external = std::get<ExternalPathBinding>(*binding);
            if (external.path.empty() ||
                (std::holds_alternative<bool>(external.zip_entry) &&
                 std::get<bool>(external.zip_entry)) ||
                (std::holds_alternative<std::string>(external.zip_entry) &&
                 std::get<std::string>(external.zip_entry).empty()))
                return Result<std::shared_ptr<Session>>::failure(
                    Error{ErrorCode::invalid_input, "external source binding is invalid"});
        }
    }
    if (accounting == nullptr)
        accounting = std::make_shared<storage::ByteAccounting>();
    if (next_session_epoch_ == std::numeric_limits<std::uint64_t>::max())
        return Result<std::shared_ptr<Session>>::failure(
            Error{ErrorCode::overflow, "producer session epoch exhausted"});
    for (Family& family : profile.families) {
        if (auto* emit_bytes = std::get_if<EmitBytes>(&family.operation);
            emit_bytes != nullptr &&
            !emit_bytes->bytes->ensure_charge(accounting, storage::ByteCategory::prepared)) {
            return Result<std::shared_ptr<Session>>::failure(
                Error{ErrorCode::overflow, "profile byte accounting overflow"});
        }
    }
    reap_settled_retired_sessions();
    const std::uint64_t epoch = next_session_epoch_++;
    auto next = std::make_shared<Session>(host_, std::move(profile), std::move(identity),
                                          std::move(binding), accounting, executor_, mode,
                                          std::move(restore), epoch);
    auto registered = coordinator_->register_session(epoch, next);
    if (!registered)
        return Result<std::shared_ptr<Session>>::failure(registered.error());
    if (active_ != nullptr) {
        auto retired = active_->retire();
        if (!retired)
            return Result<std::shared_ptr<Session>>::failure(retired.error());
        auto retained = retain_retired_session(active_, std::move(retired).value());
        if (!retained)
            return Result<std::shared_ptr<Session>>::failure(retained.error());
    }
    invalidate_import_permits();
    next->start_hydration();
    active_ = std::move(next);
    sessions_.push_back(active_);
    accounting_ = std::move(accounting);
    return Result<std::shared_ptr<Session>>::success(active_);
}

Result<std::monostate> Producer::retain_retired_session(std::shared_ptr<Session> session,
                                                        Barrier barrier) {
    if (session->barrier_status(barrier).state == "ready")
        return Result<std::monostate>::success();
    retired_sessions_.push_back(RetiredSession{std::move(session), barrier});
    return Result<std::monostate>::success();
}

void Producer::reap_settled_retired_sessions() {
    std::erase_if(retired_sessions_, [](const RetiredSession& retired) {
        return retired.session->barrier_status(retired.barrier).state == "ready";
    });
}

void Producer::invalidate_import_permits() noexcept {
    std::uint64_t current = permit_revision_->value.load(std::memory_order_acquire);
    while (current != std::numeric_limits<std::uint64_t>::max() &&
           !permit_revision_->value.compare_exchange_weak(
               current, current + 1, std::memory_order_acq_rel, std::memory_order_acquire)) {
    }
    for (EpochPermit& permit : import_permits_)
        permit.revoke();
    import_permits_.clear();
}

Result<std::monostate> Producer::shutdown() {
    if (stopped_)
        return Result<std::monostate>::success();
    std::shared_ptr<Session> active = active_;
    if (active_ != nullptr) {
        auto retired = active_->retire();
        if (!retired)
            return Result<std::monostate>::failure(retired.error());
        auto retained = retain_retired_session(active_, std::move(retired).value());
        if (!retained)
            return Result<std::monostate>::failure(retained.error());
    }
    executor_->shutdown();
    auto closed = host_->close();
    coordinator_->shutdown();
    if (!closed)
        return closed;
    active_.reset();
    stopped_ = true;
    return Result<std::monostate>::success();
}

} // namespace portemon::runtime::producer
