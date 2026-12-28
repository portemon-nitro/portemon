// Field-list-driven binary codec for committed operation results.
//
// The field lists in result_fields.hpp drive both directions: one
// entry per field generates the structured binding and the visit, so
// a field cannot be bound without being encoded. Encoding is the
// working binary
// form of the snapshot redesign: unsigned varints, zigzag signed
// varints, length-prefixed strings with an in-result reference
// table, variant indices, and one shared literal depth limit.
#include "runtime/src/storage/result_fields.hpp"
#include "runtime/src/storage/snapshot_result.hpp"

#include "runtime/src/codec/deflate.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <bit>
#include <cmath>
#include <cstring>
#include <limits>
#include <unordered_map>
#include <utility>

namespace portemon::runtime::storage::snapshot_detail {
namespace {

using producer::LiteralValue;

template <class T> constexpr bool is_optional = false;
template <class T> constexpr bool is_optional<std::optional<T>> = true;
template <class T> constexpr bool is_vector = false;
template <class T> constexpr bool is_vector<std::vector<T>> = true;
template <class T> constexpr bool is_array = false;
template <class T, std::size_t N> constexpr bool is_array<std::array<T, N>> = true;
template <class T> constexpr bool is_map = false;
template <class K, class V> constexpr bool is_map<std::map<K, V>> = true;
template <class T> constexpr bool is_pair = false;
template <class A, class B> constexpr bool is_pair<std::pair<A, B>> = true;
template <class T> constexpr bool is_variant = false;
template <class... T> constexpr bool is_variant<std::variant<T...>> = true;

constexpr std::uint32_t maximum_depth = 128;

class Writer final {
  public:
    std::vector<std::byte> bytes;

    template <class T> [[nodiscard]] bool put(const T& value) {
        if constexpr (std::same_as<T, bool>) {
            byte(value ? 1U : 0U);
            return true;
        } else if constexpr (std::is_enum_v<T>) {
            using Underlying = std::underlying_type_t<T>;
            if constexpr (std::is_signed_v<Underlying>) {
                const auto wide = static_cast<std::int64_t>(value);
                varint((static_cast<std::uint64_t>(wide) << 1U) ^
                       static_cast<std::uint64_t>(wide >> 63));
            } else {
                varint(static_cast<std::uint64_t>(value));
            }
            return true;
        } else if constexpr (std::unsigned_integral<T>) {
            varint(static_cast<std::uint64_t>(value));
            return true;
        } else if constexpr (std::signed_integral<T>) {
            const auto wide = static_cast<std::int64_t>(value);
            varint((static_cast<std::uint64_t>(wide) << 1U) ^
                   static_cast<std::uint64_t>(wide >> 63));
            return true;
        } else if constexpr (std::same_as<T, double>) {
            number(value);
            return true;
        } else if constexpr (std::same_as<T, float>) {
            number(static_cast<double>(value));
            return true;
        } else if constexpr (std::same_as<T, std::string>) {
            string(value);
            return true;
        } else if constexpr (is_optional<T>) {
            byte(value ? 1U : 0U);
            return !value || put(*value);
        } else if constexpr (is_vector<T>) {
            return put_sequence(value);
        } else if constexpr (is_array<T>) {
            for (const auto& item : value)
                if (!put(item))
                    return false;
            return true;
        } else if constexpr (is_map<T>) {
            return put_map(value);
        } else if constexpr (is_pair<T>) {
            return put(value.first) && put(value.second);
        } else if constexpr (is_variant<T>) {
            varint(static_cast<std::uint64_t>(value.index()));
            return std::visit([&](const auto& item) { return put(item); }, value);
        } else if constexpr (std::same_as<T, LiteralValue>) {
            return put(value.value);
        } else if constexpr (std::same_as<T, LiteralValue::LeafOwner>) {
            // Leaf references exist only inside unresolved finalize records.
            return false;
        } else if constexpr (std::same_as<T, LiteralValue::TableOwner>) {
            if (value == nullptr || depth_ >= maximum_depth)
                return false;
            ++depth_;
            const bool ok = put(value->entries);
            --depth_;
            return ok;
        } else {
            bool ok = true;
            auto visit = [&](const char*, const auto& field) { ok = ok && put(field); };
            fields(visit, value);
            return ok;
        }
    }

  private:
    template <class T> [[nodiscard]] bool put_sequence(const T& value) {
        varint(static_cast<std::uint64_t>(value.size()));
        if constexpr (std::same_as<typename T::value_type, bool>) {
            for (const bool item : value)
                if (!put(item))
                    return false;
        } else {
            for (const auto& item : value)
                if (!put(item))
                    return false;
        }
        return true;
    }

    template <class T> [[nodiscard]] bool put_map(const T& value) {
        varint(static_cast<std::uint64_t>(value.size()));
        for (const auto& [key, mapped] : value) {
            if (!put(key) || !put(mapped))
                return false;
        }
        return true;
    }
    std::unordered_map<std::string, std::uint64_t> strings_;
    std::uint32_t depth_ = 0;

    void byte(unsigned value) { bytes.push_back(static_cast<std::byte>(value)); }
    void varint(std::uint64_t value) {
        for (; value > 127U; value >>= 7U)
            byte(static_cast<unsigned>(value & 127U) | 128U);
        byte(static_cast<unsigned>(value));
    }
    void string(const std::string& value) {
        const auto [known, fresh] = strings_.try_emplace(value, strings_.size() + 1);
        varint(fresh ? 0U : known->second);
        if (fresh) {
            varint(static_cast<std::uint64_t>(value.size()));
            const auto raw = std::as_bytes(std::span(value));
            bytes.insert(bytes.end(), raw.begin(), raw.end());
        }
    }
    void number(double value) {
        if (value >= 0 && value < 1e15 && !std::signbit(value) && value == std::floor(value)) {
            byte(1U);
            varint(static_cast<std::uint64_t>(value));
            return;
        }
        byte(0U);
        const auto bits = std::bit_cast<std::uint64_t>(value);
        for (unsigned shift = 0; shift < 64U; shift += 8U)
            byte(static_cast<unsigned>((bits >> shift) & 255U));
    }
};

class Reader final {
  public:
    explicit Reader(std::span<const std::byte> bytes) : bytes_(bytes) {}
    [[nodiscard]] bool done() const { return bytes_.empty(); }
    [[nodiscard]] std::size_t remaining() const noexcept { return bytes_.size(); }

    template <class T> [[nodiscard]] bool take(T& value) {
        std::uint64_t raw = 0;
        if constexpr (std::same_as<T, bool>) {
            std::uint8_t flag = 0;
            return byte(flag) && flag <= 1U && ((value = flag == 1U), true);
        } else if constexpr (std::is_enum_v<T>) {
            using Underlying = std::underlying_type_t<T>;
            if constexpr (std::is_signed_v<Underlying>) {
                if (!varint(raw))
                    return false;
                const auto wide = static_cast<std::int64_t>((raw >> 1U) ^ (~(raw & 1U) + 1U));
                return std::in_range<Underlying>(wide) &&
                       ((value = static_cast<T>(static_cast<Underlying>(wide))), true);
            }
            return varint(raw) && std::in_range<Underlying>(raw) &&
                   ((value = static_cast<T>(static_cast<Underlying>(raw))), true);
        } else if constexpr (std::unsigned_integral<T>) {
            return varint(raw) && std::in_range<T>(raw) && ((value = static_cast<T>(raw)), true);
        } else if constexpr (std::signed_integral<T>) {
            if (!varint(raw))
                return false;
            const auto wide = static_cast<std::int64_t>((raw >> 1U) ^ (~(raw & 1U) + 1U));
            return std::in_range<T>(wide) && ((value = static_cast<T>(wide)), true);
        } else if constexpr (std::same_as<T, double>) {
            return number(value);
        } else if constexpr (std::same_as<T, float>) {
            double wide = 0;
            return number(wide) &&
                   ((value = static_cast<float>(wide)), static_cast<double>(value) == wide);
        } else if constexpr (std::same_as<T, std::string>) {
            return string(value);
        } else if constexpr (is_optional<T>) {
            bool present = false;
            return take(present) && (!present || take(value.emplace()));
        } else if constexpr (is_vector<T>) {
            return take_sequence(value);
        } else if constexpr (is_array<T>) {
            return take_array(value);
        } else if constexpr (is_map<T>) {
            return take_map(value);
        } else if constexpr (is_pair<T>) {
            return take(value.first) && take(value.second);
        } else if constexpr (is_variant<T>) {
            return varint(raw) &&
                   alternative(value, raw, std::make_index_sequence<std::variant_size_v<T>>{});
        } else if constexpr (std::same_as<T, LiteralValue>) {
            return take(value.value);
        } else if constexpr (std::same_as<T, LiteralValue::LeafOwner>) {
            return false;
        } else if constexpr (std::same_as<T, LiteralValue::TableOwner>) {
            if (depth_ >= maximum_depth)
                return false;
            auto table = std::make_shared<LiteralValue::Table>();
            ++depth_;
            const bool ok = take(table->entries);
            --depth_;
            value = std::move(table);
            return ok;
        } else {
            bool ok = true;
            auto visit = [&](const char*, auto& field) { ok = ok && take(field); };
            fields(visit, value);
            return ok;
        }
    }

  private:
    template <class T> [[nodiscard]] bool take_sequence(T& value) {
        std::uint64_t raw = 0;
        if (!varint(raw) || raw > bytes_.size())
            return false;
        value.clear();
        if constexpr (std::same_as<typename T::value_type, bool>) {
            for (std::uint64_t index = 0; index < raw; ++index) {
                bool item = false;
                if (!take(item))
                    return false;
                value.push_back(item);
            }
        } else {
            value.reserve(static_cast<std::size_t>(raw));
            for (std::uint64_t index = 0; index < raw; ++index)
                if (!take(value.emplace_back()))
                    return false;
        }
        return true;
    }

    template <class T> [[nodiscard]] bool take_array(T& value) {
        for (auto& item : value)
            if (!take(item))
                return false;
        return true;
    }

    template <class T> [[nodiscard]] bool take_map(T& value) {
        std::uint64_t raw = 0;
        if (!varint(raw) || raw > bytes_.size())
            return false;
        value.clear();
        for (std::uint64_t index = 0; index < raw; ++index) {
            typename T::mapped_type mapped{};
            typename T::key_type key{};
            if (!take(key) || !take(mapped))
                return false;
            value.emplace(std::move(key), std::move(mapped));
        }
        return true;
    }
    std::span<const std::byte> bytes_;
    std::vector<std::string> strings_;
    std::uint32_t depth_ = 0;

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
    [[nodiscard]] bool string(std::string& value) {
        std::uint64_t reference = 0;
        if (!varint(reference))
            return false;
        if (reference != 0) {
            if (reference > strings_.size())
                return false;
            value = strings_[static_cast<std::size_t>(reference - 1)];
            return true;
        }
        std::uint64_t size = 0;
        if (!varint(size) || size > bytes_.size())
            return false;
        value.resize(static_cast<std::size_t>(size));
        std::memcpy(value.data(), bytes_.data(), static_cast<std::size_t>(size));
        bytes_ = bytes_.subspan(static_cast<std::size_t>(size));
        strings_.push_back(value);
        return true;
    }
    [[nodiscard]] bool number(double& value) {
        std::uint8_t form = 0;
        std::uint64_t bits = 0;
        if (!byte(form) || form > 1U)
            return false;
        if (form == 1U)
            return varint(bits) && bits < 1'000'000'000'000'000U &&
                   ((value = static_cast<double>(bits)), true);
        for (unsigned shift = 0; shift < 64U; shift += 8U) {
            std::uint8_t part = 0;
            if (!byte(part))
                return false;
            bits |= static_cast<std::uint64_t>(part) << shift;
        }
        value = std::bit_cast<double>(bits);
        return true;
    }
    template <class V, std::size_t... Index>
    [[nodiscard]] bool alternative(V& value, std::uint64_t chosen, std::index_sequence<Index...>) {
        bool ok = false;
        static_cast<void>(
            ((chosen == Index && ((ok = take(value.template emplace<Index>())), true)) || ...));
        return ok;
    }
};

Error malformed() { return Error{ErrorCode::codec, "snapshot result block is invalid"}; }

std::span<const std::byte> packed_span(const EncodedResultBlock& block) noexcept {
    if (block.owner == nullptr || block.offset > block.owner->size() ||
        block.packed_size > block.owner->size() - block.offset)
        return {};
    return block.owner->bytes().subspan(static_cast<std::size_t>(block.offset),
                                        static_cast<std::size_t>(block.packed_size));
}

Result<std::vector<std::byte>> inflate_block(std::span<const std::byte> packed,
                                             std::uint64_t expected_size) {
    if (expected_size > std::numeric_limits<std::size_t>::max())
        return Result<std::vector<std::byte>>::failure(malformed());
    try {
        auto inflated = codec::inflate_exact(packed, static_cast<std::size_t>(expected_size));
        if (!inflated)
            return Result<std::vector<std::byte>>::failure(inflated.error());
        return Result<std::vector<std::byte>>::success(std::move(inflated).value());
    } catch (const std::bad_alloc&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "snapshot result block is too large to inflate"});
    } catch (const std::length_error&) {
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::allocation_failed, "snapshot result block is too large to inflate"});
    }
}

} // namespace

Result<std::vector<std::byte>> encode_operation_result(const producer::OperationResult& result) {
    Writer writer;
    if (!writer.put(result))
        return Result<std::vector<std::byte>>::failure(
            Error{ErrorCode::codec, "snapshot result cannot be encoded"});
    return Result<std::vector<std::byte>>::success(std::move(writer.bytes));
}

Result<producer::OperationResult> decode_operation_result(std::span<const std::byte> bytes) {
    Reader reader{bytes};
    producer::OperationResult result;
    if (!reader.take(result) || !reader.done())
        return Result<producer::OperationResult>::failure(malformed());
    return Result<producer::OperationResult>::success(std::move(result));
}

Result<EncodedResultBlock> encode_result_block(const producer::OperationResult& result) {
    auto encoded = encode_operation_result(result);
    if (!encoded)
        return Result<EncodedResultBlock>::failure(encoded.error());
    const std::vector<std::byte>& plain = encoded.value();
    auto compressed = codec::try_deflate_smaller(plain, plain.size());
    if (!compressed)
        return Result<EncodedResultBlock>::failure(compressed.error());
    const auto& compressed_value = compressed.value();
    std::span<const std::byte> packed{plain};
    std::uint32_t method = 0;
    if (compressed_value) {
        packed = *compressed_value;
        method = 8U;
    }
    auto created = BufferBuilder::create(packed.size());
    if (!created)
        return Result<EncodedResultBlock>::failure(created.error());
    auto builder = std::move(created).value();
    if (auto appended = builder.append(packed); !appended)
        return Result<EncodedResultBlock>::failure(appended.error());
    auto sealed = std::move(builder).seal();
    if (!sealed)
        return Result<EncodedResultBlock>::failure(sealed.error());
    EncodedResultBlock block;
    block.owner = std::move(sealed).value();
    block.offset = 0;
    block.packed_size = packed.size();
    block.size = plain.size();
    block.packed_crc32 = codec::crc32(packed);
    block.method = method;
    block.type_index = static_cast<std::uint32_t>(result.index());
    return Result<EncodedResultBlock>::success(std::move(block));
}

Result<producer::OperationResult> decode_result_block(const EncodedResultBlock& block) {
    const auto packed = packed_span(block);
    if (packed.size() != block.packed_size || codec::crc32(packed) != block.packed_crc32)
        return Result<producer::OperationResult>::failure(malformed());
    std::vector<std::byte> plain;
    if (block.method == 8U) {
        auto inflated = inflate_block(packed, block.size);
        if (!inflated)
            return Result<producer::OperationResult>::failure(inflated.error());
        plain = std::move(inflated).value();
    } else if (block.method == 0U) {
        if (block.size != block.packed_size)
            return Result<producer::OperationResult>::failure(malformed());
        plain.assign(packed.begin(), packed.end());
    } else {
        return Result<producer::OperationResult>::failure(malformed());
    }
    auto decoded = decode_operation_result(plain);
    if (!decoded)
        return decoded;
    if (static_cast<std::uint32_t>(decoded.value().index()) != block.type_index)
        return Result<producer::OperationResult>::failure(malformed());
    return decoded;
}

} // namespace portemon::runtime::storage::snapshot_detail
