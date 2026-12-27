// Varint record writer and bounds-checked reader shared by the snapshot index and its graph record.
#pragma once

#include "runtime/src/producer/job.hpp"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace portemon::runtime::storage {

inline const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}

class IndexWriter final {
  public:
    std::vector<std::byte> bytes;

    void byte(unsigned value) { bytes.push_back(static_cast<std::byte>(value)); }
    void varint(std::uint64_t value) {
        for (; value > 127U; value >>= 7U)
            byte(static_cast<unsigned>(value & 127U) | 128U);
        byte(static_cast<unsigned>(value));
    }
    void boolean(bool value) { byte(value ? 1U : 0U); }
    void text(std::string_view value) {
        varint(value.size());
        for (const char character : value)
            byte(static_cast<unsigned char>(character));
    }
    void job_ref(const producer::JobRef& ref) {
        text(ref.family);
        text(ref.selector);
    }
    void raw(std::span<const std::byte> value) {
        bytes.insert(bytes.end(), value.begin(), value.end());
    }
    void job_refs(const std::vector<producer::JobRef>& refs) {
        varint(refs.size());
        for (const producer::JobRef& ref : refs)
            job_ref(ref);
    }
};

class IndexReader final {
  public:
    explicit IndexReader(std::span<const std::byte> bytes) : bytes_(bytes) {}
    [[nodiscard]] bool done() const { return bytes_.empty(); }

    [[nodiscard]] bool byte(std::uint8_t& value) {
        if (bytes_.empty())
            return false;
        value = std::to_integer<std::uint8_t>(bytes_.front());
        bytes_ = bytes_.subspan(1);
        return true;
    }
    [[nodiscard]] bool varint(std::uint64_t& value) {
        value = 0;
        for (unsigned shift = 0; shift < 64U; shift += 7U) {
            std::uint8_t part = 0;
            if (!byte(part) || (shift == 63U && part > 1U))
                return false;
            value |= static_cast<std::uint64_t>(part & 127U) << shift;
            if (part < 128U)
                return true;
        }
        return false;
    }
    [[nodiscard]] bool boolean(bool& value) {
        std::uint8_t flag = 0;
        if (!byte(flag) || flag > 1U)
            return false;
        value = flag == 1U;
        return true;
    }
    [[nodiscard]] bool text(std::string& value) {
        std::uint64_t size = 0;
        if (!varint(size) || size > bytes_.size())
            return false;
        value.assign(as_chars(bytes_.data()), static_cast<std::size_t>(size));
        bytes_ = bytes_.subspan(static_cast<std::size_t>(size));
        return true;
    }
    [[nodiscard]] bool count(std::uint64_t& value) {
        return varint(value) && value <= bytes_.size() + 1;
    }
    // The next `size` bytes as a view, for a nested record.
    [[nodiscard]] bool view(std::uint64_t size, std::span<const std::byte>& value) {
        if (size > bytes_.size())
            return false;
        value = bytes_.first(static_cast<std::size_t>(size));
        bytes_ = bytes_.subspan(static_cast<std::size_t>(size));
        return true;
    }
    [[nodiscard]] bool job_ref(producer::JobRef& ref) {
        return text(ref.family) && text(ref.selector);
    }

  private:
    std::span<const std::byte> bytes_;
};

} // namespace portemon::runtime::storage
