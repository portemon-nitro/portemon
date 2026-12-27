// Checked NNS SBNK instrument table and record decoding.
#include "runtime/src/producer/audio/sbnk.hpp"

#include <algorithm>
#include <array>
#include <optional>
#include <string>
#include <utility>

namespace portemon::runtime::producer::audio {
namespace {

Result<std::vector<SbnkInstrument>> invalid(std::string message) {
    return Result<std::vector<SbnkInstrument>>::failure(
        Error{ErrorCode::invalid_input, std::move(message)});
}

template <typename T> Result<T> invalid_value(std::string message) {
    return Result<T>::failure(Error{ErrorCode::invalid_input, std::move(message)});
}

bool read_u8(std::span<const std::byte> bytes, std::size_t offset, std::uint8_t& value) {
    if (offset >= bytes.size())
        return false;
    value = std::to_integer<std::uint8_t>(bytes[offset]);
    return true;
}

bool read_u16(std::span<const std::byte> bytes, std::size_t offset, std::uint16_t& value) {
    std::uint8_t low = 0;
    std::uint8_t high = 0;
    if (!read_u8(bytes, offset, low) || !read_u8(bytes, offset + 1U, high))
        return false;
    value = static_cast<std::uint16_t>(low | (static_cast<std::uint16_t>(high) << 8U));
    return true;
}

bool read_u32(std::span<const std::byte> bytes, std::size_t offset, std::uint32_t& value) {
    std::uint16_t low = 0;
    std::uint16_t high = 0;
    if (!read_u16(bytes, offset, low) || !read_u16(bytes, offset + 2U, high))
        return false;
    value = static_cast<std::uint32_t>(low) | (static_cast<std::uint32_t>(high) << 16U);
    return true;
}

bool read_parameters(std::span<const std::byte> bytes, std::size_t offset,
                     SbnkParameters& parameters) {
    if (offset > bytes.size() || bytes.size() - offset < 10U)
        return false;
    return read_u16(bytes, offset, parameters.swav_id) &&
           read_u16(bytes, offset + 2U, parameters.swar_slot) &&
           read_u8(bytes, offset + 4U, parameters.original_key) &&
           read_u8(bytes, offset + 5U, parameters.attack) &&
           read_u8(bytes, offset + 6U, parameters.decay) &&
           read_u8(bytes, offset + 7U, parameters.sustain) &&
           read_u8(bytes, offset + 8U, parameters.release) &&
           read_u8(bytes, offset + 9U, parameters.pan);
}

bool read_leaf(std::span<const std::byte> bytes, std::size_t offset, SbnkLeaf& leaf) {
    std::uint8_t reserved = 0;
    if (offset > bytes.size() || bytes.size() - offset < 12U ||
        !read_u8(bytes, offset, leaf.type) || !read_u8(bytes, offset + 1U, reserved))
        return false;
    if (leaf.type != 0U && leaf.type != 5U && (leaf.type < 1U || leaf.type > 4U))
        return false;
    if (leaf.type == 0U || leaf.type == 5U)
        return true;
    return read_parameters(bytes, offset + 2U, leaf.parameters);
}

Result<std::optional<SbnkInstrument>> decode_sbnk_instrument(std::span<const std::byte> bytes,
                                                             std::uint32_t program) {
    std::uint32_t packed = 0;
    if (!read_u32(bytes, 0x3cU + static_cast<std::size_t>(program) * 4U, packed))
        return invalid_value<std::optional<SbnkInstrument>>("SBNK instrument table is truncated");
    const auto type = static_cast<std::uint8_t>(packed & 0xffU);
    const std::size_t offset = static_cast<std::size_t>(packed >> 8U);
    if (type == 0U)
        return Result<std::optional<SbnkInstrument>>::success(std::nullopt);
    SbnkInstrument instrument;
    instrument.program = program;
    instrument.type = type;
    if (type >= 1U && type <= 5U) {
        if (!read_parameters(bytes, offset, instrument.parameters))
            return invalid_value<std::optional<SbnkInstrument>>(
                "SBNK direct instrument parameters are truncated at program " +
                std::to_string(program) + " offset " + std::to_string(offset));
    } else if (type == 0x10U) {
        if (offset > bytes.size() || bytes.size() - offset < 2U ||
            !read_u8(bytes, offset, instrument.min_key) ||
            !read_u8(bytes, offset + 1U, instrument.max_key) ||
            instrument.max_key < instrument.min_key)
            return invalid_value<std::optional<SbnkInstrument>>(
                "SBNK drum-set key range is malformed");
        const std::size_t leaf_count =
            static_cast<std::size_t>(instrument.max_key - instrument.min_key) + 1U;
        if (leaf_count > (bytes.size() - offset - 2U) / 12U)
            return invalid_value<std::optional<SbnkInstrument>>(
                "SBNK drum-set leaves are truncated");
        instrument.leaves.resize(leaf_count);
        for (std::size_t index = 0; index < leaf_count; ++index) {
            if (!read_leaf(bytes, offset + 2U + index * 12U, instrument.leaves[index]))
                return invalid_value<std::optional<SbnkInstrument>>(
                    "SBNK drum-set leaf is malformed");
        }
    } else if (type == 0x11U) {
        if (offset > bytes.size() || bytes.size() - offset < 8U)
            return invalid_value<std::optional<SbnkInstrument>>(
                "SBNK key-split header is truncated");
        for (std::size_t index = 0; index < 8U; ++index) {
            std::uint8_t key = 0;
            if (!read_u8(bytes, offset + index, key))
                return invalid_value<std::optional<SbnkInstrument>>(
                    "SBNK key-split boundary table is truncated");
            if (key == 0U)
                break;
            instrument.keys.push_back(key);
        }
        if (instrument.keys.size() > (bytes.size() - offset - 8U) / 12U)
            return invalid_value<std::optional<SbnkInstrument>>(
                "SBNK key-split leaves are truncated");
        instrument.leaves.resize(instrument.keys.size());
        for (std::size_t index = 0; index < instrument.leaves.size(); ++index) {
            if (!read_leaf(bytes, offset + 8U + index * 12U, instrument.leaves[index]))
                return invalid_value<std::optional<SbnkInstrument>>(
                    "SBNK key-split leaf is malformed");
        }
        if (instrument.leaves.empty())
            return Result<std::optional<SbnkInstrument>>::success(std::nullopt);
    } else {
        return invalid_value<std::optional<SbnkInstrument>>(
            "SBNK instrument type " + std::to_string(type) + " is unsupported at program " +
            std::to_string(program));
    }
    return Result<std::optional<SbnkInstrument>>::success(std::move(instrument));
}

} // namespace

Result<std::vector<SbnkInstrument>> decode_sbnk(std::span<const std::byte> bytes) {
    constexpr std::array<char, 4> file_magic{'S', 'B', 'N', 'K'};
    constexpr std::array<char, 4> data_magic{'D', 'A', 'T', 'A'};
    if (bytes.size() < 0x40U ||
        !std::equal(file_magic.begin(), file_magic.end(),
                    static_cast<const char*>(static_cast<const void*>(bytes.data()))))
        return invalid("SBNK header is malformed");
    std::uint32_t file_size = 0;
    std::uint32_t data_size = 0;
    std::uint32_t instrument_count = 0;
    if (!read_u32(bytes, 8U, file_size) || file_size != bytes.size() ||
        !std::equal(data_magic.begin(), data_magic.end(),
                    static_cast<const char*>(static_cast<const void*>(bytes.data() + 0x10U))) ||
        !read_u32(bytes, 0x14U, data_size) || data_size != bytes.size() - 0x10U ||
        !read_u32(bytes, 0x38U, instrument_count) || instrument_count > (bytes.size() - 0x3cU) / 4U)
        return invalid("SBNK instrument table or DATA block is malformed");

    std::vector<SbnkInstrument> instruments;
    instruments.reserve(instrument_count);
    for (std::uint32_t program = 0; program < instrument_count; ++program) {
        auto instrument = decode_sbnk_instrument(bytes, program);
        if (!instrument)
            return invalid(instrument.error().context);
        auto decoded = std::move(instrument).value();
        if (decoded)
            instruments.push_back(std::move(*decoded));
    }
    return Result<std::vector<SbnkInstrument>>::success(std::move(instruments));
}

} // namespace portemon::runtime::producer::audio
