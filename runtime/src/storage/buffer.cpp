// Exclusive byte construction and immutable shared allocation ownership.
#include "runtime/src/storage/buffer.hpp"

#include <algorithm>
#include <cassert>
#include <limits>
#include <new>
#include <stdexcept>
#include <utility>

namespace portemon::runtime::storage {

portemon::runtime::Result<std::vector<std::byte>> allocate_input_bytes(std::size_t size,
                                                                       const char* context) {
    try {
        std::vector<std::byte> bytes(size);
        return portemon::runtime::Result<std::vector<std::byte>>::success(std::move(bytes));
    } catch (const std::bad_alloc&) {
        return portemon::runtime::Result<std::vector<std::byte>>::failure(
            {portemon::runtime::ErrorCode::allocation_failed, context});
    } catch (const std::length_error&) {
        return portemon::runtime::Result<std::vector<std::byte>>::failure(
            {portemon::runtime::ErrorCode::overflow, context});
    }
}

bool ByteAccounting::acquire(ByteCategory category, std::uint64_t bytes) noexcept {
    auto& counter = bytes_[static_cast<std::size_t>(category)];
    std::uint64_t current = counter.load();
    while (bytes <= std::numeric_limits<std::uint64_t>::max() - current) {
        if (counter.compare_exchange_weak(current, current + bytes))
            return true;
    }
    return false;
}

void ByteAccounting::release(ByteCategory category, std::uint64_t bytes) noexcept {
    auto& counter = bytes_[static_cast<std::size_t>(category)];
    const std::uint64_t previous = counter.fetch_sub(bytes);
    assert(previous >= bytes);
    static_cast<void>(previous);
}

bool ByteAccounting::transfer(ByteCategory from, ByteCategory to, std::uint64_t bytes) noexcept {
    if (from == to || bytes == 0)
        return true;
    if (!acquire(to, bytes))
        return false;
    release(from, bytes);
    return true;
}

std::uint64_t ByteAccounting::get(ByteCategory category) const noexcept {
    return bytes_[static_cast<std::size_t>(category)].load();
}

AllocationCharge::AllocationCharge(std::shared_ptr<ByteAccounting> accounting,
                                   ByteCategory category) noexcept
    : accounting_(std::move(accounting)), category_(category) {}

AllocationCharge::AllocationCharge(AllocationCharge&& other) noexcept
    : accounting_(std::move(other.accounting_)), category_(other.category_),
      bytes_(std::exchange(other.bytes_, 0)) {}

AllocationCharge& AllocationCharge::operator=(AllocationCharge&& other) noexcept {
    if (this != &other) {
        reset();
        accounting_ = std::move(other.accounting_);
        category_ = other.category_;
        bytes_ = std::exchange(other.bytes_, 0);
    }
    return *this;
}

AllocationCharge::~AllocationCharge() { reset(); }

bool AllocationCharge::transfer(ByteCategory category) noexcept {
    if (accounting_ != nullptr && !accounting_->transfer(category_, category, bytes_))
        return false;
    category_ = category;
    return true;
}

bool AllocationCharge::grow(std::size_t capacity) noexcept {
    if (capacity < bytes_)
        return false;
    if (accounting_ == nullptr) {
        bytes_ = 0;
        return true;
    }
    const auto new_size = static_cast<std::uint64_t>(capacity);
    const std::uint64_t difference = new_size - bytes_;
    if (!accounting_->acquire(category_, difference))
        return false;
    bytes_ = new_size;
    return true;
}

void AllocationCharge::reset() noexcept {
    if (accounting_ != nullptr && bytes_ != 0)
        accounting_->release(category_, bytes_);
    accounting_.reset();
    bytes_ = 0;
}

BufferAllocation::BufferAllocation(std::unique_ptr<std::byte[]> bytes, std::size_t size,
                                   std::size_t capacity) noexcept
    : bytes_(std::move(bytes)), size_(size), capacity_(capacity) {
    assert(size_ <= capacity_);
    assert(capacity_ == 0 || bytes_ != nullptr);
}

std::size_t BufferAllocation::size() const noexcept { return size_; }

std::size_t BufferAllocation::capacity() const noexcept { return capacity_; }

std::span<const std::byte> BufferAllocation::bytes() const noexcept {
    return {bytes_.get(), size_};
}

bool BufferAllocation::transfer_charge(ByteCategory category) const noexcept {
    std::lock_guard lock(charge_mutex_);
    return charge_.transfer(category);
}

std::uint64_t BufferAllocation::charged_capacity() const noexcept {
    std::lock_guard lock(charge_mutex_);
    return charge_.bytes();
}

bool BufferAllocation::ensure_charge(std::shared_ptr<ByteAccounting> accounting,
                                     ByteCategory category) const noexcept {
    std::lock_guard lock(charge_mutex_);
    if (charge_.bytes() != 0)
        return true;
    AllocationCharge charge(std::move(accounting), category);
    if (!charge.grow(capacity_))
        return false;
    charge_ = std::move(charge);
    return true;
}

void BufferAllocation::attach_charge(AllocationCharge charge) noexcept {
    charge_ = std::move(charge);
}

BufferBuilder::BufferBuilder(std::unique_ptr<std::byte[]> bytes, std::size_t size,
                             std::size_t capacity, AllocationCharge charge) noexcept
    : bytes_(std::move(bytes)), size_(size), capacity_(capacity), charge_(std::move(charge)) {
    assert(size_ <= capacity_);
    assert(capacity_ == 0 || bytes_ != nullptr);
}

BufferBuilder::BufferBuilder(BufferBuilder&& other) noexcept
    : bytes_(std::move(other.bytes_)), size_(std::exchange(other.size_, 0)),
      capacity_(std::exchange(other.capacity_, 0)), valid_(std::exchange(other.valid_, false)),
      charge_(std::move(other.charge_)) {}

BufferBuilder& BufferBuilder::operator=(BufferBuilder&& other) noexcept {
    if (this == &other) {
        return *this;
    }
    bytes_ = std::move(other.bytes_);
    size_ = std::exchange(other.size_, 0);
    capacity_ = std::exchange(other.capacity_, 0);
    valid_ = std::exchange(other.valid_, false);
    charge_ = std::move(other.charge_);
    return *this;
}

portemon::runtime::Result<BufferBuilder>
BufferBuilder::create(std::size_t capacity, std::shared_ptr<ByteAccounting> accounting,
                      ByteCategory category) {
    if (capacity == 0) {
        return portemon::runtime::Result<BufferBuilder>::success(BufferBuilder{});
    }
    std::unique_ptr<std::byte[]> bytes;
    try {
        bytes = std::make_unique<std::byte[]>(capacity);
    } catch (const std::bad_array_new_length&) {
        return portemon::runtime::Result<BufferBuilder>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte buffer capacity is not representable"});
    } catch (const std::bad_alloc&) {
        return portemon::runtime::Result<BufferBuilder>::failure(
            {portemon::runtime::ErrorCode::allocation_failed, "could not allocate byte buffer"});
    } catch (const std::length_error&) {
        return portemon::runtime::Result<BufferBuilder>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte buffer capacity is not representable"});
    }
    AllocationCharge charge(std::move(accounting), category);
    if (!charge.grow(capacity)) {
        return portemon::runtime::Result<BufferBuilder>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte accounting capacity overflow"});
    }
    return portemon::runtime::Result<BufferBuilder>::success(
        BufferBuilder(std::move(bytes), 0, capacity, std::move(charge)));
}

std::size_t BufferBuilder::size() const noexcept { return size_; }

std::size_t BufferBuilder::capacity() const noexcept { return capacity_; }

portemon::runtime::Result<std::monostate> BufferBuilder::resize(std::size_t size) {
    if (!valid_) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::invalid_input, "moved-from byte buffer builder"});
    }
    if (size > capacity_) {
        auto reserved = reserve(size);
        if (!reserved) {
            return reserved;
        }
    }
    if (size > size_) {
        std::fill(bytes_.get() + size_, bytes_.get() + size, std::byte{});
    }
    size_ = size;
    return portemon::runtime::Result<std::monostate>::success();
}

portemon::runtime::Result<std::monostate> BufferBuilder::append(std::span<const std::byte> bytes) {
    if (!valid_) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::invalid_input, "moved-from byte buffer builder"});
    }
    if (bytes.size() > std::numeric_limits<std::size_t>::max() - size_) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte buffer length overflow"});
    }
    const std::size_t required = size_ + bytes.size();
    auto reserved = reserve(required);
    if (!reserved) {
        return reserved;
    }
    if (!bytes.empty()) {
        std::copy(bytes.begin(), bytes.end(), bytes_.get() + size_);
    }
    size_ = required;
    return portemon::runtime::Result<std::monostate>::success();
}

portemon::runtime::Result<std::span<std::byte>> BufferBuilder::writable_range(std::size_t offset,
                                                                              std::size_t length) {
    if (!valid_ || offset > size_ || length > size_ - offset) {
        return portemon::runtime::Result<std::span<std::byte>>::failure(
            {portemon::runtime::ErrorCode::out_of_range, "byte buffer range is out of bounds"});
    }
    return portemon::runtime::Result<std::span<std::byte>>::success(
        std::span<std::byte>(offset == 0 ? bytes_.get() : bytes_.get() + offset, length));
}

portemon::runtime::Result<ImmutableBuffer> BufferBuilder::seal() && {
    if (!valid_) {
        return portemon::runtime::Result<ImmutableBuffer>::failure(
            {portemon::runtime::ErrorCode::invalid_input, "moved-from byte buffer builder"});
    }
    try {
        auto allocation = std::make_shared<BufferAllocation>(std::move(bytes_), size_, capacity_);
        allocation->attach_charge(std::move(charge_));
        size_ = 0;
        capacity_ = 0;
        valid_ = false;
        return portemon::runtime::Result<ImmutableBuffer>::success(std::move(allocation));
    } catch (const std::bad_alloc&) {
        // Sealing is input-sized buffer publication, through the
        // same recoverable path as the allocation above.
        return portemon::runtime::Result<ImmutableBuffer>::failure(
            {portemon::runtime::ErrorCode::allocation_failed,
             "could not publish immutable byte buffer"});
    }
}

portemon::runtime::Result<std::monostate> BufferBuilder::reserve(std::size_t capacity) {
    if (!valid_) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::invalid_input, "moved-from byte buffer builder"});
    }
    if (capacity <= capacity_) {
        return portemon::runtime::Result<std::monostate>::success();
    }

    std::size_t next_capacity = capacity_ == 0 ? 1 : capacity_;
    while (next_capacity < capacity) {
        if (next_capacity > std::numeric_limits<std::size_t>::max() / 2) {
            next_capacity = capacity;
            break;
        }
        next_capacity *= 2;
    }

    std::unique_ptr<std::byte[]> next;
    try {
        next = std::make_unique<std::byte[]>(next_capacity);
    } catch (const std::bad_array_new_length&) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte buffer capacity is not representable"});
    } catch (const std::bad_alloc&) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::allocation_failed, "could not grow byte buffer"});
    } catch (const std::length_error&) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte buffer capacity is not representable"});
    }
    if (size_ != 0) {
        std::copy_n(bytes_.get(), size_, next.get());
    }
    if (!charge_.grow(next_capacity)) {
        return portemon::runtime::Result<std::monostate>::failure(
            {portemon::runtime::ErrorCode::overflow, "byte accounting capacity overflow"});
    }
    bytes_ = std::move(next);
    capacity_ = next_capacity;
    return portemon::runtime::Result<std::monostate>::success();
}

} // namespace portemon::runtime::storage
