#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <atomic>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

class DroppedFileCapability;

struct SessionEpoch final {
    std::uint64_t value;
};

struct IntakeTicket final {
    std::uint64_t value;
};

using OperationOwner = std::variant<SessionEpoch, IntakeTicket>;

struct ExternalPath final {
    std::string path;
};

struct DroppedFile final {
    std::shared_ptr<DroppedFileCapability> capability;
};

struct OwnedTemporary final {
    std::string relative_path;
};

struct ManagedArchive final {
    std::string relative_path;
};

using SourceInput = std::variant<ExternalPath, DroppedFile, OwnedTemporary, ManagedArchive>;

struct StreamChunk final {
    storage::ImmutableBuffer owner;
    std::span<const std::byte> bytes;
    bool end;
};

class ByteStream {
  public:
    ByteStream() = default;
    ByteStream(const ByteStream&) = delete;
    ByteStream& operator=(const ByteStream&) = delete;
    ByteStream(ByteStream&&) = default;
    ByteStream& operator=(ByteStream&&) = default;
    virtual ~ByteStream() = default;
    [[nodiscard]] virtual Result<StreamChunk> next(std::size_t maximum_bytes) = 0;
};

class EpochPermit final {
    struct State;

  public:
    EpochPermit();
    void revoke() noexcept;
    [[nodiscard]] bool admit() const noexcept;

  private:
    std::shared_ptr<State> state_;
};

struct ReadLease final {
    std::uint64_t id;
    std::uint64_t size;
};

struct ClosedStage final {
    std::string relative_path;
    std::uint64_t size;
};

struct RotationResult final {
    bool published;
};

struct OpenRead final {
    OperationOwner owner;
    SourceInput source;
};

struct ReadRange final {
    OperationOwner owner;
    std::uint64_t lease_id;
    std::uint64_t offset;
    std::size_t length;
};

struct ReadIntoBuilder final {
    OperationOwner owner;
    std::uint64_t lease_id;
    std::uint64_t offset;
    storage::BufferBuilder builder;
    std::size_t destination_offset;
    std::size_t length;
};

struct CloseRead final {
    OperationOwner owner;
    std::uint64_t lease_id;
};

// Read one source input fully into a sealed buffer on the host
// worker: the chunk loop, lease lifetime, and close all stay
// inside the host, checking `cancelled` and publishing the byte
// progress counter between chunks. Callers observe one completion
// instead of driving open/read/close state machines per chunk.
struct ReadFully final {
    OperationOwner owner;
    SourceInput source;
    std::shared_ptr<const std::atomic<bool>> cancelled;
    std::shared_ptr<std::atomic<std::uint64_t>> progress_bytes;
    std::shared_ptr<storage::ByteAccounting> accounting;
    storage::ByteCategory category = storage::ByteCategory::source;
};

struct ReadOwned final {
    OperationOwner owner;
    std::string relative_path;
};

struct WriteOwned final {
    OperationOwner owner;
    std::string relative_path;
    std::shared_ptr<ByteStream> stream;
    std::chrono::milliseconds pacing;
};

struct RotateOwned final {
    OperationOwner owner;
    std::string canonical_path;
    std::string stage_path;
    std::string backup_path;
    EpochPermit permit;
};

struct RemoveOwned final {
    OperationOwner owner;
    std::string relative_path;
};

struct EncodeIconPng final {
    OperationOwner owner;
    storage::ImmutableBuffer rgba8;
};

using IoRequest = std::variant<OpenRead, ReadRange, ReadIntoBuilder, CloseRead, ReadFully,
                               ReadOwned, WriteOwned, RotateOwned, RemoveOwned, EncodeIconPng>;
// Requests are moved per submission; keep kilobyte payloads out of the variant.
static_assert(sizeof(IoRequest) <= 256);
using IoToken = std::uint64_t;

struct OpenReadCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<ReadLease> result;
};

struct ReadRangeCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<storage::ImmutableBuffer> result;
};

struct ReadIntoBuilderCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<storage::BufferBuilder> result;
};

struct CloseReadCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<std::monostate> result;
};

struct ReadFullyCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<storage::ImmutableBuffer> result;
};

struct ReadOwnedCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<storage::ImmutableBuffer> result;
};

struct WriteOwnedCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<ClosedStage> result;
};

struct RotateOwnedCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<RotationResult> result;
};

struct RemoveOwnedCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<std::monostate> result;
};

struct EncodeIconPngCompletion final {
    IoToken token;
    OperationOwner owner;
    Result<storage::ImmutableBuffer> result;
};

using IoCompletion =
    std::variant<OpenReadCompletion, ReadRangeCompletion, ReadIntoBuilderCompletion,
                 CloseReadCompletion, ReadFullyCompletion, ReadOwnedCompletion,
                 WriteOwnedCompletion, RotateOwnedCompletion, RemoveOwnedCompletion,
                 EncodeIconPngCompletion>;

class HostIo {
  public:
    HostIo() = default;
    HostIo(const HostIo&) = delete;
    HostIo& operator=(const HostIo&) = delete;
    HostIo(HostIo&&) = delete;
    HostIo& operator=(HostIo&&) = delete;
    virtual ~HostIo() = default;
    // The caller allocates the token before submitting and installs
    // it under its own lock, so a completion can never arrive
    // before the token it belongs to. No early-completion buffer
    // is needed at any call site.
    [[nodiscard]] virtual IoToken next_token() noexcept {
        return next_token_.fetch_add(1, std::memory_order_relaxed);
    }
    [[nodiscard]] virtual Result<std::monostate> submit(IoToken token, IoRequest request) = 0;
    [[nodiscard]] virtual std::vector<IoCompletion> drain(std::size_t maximum_completions) = 0;
    virtual void set_completion_notifier(std::function<void()> notifier) = 0;
    virtual void cancel(IoToken token) = 0;
    [[nodiscard]] virtual Result<std::monostate> close() = 0;

  private:
    std::atomic<IoToken> next_token_{1};
};

} // namespace portemon::runtime::producer
