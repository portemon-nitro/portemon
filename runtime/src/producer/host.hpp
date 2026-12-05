#pragma once

#include "runtime/src/error.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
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
    class Admission final {
      public:
        Admission(Admission&&) noexcept = default;
        Admission& operator=(Admission&&) noexcept = default;
        Admission(const Admission&) = delete;
        Admission& operator=(const Admission&) = delete;
        ~Admission() = default;

      private:
        friend class EpochPermit;
        explicit Admission(std::shared_ptr<State> state) noexcept;
        std::shared_ptr<State> state_;
    };

    EpochPermit();
    void revoke() noexcept;
    [[nodiscard]] bool admit() const noexcept;
    [[nodiscard]] std::optional<Admission> try_admit() const noexcept;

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
    std::array<std::byte, 4096> rgba8;
};

using IoRequest = std::variant<OpenRead, ReadRange, ReadIntoBuilder, CloseRead, ReadOwned,
                               WriteOwned, RotateOwned, RemoveOwned, EncodeIconPng>;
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
                 CloseReadCompletion, ReadOwnedCompletion, WriteOwnedCompletion,
                 RotateOwnedCompletion, RemoveOwnedCompletion, EncodeIconPngCompletion>;

class HostIo {
  public:
    HostIo() = default;
    HostIo(const HostIo&) = delete;
    HostIo& operator=(const HostIo&) = delete;
    HostIo(HostIo&&) = default;
    HostIo& operator=(HostIo&&) = default;
    virtual ~HostIo() = default;
    [[nodiscard]] virtual Result<IoToken> submit(IoRequest request) = 0;
    [[nodiscard]] virtual std::vector<IoCompletion> drain(std::size_t maximum_completions) = 0;
    virtual void set_completion_notifier(std::function<void()> notifier) = 0;
    virtual void cancel(IoToken token) = 0;
    [[nodiscard]] virtual Result<std::monostate> close() = 0;
};

} // namespace portemon::runtime::producer
