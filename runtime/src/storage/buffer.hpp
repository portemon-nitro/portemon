// Exclusive byte construction and immutable shared allocation ownership.
#pragma once

#include "runtime/src/error.hpp"

#include <cstddef>
#include <memory>
#include <span>

namespace portemon::runtime::storage {

class BufferAllocation final {
  public:
    BufferAllocation(std::unique_ptr<std::byte[]> bytes, std::size_t size,
                     std::size_t capacity) noexcept;

    [[nodiscard]] std::size_t size() const noexcept;
    [[nodiscard]] std::size_t capacity() const noexcept;
    [[nodiscard]] std::span<const std::byte> bytes() const noexcept;

  private:
    std::unique_ptr<std::byte[]> bytes_;
    std::size_t size_;
    std::size_t capacity_;
};

using ImmutableBuffer = std::shared_ptr<const BufferAllocation>;

class BufferBuilder final {
  public:
    ~BufferBuilder() = default;
    BufferBuilder(BufferBuilder&& other) noexcept;
    BufferBuilder& operator=(BufferBuilder&& other) noexcept;
    BufferBuilder(const BufferBuilder&) = delete;
    BufferBuilder& operator=(const BufferBuilder&) = delete;

    [[nodiscard]] static portemon::runtime::Result<BufferBuilder> create(std::size_t capacity);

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
    BufferBuilder(std::unique_ptr<std::byte[]> bytes, std::size_t size,
                  std::size_t capacity) noexcept;
    [[nodiscard]] portemon::runtime::Result<std::monostate> reserve(std::size_t capacity);

    std::unique_ptr<std::byte[]> bytes_;
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
    bool valid_ = true;
};

} // namespace portemon::runtime::storage
