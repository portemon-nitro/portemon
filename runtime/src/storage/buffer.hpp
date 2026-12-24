// Exclusive byte construction and immutable shared allocation ownership.
#pragma once

#include "runtime/src/error.hpp"

#include <array>
#include <atomic>
#include <cstddef>
#include <memory>
#include <mutex>
#include <span>
#include <vector>

namespace portemon::runtime::storage {

enum class ByteCategory : std::uint8_t {
    source,
    index,
    resident_packed,
    prepared,
    active_logical,
    snapshot_extra,
    count,
};

class ByteAccounting final {
  public:
    [[nodiscard]] bool acquire(ByteCategory category, std::uint64_t bytes) noexcept;
    void release(ByteCategory category, std::uint64_t bytes) noexcept;
    [[nodiscard]] bool transfer(ByteCategory from, ByteCategory to, std::uint64_t bytes) noexcept;
    [[nodiscard]] std::uint64_t get(ByteCategory category) const noexcept;

  private:
    std::array<std::atomic<std::uint64_t>, static_cast<std::size_t>(ByteCategory::count)> bytes_{};
};

class AllocationCharge final {
  public:
    AllocationCharge() = default;
    AllocationCharge(AllocationCharge&& other) noexcept;
    AllocationCharge& operator=(AllocationCharge&& other) noexcept;
    AllocationCharge(const AllocationCharge&) = delete;
    AllocationCharge& operator=(const AllocationCharge&) = delete;
    ~AllocationCharge();

    [[nodiscard]] bool transfer(ByteCategory category) noexcept;
    [[nodiscard]] std::uint64_t bytes() const noexcept { return bytes_; }

  private:
    friend class BufferBuilder;
    friend class BufferAllocation;
    AllocationCharge(std::shared_ptr<ByteAccounting> accounting, ByteCategory category) noexcept;
    [[nodiscard]] bool grow(std::size_t capacity) noexcept;
    void reset() noexcept;

    std::shared_ptr<ByteAccounting> accounting_;
    ByteCategory category_ = ByteCategory::active_logical;
    std::uint64_t bytes_ = 0;
};

class BufferAllocation final {
  public:
    BufferAllocation(std::unique_ptr<std::byte[]> bytes, std::size_t size,
                     std::size_t capacity) noexcept;

    [[nodiscard]] std::size_t size() const noexcept;
    [[nodiscard]] std::size_t capacity() const noexcept;
    [[nodiscard]] std::span<const std::byte> bytes() const noexcept;
    [[nodiscard]] bool transfer_charge(ByteCategory category) const noexcept;
    [[nodiscard]] std::uint64_t charged_capacity() const noexcept;
    [[nodiscard]] bool ensure_charge(std::shared_ptr<ByteAccounting> accounting,
                                     ByteCategory category) const noexcept;

  private:
    std::unique_ptr<std::byte[]> bytes_;
    std::size_t size_;
    std::size_t capacity_;
    mutable AllocationCharge charge_;
    mutable std::mutex charge_mutex_;
    void attach_charge(AllocationCharge charge) noexcept;
    friend class BufferBuilder;
};

using ImmutableBuffer = std::shared_ptr<const BufferAllocation>;

// The one recoverable allocation path for input-sized buffers:
// sizes bounded by ROM, snapshot, or recipe bytes. Allocation
// failure here returns a failed Result; every other allocation in
// the runtime is bookkeeping and its failure ends the process, so
// no other code catches std::bad_alloc for rollback. (Interim home
// until the shared error-header helper lands.)
[[nodiscard]] portemon::runtime::Result<std::vector<std::byte>>
allocate_input_bytes(std::size_t size, const char* context);

class BufferBuilder final {
  public:
    ~BufferBuilder() = default;
    BufferBuilder(BufferBuilder&& other) noexcept;
    BufferBuilder& operator=(BufferBuilder&& other) noexcept;
    BufferBuilder(const BufferBuilder&) = delete;
    BufferBuilder& operator=(const BufferBuilder&) = delete;

    [[nodiscard]] static portemon::runtime::Result<BufferBuilder>
    create(std::size_t capacity, std::shared_ptr<ByteAccounting> accounting = nullptr,
           ByteCategory category = ByteCategory::active_logical);

    [[nodiscard]] std::size_t size() const noexcept;
    [[nodiscard]] std::size_t capacity() const noexcept;
    [[nodiscard]] portemon::runtime::Result<std::monostate> resize(std::size_t size);
    [[nodiscard]] portemon::runtime::Result<std::monostate>
    append(std::span<const std::byte> bytes);
    [[nodiscard]] portemon::runtime::Result<std::span<std::byte>>
    writable_range(std::size_t offset, std::size_t length);
    [[nodiscard]] portemon::runtime::Result<ImmutableBuffer> seal() &&;

  private:
    BufferBuilder() noexcept = default;
    BufferBuilder(std::unique_ptr<std::byte[]> bytes, std::size_t size, std::size_t capacity,
                  AllocationCharge charge) noexcept;
    [[nodiscard]] portemon::runtime::Result<std::monostate> reserve(std::size_t capacity);

    std::unique_ptr<std::byte[]> bytes_;
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
    bool valid_ = true;
    AllocationCharge charge_;
};

} // namespace portemon::runtime::storage
