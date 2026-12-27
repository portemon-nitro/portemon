// One owned worker performs LÖVE file/image work and confines save writes.
#include "runtime/src/bridge/host_io.hpp"

#include "runtime/src/bridge/lua_module.hpp"
#include "runtime/src/storage/buffer.hpp"

#include "common/Object.h"
#include "modules/filesystem/File.h"
#include "modules/filesystem/FileData.h"
#include "modules/filesystem/Filesystem.h"
#include "modules/image/Image.h"
#include "modules/image/ImageData.h"

#include <algorithm>
#include <array>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <deque>
#include <filesystem>
#include <fstream>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <type_traits>
#include <utility>
#include <variant>

namespace portemon::runtime::producer {

class DroppedFileCapability final {
  public:
    explicit DroppedFileCapability(love::filesystem::File* file)
        : file_(file, love::Acquire::RETAIN) {}

    [[nodiscard]] love::filesystem::File* file() const noexcept { return file_.get(); }

  private:
    love::StrongRef<love::filesystem::File> file_;
};

} // namespace portemon::runtime::producer

namespace portemon::runtime::bridge {
namespace {

using producer::ByteStream;
using producer::ClosedStage;
using producer::HostIo;
using producer::IoCompletion;
using producer::IoRequest;
using producer::IoToken;
using producer::ReadLease;
using storage::BufferBuilder;
using storage::ImmutableBuffer;

constexpr std::size_t stream_span_limit = std::size_t{256U} * 1024U;

Error io_error(std::string context) { return Error{ErrorCode::io, std::move(context)}; }

Error invalid_error(std::string context) {
    return Error{ErrorCode::invalid_input, std::move(context)};
}

// The single char* -> path conversion: LÖVE hands us UTF-8, while the
// platform path constructor would decode narrow strings with the
// active ANSI code page on Windows.
std::filesystem::path utf8_path(std::string_view text) {
    return {std::u8string(text.begin(), text.end())};
}

Result<std::filesystem::path> validate_relative_path(const std::string& relative_path) {
    if (relative_path.empty() || relative_path.front() == '/' ||
        relative_path.find('\0') != std::string::npos ||
        relative_path.find('\\') != std::string::npos ||
        relative_path.find("//") != std::string::npos ||
        (relative_path.size() >= 2 && relative_path[1] == ':')) {
        return Result<std::filesystem::path>::failure(invalid_error("path is not confined"));
    }
    std::filesystem::path relative = utf8_path(relative_path);
    if (relative.is_absolute()) {
        return Result<std::filesystem::path>::failure(invalid_error("path is absolute"));
    }
    for (const auto& component : relative) {
        if (component.empty() || component == "." || component == "..") {
            return Result<std::filesystem::path>::failure(
                invalid_error("path has an unsafe component"));
        }
    }
    return Result<std::filesystem::path>::success(std::move(relative));
}

bool path_is_within(const std::filesystem::path& root, const std::filesystem::path& path) {
    auto root_part = root.begin();
    auto path_part = path.begin();
    for (; root_part != root.end(); ++root_part, ++path_part) {
        if (path_part == path.end() || *path_part != *root_part) {
            return false;
        }
    }
    return true;
}

class HostIoImpl final : public HostIo {
  public:
    HostIoImpl(love::filesystem::Filesystem* filesystem, love::image::Image* image,
               std::filesystem::path save_root)
        : filesystem_(filesystem), image_(image), save_root_(std::move(save_root)) {}

    HostIoImpl(const HostIoImpl&) = delete;
    HostIoImpl& operator=(const HostIoImpl&) = delete;
    HostIoImpl(HostIoImpl&&) = delete;
    HostIoImpl& operator=(HostIoImpl&&) = delete;

    ~HostIoImpl() override {
        auto result = close();
        static_cast<void>(result);
    }

    Result<std::monostate> submit(IoToken token, IoRequest request) override {
        std::lock_guard<std::mutex> lock(mutex_);
        if (closing_ || closed_) {
            return Result<std::monostate>::failure(Error{ErrorCode::closed, "host I/O is closed"});
        }
        if (!worker_.joinable()) {
            try {
                worker_ = std::thread([this] { run(); });
            } catch (const std::exception& error) {
                return Result<std::monostate>::failure(io_error(error.what()));
            }
        }
        work_.emplace_back(RequestTask{token, std::move(request)});
        condition_.notify_one();
        return Result<std::monostate>::success();
    }

    std::vector<IoCompletion> drain(std::size_t maximum_completions) override {
        std::lock_guard<std::mutex> lock(mutex_);
        const std::size_t count = std::min(maximum_completions, completions_.size());
        std::vector<IoCompletion> result;
        result.reserve(count);
        for (std::size_t index = 0; index < count; ++index) {
            result.push_back(std::move(completions_.front()));
            completions_.pop_front();
        }
        return result;
    }

    void set_completion_notifier(std::function<void()> notifier) override {
        std::lock_guard<std::mutex> lock(mutex_);
        completion_notifier_ = std::move(notifier);
    }

    void cancel(IoToken token) override {
        std::lock_guard<std::mutex> lock(mutex_);
        // Only tokens that are queued, active, or an in-flight write
        // can be cancelled. A token that was never submitted (a late
        // cancel racing submission, or a finished operation) is
        // ignored instead of poisoning a future submission that
        // reuses the number.
        const bool known =
            active_tokens_.contains(token) ||
            std::any_of(work_.begin(), work_.end(), [token](const Work& item) {
                return std::visit([token](const auto& value) { return value.token == token; },
                                  item);
            });
        if (!known)
            return;
        cancelled_.insert(token);
        condition_.notify_all();
    }

    Result<std::monostate> close() override {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (closed_) {
                return Result<std::monostate>::success();
            }
            closing_ = true;
            condition_.notify_all();
        }
        if (worker_.joinable() && worker_.get_id() != std::this_thread::get_id()) {
            try {
                worker_.join();
            } catch (const std::exception& error) {
                return Result<std::monostate>::failure(io_error(error.what()));
            }
        }
        std::lock_guard<std::mutex> lock(mutex_);
        closed_ = true;
        completion_notifier_ = {};
        filesystem_.set(nullptr);
        image_.set(nullptr);
        return Result<std::monostate>::success();
    }

  private:
    struct RequestTask final {
        IoToken token;
        IoRequest request;
    };

    struct ContinueWrite final {
        IoToken token;
    };

    using Work = std::variant<RequestTask, ContinueWrite>;

    struct ReadHandle final {
        std::unique_ptr<std::ifstream> external;
        love::StrongRef<love::filesystem::File> dropped;
        std::shared_ptr<producer::DroppedFileCapability> capability;
        std::uint64_t size = 0;
    };

    struct WriteProgress final {
        producer::OperationOwner owner;
        std::string relative_path;
        std::filesystem::path path;
        love::StrongRef<love::filesystem::File> file;
        std::shared_ptr<ByteStream> stream;
        std::chrono::milliseconds pacing;
        std::uint64_t size = 0;
    };

    template <typename Completion> void complete(Completion completion) {
        std::lock_guard<std::mutex> lock(mutex_);
        cancelled_.erase(completion.token);
        active_tokens_.erase(completion.token);
        completions_.emplace_back(std::move(completion));
        if (completion_notifier_)
            completion_notifier_();
    }

    bool is_cancelled(IoToken token) {
        std::lock_guard<std::mutex> lock(mutex_);
        return cancelled_.contains(token);
    }

    Result<std::filesystem::path> owned_path(const std::string& relative_path) const {
        auto relative = validate_relative_path(relative_path);
        if (!relative) {
            return Result<std::filesystem::path>::failure(relative.error());
        }
        std::error_code error;
        const auto candidate = save_root_ / relative.value();
        auto cursor = save_root_;
        for (const auto& component : relative.value()) {
            cursor /= component;
            const auto status = std::filesystem::symlink_status(cursor, error);
            if (!error && std::filesystem::is_symlink(status)) {
                return Result<std::filesystem::path>::failure(
                    invalid_error("save path crosses a symbolic link"));
            }
            error.clear();
        }
        const auto resolved = std::filesystem::weakly_canonical(candidate, error);
        if (error || !path_is_within(save_root_, resolved)) {
            return Result<std::filesystem::path>::failure(
                invalid_error("save path escapes its root"));
        }
        return Result<std::filesystem::path>::success(candidate);
    }

    Result<ReadLease> open_read(const producer::SourceInput& source) {
        ReadHandle handle;
        try {
            std::visit(
                [this, &handle](const auto& input) {
                    using Input = std::decay_t<decltype(input)>;
                    if constexpr (std::is_same_v<Input, producer::ExternalPath>) {
                        handle.external = std::make_unique<std::ifstream>(utf8_path(input.path),
                                                                          std::ios::binary);
                        if (!*handle.external) {
                            throw std::runtime_error("external source could not be opened");
                        }
                        handle.external->seekg(0, std::ios::end);
                        const auto end = handle.external->tellg();
                        if (end < 0) {
                            throw std::runtime_error("external source size could not be read");
                        }
                        handle.size = static_cast<std::uint64_t>(end);
                        handle.external->seekg(0, std::ios::beg);
                    } else if constexpr (std::is_same_v<Input, producer::DroppedFile>) {
                        if (input.capability == nullptr || input.capability->file() == nullptr) {
                            throw std::runtime_error("dropped-file capability is invalid");
                        }
                        handle.capability = input.capability;
                        handle.dropped.set(input.capability->file());
                        auto* file = handle.dropped.get();
                        if (file->isOpen() &&
                            file->getMode() != love::filesystem::File::MODE_READ) {
                            throw std::runtime_error("dropped file is open in a non-read mode");
                        }
                        if (!file->isOpen() && !file->open(love::filesystem::File::MODE_READ)) {
                            throw std::runtime_error("dropped file could not be opened");
                        }
                        const auto size = file->getSize();
                        if (size < 0) {
                            throw std::runtime_error("dropped-file size is invalid");
                        }
                        handle.size = static_cast<std::uint64_t>(size);
                    } else {
                        auto path = owned_path(input.relative_path);
                        if (!path) {
                            throw std::runtime_error(path.error().context);
                        }
                        handle.external =
                            std::make_unique<std::ifstream>(path.value(), std::ios::binary);
                        if (!*handle.external) {
                            throw std::runtime_error("owned source could not be opened");
                        }
                        handle.external->seekg(0, std::ios::end);
                        const auto end = handle.external->tellg();
                        if (end < 0) {
                            throw std::runtime_error("owned source size could not be read");
                        }
                        handle.size = static_cast<std::uint64_t>(end);
                        handle.external->seekg(0, std::ios::beg);
                    }
                },
                source);
        } catch (const std::exception& error) {
            if (handle.dropped && handle.dropped->isOpen()) {
                handle.dropped->close();
            }
            return Result<ReadLease>::failure(io_error(error.what()));
        }
        const std::uint64_t id = next_lease_++;
        const std::uint64_t size = handle.size;
        reads_.emplace(id, std::move(handle));
        return Result<ReadLease>::success(ReadLease{id, size});
    }

    Result<ImmutableBuffer> read_range(std::uint64_t lease_id, std::uint64_t offset,
                                       std::size_t length) {
        const auto found = reads_.find(lease_id);
        if (found == reads_.end()) {
            return Result<ImmutableBuffer>::failure(invalid_error("read lease is closed"));
        }
        ReadHandle& handle = found->second;
        if (offset > handle.size || static_cast<std::uint64_t>(length) > handle.size - offset ||
            offset > static_cast<std::uint64_t>(std::numeric_limits<std::streamoff>::max()) ||
            length > static_cast<std::size_t>(std::numeric_limits<std::int64_t>::max())) {
            return Result<ImmutableBuffer>::failure(
                Error{ErrorCode::out_of_range, "read range is outside source"});
        }
        auto created = BufferBuilder::create(length);
        if (!created) {
            return Result<ImmutableBuffer>::failure(created.error());
        }
        BufferBuilder builder = std::move(created).value();
        auto resized = builder.resize(length);
        if (!resized) {
            return Result<ImmutableBuffer>::failure(resized.error());
        }
        auto destination = builder.writable_range(0, length);
        if (!destination) {
            return Result<ImmutableBuffer>::failure(destination.error());
        }
        auto result = read_exact(handle, offset, destination.value());
        if (!result) {
            return Result<ImmutableBuffer>::failure(result.error());
        }
        return std::move(builder).seal();
    }

    Result<std::monostate> read_exact(ReadHandle& handle, std::uint64_t offset,
                                      std::span<std::byte> destination) {
        if (offset > handle.size ||
            static_cast<std::uint64_t>(destination.size()) > handle.size - offset ||
            offset > static_cast<std::uint64_t>(std::numeric_limits<std::streamoff>::max()) ||
            destination.size() >
                static_cast<std::size_t>(std::numeric_limits<std::int64_t>::max()) ||
            destination.size() >
                static_cast<std::size_t>(std::numeric_limits<std::streamsize>::max())) {
            return Result<std::monostate>::failure(
                Error{ErrorCode::out_of_range, "read range is outside source"});
        }
        std::size_t count = 0;
        if (handle.external) {
            handle.external->clear();
            handle.external->seekg(static_cast<std::streamoff>(offset), std::ios::beg);
            // builder span -> char* for the stream API; the span owns std::byte storage.
            // NOLINTNEXTLINE(cppcoreguidelines-pro-type-reinterpret-cast)
            handle.external->read(reinterpret_cast<char*>(destination.data()),
                                  static_cast<std::streamsize>(destination.size()));
            count = static_cast<std::size_t>(handle.external->gcount());
        } else {
            auto* file = handle.dropped.get();
            if (!file->seek(offset)) {
                return Result<std::monostate>::failure(io_error("dropped-file seek failed"));
            }
            const auto read_count =
                file->read(destination.data(), static_cast<std::int64_t>(destination.size()));
            if (read_count < 0) {
                return Result<std::monostate>::failure(io_error("dropped-file read failed"));
            }
            count = static_cast<std::size_t>(read_count);
        }
        if (count != destination.size()) {
            return Result<std::monostate>::failure(io_error("source changed or ended during read"));
        }
        return Result<std::monostate>::success();
    }

    Result<std::monostate> close_read(std::uint64_t lease_id) {
        auto found = reads_.find(lease_id);
        if (found == reads_.end()) {
            return Result<std::monostate>::failure(invalid_error("read lease is closed"));
        }
        bool closed = true;
        if (found->second.dropped && found->second.dropped->isOpen()) {
            closed = found->second.dropped->close();
        }
        reads_.erase(found);
        if (!closed) {
            return Result<std::monostate>::failure(io_error("dropped file close failed"));
        }
        return Result<std::monostate>::success();
    }

    Result<ImmutableBuffer> read_fully(const producer::ReadFully& command, IoToken token) {
        auto opened = open_read(command.source);
        if (!opened) {
            return Result<ImmutableBuffer>::failure(opened.error());
        }
        const ReadLease lease = opened.value();
        const auto settle = [this, lease](Result<ImmutableBuffer> result) {
            auto closed = close_read(lease.id);
            if (!closed && result) {
                return Result<ImmutableBuffer>::failure(closed.error());
            }
            return result;
        };
        if (lease.size > static_cast<std::uint64_t>(std::numeric_limits<std::size_t>::max())) {
            return settle(Result<ImmutableBuffer>::failure(
                Error{ErrorCode::out_of_range, "source size exceeds address space"}));
        }
        const auto size = static_cast<std::size_t>(lease.size);
        auto created = BufferBuilder::create(size, command.accounting, command.category);
        if (!created) {
            return settle(Result<ImmutableBuffer>::failure(created.error()));
        }
        BufferBuilder builder = std::move(created).value();
        auto resized = builder.resize(size);
        if (!resized) {
            return settle(Result<ImmutableBuffer>::failure(resized.error()));
        }
        const auto found = reads_.find(lease.id);
        if (found == reads_.end()) {
            return settle(Result<ImmutableBuffer>::failure(invalid_error("read lease is closed")));
        }
        if (command.progress_bytes != nullptr) {
            command.progress_bytes->store(0, std::memory_order_release);
        }
        std::uint64_t offset = 0;
        while (offset < lease.size) {
            if ((command.cancelled != nullptr &&
                 command.cancelled->load(std::memory_order_acquire)) ||
                is_cancelled(token)) {
                return settle(Result<ImmutableBuffer>::failure(
                    Error{ErrorCode::cancelled, "operation was cancelled"}));
            }
            const std::size_t length = static_cast<std::size_t>(
                std::min<std::uint64_t>(lease.size - offset, stream_span_limit));
            auto destination = builder.writable_range(static_cast<std::size_t>(offset), length);
            if (!destination) {
                return settle(Result<ImmutableBuffer>::failure(destination.error()));
            }
            auto read = read_exact(found->second, offset, destination.value());
            if (!read) {
                return settle(Result<ImmutableBuffer>::failure(read.error()));
            }
            offset += length;
            if (command.progress_bytes != nullptr) {
                command.progress_bytes->store(offset, std::memory_order_release);
            }
        }
        return settle(std::move(builder).seal());
    }

    Result<ImmutableBuffer> read_owned(const std::string& relative_path) {
        auto path = owned_path(relative_path);
        if (!path) {
            return Result<ImmutableBuffer>::failure(path.error());
        }
        // Missing is distinct from unreadable: callers treat only
        // not_found as "nothing there yet" and must never mistake a
        // transient read failure for an absent snapshot.
        std::error_code exists_error;
        if (!std::filesystem::exists(path.value(), exists_error)) {
            if (exists_error)
                return Result<ImmutableBuffer>::failure(io_error("owned file could not be opened"));
            return Result<ImmutableBuffer>::failure(
                Error{ErrorCode::not_found, "owned file does not exist"});
        }
        std::ifstream file(path.value(), std::ios::binary);
        if (!file) {
            return Result<ImmutableBuffer>::failure(io_error("owned file could not be opened"));
        }
        file.seekg(0, std::ios::end);
        const auto end = file.tellg();
        if (end < 0 || static_cast<std::uintmax_t>(end) > std::numeric_limits<std::size_t>::max() ||
            static_cast<std::uintmax_t>(end) >
                static_cast<std::uintmax_t>(std::numeric_limits<std::streamsize>::max())) {
            return Result<ImmutableBuffer>::failure(io_error("owned file size is invalid"));
        }
        file.seekg(0, std::ios::beg);
        const auto size = static_cast<std::size_t>(end);
        auto created = BufferBuilder::create(size);
        if (!created) {
            return Result<ImmutableBuffer>::failure(created.error());
        }
        BufferBuilder builder = std::move(created).value();
        auto resized = builder.resize(size);
        if (!resized) {
            return Result<ImmutableBuffer>::failure(resized.error());
        }
        auto bytes = builder.writable_range(0, size);
        if (!bytes) {
            return Result<ImmutableBuffer>::failure(bytes.error());
        }
        // NOLINTNEXTLINE(cppcoreguidelines-pro-type-reinterpret-cast)
        file.read(reinterpret_cast<char*>(bytes.value().data()),
                  static_cast<std::streamsize>(size));
        if (static_cast<std::size_t>(file.gcount()) != size) {
            return Result<ImmutableBuffer>::failure(io_error("owned file changed during read"));
        }
        return std::move(builder).seal();
    }

    Result<producer::ClosedStage> begin_write(const producer::WriteOwned& command, IoToken token) {
        if (command.stream == nullptr || command.pacing.count() < 0) {
            return Result<ClosedStage>::failure(invalid_error("write stream or pacing is invalid"));
        }
        auto path = owned_path(command.relative_path);
        if (!path) {
            return Result<ClosedStage>::failure(path.error());
        }
        if (active_write_paths_.contains(path.value())) {
            return Result<ClosedStage>::failure(
                Error{ErrorCode::conflict, "stage path is already being written"});
        }
        std::error_code error;
        std::filesystem::create_directories(path.value().parent_path(), error);
        if (error) {
            return Result<ClosedStage>::failure(io_error("stage directory could not be created"));
        }
        // A leftover stage from an interrupted write is truncated by
        // MODE_WRITE below; active_write_paths_ already refuses a
        // second live write to the same path.
        love::StrongRef<love::filesystem::File> file(
            filesystem_->newFile(command.relative_path.c_str()), love::Acquire::NORETAIN);
        if (!file || !file->open(love::filesystem::File::MODE_WRITE)) {
            return Result<ClosedStage>::failure(io_error("stage file could not be opened"));
        }
        WriteProgress progress{command.owner,
                               command.relative_path,
                               path.value(),
                               std::move(file),
                               command.stream,
                               command.pacing,
                               0};
        writes_.emplace(token, std::move(progress));
        active_write_paths_.insert(path.value());
        enqueue_write(token);
        return Result<ClosedStage>::success(ClosedStage{command.relative_path, 0});
    }

    Result<producer::RotationResult> rotate_owned(const producer::RotateOwned& command) {
        if (!command.permit.admit()) {
            return Result<producer::RotationResult>::failure(
                Error{ErrorCode::cancelled, "epoch is retired"});
        }
        auto canonical = owned_path(command.canonical_path);
        auto stage = owned_path(command.stage_path);
        auto backup = owned_path(command.backup_path);
        if (!canonical || !stage || !backup) {
            const Error& error =
                !canonical ? canonical.error() : (!stage ? stage.error() : backup.error());
            return Result<producer::RotationResult>::failure(error);
        }
        if (active_write_paths_.contains(canonical.value()) ||
            active_write_paths_.contains(stage.value()) ||
            active_write_paths_.contains(backup.value())) {
            return Result<producer::RotationResult>::failure(
                Error{ErrorCode::conflict, "rotation destination is still owned by a write"});
        }
        std::error_code error;
        // Snapshot rotation (canonical cache.zip) is one atomic
        // rename of stage over canonical: no backup window in which
        // the canonical file is absent. ROM archive rotation keeps
        // the backup flow below because its Lua reader falls back
        // to the backup path.
        if (canonical.value().filename() == utf8_path("cache.zip")) {
            std::filesystem::rename(stage.value(), canonical.value(), error);
            if (error) {
                return Result<producer::RotationResult>::failure(
                    io_error("stage could not be promoted"));
            }
            return Result<producer::RotationResult>::success(producer::RotationResult{true});
        }
        const bool had_canonical = std::filesystem::exists(canonical.value(), error);
        if (error) {
            return Result<producer::RotationResult>::failure(
                io_error("canonical state could not be inspected"));
        }
        if (had_canonical) {
            if (std::filesystem::exists(backup.value(), error) || error) {
                if (error) {
                    return Result<producer::RotationResult>::failure(
                        io_error("recovery backup could not be inspected"));
                }
                std::filesystem::remove(backup.value(), error);
                if (error) {
                    return Result<producer::RotationResult>::failure(
                        io_error("stale recovery backup could not be removed"));
                }
            }
            std::filesystem::rename(canonical.value(), backup.value(), error);
            if (error) {
                return Result<producer::RotationResult>::failure(
                    io_error("canonical state could not be backed up"));
            }
        }
        std::filesystem::rename(stage.value(), canonical.value(), error);
        if (error) {
            if (had_canonical) {
                std::error_code restore_error;
                std::filesystem::rename(backup.value(), canonical.value(), restore_error);
                if (restore_error) {
                    return Result<producer::RotationResult>::failure(
                        io_error("stage could not be promoted and canonical state could not "
                                 "be restored"));
                }
            }
            return Result<producer::RotationResult>::failure(
                io_error("stage could not be promoted"));
        }
        if (had_canonical)
            std::filesystem::remove(backup.value(), error);
        return Result<producer::RotationResult>::success(producer::RotationResult{true});
    }

    Result<ImmutableBuffer> encode_icon(const ImmutableBuffer& pixels) {
        if (pixels == nullptr || pixels->size() != 4096)
            return Result<ImmutableBuffer>::failure(io_error("icon pixels must be 32x32 RGBA8"));
        love::StrongRef<love::image::ImageData> image_data(
            image_->newImageData(32, 32, love::PIXELFORMAT_RGBA8,
                                 const_cast<std::byte*>(pixels->bytes().data()), false),
            love::Acquire::NORETAIN);
        if (!image_data) {
            return Result<ImmutableBuffer>::failure(
                io_error("LÖVE could not create icon ImageData"));
        }
        love::StrongRef<love::filesystem::FileData> encoded(
            image_data->encode(love::image::FormatHandler::ENCODED_PNG, "icon.png", false),
            love::Acquire::NORETAIN);
        if (!encoded) {
            return Result<ImmutableBuffer>::failure(io_error("LÖVE could not encode icon PNG"));
        }
        const auto size = encoded->getSize();
        auto created = BufferBuilder::create(size);
        if (!created) {
            return Result<ImmutableBuffer>::failure(created.error());
        }
        BufferBuilder builder = std::move(created).value();
        auto resized = builder.resize(size);
        if (!resized) {
            return Result<ImmutableBuffer>::failure(resized.error());
        }
        auto output = builder.writable_range(0, size);
        if (!output) {
            return Result<ImmutableBuffer>::failure(output.error());
        }
        std::copy_n(static_cast<const std::byte*>(encoded->getData()), size,
                    output.value().begin());
        return std::move(builder).seal();
    }

    void run() {
        for (;;) {
            Work task;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                condition_.wait(lock, [this] { return closing_ || !work_.empty(); });
                if (work_.empty() && closing_) {
                    break;
                }
                task = std::move(work_.front());
                work_.pop_front();
            }
            if (const auto* continuation = std::get_if<ContinueWrite>(&task)) {
                {
                    std::lock_guard<std::mutex> lock(mutex_);
                    active_tokens_.insert(continuation->token);
                }
                try {
                    continue_write(continuation->token);
                } catch (const std::bad_alloc&) {
                    allocation_fatal();
                } catch (const std::exception& error) {
                    settle_write(continuation->token,
                                 Result<ClosedStage>::failure(io_error(error.what())));
                } catch (...) {
                    settle_write(continuation->token,
                                 Result<ClosedStage>::failure(io_error("unknown write failure")));
                }
                continue;
            }
            auto request = std::get<RequestTask>(std::move(task));
            {
                std::lock_guard<std::mutex> lock(mutex_);
                active_tokens_.insert(request.token);
            }
            if (is_cancelled(request.token)) {
                fail_request(request.token, request.request,
                             Error{ErrorCode::cancelled, "operation was cancelled"});
                continue;
            }
            try {
                process_request(request.token, std::move(request.request));
            } catch (const std::bad_alloc&) {
                allocation_fatal();
            } catch (const std::exception& error) {
                fail_request(request.token, request.request, io_error(error.what()));
            } catch (...) {
                fail_request(request.token, request.request, io_error("unknown host I/O failure"));
            }
        }
        for (auto& [token, progress] : writes_) {
            static_cast<void>(token);
            progress.file->close();
            std::error_code error;
            std::filesystem::remove(progress.path, error);
        }
        writes_.clear();
        while (!reads_.empty()) {
            auto result = close_read(reads_.begin()->first);
            static_cast<void>(result);
        }
    }

    void enqueue_write(IoToken token) {
        std::lock_guard<std::mutex> lock(mutex_);
        work_.emplace_back(ContinueWrite{token});
        condition_.notify_one();
    }

    void continue_write(IoToken token) {
        auto found = writes_.find(token);
        if (found == writes_.end()) {
            std::lock_guard<std::mutex> lock(mutex_);
            active_tokens_.erase(token);
            return;
        }
        WriteProgress& progress = found->second;
        if (is_cancelled(token)) {
            settle_write(token, Result<ClosedStage>::failure(
                                    Error{ErrorCode::cancelled, "write was cancelled"}));
            return;
        }
        auto next = progress.stream->next(stream_span_limit);
        if (!next) {
            settle_write(token, Result<ClosedStage>::failure(next.error()));
            return;
        }
        const auto chunk = std::move(next).value();
        if (chunk.bytes.size() > stream_span_limit ||
            (!chunk.bytes.empty() && chunk.owner == nullptr) ||
            (chunk.bytes.empty() && !chunk.end)) {
            settle_write(token, Result<ClosedStage>::failure(
                                    invalid_error("byte stream returned an invalid span")));
            return;
        }
        if (!chunk.bytes.empty()) {
            const auto owner_bytes = chunk.owner->bytes();
            const auto owner_begin = owner_bytes.data();
            const auto owner_end = owner_begin + owner_bytes.size();
            const auto chunk_begin = chunk.bytes.data();
            const auto pointer_less = std::less<const std::byte*>{};
            if (owner_bytes.empty() || pointer_less(chunk_begin, owner_begin) ||
                pointer_less(owner_end, chunk_begin)) {
                settle_write(token, Result<ClosedStage>::failure(invalid_error(
                                        "byte stream span is outside its retained allocation")));
                return;
            }
            const auto offset = static_cast<std::size_t>(chunk_begin - owner_begin);
            if (offset > owner_bytes.size() || chunk.bytes.size() > owner_bytes.size() - offset) {
                settle_write(token, Result<ClosedStage>::failure(invalid_error(
                                        "byte stream span is outside its retained allocation")));
                return;
            }
        }
        if (!chunk.bytes.empty()) {
            if (!progress.file->write(chunk.bytes.data(),
                                      static_cast<std::int64_t>(chunk.bytes.size()))) {
                settle_write(token, Result<ClosedStage>::failure(io_error("stage write failed")));
                return;
            }
            progress.size += static_cast<std::uint64_t>(chunk.bytes.size());
        }
        if (chunk.end) {
            if (!progress.file->flush()) {
                settle_write(token, Result<ClosedStage>::failure(io_error("stage flush failed")));
                return;
            }
            settle_write(token, Result<ClosedStage>::success(
                                    ClosedStage{progress.relative_path, progress.size}));
            return;
        }
        if (progress.pacing.count() > 0) {
            std::unique_lock<std::mutex> lock(mutex_);
            condition_.wait_for(lock, progress.pacing, [this, token] {
                return closing_ || cancelled_.contains(token) || !work_.empty();
            });
        }
        enqueue_write(token);
    }

    void settle_write(IoToken token, Result<ClosedStage> result) {
        auto found = writes_.find(token);
        if (found == writes_.end()) {
            return;
        }
        const producer::OperationOwner owner = found->second.owner;
        active_write_paths_.erase(found->second.path);
        const bool closed = found->second.file->close();
        if (!closed && result) {
            result = Result<ClosedStage>::failure(io_error("stage close failed"));
        }
        if (!result) {
            std::error_code error;
            std::filesystem::remove(found->second.path, error);
        }
        writes_.erase(found);
        complete(producer::WriteOwnedCompletion{token, owner, std::move(result)});
    }

    void process_request(IoToken token, IoRequest request) {
        std::visit(
            [this, token](auto&& command) {
                using Command = std::decay_t<decltype(command)>;
                if constexpr (std::is_same_v<Command, producer::OpenRead>) {
                    auto result = open_read(command.source);
                    complete(producer::OpenReadCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::ReadRange>) {
                    auto result = read_range(command.lease_id, command.offset, command.length);
                    complete(
                        producer::ReadRangeCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::ReadIntoBuilder>) {
                    auto found = reads_.find(command.lease_id);
                    if (found == reads_.end()) {
                        complete(producer::ReadIntoBuilderCompletion{
                            token, command.owner,
                            Result<BufferBuilder>::failure(invalid_error("read lease is closed"))});
                        return;
                    }
                    if (command.offset > found->second.size ||
                        static_cast<std::uint64_t>(command.length) >
                            found->second.size - command.offset) {
                        complete(producer::ReadIntoBuilderCompletion{
                            token, command.owner,
                            Result<BufferBuilder>::failure(
                                Error{ErrorCode::out_of_range, "read range is outside source"})});
                        return;
                    }
                    auto destination =
                        command.builder.writable_range(command.destination_offset, command.length);
                    if (!destination) {
                        complete(producer::ReadIntoBuilderCompletion{
                            token, command.owner,
                            Result<BufferBuilder>::failure(destination.error())});
                        return;
                    }
                    auto result = read_exact(found->second, command.offset, destination.value());
                    if (!result) {
                        complete(producer::ReadIntoBuilderCompletion{
                            token, command.owner, Result<BufferBuilder>::failure(result.error())});
                        return;
                    }
                    complete(producer::ReadIntoBuilderCompletion{
                        token, command.owner,
                        Result<BufferBuilder>::success(std::move(command.builder))});
                } else if constexpr (std::is_same_v<Command, producer::CloseRead>) {
                    auto result = close_read(command.lease_id);
                    complete(
                        producer::CloseReadCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::ReadFully>) {
                    auto result = read_fully(command, token);
                    complete(
                        producer::ReadFullyCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::ReadOwned>) {
                    auto result = read_owned(command.relative_path);
                    complete(
                        producer::ReadOwnedCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::WriteOwned>) {
                    auto result = begin_write(command, token);
                    if (!result) {
                        complete(producer::WriteOwnedCompletion{
                            token, command.owner, Result<ClosedStage>::failure(result.error())});
                    }
                } else if constexpr (std::is_same_v<Command, producer::RotateOwned>) {
                    auto result = rotate_owned(command);
                    complete(
                        producer::RotateOwnedCompletion{token, command.owner, std::move(result)});
                } else if constexpr (std::is_same_v<Command, producer::RemoveOwned>) {
                    auto path = owned_path(command.relative_path);
                    if (!path) {
                        complete(producer::RemoveOwnedCompletion{
                            token, command.owner, Result<std::monostate>::failure(path.error())});
                        return;
                    }
                    std::error_code error;
                    std::filesystem::remove(path.value(), error);
                    if (error) {
                        complete(producer::RemoveOwnedCompletion{
                            token, command.owner,
                            Result<std::monostate>::failure(io_error(error.message()))});
                    } else {
                        complete(producer::RemoveOwnedCompletion{
                            token, command.owner, Result<std::monostate>::success()});
                    }
                } else if constexpr (std::is_same_v<Command, producer::EncodeIconPng>) {
                    auto result = encode_icon(command.rgba8);
                    complete(
                        producer::EncodeIconPngCompletion{token, command.owner, std::move(result)});
                }
            },
            std::move(request));
    }

    void fail_request(IoToken token, const IoRequest& request, Error error) {
        std::visit(
            [this, token, &error](const auto& command) {
                using Command = std::decay_t<decltype(command)>;
                if constexpr (std::is_same_v<Command, producer::OpenRead>) {
                    complete(producer::OpenReadCompletion{token, command.owner,
                                                          Result<ReadLease>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::ReadRange>) {
                    complete(producer::ReadRangeCompletion{
                        token, command.owner, Result<ImmutableBuffer>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::ReadIntoBuilder>) {
                    complete(producer::ReadIntoBuilderCompletion{
                        token, command.owner, Result<BufferBuilder>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::CloseRead>) {
                    complete(producer::CloseReadCompletion{token, command.owner,
                                                           Result<std::monostate>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::ReadFully>) {
                    complete(producer::ReadFullyCompletion{
                        token, command.owner, Result<ImmutableBuffer>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::ReadOwned>) {
                    complete(producer::ReadOwnedCompletion{
                        token, command.owner, Result<ImmutableBuffer>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::WriteOwned>) {
                    complete(producer::WriteOwnedCompletion{token, command.owner,
                                                            Result<ClosedStage>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::RotateOwned>) {
                    complete(producer::RotateOwnedCompletion{
                        token, command.owner, Result<producer::RotationResult>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::RemoveOwned>) {
                    complete(producer::RemoveOwnedCompletion{
                        token, command.owner, Result<std::monostate>::failure(error)});
                } else if constexpr (std::is_same_v<Command, producer::EncodeIconPng>) {
                    complete(producer::EncodeIconPngCompletion{
                        token, command.owner, Result<ImmutableBuffer>::failure(error)});
                }
            },
            request);
    }

    love::StrongRef<love::filesystem::Filesystem> filesystem_;
    love::StrongRef<love::image::Image> image_;
    std::filesystem::path save_root_;
    std::mutex mutex_;
    std::condition_variable condition_;
    std::deque<Work> work_;
    std::deque<IoCompletion> completions_;
    std::function<void()> completion_notifier_;
    std::set<IoToken> cancelled_;
    std::set<IoToken> active_tokens_;
    std::map<std::uint64_t, ReadHandle> reads_;
    std::map<IoToken, WriteProgress> writes_;
    std::set<std::filesystem::path> active_write_paths_;
    std::thread worker_;
    std::uint64_t next_lease_ = 1;
    bool closing_ = false;
    bool closed_ = false;
};

} // namespace

Result<std::shared_ptr<producer::HostIo>> create_host_io(love::filesystem::Filesystem* filesystem,
                                                         love::image::Image* image) {
    if (portemon_is_invocation_thread() == 0) {
        return Result<std::shared_ptr<producer::HostIo>>::failure(
            Error{ErrorCode::invalid_input, "host I/O must be created on the invocation thread"});
    }
    if (filesystem == nullptr || image == nullptr) {
        return Result<std::shared_ptr<producer::HostIo>>::failure(
            Error{ErrorCode::invalid_input, "LÖVE filesystem and image modules are required"});
    }
    const char* save_directory = filesystem->getSaveDirectory();
    if (save_directory == nullptr || save_directory[0] == '\0') {
        return Result<std::shared_ptr<producer::HostIo>>::failure(
            Error{ErrorCode::io, "LÖVE save directory is unavailable"});
    }
    std::error_code error;
    std::filesystem::path save_root = utf8_path(save_directory);
    std::filesystem::create_directories(save_root, error);
    if (error) {
        return Result<std::shared_ptr<producer::HostIo>>::failure(
            Error{ErrorCode::io, "LÖVE save directory could not be created"});
    }
    save_root = std::filesystem::canonical(save_root, error);
    if (error || !std::filesystem::is_directory(save_root, error) || error) {
        return Result<std::shared_ptr<producer::HostIo>>::failure(
            Error{ErrorCode::io, "LÖVE save directory is invalid"});
    }
    try {
        return Result<std::shared_ptr<producer::HostIo>>::success(
            std::make_shared<HostIoImpl>(filesystem, image, std::move(save_root)));
    } catch (const std::exception& exception) {
        return Result<std::shared_ptr<producer::HostIo>>::failure(io_error(exception.what()));
    }
}

std::shared_ptr<producer::DroppedFileCapability> retain_dropped_file(love::filesystem::File* file) {
    if (file == nullptr) {
        return nullptr;
    }
    return std::make_shared<producer::DroppedFileCapability>(file);
}

} // namespace portemon::runtime::bridge
