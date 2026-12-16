// Bounds-checked borrowed reads for native binary format decoders.
#include "runtime/src/codec/reader.hpp"

namespace portemon::runtime::codec {

Reader::Reader(std::span<const std::byte> bytes) noexcept : bytes_(bytes) {}

Result<std::span<const std::byte>> Reader::bytes(std::size_t offset, std::size_t size) const {
    if (offset > bytes_.size() || size > bytes_.size() - offset)
        return Result<std::span<const std::byte>>::failure(
            Error{ErrorCode::out_of_range, "binary range is outside its borrowed source"});
    return Result<std::span<const std::byte>>::success(bytes_.subspan(offset, size));
}

Result<std::uint8_t> Reader::u8(std::size_t offset) const {
    const auto value = bytes(offset, 1);
    if (!value)
        return Result<std::uint8_t>::failure(value.error());
    return Result<std::uint8_t>::success(std::to_integer<std::uint8_t>(value.value()[0]));
}

Result<std::uint16_t> Reader::u16le(std::size_t offset) const {
    const auto value = bytes(offset, 2);
    if (!value)
        return Result<std::uint16_t>::failure(value.error());
    const std::uint16_t low = std::to_integer<std::uint16_t>(value.value()[0]);
    const std::uint16_t high = std::to_integer<std::uint16_t>(value.value()[1]);
    return Result<std::uint16_t>::success(static_cast<std::uint16_t>(low | (high << 8U)));
}

Result<std::uint32_t> Reader::u32le(std::size_t offset) const {
    const auto value = bytes(offset, 4);
    if (!value)
        return Result<std::uint32_t>::failure(value.error());
    std::uint32_t result = 0;
    for (std::size_t index = 0; index < 4; ++index)
        result |= std::to_integer<std::uint32_t>(value.value()[index]) << (index * 8U);
    return Result<std::uint32_t>::success(result);
}

Result<std::string> Reader::ascii(std::size_t offset, std::size_t size) const {
    const auto value = bytes(offset, size);
    if (!value)
        return Result<std::string>::failure(value.error());
    if (size == 0)
        return Result<std::string>::success({});
    return Result<std::string>::success(
        std::string(static_cast<const char*>(static_cast<const void*>(value.value().data())),
                    value.value().size()));
}

} // namespace portemon::runtime::codec
